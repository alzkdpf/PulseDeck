// Only the desktop app owns key combinations. Controllers can request an opaque binding ID.
use serde_json::{Value, json};
use std::{
    io::{Read, Write},
    os::unix::net::UnixStream,
    time::Duration,
};

fn request(message: &str) -> Option<Value> {
    let path = std::env::current_exe()
        .ok()?
        .parent()?
        .join("mac-keys.sock");
    let mut stream = UnixStream::connect(path).ok()?;
    stream.set_read_timeout(Some(Duration::from_secs(2))).ok()?;
    stream
        .set_write_timeout(Some(Duration::from_secs(1)))
        .ok()?;
    stream.write_all(message.as_bytes()).ok()?;
    stream.shutdown(std::net::Shutdown::Write).ok()?;
    let mut response = Vec::new();
    stream.take(65536).read_to_end(&mut response).ok()?;
    serde_json::from_slice(&response).ok()
}

pub fn status() -> Option<bool> {
    request("status")?.as_bool()
}

pub fn list() -> Value {
    use std::sync::atomic::{AtomicUsize, Ordering};
    static COUNT: AtomicUsize = AtomicUsize::new(0);
    let list = request("list").unwrap_or(Value::Null);
    let count = list.as_array().map_or(0, Vec::len);
    if COUNT.swap(count, Ordering::Relaxed) != count {
        eprintln!("mac-control: {count} desktop shortcuts available");
    }
    list
}

pub fn valid(id: &str) -> bool {
    id.len() == 36
        && id.bytes().enumerate().all(|(i, b)| {
            if matches!(i, 8 | 13 | 18 | 23) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
}

pub fn media(command: &str) -> Value {
    if matches!(command, "playPause" | "previousTrack" | "nextTrack") {
        if let Some(reply) = request(command) {
            return reply;
        }
    }
    json!({"ok":false,"error":"Mac에서 미디어 제어를 지원하는 PulseDeck 앱을 실행하세요."})
}

pub fn run(id: &str) -> Value {
    if valid(id) {
        if let Some(reply) = request(id) {
            return reply;
        }
    }
    json!({"ok":false,"error":"Mac에서 PulseDeck 앱을 열고 단축키 목록을 확인하세요."})
}

#[test]
fn only_binding_ids() {
    assert!(valid("AA223344-5566-7788-9900-aabbccddeeff"));
    for bad in [
        "list",
        "⌘Q",
        "AA223344X5566-7788-9900-aabbccddeeff",
        "AA223344-5566-7788-9900-aabbccddeefg",
    ] {
        assert!(!valid(bad));
    }
}
