// Local subset of the Stream Deck plugin protocol. No plugin management over HTTP.
use axum::{
    Router,
    extract::{
        State,
        ws::{Message, WebSocket, WebSocketUpgrade},
    },
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::get,
};
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::{
    fs,
    io::Write,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{net::TcpListener, process::Command, sync::mpsc, time::timeout};

const DEVICE: &str = "pulsedeck-ipad";
#[derive(Clone, Default)]
pub struct Host(Vec<Arc<Mutex<Plugin>>>);
struct Plugin {
    name: String,
    token: String,
    folder: PathBuf,
    file: PathBuf,
    settings: Value,
    keys: Vec<Key>,
    out: Option<mpsc::Sender<Value>>,
}
struct Key {
    id: String,
    name: String,
    state: usize,
    states: Vec<Value>,
}
impl Host {
    pub fn keys(&self) -> Value {
        let mut list = vec![];
        for plugin in &self.0 {
            let p = plugin.lock().unwrap();
            for k in &p.keys {
                let face = &k.states[k.state];
                list.push(json!({"id":k.id,"title":face["title"],"image":face["image"],"state":k.state,"plugin":p.name,"online":p.out.is_some()}));
            }
        }
        Value::Array(list)
    }
    pub fn press(&self, id: &str, down: bool) -> bool {
        for plugin in &self.0 {
            let p = plugin.lock().unwrap();
            if let Some(index) = p.keys.iter().position(|k| k.id == id) {
                return p.out.as_ref().is_some_and(|tx| {
                    tx.try_send(p.event(index, if down { "keyDown" } else { "keyUp" }))
                        .is_ok()
                });
            }
        }
        false
    }
}
fn local(folder: &Path, path: &str) -> Option<PathBuf> {
    let relative = Path::new(path);
    if relative.is_absolute()
        || relative
            .components()
            .any(|c| c == std::path::Component::ParentDir)
    {
        return None;
    }
    let file = folder.join(relative).canonicalize().ok()?;
    (file.starts_with(folder) && file.is_file()).then_some(file)
}
fn read(path: &Path) -> Option<Value> {
    let meta = path.symlink_metadata().ok()?;
    if !meta.is_file() || meta.len() > 2_000_000 {
        return None;
    }
    serde_json::from_slice(&fs::read(path).ok()?).ok()
}
fn image(folder: &Path, path: &str) -> Option<String> {
    if path.is_empty() || path.len() > 200000 {
        return None;
    }
    let types = ["png", "jpeg", "gif", "webp", "svg+xml"];
    if let Some(data) = path.strip_prefix("data:image/") {
        let (mime, bytes) = data.split_once(";base64,")?;
        return (types.contains(&mime) && STANDARD.decode(bytes).is_ok()).then(|| path.to_owned());
    }
    let file = local(folder, path)
        .or_else(|| local(folder, &format!("{path}.png")))
        .or_else(|| local(folder, &format!("{path}.svg")))?;
    if file.metadata().ok()?.len() > 145000 {
        return None;
    }
    let mime = match file.extension()?.to_str()? {
        "svg" => "svg+xml",
        "jpg" => "jpeg",
        x if types.contains(&x) => x,
        _ => return None,
    };
    Some(format!(
        "data:image/{mime};base64,{}",
        STANDARD.encode(fs::read(&file).ok()?)
    ))
}
fn valid(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 180
        && s.as_bytes()[0].is_ascii_alphanumeric()
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b".-_".contains(&b))
}
fn face(folder: &Path, state: &Value, name: &str) -> Value {
    json!({"title":state["Title"].as_str().unwrap_or(name),"image":state["Image"].as_str().and_then(|s|image(folder,s))})
}
impl Plugin {
    fn event(&self, i: usize, ev: &str) -> Value {
        let k = &self.keys[i];
        let settings = self
            .settings
            .get(&k.id)
            .cloned()
            .unwrap_or_else(|| json!({}));
        json!({"event":ev,"context":k.id,"action":k.id,"device":DEVICE,"payload":{"controller":"Keypad","coordinates":{"column":i%5,"row":i/5},"isInMultiAction":false,"state":k.state,"settings":settings}})
    }
    fn handle(&mut self, m: Value) -> Option<Value> {
        let context = m["context"].as_str()?;
        let event = m["event"].as_str()?;
        let payload = &m["payload"];
        let global = context == self.token;
        let i = self.keys.iter().position(|k| k.id == context);
        if !global && i.is_none() {
            return None;
        }
        let slot = if global { "_global" } else { context };
        match (global, event) {
            (true, "getGlobalSettings") => {
                return Some(
                    json!({"event":"didReceiveGlobalSettings","id":m["id"],"payload":{"settings":self.settings.get(slot).cloned().unwrap_or_else(||json!({}))}}),
                );
            }
            (false, "getSettings") => {
                let mut reply = self.event(i?, "didReceiveSettings");
                if let Some(id) = m.get("id") {
                    reply["id"] = id.clone()
                }
                return Some(reply);
            }
            (true, "setGlobalSettings") | (false, "setSettings")
                if payload.is_object() && payload.to_string().len() < 64000 =>
            {
                self.settings[slot] = payload.clone();
                let tmp = self.file.with_extension(format!("{}.tmp", self.token));
                let result = (|| -> std::io::Result<()> {
                    let mut f = fs::OpenOptions::new()
                        .create_new(true)
                        .write(true)
                        .mode(0o600)
                        .open(&tmp)?;
                    f.write_all(self.settings.to_string().as_bytes())?;
                    fs::rename(&tmp, &self.file)
                })();
                if let Err(e) = result {
                    eprintln!("Plugin settings: {e}");
                    let _ = fs::remove_file(tmp);
                }
            }
            (false, _) => {
                let k = &mut self.keys[i?];
                let index = payload["state"]
                    .as_u64()
                    .map(|n| n as usize)
                    .unwrap_or(k.state);
                let target = k.states.get_mut(index)?;
                match event {
                    "setState" => k.state = index,
                    "setTitle" => {
                        target["title"] = json!(
                            payload["title"]
                                .as_str()
                                .unwrap_or(&k.name)
                                .chars()
                                .take(128)
                                .collect::<String>()
                        )
                    }
                    "setImage" => {
                        target["image"] = json!(
                            payload["image"]
                                .as_str()
                                .and_then(|s| image(&self.folder, s))
                        )
                    }
                    _ => {}
                }
            }
            _ => {}
        }
        None
    }
}
type Shared = Arc<Mutex<Plugin>>;
async fn upgrade(
    State((plugin, done)): State<(Shared, mpsc::Sender<()>)>,
    headers: HeaderMap,
    ws: WebSocketUpgrade,
) -> Response {
    if headers.contains_key("origin") {
        return StatusCode::FORBIDDEN.into_response();
    }
    ws.max_message_size(256000)
        .max_frame_size(256000)
        .on_upgrade(move |mut socket| async move {
            let Ok(Some(Ok(Message::Text(data)))) =
                timeout(Duration::from_secs(4), socket.recv()).await
            else {
                return;
            };
            let Ok(reg) = serde_json::from_str::<Value>(&data) else {
                return;
            };
            let (tx, rx) = mpsc::channel(64);
            {
                let mut p = plugin.lock().unwrap();
                if p.out.is_some() || reg["event"] != "registerPlugin" || reg["uuid"] != p.token {
                    return;
                }
                for i in 0..p.keys.len() {
                    let _ = tx.try_send(p.event(i, "willAppear"));
                }
                p.out = Some(tx);
            }
            session(socket, &plugin, rx).await;
            plugin.lock().unwrap().out = None;
            let _ = done.try_send(());
        })
}
async fn session(mut socket: WebSocket, plugin: &Shared, mut rx: mpsc::Receiver<Value>) {
    loop {
        let message = tokio::select! {
            Some(v)=rx.recv()=>Some(v),
            input=socket.recv()=> match input {
                Some(Ok(Message::Text(text)))=>serde_json::from_str(&text).ok().and_then(|m|plugin.lock().unwrap().handle(m)),
                Some(Ok(Message::Close(_)))|None|Some(Err(_))=>break,
                _=>continue,
            }
        };
        if let Some(m) = message {
            if !matches!(
                timeout(
                    Duration::from_secs(5),
                    socket.send(Message::Text(m.to_string().into()))
                )
                .await,
                Ok(Ok(()))
            ) {
                break;
            }
        }
    }
}
async fn launch(root: &Path, id: &str) -> Option<Shared> {
    let folder = root.join(format!("{id}.sdPlugin"));
    if !folder.symlink_metadata().ok()?.is_dir() {
        return None;
    }
    let manifest = read(&folder.join("manifest.json"))?;
    if manifest["UUID"].as_str().is_some_and(|s| s != id) {
        return None;
    }
    let path = manifest["CodePathMac"]
        .as_str()
        .or_else(|| manifest["CodePath"].as_str())?;
    let executable = local(&folder, path)?;
    let mut keys: Vec<Key> = vec![];
    for action in manifest["Actions"].as_array()?.iter() {
        if keys.len() == 15 {
            break;
        }
        if action["VisibleInActionsList"] == false
            || action["Controllers"]
                .as_array()
                .is_some_and(|a| !a.iter().any(|v| v == "Keypad"))
        {
            continue;
        }
        let Some(uuid) = action["UUID"].as_str() else {
            continue;
        };
        if !valid(uuid) || !uuid.starts_with(&format!("{id}.")) || keys.iter().any(|k| k.id == uuid)
        {
            continue;
        }
        let name = action["Name"].as_str().unwrap_or(uuid);
        let mut states: Vec<_> = action["States"]
            .as_array()
            .into_iter()
            .flatten()
            .take(8)
            .map(|v| face(&folder, v, name))
            .collect();
        if states.is_empty() {
            states.push(face(&folder, &Value::Null, name))
        }
        keys.push(Key {
            id: uuid.to_owned(),
            name: name.to_owned(),
            state: 0,
            states,
        });
    }
    if keys.is_empty() {
        return None;
    }
    let listener = TcpListener::bind(("127.0.0.1", 0)).await.ok()?;
    let port = listener.local_addr().ok()?.port();
    let token = format!("{:032x}", rand::random::<u128>());
    let file = root.join(format!(".{id}.json"));
    let settings = read(&file)
        .filter(Value::is_object)
        .unwrap_or_else(|| json!({}));
    let plugin = Arc::new(Mutex::new(Plugin {
        name: manifest["Name"].as_str().unwrap_or(id).to_owned(),
        token: token.clone(),
        folder: folder.clone(),
        file,
        settings,
        keys,
        out: None,
    }));
    let info = json!({
        "application":{"font":"Helvetica Neue","language":"ko","platform":"mac","platformVersion":"14.0","version":"7.1.0.0"},
        "plugin":{"uuid":id,"version":manifest["Version"].as_str().unwrap_or("1.0.0.0")},
        "devices":[{"id":DEVICE,"type":0,"name":"Pulse Deck","size":{"columns":5,"rows":3}}],
        "devicePixelRatio":2,"colors":{"buttonMouseOverBackgroundColor":"#333333","buttonPressedBackgroundColor":"#222222","buttonPressedBorderColor":"#999999","buttonPressedTextColor":"#ffffff","highlightColor":"#00e5a3"}
    });
    let mut cmd = if manifest["Nodejs"].is_object()
        || matches!(
            executable.extension().and_then(|s| s.to_str()),
            Some("js" | "mjs" | "cjs")
        ) {
        let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node"]
            .into_iter()
            .find(|s| Path::new(s).is_file())?;
        let mut cmd = Command::new(node);
        cmd.arg(&executable);
        cmd
    } else {
        Command::new(executable)
    };
    let mut child = cmd
        .current_dir(folder)
        .args([
            "-port",
            &port.to_string(),
            "-pluginUUID",
            &token,
            "-registerEvent",
            "registerPlugin",
            "-info",
            &info.to_string(),
        ])
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| eprintln!("{id}: {e}"))
        .ok()?;
    let (done, mut end) = mpsc::channel(1);
    let router = Router::new()
        .route("/", get(upgrade))
        .with_state((plugin.clone(), done));
    let p = plugin.clone();
    tokio::spawn(async move {
        let server = async move {
            let _ = axum::serve(listener, router).await;
        };
        let deadline = async {
            tokio::time::sleep(Duration::from_secs(20)).await;
            let online = p.lock().unwrap().out.is_some();
            if online {
                std::future::pending::<()>().await
            }
        };
        tokio::select! {_=child.wait()=>{},_=server=>{},_=end.recv()=>{},_=deadline=>{}}
        p.lock().unwrap().out = None;
        let _ = child.kill().await;
    });
    Some(plugin)
}
pub async fn start() -> Host {
    let mut host = Host::default();
    let Ok(exe) = std::env::current_exe() else {
        return host;
    };
    let root = exe.parent().unwrap().join("Plugins");
    if !root.symlink_metadata().is_ok_and(|m| m.is_dir()) {
        return host;
    }
    let Some(Value::Array(ids)) = read(&root.join("enabled.json")) else {
        return host;
    };
    let mut seen = std::collections::HashSet::new();
    for id in ids
        .iter()
        .filter_map(Value::as_str)
        .filter(|s| valid(s))
        .take(16)
    {
        if !seen.insert(id) {
            continue;
        }
        if let Some(p) = launch(&root, id).await {
            host.0.push(p)
        } else {
            eprintln!("Skipped plugin {id}. Check bundle and runtime.")
        }
    }
    host
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    #[test]
    fn local_files_only() {
        let folder =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("Plugins/local.pulsedeck.counter.sdPlugin");
        assert!(local(&folder, "counter.mjs").is_some());
        assert!(local(&folder, "../enabled.json").is_none());
        assert!(local(&folder, "/bin/sh").is_none());
        assert!(image(&folder, "https://example.org/a.png").is_none());
        assert!(image(&folder, "data:text/html;base64,dGVzdA==").is_none());
        assert!(!valid("../../bin"));
    }

    #[tokio::test]
    async fn counter_and_disconnect() {
        if !["/opt/homebrew/bin/node", "/usr/local/bin/node"]
            .iter()
            .any(|n| Path::new(n).is_file())
        {
            return;
        }
        let root = std::env::temp_dir()
            .canonicalize()
            .unwrap()
            .join(format!("pd-{:x}", rand::random::<u128>()));
        let id = "local.pulsedeck.counter";
        let bundle = root.join(format!("{id}.sdPlugin"));
        fs::create_dir_all(&bundle).unwrap();
        symlink("/bin/sh", bundle.join("escape")).unwrap();
        assert!(local(&bundle, "escape").is_none());
        fs::write(
            bundle.join("manifest.json"),
            include_str!("../Plugins/local.pulsedeck.counter.sdPlugin/manifest.json"),
        )
        .unwrap();
        let code = include_str!("../Plugins/local.pulsedeck.counter.sdPlugin/counter.mjs");
        // Keep the fixture alive after disconnect to exercise host-side termination.
        fs::write(bundle.join("counter.mjs"),format!("{code}\nws.onclose=()=>{{}}; setInterval(()=>{{}},1000); const handler=ws.onmessage;ws.onmessage=e=>{{handler(e);if(JSON.parse(e.data).event==='keyUp')ws.close()}}")).unwrap();
        let host = Host(vec![launch(&root, id).await.unwrap()]);
        let key = "local.pulsedeck.counter.increment";
        timeout(Duration::from_secs(8), async {
            while host.keys()[0]["online"] != true {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            assert!(host.press(key, true));
            while host.keys()[0]["title"] != "Count 1" {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            assert!(host.press(key, false));
            while host.keys()[0]["online"] != false {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        })
        .await
        .unwrap();
        assert_eq!(
            read(&root.join(format!(".{id}.json"))).unwrap()[key]["count"],
            1
        );
        fs::remove_dir_all(root).unwrap();
    }
}
