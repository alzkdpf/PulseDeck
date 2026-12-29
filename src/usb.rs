//! Dial the iPad over the system usbmuxd socket, then accept TLS on that stream.
use crate::{App, transport};
use plist::{Dictionary, Value};
use std::{
    collections::HashMap,
    io,
    path::{Path, PathBuf},
    time::Duration,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::UnixStream,
    task::JoinHandle,
    time::{sleep, timeout},
};
use tokio_rustls::TlsAcceptor;

const PORT: u16 = 8745;
pub const MUX_SOCKET: &str = "/var/run/usbmuxd";
const REQUEST_TIMEOUT: Duration = Duration::from_secs(2);

async fn request<'a>(
    path: &Path,
    message: &str,
    fields: impl IntoIterator<Item = (&'a str, Value)>,
) -> io::Result<(UnixStream, Dictionary)> {
    let mut socket = UnixStream::connect(path).await?;
    let mut body = Dictionary::new();
    body.insert("MessageType".into(), message.into());
    body.insert("ProgName".into(), "PulseDeck".into());
    for (key, value) in fields {
        body.insert(key.into(), value);
    }
    let mut payload = Vec::new();
    plist::to_writer_xml(&mut payload, &body).map_err(io::Error::other)?;
    for word in [16 + payload.len() as u32, 1, 8, 1] {
        socket.write_u32_le(word).await?;
    }
    socket.write_all(&payload).await?;

    let size = socket.read_u32_le().await?;
    let version = socket.read_u32_le().await?;
    let kind = socket.read_u32_le().await?;
    let tag = socket.read_u32_le().await?;
    if !(16..=1_048_576).contains(&size) || (version, kind, tag) != (1, 8, 1) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "invalid usbmuxd header",
        ));
    }
    payload.resize(size as usize - 16, 0);
    socket.read_exact(&mut payload).await?;
    let reply = plist::from_bytes(&payload).map_err(io::Error::other)?;
    Ok((socket, reply))
}

async fn devices(path: &Path) -> io::Result<Vec<u64>> {
    let (_, reply) = request(path, "ListDevices", []).await?;
    let list = reply
        .get("DeviceList")
        .and_then(Value::as_array)
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "missing USB device list"))?;
    Ok(list
        .iter()
        .filter_map(|device| {
            let device = device.as_dictionary()?;
            let properties = device.get("Properties")?.as_dictionary()?;
            if properties.get("ConnectionType")?.as_string()? != "USB" {
                return None;
            }
            device.get("DeviceID")?.as_unsigned_integer()
        })
        .collect())
}

async fn connect(path: &Path, device: u64) -> io::Result<UnixStream> {
    let (socket, reply) = request(
        path,
        "Connect",
        [
            ("DeviceID", device.into()),
            ("PortNumber", u64::from(PORT.to_be()).into()),
        ],
    )
    .await?;
    if reply.get("Number").and_then(Value::as_unsigned_integer) != Some(0) {
        return Err(io::Error::new(
            io::ErrorKind::ConnectionRefused,
            "USB port unavailable",
        ));
    }
    Ok(socket)
}

pub async fn serve(
    path: PathBuf,
    acceptor: TlsAcceptor,
    root: PathBuf,
    app: App,
) -> io::Result<()> {
    let mut sessions: HashMap<u64, JoinHandle<()>> = HashMap::new();
    loop {
        sessions.retain(|_, task| !task.is_finished());
        if let Ok(Ok(devices)) = timeout(REQUEST_TIMEOUT, devices(&path)).await {
            for device in devices {
                if sessions.len() >= 32 {
                    break;
                }
                sessions.entry(device).or_insert_with(|| {
                    let path = path.clone();
                    let acceptor = acceptor.clone();
                    let registry = root.join("registry.json");
                    let app = app.clone();
                    tokio::spawn(async move {
                        if let Ok(Ok(socket)) =
                            timeout(REQUEST_TIMEOUT, connect(&path, device)).await
                        {
                            transport::authenticate(socket, acceptor, registry, app).await;
                        }
                    })
                });
            }
        }
        sleep(Duration::from_secs(1)).await;
    }
}
