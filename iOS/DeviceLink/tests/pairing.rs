//! Plays the device's part of pairing against the C interface.

use std::{
    ffi::{CStr, CString, c_char, c_void},
    net::{TcpListener, TcpStream},
    os::fd::AsRawFd,
    ptr::{null, null_mut},
    sync::mpsc,
    thread,
};

use devicelink::*;
use idevice::remote_pairing::{
    RemotePairingClient, RpPairingFile, RpPairingSocket, RpPairingSocketProvider,
};
use serde_json::{Value, json};

extern "C" fn on_code(code: *const c_char, context: *mut c_void) {
    let codes = unsafe { &*(context as *const mpsc::Sender<String>) };
    let code = unsafe { CStr::from_ptr(code) }.to_str().unwrap();
    codes.send(code.into()).unwrap();
}

unsafe fn take(string: *mut c_char) -> String {
    assert!(!string.is_null());
    let copy = unsafe { CStr::from_ptr(string) }.to_str().unwrap().into();
    unsafe { xdl_free(string) };
    copy
}

fn local<T>(future: impl Future<Output = T>) -> T {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
        .block_on(future)
}

/// Pairs the way iOS does, typing what `answer` makes of the code.
fn pair(answer: impl Fn(String) -> String + Send + 'static) -> Result<Value, String> {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let (sender, codes) = mpsc::channel::<String>();

    let device = thread::spawn(move || {
        local(async move {
            let stream = tokio::net::TcpStream::connect(address).await.unwrap();
            let mut socket = RpPairingSocket::new(stream);
            let hello = plist::Value::Dictionary(plist::Dictionary::from_iter([(
                "request".to_string(),
                plist::from_bytes::<plist::Value>(HELLO.as_bytes()).unwrap(),
            )]));
            socket.send_plain(hello, 0).await.unwrap();
            socket.recv_plain().await.unwrap();
            let mut file = RpPairingFile::generate("a device");
            let mut client = RemotePairingClient::new(socket, "a device");
            let _ = client
                .pair(&mut file, || async { answer(codes.recv().unwrap()) })
                .await;
        })
    });

    let (stream, _) = listener.accept().unwrap();
    let mut error = null_mut();
    let result = unsafe {
        let mut info = null_mut();
        let host = xdl_host_create(c"xtool on this iPhone".as_ptr(), &mut info, null_mut());
        let info: Value = serde_json::from_str(&take(info)).unwrap();
        assert_eq!(info["txt"]["name"], "xtool on this iPhone");
        assert_eq!(info["txt"]["identifier"], info["identifier"]);
        let context = &sender as *const _ as *mut c_void;
        let result = xdl_host_pair(host, stream.as_raw_fd(), on_code, context, &mut error);
        xdl_host_free(host);
        result
    };
    drop(stream);
    device.join().unwrap();
    if result.is_null() {
        Err(unsafe { take(error) })
    } else {
        Ok(serde_json::from_str(&unsafe { take(result) }).unwrap())
    }
}

const HELLO: &str = r#"<plist version="1.0"><dict><key>_0</key><dict><key>handshake</key><dict>
<key>_0</key><dict><key>hostOptions</key><dict><key>attemptPairVerify</key><false/></dict>
<key>wireProtocolVersion</key><integer>26</integer></dict></dict></dict></dict></plist>"#;

#[test]
fn accepts_the_right_code() {
    // idevice's device side leaves out the UDID a real device introduces itself with, last of
    // all: getting that far takes the right code and working encryption.
    let error = pair(|code| {
        assert!(code.len() == 6 && code.chars().all(|c| c.is_ascii_digit()));
        code
    })
    .unwrap_err();
    assert!(
        error.contains("missing string field `remotepairing_udid`"),
        "{error}"
    );
}

#[test]
fn says_when_the_code_was_wrong() {
    let error = pair(|code| if code == "000000" { "111111" } else { "000000" }.into());
    assert_eq!(
        error.unwrap_err(),
        "The code typed on the device was wrong."
    );
}

#[test]
fn shutting_the_socket_down_cancels() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let _device = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
    let (stream, _) = listener.accept().unwrap();
    let canceller = stream.try_clone().unwrap();
    let cancel = thread::spawn(move || {
        thread::sleep(std::time::Duration::from_millis(200));
        canceller.shutdown(std::net::Shutdown::Both).unwrap();
    });
    let (sender, _codes) = mpsc::channel::<String>();
    unsafe {
        let host = xdl_host_create(c"xtool".as_ptr(), null_mut(), null_mut());
        let mut error = null_mut();
        let context = &sender as *const _ as *mut c_void;
        assert!(xdl_host_pair(host, stream.as_raw_fd(), on_code, context, &mut error).is_null());
        take(error);
        xdl_host_free(host);
    }
    cancel.join().unwrap();
}

/// (was refused, message)
fn open(port: u16, pairing: &[u8], seconds: u32) -> (bool, String) {
    let (mut refused, mut error) = (false, null_mut());
    let address = CString::new("127.0.0.1").unwrap();
    unsafe {
        let tunnel = xdl_tunnel_open(
            address.as_ptr(),
            port,
            pairing.as_ptr(),
            pairing.len(),
            seconds,
            null_mut(),
            &mut refused,
            &mut error,
        );
        assert!(tunnel.is_null());
        (refused, take(error))
    }
}

#[test]
fn a_device_that_forgot_the_pairing_refuses() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    thread::spawn(move || {
        local(async move {
            listener.set_nonblocking(true).unwrap();
            let listener = tokio::net::TcpListener::from_std(listener).unwrap();
            let (stream, _) = listener.accept().await.unwrap();
            let mut socket = RpPairingSocket::new_device(stream);
            let reply = |json: Value| plist::to_value(&json).unwrap();
            socket.recv_plain().await.unwrap();
            let hello = json!({"response": {"_1": {"handshake": {"_0": {"ok": true}}}}});
            socket.send_plain(reply(hello), 0).await.unwrap();
            socket.recv_plain().await.unwrap();
            // state 2, error 2 (authentication)
            let no = json!({"event": {"_0": {"pairingData": {"_0": {"data": "BgECBwEC"}}}}});
            socket.send_plain(reply(no), 1).await.unwrap();
            let _ = socket.recv_plain().await;
        })
    });
    let pairing = RpPairingFile::generate("xtool").to_bytes();
    let answer = open(port, &pairing, 5);
    assert_eq!(
        answer,
        (true, "The device no longer accepts this pairing.".into())
    );
}

#[test]
fn gives_up_on_something_that_is_no_device() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let pairing = RpPairingFile::generate("xtool").to_bytes();
    let (refused, message) = open(port, &pairing, 1);
    assert!(!refused && message.contains("too long"), "{message}");
    let (refused, message) = open(port, b"nonsense", 1);
    assert!(
        !refused && message.contains("remote pairing file"),
        "{message}"
    );
}

#[test]
fn missing_arguments_are_errors() {
    unsafe {
        let mut error = null_mut();
        assert_eq!(xdl_tunnel_connect(null(), 1, false, &mut error), -1);
        take(error);
        xdl_tunnel_close(null_mut());
        xdl_free(null_mut());
    }
}
