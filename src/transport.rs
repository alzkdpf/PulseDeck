//! TLS admission, local allowlist, then first-device binding for LAN and USB.
use crate::{App, controller};
use futures_util::StreamExt;
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{self, Write},
    os::unix::fs::{DirBuilderExt, OpenOptionsExt},
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};
use tokio::{
    io::{AsyncRead, AsyncWrite},
    net::TcpListener,
    sync::Semaphore,
    time::timeout,
};
use tokio_rustls::{
    TlsAcceptor,
    rustls::{
        RootCertStore, ServerConfig,
        pki_types::{CertificateDer, PrivateKeyDer, pem::PemObject},
        server::WebPkiClientVerifier,
        version::TLS13,
    },
};
use tokio_util::codec::{Framed, LinesCodec};

#[derive(Clone)]
pub struct Device {
    registry: PathBuf,
    fingerprint: String,
}

impl Device {
    fn binding_path(&self) -> PathBuf {
        self.registry.with_file_name("bindings").join(&self.fingerprint)
    }

    pub fn allowed(&self) -> bool {
        let Some(data) = fs::read(&self.registry)
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
        else {
            return false;
        };
        let now = chrono::Utc::now().timestamp();
        data["devices"].as_array().is_some_and(|entries| {
            entries.iter().any(|entry| {
                entry["fingerprint"].as_str() == Some(&self.fingerprint)
                    && entry["expires"].as_i64().is_some_and(|t| t > now)
                    && (entry.get("pairBy").is_none()
                        || entry["pairBy"].as_i64().is_some_and(|t| t > now)
                        || self.binding_path().metadata().is_ok_and(|file| file.len() == 32))
            })
        })
    }
    fn bind(&self, first: &str) -> bool {
        if !self.allowed() {
            return false;
        }
        let Ok(data) = serde_json::from_str::<Value>(first) else {
            return false;
        };
        let Some(secret) = data["binding"].as_str() else {
            return false;
        };
        if secret.len() != 64
            || !secret
                .bytes()
                .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
        {
            return false;
        }
        let file = self.binding_path();
        let digest = Sha256::digest(secret.as_bytes());
        match fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o600)
            .open(&file)
        {
            Ok(mut f) => f.write_all(&digest).and_then(|_| f.sync_all()).is_ok(),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
                fs::read(file).is_ok_and(|stored| stored == digest.as_slice())
            }
            Err(_) => false,
        }
    }
}

#[cfg(test)]
#[test]
fn qr_deadline_applies_only_before_first_binding() {
    let root = std::env::temp_dir().join(format!(
        "pulsedeck-qr-test-{}-{}", std::process::id(), chrono::Utc::now().timestamp_nanos_opt().unwrap()
    ));
    fs::create_dir(&root).unwrap();
    fs::create_dir(root.join("bindings")).unwrap();
    let device = Device { registry: root.join("registry.json"), fingerprint: "test-device".into() };
    let now = chrono::Utc::now().timestamp();
    let write_deadline = |deadline| {
        let data = serde_json::json!({"devices":[{
            "fingerprint": "test-device", "expires": now + 3600, "pairBy": deadline
        }]});
        fs::write(&device.registry, data.to_string()).unwrap();
    };
    let hello = serde_json::json!({"binding": "a".repeat(64)}).to_string();
    write_deadline(now - 1);
    assert!(!device.allowed());
    assert!(!device.bind(&hello));
    write_deadline(now + 120);
    assert!(device.bind(&hello));
    write_deadline(now - 1);
    assert!(device.allowed());
    assert!(device.bind(&hello));
    assert!(!device.bind(&serde_json::json!({"binding": "b".repeat(64)}).to_string()));
    fs::remove_dir_all(root).unwrap();
}
pub fn directory() -> io::Result<PathBuf> {
    if let Some(p) = std::env::var_os("PULSE_TLS_DIR") {
        return Ok(p.into());
    }
    Ok(
        PathBuf::from(
            std::env::var_os("HOME").ok_or_else(|| io::Error::other("HOME unavailable"))?,
        )
        .join(".config/pulsedeck/tls"),
    )
}
pub fn acceptor(root: &Path) -> io::Result<TlsAcceptor> {
    let mut roots = RootCertStore::empty();
    roots
        .add(CertificateDer::from_pem_file(root.join("ca.pem")).map_err(io::Error::other)?)
        .map_err(io::Error::other)?;
    // Keep the existing TLS 1.3 provider and compatibility with enrolled clients.
    // rustls deprecates ring for its lack of post-quantum key exchange.
    #[allow(deprecated)]
    let provider = Arc::new(tokio_rustls::rustls::crypto::ring::default_provider());
    let verifier = WebPkiClientVerifier::builder_with_provider(Arc::new(roots), provider.clone())
        .build()
        .map_err(io::Error::other)?;
    let cert = CertificateDer::from_pem_file(root.join("server.pem")).map_err(io::Error::other)?;
    let key = PrivateKeyDer::from_pem_file(root.join("server.key")).map_err(io::Error::other)?;
    let mut config = ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&TLS13])
        .map_err(io::Error::other)?
        .with_client_cert_verifier(verifier)
        .with_single_cert(vec![cert], key)
        .map_err(io::Error::other)?;
    config.send_tls13_tickets = 0;
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(root.join("bindings"))?;
    Ok(TlsAcceptor::from(Arc::new(config)))
}
pub async fn serve(
    listener: TcpListener,
    acceptor: TlsAcceptor,
    root: PathBuf,
    app: App,
) -> io::Result<()> {
    let slots = Arc::new(Semaphore::new(32));
    loop {
        let (socket, _) = listener.accept().await?;
        let Ok(slot) = slots.clone().try_acquire_owned() else {
            continue;
        };
        let acceptor = acceptor.clone();
        let registry = root.join("registry.json");
        let app = app.clone();
        tokio::spawn(async move {
            let _slot = slot;
            let _ = socket.set_nodelay(true);
            authenticate(socket, acceptor, registry, app).await;
        });
    }
}

pub async fn authenticate<S: AsyncRead + AsyncWrite + Unpin>(
    socket: S,
    acceptor: TlsAcceptor,
    registry: PathBuf,
    app: App,
) {
    let Ok(Ok(tls)) = timeout(Duration::from_secs(5), acceptor.accept(socket)).await else {
        return;
    };
    let Some(cert) = tls
        .get_ref()
        .1
        .peer_certificates()
        .and_then(|certs| certs.first())
    else {
        return;
    };
    let device = Device {
        registry,
        fingerprint: format!("{:x}", Sha256::digest(cert.as_ref())),
    };
    if !device.allowed() {
        return;
    }
    let mut frames = Framed::new(tls, LinesCodec::new_with_max_length(4096));
    let Ok(Some(Ok(first))) = timeout(Duration::from_secs(5), frames.next()).await else {
        return;
    };
    if !device.allowed() || !device.bind(&first) {
        return;
    }
    controller::session(frames, app, device).await;
}
