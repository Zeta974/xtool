//! C interface to the parts of `idevice` xtool's iPhone app needs: being the "computer" that
//! iOS 27 pairs with from its Developer Mode settings, and reaching a device paired that way.
//! See `include/devicelink.h`.

use std::{
    ffi::{CStr, CString, c_char, c_int, c_void},
    net::{IpAddr, SocketAddr},
    os::fd::{FromRawFd, IntoRawFd},
    panic::{AssertUnwindSafe, catch_unwind},
    path::Path,
    ptr::null_mut,
    sync::OnceLock,
    time::Duration,
};

use idevice::{
    Idevice, IdeviceError, ReadWrite,
    remote_pairing::{
        PairableHost, PairableHostInfo, RemotePairingClient, RpPairingFile, RpPairingSocket,
        connect_tls_psk_tunnel_native, errors::RemotePairingError,
    },
    rsd::RsdHandshake,
    tcp::{adapter::Adapter, handle::AdapterHandle},
};
use serde_json::json;
use tokio::{
    net::{TcpStream, UnixStream},
    runtime::Runtime,
    time::timeout,
};

mod debug;

/// The Mac iOS shows next to our name. It treats every pairing host as a computer.
const HOST_MODEL: &str = "Mac17,7";
const LABEL: &str = "xtool";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);

type Result<T> = std::result::Result<T, String>;

fn runtime() -> &'static Runtime {
    static RUNTIME: OnceLock<Runtime> = OnceLock::new();
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("devicelink")
            .enable_all()
            .build()
            .expect("a thread for device connections")
    })
}

// MARK: - Pairing

pub struct Host {
    file: RpPairingFile,
    info: PairableHostInfo,
}

impl Host {
    pub fn new(name: &str) -> Self {
        // The identifier is derived from this string, so a random one makes this a computer
        // the device hasn't met, whatever it paired with before.
        let file = RpPairingFile::generate(&uuid::Uuid::new_v4().to_string());
        let info = PairableHostInfo::generate(name, HOST_MODEL);
        Self { file, info }
    }

    pub fn description(&self) -> serde_json::Value {
        let txt: serde_json::Map<_, _> = self
            .info
            .mdns_txt_records(&self.file.identifier)
            .into_iter()
            .map(|(key, value)| (key, value.into()))
            .collect();
        json!({ "identifier": self.file.identifier, "txt": txt })
    }

    pub async fn pair(
        &self,
        stream: TcpStream,
        on_code: impl FnOnce(String),
    ) -> Result<serde_json::Value> {
        let mut file = self.file.clone();
        let mut host = PairableHost::new(RpPairingSocket::new_device(stream), self.info.clone());
        let peer = host
            .accept(&mut file, |code| async move { on_code(code) })
            .await
            .map_err(|e| match e {
                IdeviceError::RemotePairing(RemotePairingError::SrpAuthFailed) => {
                    "The code typed on the device was wrong.".into()
                }
                e => format!("The device didn't finish pairing: {e}"),
            })?;
        let pairing = String::from_utf8(file.to_bytes()).map_err(|e| e.to_string())?;
        Ok(json!({
            "udid": peer.remotepairing_udid,
            "name": peer.name,
            "model": peer.model,
            "pairing": pairing,
        }))
    }
}

// MARK: - Tunnel

pub struct Tunnel {
    adapter: tokio::sync::Mutex<AdapterHandle>,
    services: tokio::sync::Mutex<RsdHandshake>,
    /// Where the device lists its services
    services_port: u16,
}

pub enum OpenError {
    /// The device doesn't accept the pairing file.
    Refused(String),
    Other(String),
}

impl From<String> for OpenError {
    fn from(message: String) -> Self {
        Self::Other(message)
    }
}

impl Tunnel {
    pub async fn open(address: SocketAddr, pairing: &[u8]) -> std::result::Result<Self, OpenError> {
        let mut file = RpPairingFile::from_bytes(pairing)
            .map_err(|e| format!("This isn't a remote pairing file: {e}"))?;
        let stream = TcpStream::connect(address)
            .await
            .map_err(|e| format!("Couldn't connect to {address}: {e}"))?;
        let mut client = RemotePairingClient::new(RpPairingSocket::new(stream), LABEL);
        client
            .attempt_pair_verify()
            .await
            .map_err(|e| format!("{address} didn't answer like a device: {e}"))?;
        // `connect` would go on to pair from this side, which needs a prompt on the device.
        client
            .validate_pairing(&mut file)
            .await
            .map_err(|e| match e {
                IdeviceError::RemotePairing(RemotePairingError::PairVerifyFailed) => {
                    OpenError::Refused("The device no longer accepts this pairing.".into())
                }
                e => OpenError::Other(format!("The device didn't check the pairing: {e}")),
            })?;

        let port = client
            .create_tcp_listener()
            .await
            .map_err(|e| format!("The device didn't open a tunnel: {e}"))?;
        let stream = TcpStream::connect(SocketAddr::new(address.ip(), port))
            .await
            .map_err(|e| format!("Couldn't connect to the tunnel on port {port}: {e}"))?;
        let tunnel = connect_tls_psk_tunnel_native(stream, client.encryption_key())
            .await
            .map_err(|e| format!("The tunnel didn't start: {e}"))?;

        let info = &tunnel.info;
        let parse = |ip: &str| {
            ip.parse::<IpAddr>()
                .map_err(|e| format!("The tunnel has a bad address, {ip}: {e}"))
        };
        let (own, device) = (parse(&info.client_address)?, parse(&info.server_address)?);
        let services_port = info.server_rsd_port;
        // Leave room for the IPv6 and TCP headers.
        let segment = usize::from(info.mtu).min(8192).saturating_sub(60);

        let mut adapter = Adapter::new(Box::new(tunnel.into_inner()), own, device);
        adapter.set_mss(segment);
        let mut adapter = adapter.to_async_handle();
        let stream = adapter
            .connect(services_port)
            .await
            .map_err(|e| format!("The device's service list didn't open: {e}"))?;
        let services = RsdHandshake::new(stream)
            .await
            .map_err(|e| format!("The device didn't list its services: {e}"))?;
        Ok(Self {
            adapter: adapter.into(),
            services: services.into(),
            services_port,
        })
    }

    pub async fn description(&self) -> serde_json::Value {
        let services = self.services.lock().await;
        let property = |key: &str| {
            services
                .properties
                .get(key)
                .and_then(|value| value.as_string())
        };
        let list: serde_json::Map<_, _> = services
            .services
            .iter()
            .map(|(name, service)| {
                let value = json!({ "port": service.port, "xpc": service.uses_remote_xpc });
                (name.clone(), value)
            })
            .collect();
        json!({
            "udid": property("UniqueDeviceID"),
            "version": property("OSVersion"),
            "services": list,
        })
    }

    pub async fn connect(&self, port: u16, check_in: bool) -> Result<UnixStream> {
        let stream = self
            .adapter
            .lock()
            .await
            .connect(port)
            .await
            .map_err(|e| format!("Couldn't connect to port {port} on the device: {e}"))?;
        let stream: Box<dyn ReadWrite> = Box::new(stream);
        let stream = if check_in {
            greet(stream, port).await?
        } else {
            stream
        };

        let (ours, theirs) = UnixStream::pair().map_err(|e| e.to_string())?;
        tokio::spawn(relay(stream, ours));
        Ok(theirs)
    }
}

async fn greet(stream: Box<dyn ReadWrite>, port: u16) -> Result<Box<dyn ReadWrite>> {
    let mut device = Idevice::new(stream, LABEL);
    device
        .rsd_checkin()
        .await
        .map_err(|e| format!("The service on port {port} didn't answer: {e}"))?;
    device
        .get_socket()
        .ok_or_else(|| "The service hung up.".into())
}

/// Copies both ways until both sides are done. Dropping the streams then closes them.
async fn relay(mut device: Box<dyn ReadWrite>, mut client: UnixStream) {
    let _ = tokio::io::copy_bidirectional(&mut device, &mut client).await;
}

// MARK: - C interface

/// Gives `string` to the caller, who releases it with `xdl_free`.
fn give(string: impl Into<String>) -> *mut c_char {
    let string: String = string.into();
    CString::new(string.replace('\0', ""))
        .expect("no NUL is left")
        .into_raw()
}

unsafe fn set(destination: *mut *mut c_char, string: impl Into<String>) {
    if !destination.is_null() {
        unsafe { *destination = give(string) };
    }
}

unsafe fn text<'a>(string: *const c_char) -> Result<&'a str> {
    if string.is_null() {
        return Err("Missing argument.".into());
    }
    unsafe { CStr::from_ptr(string) }
        .to_str()
        .map_err(|e| e.to_string())
}

/// A panic must not cross into Swift, where it would end the app.
fn guarded<T, E: From<String>>(
    body: impl FnOnce() -> std::result::Result<T, E>,
) -> std::result::Result<T, E> {
    catch_unwind(AssertUnwindSafe(body))
        .unwrap_or_else(|_| Err(E::from("The device sent something unexpected.".to_string())))
}

/// # Safety
/// `string` must come from this library, and not be used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_free(string: *mut c_char) {
    if !string.is_null() {
        drop(unsafe { CString::from_raw(string) });
    }
}

/// # Safety
/// `name` must be a C string; `info` and `error` writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_host_create(
    name: *const c_char,
    info: *mut *mut c_char,
    error: *mut *mut c_char,
) -> *mut Host {
    let host = guarded(|| Ok::<_, String>(Host::new(unsafe { text(name) }?)));
    match host {
        Ok(host) => {
            unsafe { set(info, host.description().to_string()) };
            Box::into_raw(Box::new(host))
        }
        Err(message) => {
            unsafe { set(error, message) };
            null_mut()
        }
    }
}

/// # Safety
/// `host` must come from `xdl_host_create`, and not be used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_host_free(host: *mut Host) {
    if !host.is_null() {
        drop(unsafe { Box::from_raw(host) });
    }
}

/// The caller keeps `on_code`'s context valid until `xdl_host_pair` returns.
struct Context(*mut c_void);
unsafe impl Send for Context {}

/// # Safety
/// `host` must come from `xdl_host_create` and `socket` be a connected TCP socket. `context`
/// must stay valid, and usable from another thread, until this returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_host_pair(
    host: *const Host,
    socket: c_int,
    on_code: extern "C" fn(*const c_char, *mut c_void),
    context: *mut c_void,
    error: *mut *mut c_char,
) -> *mut c_char {
    let context = Context(context);
    let result = guarded(|| {
        let host = unsafe { host.as_ref() }.ok_or("Missing argument.")?;
        let copy = unsafe { libc::dup(socket) };
        if copy < 0 {
            return Err(std::io::Error::last_os_error().to_string());
        }
        let stream = unsafe { std::net::TcpStream::from_raw_fd(copy) };
        stream.set_nonblocking(true).map_err(|e| e.to_string())?;
        runtime().block_on(async {
            let stream = TcpStream::from_std(stream).map_err(|e| e.to_string())?;
            host.pair(stream, move |code| {
                let context = context;
                if let Ok(code) = CString::new(code) {
                    on_code(code.as_ptr(), context.0);
                }
            })
            .await
        })
    });
    match result {
        Ok(device) => give(device.to_string()),
        Err(message) => {
            unsafe { set(error, message) };
            null_mut()
        }
    }
}

/// # Safety
/// `address` must be a C string, `pairing` point to `pairing_length` bytes, and `info`,
/// `refused` and `error` be writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_tunnel_open(
    address: *const c_char,
    port: u16,
    pairing: *const u8,
    pairing_length: usize,
    timeout_seconds: u32,
    info: *mut *mut c_char,
    refused: *mut bool,
    error: *mut *mut c_char,
) -> *mut Tunnel {
    let result = guarded(|| {
        let ip = unsafe { text(address) }?;
        let ip: IpAddr = ip
            .parse()
            .map_err(|_| format!("{ip} isn't an IP address."))?;
        if pairing.is_null() {
            return Err(OpenError::Other("Missing argument.".into()));
        }
        let pairing = unsafe { std::slice::from_raw_parts(pairing, pairing_length) };
        let address = SocketAddr::new(ip, port);
        runtime().block_on(async {
            let limit = Duration::from_secs(timeout_seconds.into());
            timeout(limit, Tunnel::open(address, pairing))
                .await
                .unwrap_or_else(|_| Err(format!("{address} took too long to answer.").into()))
        })
    });
    let (was_refused, message) = match result {
        Ok(tunnel) => {
            unsafe { set(info, runtime().block_on(tunnel.description()).to_string()) };
            return Box::into_raw(Box::new(tunnel));
        }
        Err(OpenError::Refused(message)) => (true, message),
        Err(OpenError::Other(message)) => (false, message),
    };
    unsafe {
        if !refused.is_null() {
            *refused = was_refused;
        }
        set(error, message);
    }
    null_mut()
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`; `error` be writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_tunnel_connect(
    tunnel: *const Tunnel,
    port: u16,
    check_in: bool,
    error: *mut *mut c_char,
) -> c_int {
    let result = guarded(|| {
        let tunnel = unsafe { tunnel.as_ref() }.ok_or("Missing argument.")?;
        runtime().block_on(async {
            timeout(CONNECT_TIMEOUT, tunnel.connect(port, check_in))
                .await
                .unwrap_or_else(|_| Err("The device took too long to answer.".into()))?
                .into_std()
                .map(IntoRawFd::into_raw_fd)
                .map_err(|e| e.to_string())
        })
    });
    result.unwrap_or_else(|message| {
        unsafe { set(error, message) };
        -1
    })
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`, and not be used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_tunnel_close(tunnel: *mut Tunnel) {
    if !tunnel.is_null() {
        let tunnel = unsafe { Box::from_raw(tunnel) };
        // Open connections keep the tunnel alive otherwise.
        let _ = guarded(|| {
            runtime()
                .block_on(async { tunnel.adapter.lock().await.close().await })
                .map_err(|e| e.to_string())
        });
    }
}

// MARK: - C interface: running apps

/// Waits for `body`, but not longer than `limit`.
fn wait<T>(limit: Duration, body: impl Future<Output = Result<T>>) -> Result<T> {
    runtime().block_on(async {
        timeout(limit, body)
            .await
            .unwrap_or_else(|_| Err("The device took too long to answer.".into()))
    })
}

unsafe fn give_json(result: Result<serde_json::Value>, error: *mut *mut c_char) -> *mut c_char {
    match result {
        Ok(value) => give(value.to_string()),
        Err(message) => {
            unsafe { set(error, message) };
            null_mut()
        }
    }
}

unsafe fn give_socket(result: Result<UnixStream>, error: *mut *mut c_char) -> c_int {
    let socket = result.and_then(|stream| {
        // It has to leave the runtime there.
        let _entered = runtime().enter();
        let stream = stream.into_std().map_err(|e| e.to_string())?;
        Ok(stream.into_raw_fd())
    });
    socket.unwrap_or_else(|message| {
        unsafe { set(error, message) };
        -1
    })
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`; `error` be writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_developer_status(
    tunnel: *const Tunnel,
    error: *mut *mut c_char,
) -> *mut c_char {
    let result = guarded(|| {
        let tunnel = unsafe { tunnel.as_ref() }.ok_or("Missing argument.")?;
        wait(CONNECT_TIMEOUT, tunnel.developer_status())
    });
    unsafe { give_json(result, error) }
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`, `folder` be a C string, and `error` writable or
/// null. `context` must stay valid, and usable from another thread, until this returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_developer_mount(
    tunnel: *const Tunnel,
    folder: *const c_char,
    on_progress: extern "C" fn(f64, *mut c_void),
    context: *mut c_void,
    error: *mut *mut c_char,
) -> bool {
    let result = guarded(|| {
        let tunnel = unsafe { tunnel.as_ref() }.ok_or("Missing argument.")?;
        let folder = Path::new(unsafe { text(folder) }?);
        let progress = |fraction| on_progress(fraction, context);
        wait(Duration::from_secs(300), tunnel.mount(folder, progress))
    });
    match result {
        Ok(()) => true,
        Err(message) => {
            unsafe { set(error, message) };
            false
        }
    }
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`; `error` be writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_developer_apps(
    tunnel: *const Tunnel,
    error: *mut *mut c_char,
) -> *mut c_char {
    let result = guarded(|| {
        let tunnel = unsafe { tunnel.as_ref() }.ok_or("Missing argument.")?;
        wait(CONNECT_TIMEOUT, tunnel.developer_apps())
    });
    unsafe { give_json(result, error) }
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`, `bundle_id` be a C string, and `pid` and `error`
/// writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_app_launch(
    tunnel: *const Tunnel,
    bundle_id: *const c_char,
    stopped: bool,
    pid: *mut u32,
    error: *mut *mut c_char,
) -> c_int {
    let result = guarded(|| {
        let tunnel = unsafe { tunnel.as_ref() }.ok_or("Missing argument.")?;
        let bundle_id = unsafe { text(bundle_id) }?;
        let (process, output) = wait(Duration::from_secs(30), tunnel.launch(bundle_id, stopped))?;
        if !pid.is_null() {
            unsafe { *pid = process };
        }
        Ok(output)
    });
    unsafe { give_socket(result, error) }
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`; `error` be writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_debugger_connect(
    tunnel: *const Tunnel,
    error: *mut *mut c_char,
) -> c_int {
    let result = guarded(|| {
        let tunnel = unsafe { tunnel.as_ref() }.ok_or("Missing argument.")?;
        wait(CONNECT_TIMEOUT, tunnel.debugger())
    });
    unsafe { give_socket(result, error) }
}

/// # Safety
/// `tunnel` must come from `xdl_tunnel_open`; `error` be writable or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn xdl_metrics_open(
    tunnel: *const Tunnel,
    pid: u32,
    error: *mut *mut c_char,
) -> c_int {
    let result = guarded(|| {
        let tunnel = unsafe { tunnel.as_ref() }.ok_or("Missing argument.")?;
        wait(CONNECT_TIMEOUT, tunnel.metrics(pid))
    });
    unsafe { give_socket(result, error) }
}
