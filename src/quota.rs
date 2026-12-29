use serde_json::{Value, json};
use std::env;
use std::fs::File;
use std::io::{BufRead, BufReader, Read, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, SystemTime};

fn panel(windows: Vec<Value>, note: &str) -> Value {
    json!({"windows": windows, "note": note})
}

fn window(label: &str, remaining: f64, reset: Option<i64>) -> Option<Value> {
    if !(0.0..=100.0).contains(&remaining) {
        return None;
    }
    Some(json!({"label":label, "remaining":remaining, "reset":reset}))
}

fn codex_binary() -> PathBuf {
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    let mut paths: Vec<_> = env::var_os("PATH")
        .map(|p| env::split_paths(&p).collect())
        .unwrap_or_default();
    paths.extend([
        home.join(".local/bin"),
        "/opt/homebrew/bin".into(),
        "/usr/local/bin".into(),
        "/Applications/Codex.app/Contents/Resources".into(),
    ]);
    paths
        .into_iter()
        .map(|d| d.join("codex"))
        .find(|p| p.is_file())
        .unwrap_or_else(|| "codex".into())
}

fn read_codex() -> Option<Value> {
    let mut child = Command::new(codex_binary())
        .args(["app-server", "--listen", "stdio://"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let mut input = child.stdin.take()?;
    let output = child.stdout.take()?;
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || {
        let result = (|| -> Option<Value> {
            writeln!(input, "{}", json!({"id":1,"method":"initialize","params":{"clientInfo":{"name":"PulseDeck","version":"1.0"}}})).ok()?;
            for line in BufReader::new(output.take(2 * 1024 * 1024)).lines() {
                let reply: Value = serde_json::from_str(&line.ok()?).ok()?;
                match reply["id"].as_i64() {
                    Some(1) if reply.get("result").is_some() => {
                        writeln!(input, "{}", json!({"method":"initialized"})).ok()?;
                        writeln!(
                            input,
                            "{}",
                            json!({"id":2,"method":"account/rateLimits/read","params":null})
                        )
                        .ok()?;
                    }
                    Some(1) => return None,
                    Some(2) => return reply.pointer("/result/rateLimits").cloned(),
                    _ => {}
                }
            }
            None
        })();
        let _ = tx.send(result);
    });
    let result = rx.recv_timeout(Duration::from_secs(4)).ok().flatten();
    let _ = child.kill();
    let _ = child.wait();
    result
}

fn codex() -> Value {
    let Some(data) = read_codex() else {
        return panel(vec![], "Codex CLI에서 한도를 조회할 수 없습니다.");
    };
    let mut windows = Vec::new();
    for (key, default) in [("primary", "기본 한도"), ("secondary", "추가 한도")] {
        let bucket = &data[key];
        let Some(used) = bucket["usedPercent"].as_f64() else {
            continue;
        };
        let label = match bucket["windowDurationMins"].as_i64() {
            Some(10080) => "주간".into(),
            Some(1440) => "일간".into(),
            Some(m) if m > 0 && m % 60 == 0 => format!("{}시간", m / 60),
            Some(m) if m > 0 => format!("{}분", m),
            _ => default.into(),
        };
        windows.extend(window(&label, 100.0 - used, bucket["resetsAt"].as_i64()));
    }
    let note = if windows.is_empty() {
        "Codex가 수치 한도를 제공하지 않았습니다."
    } else {
        "Codex CLI 계정 한도"
    };
    panel(windows, note)
}

// Read only purpose-specific usage snapshots. Never traverse account stores.
fn snapshot(name: &str) -> Option<Value> {
    let path = PathBuf::from(env::var_os("HOME")?)
        .join(".config/pulsedeck")
        .join(name);
    if !path.symlink_metadata().ok()?.file_type().is_file() {
        return None;
    }
    let file = File::open(path).ok()?;
    let age = SystemTime::now()
        .duration_since(file.metadata().ok()?.modified().ok()?)
        .ok()?;
    if age
        > Duration::from_secs(if name.starts_with("claude") {
            86400 * 7
        } else {
            900
        })
    {
        return None;
    }
    serde_json::from_reader(file.take(128 * 1024)).ok()
}

fn claude() -> Value {
    let data = snapshot("claude-statusline.json").unwrap_or(Value::Null);
    let mut windows = Vec::new();
    let now = chrono::Local::now().timestamp();
    for (key, label) in [
        ("five_hour", "5시간"),
        ("seven_day", "주간"),
        ("seven_day_fable", "Fable 주간"),
        ("spend_limit", "지출 한도"),
    ] {
        let bucket = &data["rate_limits"][key];
        if let Some(used) = bucket["used_percentage"].as_f64() {
            let reset = bucket["resets_at"].as_i64();
            if reset.is_some_and(|t| t > now)
                || (reset.is_none() && data["at"].as_i64().is_some_and(|t| now - t < 900))
            {
                windows.extend(window(label, 100.0 - used, reset));
            }
        }
    }
    if !windows.iter().any(|w| w["label"] == "Fable 주간") {
        let fable = live("claude-quota");
        let reset = fable["resets_at"].as_i64();
        if let Some(used) = fable["used_percentage"].as_f64()
            && reset.is_none_or(|at| at > now)
        {
            windows.extend(window("Fable 주간", 100.0 - used, reset));
        }
    }
    let at = data["at"]
        .as_i64()
        .and_then(|x| chrono::DateTime::from_timestamp(x, 0))
        .map(|d| {
            d.with_timezone(&chrono::Local)
                .format("%m/%d %H:%M")
                .to_string()
        })
        .unwrap_or_default();
    if windows.is_empty() {
        let collector = snapshot("claude-collector.json").unwrap_or(Value::Null);
        let note = match collector["state"].as_str() {
            Some("no_limits") => "Claude Code 상태 표시줄에서 한도 값을 받지 못했습니다.",
            Some("invalid") => "Claude Code 상태 표시줄 데이터를 읽을 수 없습니다.",
            Some("received") => "수집한 한도가 만료되었습니다. Claude Code에서 새 응답을 받아 주세요.",
            Some("waiting") => "수집기 응답 대기 중입니다. 새 Claude Code 세션에서 응답을 받아 주세요.",
            _ => "수집기 상태를 확인할 수 없습니다. Mac의 PulseDeck 설치 명령을 다시 실행해 주세요.",
        };
        panel(windows, note)
    } else {
        let note = if at.is_empty() {
            "Claude Code · 계정 한도".into()
        } else {
            format!("Claude Code · 상태 표시줄 {at}")
        };
        panel(windows, &note)
    }
}

pub fn live(mode: &str) -> Value {
    let Ok(path) = env::current_exe() else {
        return Value::Null;
    };
    let Some(root) = path.parent() else {
        return Value::Null;
    };
    Command::new(env::var_os("PULSE_PYTHON").unwrap_or_else(|| "/usr/bin/python3".into()))
        .arg("-I")
        .arg(root.join("tools/live.py"))
        .arg(mode)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .ok()
        .and_then(|o| serde_json::from_slice(&o.stdout).ok())
        .unwrap_or_default()
}
fn gemini() -> Value {
    let live = live("quota");
    if live["windows"].as_array().is_some_and(|a| !a.is_empty()) {
        return live;
    }
    let data = snapshot("gemini-quota.json").unwrap_or(Value::Null);
    let mut windows = Vec::new();
    if let Some(buckets) = data["buckets"].as_array() {
        for bucket in buckets {
            if let (Some(model), Some(fraction)) = (
                bucket["modelId"].as_str(),
                bucket["remainingFraction"].as_f64(),
            ) {
                let reset = bucket["resetTime"]
                    .as_str()
                    .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
                    .map(|d| d.timestamp());
                windows.extend(window(&format!("모델 {model}"), fraction * 100.0, reset));
            }
        }
    }
    let note = if windows.is_empty() {
        live["note"]
            .as_str()
            .unwrap_or("Gemini 한도 수집기 확인 필요")
    } else {
        "최근 15분 이내 Gemini 할당량 기록"
    };
    panel(windows, note)
}

pub fn collect() -> Value {
    json!({"codex":codex(),"claude":claude(),"gemini":gemini()})
}
