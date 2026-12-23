//! What Xcode does to run an app: mount the developer disk image, launch the app, read what it
//! prints and how much it uses, and reach the device's debugger.

use std::{path::Path, time::Duration};

use idevice::{
    RsdService,
    core_device::{AppServiceClient, OpenStdioSocketClient},
    debug_proxy::DebugProxyClient,
    dvt::{
        remote_server::RemoteServerClient,
        sysmontap::{SysmontapClient, SysmontapConfig},
    },
    mobile_image_mounter::ImageMounter,
    rsd::RsdHandshake,
};
use plist::Value;
use serde_json::json;
use tokio::{io::AsyncWriteExt, net::UnixStream, time::sleep};

use crate::{Result, Tunnel, relay};

/// The process attributes that `metrics` reads, in the order the device then sends them.
const ATTRIBUTES: [&str; 3] = ["pid", "cpuUsage", "physFootprint"];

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

    /// The apps signed for development, which are those that a debugger may open.
    pub async fn developer_apps(&self) -> Result<serde_json::Value> {
        let mut client: AppServiceClient<_> = self.service("app service").await?;
        let apps = client
            .list_apps(false, true, false, false, false)
            .await
            .map_err(|e| format!("The device didn't list its apps: {e}"))?;
        Ok(apps
            .into_iter()
            .filter(|app| app.is_developer_app)
            .map(|app| json!({ "name": app.name, "bundleID": app.bundle_identifier }))
            .collect())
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

    /// Sends a line of JSON a second: `cpu`, in percent of one core, and `memory`, in bytes.
    pub async fn metrics(&self, pid: u32) -> Result<UnixStream> {
        let mut client: RemoteServerClient<Box<dyn idevice::ReadWrite>> =
            self.service("performance service").await?;
        let (mut ours, theirs) = UnixStream::pair().map_err(|e| e.to_string())?;
        tokio::spawn(async move {
            let Ok(mut monitor) = SysmontapClient::new(&mut client).await else {
                return;
            };
            let config = SysmontapConfig {
                interval_ms: 1000,
                process_attributes: ATTRIBUTES.map(String::from).to_vec(),
                system_attributes: vec![],
            };
            if monitor.set_config(&config).await.is_err() || monitor.start().await.is_err() {
                return;
            }
            while let Ok(sample) = monitor.next_sample().await {
                let Some(line) = sample.processes.and_then(|all| sample_line(&all, pid)) else {
                    continue;
                };
                if ours.write_all(line.as_bytes()).await.is_err() {
                    break;
                }
            }
        });
        Ok(theirs)
    }
}

fn bridge(stream: Box<dyn idevice::ReadWrite>) -> Result<UnixStream> {
    let (ours, theirs) = UnixStream::pair().map_err(|e| e.to_string())?;
    tokio::spawn(relay(stream, ours));
    Ok(theirs)
}

pub fn sample_line(processes: &plist::Dictionary, pid: u32) -> Option<String> {
    let values = processes.get(&pid.to_string())?.as_array()?;
    let number = |index: usize| {
        let value = values.get(index)?;
        value
            .as_real()
            .or_else(|| value.as_signed_integer().map(|n| n as f64))
    };
    // The first sample has no CPU usage yet.
    Some(format!(
        "{}\n",
        json!({ "cpu": number(1), "memory": number(2) })
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_process_from_a_sample() {
        let mut all = plist::Dictionary::new();
        let row = vec![312.into(), 12.5.into(), 88_080_384.into()];
        all.insert("312".into(), Value::Array(row));
        let line: serde_json::Value =
            serde_json::from_str(&sample_line(&all, 312).unwrap()).unwrap();
        assert_eq!(line, json!({ "cpu": 12.5, "memory": 88_080_384.0 }));
        assert_eq!(sample_line(&all, 1), None);
    }
}
