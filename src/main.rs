mod controller;
mod plugins;
mod quota;
mod transport;
mod usage;
mod usb;
use serde_json::{Value, json};
use std::{
    io,
    net::Ipv4Addr,
    process::Command,
    sync::{Arc, Mutex},
    time::Duration,
};
use sysinfo::System;
use transport::Device;

#[derive(Clone)]
struct App {
    plugins: plugins::Host,
    pressed: Arc<Mutex<std::collections::HashSet<String>>>,
    test_mode: bool,
    data: Arc<Mutex<Value>>,
    control: Arc<Mutex<()>>,
}

fn run(program: &str, args: &[&str]) -> Option<String> {
    let output = Command::new(program).args(args).output().ok()?;
    output
        .status
        .success()
        .then(|| String::from_utf8_lossy(&output.stdout).trim().to_owned())
}

async fn check_shortcut_permissions() {
    let mut probe = tokio::process::Command::new("/usr/bin/osascript");
    probe.kill_on_drop(true).args([
        "-e",
        r#"tell application "System Events" to count windows of (first application process whose frontmost is true)"#,
    ]);
    let Ok(Ok(result)) = tokio::time::timeout(Duration::from_secs(45), probe.output()).await else {
        eprintln!("단축키 권한 확인을 완료하지 못했습니다. Mac의 자동화 승인 창을 확인하세요.");
        return;
    };
    if result.status.success() {
        return;
    }
    let error = String::from_utf8_lossy(&result.stderr);
    let pane = if error.contains("(-1743)") {
        eprintln!("단축키를 쓰려면 개인정보 보호 및 보안 → 자동화에서 System Events 제어를 허용하세요.");
        "Privacy_Automation"
    } else if ["(-1719)", "(-25211)", "(-10004)"]
        .iter()
        .any(|code| error.contains(code))
    {
        eprintln!("단축키를 쓰려면 개인정보 보호 및 보안 → 손쉬운 사용에서 PulseDeck을 허용하세요.");
        "Privacy_Accessibility"
    } else {
        eprintln!("단축키 권한을 확인하지 못했습니다: {}", error.trim());
        return;
    };
    let _ = tokio::process::Command::new("/usr/bin/open")
        .arg(format!("x-apple.systempreferences:com.apple.preference.security?{pane}"))
        .status()
        .await;
}

fn sound() -> Option<u64> {
    run(
        "/usr/bin/osascript",
        &[
            "-e",
            "if output muted of (get volume settings) then return 0",
            "-e",
            "return output volume of (get volume settings)",
        ],
    )?
    .parse()
    .ok()
}

fn switch_application() -> bool {
    // Keep the focus check optional so it cannot prevent the shortcut itself.
    let script = r#"
on frontmostPID()
    try
        tell application "System Events"
            return unix id of (first application process whose frontmost is true)
        end tell
    on error
        return missing value
    end try
end frontmostPID

with timeout of 10 seconds
    set beforePID to frontmostPID()
    tell application "System Events" to key code 48 using command down
    repeat 5 times
        delay 0.1
        set afterPID to frontmostPID()
        if beforePID is not missing value and afterPID is not missing value and afterPID is not beforePID then return "changed"
    end repeat
    if beforePID is missing value or afterPID is missing value then return "unknown"
    return "unchanged"
end timeout
"#;
    eprintln!(
        "app-switch: {} requested Command-Tab",
        chrono::Local::now().to_rfc3339()
    );
    match Command::new("/usr/bin/osascript").args(["-e", script]).output() {
        Ok(output) if output.status.success() => {
            let focus = String::from_utf8_lossy(&output.stdout);
            eprintln!("app-switch: Command-Tab accepted; frontmost={}", focus.trim());
            true
        }
        Ok(output) => {
            let error = String::from_utf8_lossy(&output.stderr);
            eprintln!("app-switch: osascript {}: {}", output.status, error.trim());
            false
        }
        Err(error) => {
            eprintln!("app-switch: could not launch osascript: {error}");
            false
        }
    }
}

fn execute(action: &str, value: Option<u64>) -> bool {
    let app = match action {
        "playPause" => {
            return run(
                "/usr/bin/osascript",
                &["-e", r#"tell application "Music" to playpause"#],
            )
            .is_some();
        }
        "nextWindow" => return switch_application(),
        "copy" | "paste" | "undo" | "redo" | "save" | "spotlight" => {
            let key = match action {
                "copy" => 8,
                "paste" => 9,
                "undo" | "redo" => 6,
                "save" => 1,
                _ => 49,
            };
            let modifiers = if action == "redo" {
                "{command down, shift down}"
            } else {
                "command down"
            };
            let script =
                format!(r#"tell application "System Events" to key code {key} using {modifiers}"#);
            return run("/usr/bin/osascript", &["-e", &script]).is_some();
        }
        "terminal" => "Terminal",
        "safari" => "Safari",
        "finder" => "Finder",
        "obsidian" => "Obsidian",
        "monitor" => "Activity Monitor",
        "notes" => "Notes",
        "calendar" => "Calendar",
        "calculator" => "Calculator",
        "music" => "Music",
        "settings" => "System Settings",
        "claude" => return run("/usr/bin/open", &["https://claude.ai/new"]).is_some(),
        "gemini" => return run("/usr/bin/open", &["https://gemini.google.com/app"]).is_some(),
        "codex" => {
            return run("/usr/bin/open", &["-a", "Codex"])
                .or_else(|| run("/usr/bin/open", &["https://chatgpt.com/codex"]))
                .is_some();
        }
        "capture" => {
            return Command::new("/usr/sbin/screencapture")
                .args(["-ic"])
                .status()
                .is_ok_and(|s| s.success());
        }
        "mute" => {
            return run(
                "/usr/bin/osascript",
                &[
                    "-e",
                    "set volume output muted (not (output muted of (get volume settings)))",
                ],
            )
            .is_some();
        }
        "volume" => {
            let Some(v) = value.filter(|v| *v <= 100) else {
                return false;
            };
            return run(
                "/usr/bin/osascript",
                &[
                    "-e",
                    &format!("set volume output volume {v} without output muted"),
                ],
            )
            .is_some();
        }
        _ => return false,
    };
    run("/usr/bin/open", &["-a", app]).is_some()
}
async fn action(app: App, device: Device, data: Value) -> Value {
    if data["action"] == "ping" {
        return json!({"ok":true});
    }
    if app.test_mode {
        return json!({"ok":false});
    }
    if let Some(mode @ ("listApps" | "launchApp" | "openWebsite")) = data["action"].as_str() {
        let mode = mode.to_owned();
        return tokio::task::spawn_blocking(move || {
            let fail = json!({"ok":false,"error":"Mac 앱 목록 또는 실행 권한을 확인하세요."});
            let id = data["id"].as_str().unwrap_or_default();
            if (mode == "launchApp"
                && (id.len() != 64 || !id.bytes().all(|c| c.is_ascii_hexdigit())))
                || (mode == "openWebsite"
                    && (!id.starts_with("https://")
                        || id.len() > 2048
                        || id.chars().any(char::is_control)))
            {
                return fail;
            }
            let Ok(exe) = std::env::current_exe() else {
                return fail;
            };
            if !device.allowed() {
                return fail;
            }
            Command::new(exe.parent().unwrap().join("tools/Launcher"))
                .arg(mode)
                .arg(id)
                .output()
                .ok()
                .and_then(|o| serde_json::from_slice(&o.stdout).ok())
                .unwrap_or(fail)
        })
        .await
        .unwrap_or(json!({"ok":false}));
    }
    if matches!(data["action"].as_str(), Some("processList" | "stopProcess")) {
        return tokio::task::spawn_blocking(move || {
            let fail = json!({"ok":false,"error":"프로세스 상태를 확인하지 못했습니다."});
            let Ok(_guard) = app.control.lock() else {
                return fail;
            };
            let Ok(exe) = std::env::current_exe() else {
                return fail;
            };
            let mut cmd = Command::new("/usr/bin/python3");
            cmd.arg("-I")
                .arg(exe.parent().unwrap().join("tools/processes.py"));
            if data["action"] == "stopProcess" {
                let Some(token) = data["id"]
                    .as_str()
                    .filter(|s| s.len() == 64 && s.bytes().all(|c| c.is_ascii_hexdigit()))
                else {
                    return fail;
                };
                cmd.arg(token);
            }
            if !device.allowed() {
                return fail;
            }
            cmd.output()
                .ok()
                .and_then(|o| serde_json::from_slice(&o.stdout).ok())
                .unwrap_or(fail)
        })
        .await
        .unwrap_or(json!({"ok":false}));
    }
    let result = tokio::task::spawn_blocking(move || {
        let Some(name) = data["action"].as_str() else {
            return false;
        };
        // Interactive screenshot selection must not block other controls.
        if name == "capture" {
            return device.allowed() && execute(name, None);
        }
        let Ok(_guard) = app.control.lock() else {
            return false;
        };
        let ok = device.allowed() && execute(name, data["value"].as_u64());
        if ok && matches!(name, "volume" | "mute") {
            let volume = sound();
            app.data.lock().unwrap()["volume"] = json!(volume);
        }
        ok
    })
    .await
    .unwrap_or(false);
    if result {
        json!({"ok":true})
    } else {
        json!({"ok":false,"error":"실행 실패 · Mac의 앱 설치 상태와 손쉬운 사용 권한을 확인하세요."})
    }
}
fn refresh(app: App, key: &'static str, seconds: u64, collect: fn() -> Value) {
    std::thread::spawn(move || {
        loop {
            let value = collect();
            app.data.lock().unwrap()[key] = value;
            std::thread::sleep(Duration::from_secs(seconds));
        }
    });
}
fn metrics(app: App) {
    std::thread::spawn(move || {
        let mut sys = System::new();
        sys.refresh_cpu_usage();
        std::thread::sleep(Duration::from_millis(500));
        loop {
            sys.refresh_cpu_usage();
            sys.refresh_memory();
            {
                let _guard = app.control.lock().unwrap();
                let volume = sound();
                let mut data = app.data.lock().unwrap();
                data["cpu"] = json!(sys.global_cpu_usage().round() as u32);
                data["ram"] = json!(100 * sys.used_memory() / sys.total_memory().max(1));
                data["volume"] = json!(volume);
            }
            std::thread::sleep(Duration::from_secs(10));
        }
    });
}
fn address() -> Option<Ipv4Addr> {
    let route = run("/sbin/route", &["-n", "get", "default"])?;
    let iface = route
        .lines()
        .find_map(|s| s.trim().strip_prefix("interface: "))?;
    let ip: Ipv4Addr = run("/usr/sbin/ipconfig", &["getifaddr", iface])?
        .parse()
        .ok()?;
    ip.is_private().then_some(ip)
}
#[tokio::main]
async fn main() -> io::Result<()> {
    let test_mode = std::env::var("PULSE_TEST").as_deref() == Ok("1");
    let root = transport::directory()?;
    let acceptor = transport::acceptor(&root)?;
    let usb_test_socket = if test_mode {
        std::env::var_os("PULSE_TEST_USB_SOCKET")
    } else {
        None
    };
    let listener = if usb_test_socket.is_some() {
        None
    } else if test_mode {
        Some(tokio::net::TcpListener::bind((Ipv4Addr::LOCALHOST, 8744)).await?)
    } else if let Some(ip) = address() {
        match tokio::net::TcpListener::bind((ip, 8744)).await {
            Ok(listener) => Some(listener),
            Err(error) => {
                eprintln!("LAN {ip}:8744: {error}");
                None
            }
        }
    } else {
        None
    };
    let mac = if test_mode {
        "Test".into()
    } else {
        run("/usr/sbin/scutil", &["--get", "ComputerName"]).unwrap_or_else(|| "Mac".into())
    };
    let app = App {
        test_mode,
        plugins: if test_mode {
            plugins::Host::default()
        } else {
            plugins::start().await
        },
        pressed: Default::default(),
        control: Default::default(),
        data: Arc::new(Mutex::new(
            json!({"mac":mac,"usage":[],"quota":{},"volume":null,"cpu":null,"ram":null}),
        )),
    };
    if !test_mode {
        if std::env::args().any(|arg| arg == "--check-shortcut-permissions") {
            tokio::spawn(check_shortcut_permissions());
        }
        refresh(app.clone(), "usage", 30, usage::collect);
        refresh(app.clone(), "quota", 180, quota::collect);
        metrics(app.clone());
    }
    if let Some(path) = usb_test_socket {
        return usb::serve(path.into(), acceptor, root, app).await;
    }
    if test_mode {
        return transport::serve(listener.expect("test listener"), acceptor, root, app).await;
    }
    if let Some(listener) = listener {
        let (lan_acceptor, lan_root, lan_app) = (acceptor.clone(), root.clone(), app.clone());
        tokio::spawn(async move {
            if let Err(error) = transport::serve(listener, lan_acceptor, lan_root, lan_app).await {
                eprintln!("LAN: {error}");
            }
        });
    }
    eprintln!("PulseDeck ready");
    usb::serve(usb::MUX_SOCKET.into(), acceptor, root, app).await
}
