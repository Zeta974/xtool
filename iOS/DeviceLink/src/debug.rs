//! What Xcode does to run an app: mount the developer disk image, launch the app, read what it
//! prints and how much it uses, and reach the device's debugger.

use std::{path::Path, time::Duration};

use idevice::{
    RsdService,
    core_device::{AppServiceClient, OpenStdioSocketClient},
    debug_proxy::DebugProxyClient,
    dvt::{
        device_info::DeviceInfoClient,
        remote_server::RemoteServerClient,
        sysmontap::{SysmontapClient, SysmontapConfig},
    },
    installation_proxy::InstallationProxyClient,
    mobile_image_mounter::ImageMounter,
    rsd::RsdHandshake,
};
use plist::Value;
use serde_json::json;
use tokio::{
    io::AsyncWriteExt,
    net::UnixStream,
    time::{sleep, timeout},
};

use crate::{Result, Tunnel, relay};

/// What's measured of each process.
const ATTRIBUTES: [&str; 3] = ["pid", "cpuUsage", "physFootprint"];

/// How long the device may take to send a sample. It's asked for one a second.
const SAMPLE_TIMEOUT: Duration = Duration::from_secs(15);

impl Tunnel {
    /// The device lists services of the developer disk image only after mounting it, to those
    /// who ask again.
    async fn refresh(&self) -> Result<()> {
        let stream = self
            .adapter
            .lock()
            .await
            .connect(self.services_port)
            .await
            .map_err(|e| format!("The device's service list didn't open: {e}"))?;
        let services = RsdHandshake::new(stream)
            .await
            .map_err(|e| format!("The device didn't list its services: {e}"))?;
        *self.services.lock().await = services;
        Ok(())
    }

    async fn service<T: RsdService>(&self, name: &str) -> Result<T> {
        let mut services = self.services.lock().await;
        let mut adapter = self.adapter.lock().await;
        T::connect_rsd(&mut *adapter, &mut services)
            .await
            .map_err(|e| format!("The device's {name} didn't start: {e}"))
    }

    async fn has_developer_services(&self) -> bool {
        let name = AppServiceClient::<Box<dyn idevice::ReadWrite>>::rsd_service_name();
        self.services
            .lock()
            .await
            .services
            .contains_key(name.as_ref())
    }

    /// Whether Developer Mode is on, and the developer disk image mounted.
    pub async fn developer_status(&self) -> Result<serde_json::Value> {
        let mut mounter: ImageMounter = self.service("image mounter").await?;
        let mode = mounter
            .query_developer_mode_status()
            .await
            .map_err(|e| format!("The device didn't say if Developer Mode is on: {e}"))?;
        if !self.has_developer_services().await {
            self.refresh().await?;
        }
        Ok(json!({ "developerMode": mode, "mounted": self.has_developer_services().await }))
    }

    /// Mounts the image in `folder`, which Apple signs for this device: that needs internet.
    pub async fn mount(&self, folder: &Path, progress: impl Fn(f64)) -> Result<()> {
        let read = async |name: &str| {
            tokio::fs::read(folder.join(name))
                .await
                .map_err(|e| format!("Couldn't read {name}: {e}"))
        };
        let image = read("Image.dmg").await?;
        let trust_cache = read("Image.dmg.trustcache").await?;
        let manifest = read("BuildManifest.plist").await?;
        let chip = self
            .services
            .lock()
            .await
            .properties
            .get("UniqueChipID")
            .and_then(Value::as_unsigned_integer)
            .ok_or("The device didn't say which chip it has.")?;

        let mut mounter: ImageMounter = self.service("image mounter").await?;
        // Copies, so that connecting again doesn't wait for a lock this function holds.
        let mut services = self.services.lock().await.clone();
        let mut adapter = self.adapter.lock().await;
        mounter
            .mount_personalized_with_callback_rsd(
                &mut *adapter,
                &mut services,
                image,
                trust_cache,
                &manifest,
                None,
                chip,
                |((sent, total), ())| {
                    progress(sent as f64 / total.max(1) as f64);
                    async {}
                },
                (),
            )
            .await
            .map_err(|e| format!("The developer disk image didn't mount: {e}"))?;
        drop(adapter);

        for _ in 0..20 {
            self.refresh().await?;
            if self.has_developer_services().await {
                return Ok(());
            }
            sleep(Duration::from_millis(500)).await;
        }
        Err("The device mounted the developer disk image, but offers no new services.".into())
    }

    /// The apps that a debugger may open. Apps from TestFlight and the App Store aren't among them.
    pub async fn developer_apps(&self) -> Result<serde_json::Value> {
        let mut client: InstallationProxyClient = self.service("app list").await?;
        let attributes = [
            "CFBundleIdentifier",
            "CFBundleDisplayName",
            "CFBundleName",
            "Entitlements",
        ]
        .map(Value::from);
        let options = plist::Dictionary::from_iter([
            ("ApplicationType", Value::from("User")),
            ("ReturnAttributes", Value::Array(attributes.to_vec())),
        ]);
        let apps = client
            .browse(Some(options.into()))
            .await
            .map_err(|e| format!("The device didn't list its apps: {e}"))?;
        Ok(apps.iter().filter_map(debuggable_app).collect())
    }

    /// Opens an app, closing it first if it runs. The socket is its standard input and output.
    pub async fn launch(&self, bundle_id: &str, stopped: bool) -> Result<(u32, UnixStream)> {
        let mut output: OpenStdioSocketClient = self.service("output service").await?;
        let id = output
            .read_uuid()
            .await
            .map_err(|e| format!("The device didn't open the app's output: {e}"))?;
        let mut client: AppServiceClient<_> = self.service("app service").await?;
        let environment = plist::Dictionary::from_iter([("NSUnbufferedIO", "YES")]);
        let app = client
            .launch_application(
                bundle_id,
                &[],
                true,
                stopped,
                Some(environment),
                None,
                Some(id),
            )
            .await
            .map_err(|e| format!("The app didn't open: {e}"))?;
        Ok((app.pid, bridge(output.inner)?))
    }

    pub async fn debugger(&self) -> Result<UnixStream> {
        let client: DebugProxyClient<_> = self.service("debugger").await?;
        bridge(client.into_inner())
    }

    /// Sends a line of JSON a second: `cpu`, in percent of one core, and `memory`, in bytes. When
    /// that ends, the last line has the `error`.
    pub async fn metrics(&self, pid: u32) -> Result<UnixStream> {
        let client: RemoteServerClient<Box<dyn idevice::ReadWrite>> =
            self.service("performance service").await?;
        let (mut ours, theirs) = UnixStream::pair().map_err(|e| e.to_string())?;
        tokio::spawn(async move {
            if let Err(error) = send_metrics(client, pid, &mut ours).await {
                let line = format!("{}\n", json!({ "error": error }));
                // Nobody may be listening anymore.
                let _ = ours.write_all(line.as_bytes()).await;
            }
        });
        Ok(theirs)
    }
}

type Services = RemoteServerClient<Box<dyn idevice::ReadWrite>>;

async fn send_metrics(mut client: Services, pid: u32, output: &mut UnixStream) -> Result<()> {
    let (process, system) = timeout(SAMPLE_TIMEOUT, async {
        let mut info = DeviceInfoClient::new(&mut client).await?;
        let process = info.sysmon_process_attributes().await?;
        Ok::<_, idevice::IdeviceError>((process, info.sysmon_system_attributes().await?))
    })
    .await
    .map_err(|_| "The device didn't say what it measures.")?
    .map_err(|e| format!("The device didn't say what it measures: {e}"))?;

    // Each sample has all processes, so with everything it takes seconds to arrive.
    let few = SysmontapConfig {
        interval_ms: 1000,
        process_attributes: ATTRIBUTES.map(String::from).to_vec(),
        // A device sent nothing when there were none.
        system_attributes: system.iter().take(1).cloned().collect(),
    };
    if watch(&mut client, &few, pid, output, Duration::from_secs(6))
        .await
        .is_ok()
    {
        return Ok(());
    }
    // As Instruments does, which is slow but known to work.
    let all = SysmontapConfig {
        interval_ms: 1000,
        process_attributes: process,
        system_attributes: system,
    };
    watch(&mut client, &all, pid, output, SAMPLE_TIMEOUT).await
}

/// Sends samples until nobody reads them anymore. Fails when none has the process for a while.
async fn watch(
    client: &mut Services,
    config: &SysmontapConfig,
    pid: u32,
    output: &mut UnixStream,
    patience: Duration,
) -> Result<()> {
    let mut monitor = SysmontapClient::new(client)
        .await
        .map_err(|e| format!("The device's activity monitor didn't open: {e}"))?;
    timeout(SAMPLE_TIMEOUT, async {
        monitor.set_config(config).await?;
        monitor.start().await
    })
    .await
    .map_err(|_| "The device's activity monitor didn't answer.")?
    .map_err(|e| format!("The device's activity monitor didn't start: {e}"))?;

    let mut count = 0;
    loop {
        // Samples come in parts, and not each part has the processes.
        let line = timeout(patience, async {
            loop {
                let processes = monitor.next_sample().await?.processes;
                let Some(all) = processes else { continue };
                count = all.len();
                if let Some(line) = sample_line(&all, &config.process_attributes, pid) {
                    return Ok::<_, idevice::IdeviceError>(line);
                }
            }
        })
        .await;
        match line {
            Ok(Ok(line)) => {
                if output.write_all(line.as_bytes()).await.is_err() {
                    return Ok(());
                }
            }
            Ok(Err(e)) => return Err(format!("The device's activity monitor stopped: {e}")),
            Err(_) => {
                let _ = monitor.stop().await;
                return Err(format!(
                    "The device's activity monitor doesn't list the app (process {pid}, {count} listed)."
                ));
            }
        }
    }
}

fn bridge(stream: Box<dyn idevice::ReadWrite>) -> Result<UnixStream> {
    let (ours, theirs) = UnixStream::pair().map_err(|e| e.to_string())?;
    tokio::spawn(relay(stream, ours));
    Ok(theirs)
}

/// The app's name and bundle ID, if it's signed so that a debugger may open it.
fn debuggable_app(app: &Value) -> Option<serde_json::Value> {
    let app = app.as_dictionary()?;
    let text = |key: &str| app.get(key).and_then(Value::as_string);
    app.get("Entitlements")?
        .as_dictionary()?
        .get("get-task-allow")?
        .as_boolean()?
        .then_some(())?;
    let bundle_id = text("CFBundleIdentifier")?;
    let name = text("CFBundleDisplayName")
        .or_else(|| text("CFBundleName"))
        .unwrap_or(bundle_id);
    Some(json!({ "name": name, "bundleID": bundle_id }))
}

/// Finds a process among all, each with its values in the order of `attributes`.
fn sample_line(processes: &plist::Dictionary, attributes: &[String], pid: u32) -> Option<String> {
    let index = |name: &str| attributes.iter().position(|a| a == name);
    let row = processes
        .get(&pid.to_string())
        .and_then(Value::as_array)
        .or_else(|| {
            let index = index("pid")?;
            processes
                .values()
                .filter_map(Value::as_array)
                .find(|row| row.get(index).and_then(number) == Some(pid.into()))
        })?;
    let value = |name: &str| row.get(index(name)?).and_then(number);
    // The first sample has no CPU usage yet.
    Some(format!(
        "{}\n",
        json!({ "cpu": value("cpuUsage"), "memory": value("physFootprint") })
    ))
}

fn number(value: &Value) -> Option<f64> {
    value
        .as_real()
        .or_else(|| value.as_signed_integer().map(|n| n as f64))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_process_from_a_sample() {
        let attributes = ["name", "physFootprint", "pid", "cpuUsage"].map(String::from);
        let row = |pid: u32| {
            Value::Array(vec![
                "App".into(),
                88_080_384.into(),
                pid.into(),
                12.5.into(),
            ])
        };
        let read = |line: Option<String>| -> serde_json::Value {
            serde_json::from_str(&line.unwrap()).unwrap()
        };
        let mut all = plist::Dictionary::new();
        all.insert("312".into(), row(312));
        all.insert("other key".into(), row(313));
        let expected = json!({ "cpu": 12.5, "memory": 88_080_384.0 });
        assert_eq!(read(sample_line(&all, &attributes, 312)), expected);
        assert_eq!(read(sample_line(&all, &attributes, 313)), expected);
        assert_eq!(sample_line(&all, &attributes, 1), None);
    }

    #[test]
    fn lists_only_apps_that_allow_a_debugger() {
        let app = |allowed: Option<bool>| {
            let mut entitlements = plist::Dictionary::new();
            if let Some(allowed) = allowed {
                entitlements.insert("get-task-allow".into(), allowed.into());
            }
            let mut app = plist::Dictionary::new();
            app.insert("CFBundleIdentifier".into(), "com.example.Hello".into());
            app.insert("CFBundleName".into(), "Hello".into());
            app.insert("Entitlements".into(), Value::Dictionary(entitlements));
            Value::Dictionary(app)
        };
        assert_eq!(
            debuggable_app(&app(Some(true))),
            Some(json!({ "name": "Hello", "bundleID": "com.example.Hello" }))
        );
        assert_eq!(debuggable_app(&app(Some(false))), None);
        assert_eq!(debuggable_app(&app(None)), None);
    }
}
