//! Persistent controller connections. Each socket owns its pressed keys.
use crate::transport::Device;
use crate::{App, action};
use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use std::{collections::HashSet, time::Duration};
use tokio::{
    io::{AsyncRead, AsyncWrite},
    time::{Instant, interval, timeout},
};
use tokio_rustls::server::TlsStream;
use tokio_util::codec::{Framed, LinesCodec};

pub fn snapshot(app: &App) -> Value {
    let mut data = app.data.lock().unwrap().clone();
    data["plugins"] = app.plugins.keys();
    data
}

struct Presses {
    app: App,
    held: HashSet<String>,
}
impl Presses {
    fn change(&mut self, id: &str, down: bool) -> bool {
        let mut owners = self.app.pressed.lock().unwrap();
        if down {
            if self.held.contains(id) {
                return true;
            }
            if owners.contains(id) || !self.app.plugins.press(id, true) {
                return false;
            }
            owners.insert(id.to_owned());
            self.held.insert(id.to_owned());
            true
        } else if self.held.remove(id) {
            owners.remove(id);
            self.app.plugins.press(id, false)
        } else {
            false
        }
    }
}
impl Drop for Presses {
    fn drop(&mut self) {
        let mut owners = self.app.pressed.lock().unwrap();
        for id in self.held.drain() {
            owners.remove(&id);
            self.app.plugins.press(&id, false);
        }
    }
}
pub async fn session<S: AsyncRead + AsyncWrite + Unpin>(
    mut frames: Framed<TlsStream<S>, LinesCodec>,
    app: App,
    device: Device,
) {
    let mut pressed = Presses {
        app: app.clone(),
        held: HashSet::new(),
    };
    let mut tick = interval(Duration::from_millis(200));
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    let mut alive = Instant::now();
    let mut previous = Value::Null;
    let (tx, mut rx) = tokio::sync::mpsc::channel(8);
    let (results, mut replies) = tokio::sync::mpsc::channel(8);
    let worker = app.clone();
    let peer = device.clone();
    let task = tokio::spawn(async move {
        while let Some(data) = rx.recv().await {
            if !peer.allowed() {
                break;
            }
            let reply = action(worker.clone(), peer.clone(), data).await;
            if results.send(reply).await.is_err() {
                break;
            }
        }
    });
    loop {
        let response = tokio::select! {
            _=tick.tick()=>{
                if !device.allowed()||alive.elapsed()>Duration::from_secs(65){break}
                let state=snapshot(&app);
                if previous==state{continue}
                previous=state;
                previous.to_string()
            }
            Some(reply)=replies.recv()=>reply.to_string(),
            incoming=frames.next()=>{
                let Some(Ok(raw))=incoming else{break};
                if !device.allowed(){break}
                alive=Instant::now();
                let Ok(data)=serde_json::from_str::<Value>(&raw) else{break};
                let diagnostic = data["action"] == "checkMacControls";
                if diagnostic {
                    eprintln!("mac-control: checkMacControls: request received");
                }
                if data["action"]=="plugin"{
                    let ok=match (data["id"].as_str(),data["down"].as_bool()){
                        (Some(id),Some(down))=>pressed.change(id,down),
                        _=>false,
                    };
                    json!({"ok":ok}).to_string()
                }else{
                    if tx.try_send(data).is_ok(){continue}
                    if diagnostic {
                        eprintln!("mac-control: checkMacControls: request queue full");
                    }
                    json!({"ok":false,"error":"대기 중인 작업이 많습니다."}).to_string()
                }
            }
        };
        if !matches!(
            timeout(Duration::from_secs(1), frames.send(response)).await,
            Ok(Ok(()))
        ) {
            break;
        }
    }
    task.abort();
}
