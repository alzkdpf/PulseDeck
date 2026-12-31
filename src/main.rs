mod mac_keys;
mod controller;
mod plugins;
mod quota;
mod transport;
mod usage;
mod usb;
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    io,
    net::Ipv4Addr,
    process::Command,
    sync::{Arc, Mutex, atomic::{AtomicBool, Ordering}},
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

async fn shortcut_probe(wait: Duration) -> Result<std::process::Output, String> {
    let mut probe = tokio::process::Command::new("/usr/bin/osascript");
    probe.kill_on_drop(true).args([
        "-e",
        r#"tell application "System Events" to count windows of (first application process whose frontmost is true)"#,
    ]);
    tokio::time::timeout(wait, probe.output()).await
        .map_err(|_| "권한 확인 시간이 초과되었습니다. Mac에 승인 창이 열려 있는지 확인하세요.".to_owned())?
        .map_err(|error| error.to_string())
}

fn shortcut_permission_help(error: &str) -> Option<(&'static str, &'static str)> {
    if error.contains("(-1743)") {
        Some(("Privacy_Automation",
            "Mac의 개인정보 보호 및 보안 → 자동화에서 System Events 제어를 허용하세요."))
    } else if ["(-25211)", "assistive access", "보조 접근", "보조접근", "보조 액세스"]
        .iter()
        .any(|code| error.contains(code))
    {
        Some(("Privacy_Accessibility",
            "Mac의 개인정보 보호 및 보안 → 기기 제어 및 데이터 접근(손쉬운 사용)에서 /usr/bin/osascript를 추가하고 켜세요."))
    } else {
        None
    }
}

#[cfg(test)]
#[test]
fn opens_permission_help_only_for_recognized_denials() {
    assert!(shortcut_permission_help("System Events got an error: (-10004)").is_none());
    assert_eq!(shortcut_permission_help("Not authorized to send Apple events (-1743)").unwrap().0, "Privacy_Automation");
    assert_eq!(shortcut_permission_help("osascript is not allowed assistive access (-1719)").unwrap().0, "Privacy_Accessibility");
}

async fn show_shortcut_permission_help(error: &str) -> String {
    let Some((pane, message)) = shortcut_permission_help(error) else {
        return error.to_owned();
    };
    static GUIDE_OPEN: AtomicBool = AtomicBool::new(false);
    if pane == "Privacy_Accessibility" {
        if GUIDE_OPEN.swap(true, Ordering::AcqRel) {
            return format!("{message}\n{error}");
        }
        if let Ok(exe) = std::env::current_exe()
            && let Ok(mut guide) = tokio::process::Command::new(exe.with_file_name("tools").join("Launcher"))
                .arg("permissions").kill_on_drop(true).spawn()
        {
            tokio::spawn(async move {
                let _ = guide.wait().await;
                GUIDE_OPEN.store(false, Ordering::Release);
            });
            return format!("Mac의 PulseDeck 권한 안내 창에서 osascript을 설정 목록으로 드래그하세요.\n{error}");
        }
        GUIDE_OPEN.store(false, Ordering::Release);
    }
    let _ = tokio::process::Command::new("/usr/bin/open")
        .arg(format!("x-apple.systempreferences:com.apple.preference.security?{pane}"))
        .status()
        .await;
    format!("{message}\n{error}")
}

async fn check_shortcut_permissions() -> String {
    match shortcut_probe(Duration::from_secs(10)).await {
        Ok(output) if output.status.success() => "Mac 제어 권한이 이미 설정되어 있습니다.".into(),
        Ok(output) => show_shortcut_permission_help(String::from_utf8_lossy(&output.stderr).trim()).await,
        Err(error) => error,
    }
}

fn listen_for_permission_checks() -> io::Result<()> {
    use tokio::signal::unix::{SignalKind, signal};
    let mut requests = signal(SignalKind::user_defined1())?;
    let status = std::env::current_exe()?.with_file_name("permission-status.json");
    let pending = status.with_extension("new");
    let write_status = move |sequence, message: &str| -> io::Result<()> {
        let payload = json!({"pid":std::process::id(),"sequence":sequence,"message":message});
        std::fs::write(&pending, payload.to_string())?;
        std::fs::rename(&pending, &status)
    };
    write_status(0_u64, "")?;
    tokio::spawn(async move {
        let mut sequence = 0_u64;
        while requests.recv().await.is_some() {
            let message = check_shortcut_permissions().await;
            eprintln!("mac-control: permission guide: {message}");
            sequence += 1;
            if let Err(error) = write_status(sequence, &message) {
                eprintln!("mac-control: could not write permission status: {error}");
            }
        }
    });
    Ok(())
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

fn shortcut(action: &str, script: &str) -> bool {
    match Command::new("/usr/bin/osascript").args(["-e", script]).output() {
        Ok(output) if output.status.success() => {
            eprintln!("mac-control: {action}: System Events accepted the shortcut");
            true
        }
        Ok(output) => {
            eprintln!("mac-control: {action}: {}: {}", output.status, String::from_utf8_lossy(&output.stderr).trim());
            false
        }
        Err(error) => {
            eprintln!("mac-control: {action}: {error}");
            false
        }
    }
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
        "nextWindow" => return switch_application(),
        "showDesktop" => {
            return shortcut(action, r#"tell application "System Events" to key code 103"#);
        }
        "lockScreen" => {
            return shortcut(action, r#"tell application "System Events" to keystroke "q" using {command down, control down}"#);
        }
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
            return shortcut(action, &script);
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
        return json!({"ok":true,"pong":data["id"].as_u64()});
    }
    if app.test_mode {
        return json!({"ok":false});
    }
    if let Some(command @ ("macShortcut" | "playPause" | "nextTrack" | "previousTrack")) = data["action"].as_str() {
        let command = command.to_owned();
        return tokio::task::spawn_blocking(move || {
            let fail = json!({"ok":false,"error":"단축키 요청이 거부되었습니다."});
            let Ok(_guard) = app.control.lock() else { return fail; };
            if !device.allowed() { return fail; }
            if command == "macShortcut" {
                mac_keys::run(data["id"].as_str().unwrap_or_default())
            } else {
                mac_keys::media(&command)
            }
        }).await.unwrap_or(json!({"ok":false}));
    }
    if data["action"] == "checkMacControls" && device.allowed() {
        let message = match tokio::task::spawn_blocking(mac_keys::status).await {
            Ok(Some(true)) => "PulseDeck 키 입력 권한이 허용되어 있습니다.".to_string(),
            Ok(Some(false)) => "Mac의 PulseDeck → Mac 제어 → 키 입력 권한 설정에서 PulseDeck을 허용하세요.".to_string(),
            _ => check_shortcut_permissions().await,
        };
        eprintln!("mac-control: checkMacControls: {message}");
        return json!({"ok":true,"controlStatus":message,"controlRequest":data["id"].as_str()});
    }
    if let Some(mode @ ("switchApp" | "hideApps" | "restoreApps")) = data["action"].as_str() {
        let mode = mode.to_owned();
        return tokio::task::spawn_blocking(move || {
            let fail = json!({"ok":false,"error":"Mac 앱 제어를 실행하지 못했습니다."});
            let Ok(_guard) = app.control.lock() else { return fail; };
            let Ok(exe) = std::env::current_exe() else { return fail; };
            if !device.allowed() { return fail; }
            let output = Command::new(exe.with_file_name("tools").join("Launcher"))
                .arg(&mode)
                .output();
            let result: Value = match output {
                Ok(output) if output.status.success() =>
                    serde_json::from_slice(&output.stdout).unwrap_or(fail),
                Ok(output) => json!({"ok":false,"error":format!("{}: {}",output.status,String::from_utf8_lossy(&output.stderr).trim())}),
                Err(error) => json!({"ok":false,"error":error.to_string()}),
            };
            eprintln!("mac-control: {mode}: {}", result["error"].as_str().unwrap_or("Mac helper accepted the request"));
            result
        }).await.unwrap_or(json!({"ok":false}));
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
            let mut cmd = Command::new(std::env::var_os("PULSE_PYTHON").unwrap_or_else(|| "/usr/bin/python3".into()));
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
fn default_interface() -> Option<String> {
    let route = run("/sbin/route", &["-n", "get", "default"])?;
    route
        .lines()
        .find_map(|s| s.trim().strip_prefix("interface: ").map(str::to_owned))
}
fn parse_network_counters(stats: &str) -> BTreeMap<String, (u64, u64)> {
    let mut lines = stats.lines();
    let header: Vec<_> = lines.next().unwrap_or_default().split_whitespace().collect();
    let Some(received) = header.iter().rev().position(|field| *field == "Ibytes") else {
        return BTreeMap::new();
    };
    let Some(sent) = header.iter().rev().position(|field| *field == "Obytes") else {
        return BTreeMap::new();
    };
    lines.filter_map(|line| {
        let mut fields = line.split_whitespace();
        let name = fields.next()?;
        if name.starts_with("lo") || name.ends_with('*') || !fields.nth(1)?.starts_with("<Link#") {
            return None;
        }
        // Some link rows omit the Address column; the byte columns are at fixed offsets from the end.
        let tail: Vec<_> = fields.rev().collect();
        Some((name.into(), (tail.get(received)?.parse().ok()?, tail.get(sent)?.parse().ok()?)))
    }).collect()
}

#[cfg(test)]
#[test]
fn reads_link_counters_when_netstat_omits_the_address() {
    let stats = "\
Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
en0 1500 <Link#2> aa:bb:cc:dd:ee:ff 40 0 1200 25 0 800 0
utun2 1500 <Link#7> 15 0 450 5 0 100 0
en0 1500 192.168.0 192.168.0.5 40 0 1200 25 0 800 0
lo0 16384 <Link#1> 10 0 300 10 0 300 0
en1* 1500 <Link#8> 0 0 0 0 0 0 0";
    assert_eq!(
        parse_network_counters(stats),
        BTreeMap::from([("en0".into(), (1200, 800)), ("utun2".into(), (450, 100))])
    );
}
fn network_metrics(app: App) {
    std::thread::spawn(move || {
        let ports = run("/usr/sbin/networksetup", &["-listallhardwareports"]).unwrap_or_default();
        let labels: BTreeMap<_, _> = ports.split("\n\n").filter_map(|block| {
            let name = block.lines().find_map(|line| line.strip_prefix("Hardware Port: "))?;
            let id = block.lines().find_map(|line| line.strip_prefix("Device: "))?;
            Some((id, name))
        }).collect();
        let mut previous = BTreeMap::new();
        let mut at = std::time::Instant::now();
        let mut sample_id = 0_u64;
        loop {
            let counters = run("/usr/sbin/netstat", &["-ibn"])
                .map(|stats| parse_network_counters(&stats)).unwrap_or_default();
            let time = std::time::Instant::now();
            let seconds = time.duration_since(at).as_secs_f64();
            let route = default_interface();
            let automatic = route.as_ref().filter(|name| counters.contains_key(*name))
                .or_else(|| counters.keys().find(|name| name.starts_with("en")))
                .or_else(|| counters.keys().next());
            let adapters: Vec<_> = counters.iter().map(|(name, (received, sent))| {
                let rate = previous.get(name).and_then(|(rx, tx)| {
                    let rx = received.checked_sub(*rx)?;
                    let tx = sent.checked_sub(*tx)?;
                    Some(json!({"download": rx as f64 * 8.0 / seconds / 1e6, "upload": tx as f64 * 8.0 / seconds / 1e6}))
                });
                json!({"id":name,"name":labels.get(name.as_str()),"rates":rate})
            }).collect();
            sample_id += 1;
            let mut data = app.data.lock().unwrap();
            data["network"] = adapters.iter().find(|adapter| automatic.is_some_and(|name| adapter["id"] == *name))
                .map(|adapter| adapter["rates"].clone()).unwrap_or_default();
            data["networkAdapters"] = json!({"automatic":automatic,"sample":sample_id,"adapters":adapters});
            drop(data);
            previous = counters;
            at = time;
            std::thread::sleep(Duration::from_secs(2));
        }
    });
}
fn address() -> Option<Ipv4Addr> {
    let iface = default_interface()?;
    let ip: Ipv4Addr = run("/usr/sbin/ipconfig", &["getifaddr", &iface])?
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
            if let Err(error) = listen_for_permission_checks() {
                eprintln!("mac-control: could not enable permission requests: {error}");
            }
        }
        refresh(app.clone(), "macKeys", 1, mac_keys::list);
        refresh(app.clone(), "usage", 30, usage::collect);
        refresh(app.clone(), "quota", 180, quota::collect);
        metrics(app.clone());
        network_metrics(app.clone());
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
    eprintln!("mac-control: diagnostics ready");
    eprintln!("PulseDeck ready");
    usb::serve(usb::MUX_SOCKET.into(), acceptor, root, app).await
}
