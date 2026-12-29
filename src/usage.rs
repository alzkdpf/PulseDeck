//! Local transcript counters and session model metadata.
use chrono::{DateTime, Local, NaiveDate};
use serde_json::{Value, json};
use std::{
    collections::{BTreeSet, HashMap, HashSet},
    env,
    fs::{self, File},
    io::{Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

#[derive(Default)]
struct Total {
    input: u64,
    output: u64,
    found: bool,
}
impl Total {
    fn add(&mut self, i: u64, o: u64) {
        self.found = true;
        self.input = self.input.saturating_add(i);
        self.output = self.output.saturating_add(o);
    }
    fn usage(&mut self, v: &Value) {
        if let (Some(i), Some(o)) = (v["input_tokens"].as_u64(), v["output_tokens"].as_u64()) {
            self.add(i, o);
        }
    }
}

#[derive(Default)]
struct Day {
    total: Total,
    agents: Vec<Value>,
    partial: bool,
    responses: HashSet<String>,
    claude: HashMap<String, (u64, u64)>,
}
fn timestamp(v: &Value) -> Option<i64> {
    Some(DateTime::parse_from_rfc3339(v.as_str()?).ok()?.timestamp())
}
fn today(t: i64, date: NaiveDate) -> bool {
    DateTime::from_timestamp(t, 0).is_some_and(|d| d.with_timezone(&Local).date_naive() == date)
}

#[derive(Default)]
struct Session {
    updated: i64,
    ended: bool,
    sub: bool,
    records: bool,
    fallback: Total,
    previous: Option<(u64, u64)>,
    model: Option<(i64, String)>,
    skills: BTreeSet<String>,
    mcp: BTreeSet<String>,
}
impl Session {
    fn metadata_name(value: &Value) -> Option<&str> {
        value.as_str().filter(|name| {
            !name.is_empty() && name.len() <= 96
                && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"_-.:".contains(&byte))
        })
    }

    fn observe_tool(&mut self, name: &Value, skill: &Value) {
        let Some(name) = Self::metadata_name(name) else { return };
        if name.eq_ignore_ascii_case("skill") && self.skills.len() < 24
            && let Some(skill) = Self::metadata_name(skill)
        {
            self.skills.insert(skill.into());
        }
        if name.starts_with("mcp__") && self.mcp.len() < 24 {
            self.mcp.insert(name.into());
        }
    }

    fn observe_model(&mut self, t: i64, value: &Value) {
        if let Some(model) = value.as_str()
            && !model.is_empty()
            && model.len() <= 120
            && !model.chars().any(char::is_control)
            && model != "<synthetic>"
            && self.model.as_ref().is_none_or(|(at, _)| t >= *at)
        {
            self.model = Some((t, model.into()));
        }
    }

    fn observe(&mut self, t: i64, ended: bool) {
        if t >= self.updated {
            self.updated = t;
            self.ended = ended;
        }
    }
    fn codex(&mut self, row: &Value, date: NaiveDate, d: &mut Day) {
        let p = &row["payload"];
        let Some(t) = timestamp(&row["timestamp"]) else {
            return;
        };
        if matches!(row["type"].as_str(), Some("turn_context" | "token_usage_record")) {
            self.observe_model(t, &p["model"]);
        }
        match row["type"].as_str().unwrap_or_default() {
            "response_item" if p["type"] == "function_call" => {
                self.observe_tool(&p["name"], &Value::Null);
            }
            "session_meta" => {
                self.sub = p["parent_thread_id"].is_string() || p["source"]["subagent"].is_object()
            }
            "token_usage_record" if today(t, date) && p["usage"]["input_tokens"].is_number() => {
                self.records = true;
                if p["response_id"]
                    .as_str()
                    .is_none_or(|id| id.is_empty() || d.responses.insert(id.into()))
                {
                    d.total.usage(&p["usage"]);
                }
            }
            "event_msg" => match p["type"].as_str().unwrap_or_default() {
                "task_complete" | "turn_aborted" | "shutdown_complete" | "task_failed" => {
                    self.observe(t, true)
                }
                "task_started" | "turn_started" => self.observe(t, false),
                "token_count" => {
                    if !self.ended {
                        self.observe(t, false);
                    }
                    let info = &p["info"];
                    let total = &info["total_token_usage"];
                    let pair = total["input_tokens"]
                        .as_u64()
                        .zip(total["output_tokens"].as_u64());
                    if today(t, date) && (pair.is_none() || pair != self.previous) {
                        if info["last_token_usage"]["input_tokens"].is_number() {
                            self.fallback.usage(&info["last_token_usage"]);
                        } else if let Some((i, o)) = pair {
                            let (a, b) = self.previous.unwrap_or_default();
                            self.fallback.add(i.saturating_sub(a), o.saturating_sub(b));
                        }
                    }
                    if pair.is_some() {
                        self.previous = pair
                    }
                }
                _ => (),
            },
            _ => (),
        }
    }
    fn claude(&mut self, row: &Value, date: NaiveDate, d: &mut Day) {
        let Some(t) = timestamp(&row["timestamp"]) else {
            return;
        };
        self.sub |= row["isSidechain"] == true;
        let msg = &row["message"];
        match row["type"].as_str().unwrap_or_default() {
            "user" | "progress" => self.observe(t, false),
            "system" if row["subtype"] == "turn_duration" => self.observe(t, true),
            "assistant" => {
                if row["isApiErrorMessage"] != true {
                    self.observe_model(t, &msg["model"]);
                    if let Some(parts) = msg["content"].as_array() {
                        for part in parts.iter().filter(|part| part["type"] == "tool_use") {
                            self.observe_tool(&part["name"], &part["input"]["skill"]);
                        }
                    }
                }
                self.observe(
                    t,
                    row["isApiErrorMessage"] == true
                        || matches!(
                            msg["stop_reason"].as_str(),
                            Some("end_turn" | "stop_sequence" | "max_tokens" | "refusal")
                        ),
                );
                if !today(t, date) || row["isApiErrorMessage"] == true {
                    return;
                }
                let u = &msg["usage"];
                let Some(i) = u["input_tokens"].as_u64() else {
                    return;
                };
                let input = i
                    .saturating_add(u["cache_creation_input_tokens"].as_u64().unwrap_or(0))
                    .saturating_add(u["cache_read_input_tokens"].as_u64().unwrap_or(0));
                let output = u["output_tokens"].as_u64().unwrap_or(0);
                if let Some(id) = msg["id"].as_str().or(row["requestId"].as_str()) {
                    let pair = d.claude.entry(id.into()).or_default();
                    d.total
                        .add(input.saturating_sub(pair.0), output.saturating_sub(pair.1));
                    pair.0 = pair.0.max(input);
                    pair.1 = pair.1.max(output);
                } else {
                    d.total.add(input, output)
                }
            }
            _ => (),
        }
    }
    fn gemini(&mut self, row: &Value, date: NaiveDate, d: &mut Day) {
        let Some(t) = timestamp(&row["timestamp"]) else {
            return;
        };
        match row["type"].as_str().unwrap_or_default() {
            "user" => self.observe(t, false),
            "error" => self.observe(t, true),
            "gemini" => {
                self.observe_model(t, &row["model"]);
                if let Some(calls) = row["toolCalls"].as_array() {
                    for call in calls {
                        self.observe_tool(&call["name"], &Value::Null);
                    }
                }
                self.observe(
                    t,
                    !row["toolCalls"]
                        .as_array()
                        .is_some_and(|calls| !calls.is_empty()),
                );
                let u = &row["tokens"];
                if today(t, date) {
                    if let Some((i, o)) = u["input"].as_u64().zip(u["output"].as_u64()) {
                        d.total
                            .add(i, o.saturating_add(u["thoughts"].as_u64().unwrap_or(0)));
                    }
                }
            }
            _ => (),
        }
    }
}

fn discover(
    dir: &Path,
    depth: u8,
    id: &str,
    earliest: i64,
    remaining: &mut usize,
    out: &mut Vec<(i64, PathBuf)>,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        if *remaining == 0 {
            break;
        }
        *remaining -= 1;
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        let path = entry.path();
        if kind.is_dir() && depth > 0 {
            discover(&path, depth - 1, id, earliest, remaining, out);
        } else if kind.is_file() {
            let name = entry.file_name();
            let name = name.to_string_lossy();
            let valid = match id {
                "codex" => name.starts_with("rollout-") && name.ends_with(".jsonl"),
                "claude" => name.ends_with(".jsonl"),
                _ => {
                    name.starts_with("session-")
                        && (name.ends_with(".json") || name.ends_with(".jsonl"))
                }
            };
            if !valid {
                continue;
            }
            if let Some(t) = entry
                .metadata()
                .ok()
                .and_then(|m| m.modified().ok())
                .and_then(|m| m.duration_since(UNIX_EPOCH).ok())
            {
                let t = t.as_secs() as i64;
                if t >= earliest {
                    out.push((t, path))
                }
            }
        }
    }
}

fn service(id: &str, root: PathBuf, now: i64, date: NaiveDate, live: &Value) -> Value {
    let mut d = Day::default();
    let mut files = Vec::new();
    let mut remaining = 20000;
    let midnight = date
        .and_hms_opt(0, 0, 0)
        .and_then(|t| t.and_local_timezone(Local).earliest())
        .map(|t| t.timestamp())
        .unwrap_or(now - 90000);
    discover(
        &root,
        6,
        id,
        midnight.min(now - 300),
        &mut remaining,
        &mut files,
    );
    files.sort_unstable_by(|a, b| b.0.cmp(&a.0));
    d.partial = remaining == 0 || files.len() > 300;
    let mut budget = 96 * 1024 * 1024u64;
    for (_, path) in files.into_iter().take(300) {
        if budget == 0 {
            d.partial = true;
            break;
        }
        let Ok(mut file) = File::open(&path) else {
            d.partial = true;
            continue;
        };
        let Ok(meta) = file.metadata() else {
            d.partial = true;
            continue;
        };
        let whole = path.extension().is_some_and(|ext| ext == "json");
        let len = meta.len().min(budget).min(32 * 1024 * 1024);
        let tail = meta.len() > len;
        if tail {
            d.partial = true;
            if whole || file.seek(SeekFrom::Start(meta.len() - len)).is_err() {
                continue;
            }
        }
        let mut bytes = Vec::with_capacity(len as usize);
        budget -= len;
        if file.take(len).read_to_end(&mut bytes).is_err() {
            d.partial = true;
            continue;
        }
        let before = (d.total.input, d.total.output);
        let mut s = Session::default();
        if whole {
            let Ok(chat) = serde_json::from_slice::<Value>(&bytes) else {
                d.partial = true;
                continue;
            };
            if let Some(messages) = chat["messages"].as_array() {
                for msg in messages {
                    s.gemini(msg, date, &mut d)
                }
            }
        } else {
            for line in bytes.split(|b| *b == b'\n').skip(tail as usize) {
                if line.is_empty() {
                    continue;
                }
                if line.len() > 4 * 1024 * 1024 {
                    d.partial = true;
                    continue;
                }
                let Ok(row) = serde_json::from_slice::<Value>(line) else {
                    d.partial = true;
                    continue;
                };
                match id {
                    "codex" => s.codex(&row, date, &mut d),
                    "claude" => s.claude(&row, date, &mut d),
                    _ => s.gemini(&row, date, &mut d),
                }
            }
        }
        // Newer Codex versions log both the per-response and aggregate event.
        if !s.records && s.fallback.found {
            d.total.add(s.fallback.input, s.fallback.output)
        }
        if s.updated > 0 && (today(s.updated, date) || s.updated >= now - 300) {
            let status = if s.ended {
                "ended"
            } else if now - s.updated <= 300 {
                "active"
            } else {
                "idle"
            };
            let label = if s.sub {
                "하위 에이전트"
            } else {
                "세션"
            };
            let suffix = path
                .file_stem()
                .and_then(|n| n.to_str())
                .unwrap_or("")
                .chars()
                .rev()
                .take(6)
                .collect::<Vec<_>>()
                .into_iter()
                .rev()
                .collect::<String>();
            let file_id = path
                .file_stem()
                .and_then(|n| n.to_str())
                .unwrap_or_default();
            let key = if id == "codex" {
                file_id
                    .get(file_id.len().saturating_sub(36)..)
                    .unwrap_or_default()
            } else {
                file_id
            };
            let link = format!("{id}/{key}");
            d.agents.push(
                json!({"name":format!("{label} {suffix}"),"status":status,"updated":s.updated,"link":link,"model":s.model.map(|(_, model)| model),"skills":s.skills,"mcp":s.mcp,"input":(d.total.input>before.0).then_some(d.total.input-before.0),"output":(d.total.output>before.1).then_some(d.total.output-before.1)}),
            );
        }
    }

    if id != "codex" {
        if id == "gemini" {
            let g = &live["gemini"];
            if let Some((i, o)) = g["input"].as_u64().zip(g["output"].as_u64()) {
                d.total.add(i, o);
            }
            d.partial |= g["partial"] == true;
            if let Some(a) = g["agents"].as_array() {
                d.agents.extend(a.iter().cloned());
            }
        } else if let Some(a) = live["claude"].as_array() {
            for session in a {
                if let Some(old) = d
                    .agents
                    .iter_mut()
                    .find(|old| old["link"] == session["link"])
                {
                    old["status"] = session["status"].clone();
                    old["updated"] = session["updated"].clone();
                } else {
                    d.agents.push(session.clone());
                }
            }
        }
    }
    d.agents.sort_by_key(|a| {
        (
            a["status"] != "active",
            std::cmp::Reverse(a["updated"].as_i64()),
        )
    });
    let note = if d.partial {
        "일부 기록만 집계"
    } else if !d.total.found {
        "오늘 토큰 기록 없음"
    } else if id == "gemini" {
        "Antigravity + Gemini · 웹 대화 제외"
    } else {
        "오늘 로컬 기록 · 입력에 캐시 포함"
    };
    let scope = match id {
        "claude" => "Claude Code · 웹 대화 제외",
        "gemini" => "CLI 세션 기준",
        _ => "최근 5분 기록으로 활동 추정",
    };
    json!({"id":id,"input":d.total.found.then_some(d.total.input),"output":d.total.found.then_some(d.total.output),"agents":d.agents,"note":format!("{note} · {scope}")})
}

pub fn collect() -> Value {
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    let now = Local::now();
    let root = |key: &str, default: &str| {
        env::var_os(key)
            .map(PathBuf::from)
            .unwrap_or_else(|| home.join(default))
    };
    let live = crate::quota::live("usage");
    Value::Array(
        [
            ("codex", root("CODEX_HOME", ".codex").join("sessions")),
            (
                "claude",
                root("CLAUDE_CONFIG_DIR", ".claude").join("projects"),
            ),
            ("gemini", home.join(".gemini/tmp")),
        ]
        .into_iter()
        .map(|(id, path)| service(id, path, now.timestamp(), now.date_naive(), &live))
        .collect(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn records_only_restricted_skill_and_mcp_names() {
        let mut session = Session::default();
        session.observe_tool(&json!("Skill"), &json!("engineering:review"));
        session.observe_tool(&json!("Skill"), &json!("user prompt with spaces"));
        session.observe_tool(&json!("mcp__docs__search"), &json!("private query"));
        session.observe_tool(&json!("shell"), &json!("ignored"));
        assert_eq!(session.skills, BTreeSet::from(["engineering:review".into()]));
        assert_eq!(session.mcp, BTreeSet::from(["mcp__docs__search".into()]));
    }

    #[test]
    fn codex_deduplicates_records_and_preserves_completion() {
        let now = Local::now();
        let stamp = now.to_rfc3339();
        let mut session = Session::default();
        let mut day = Day::default();
        let record = json!({"timestamp":stamp,"type":"token_usage_record","payload":{
            "response_id":"one","usage":{"input_tokens":53,"output_tokens":8}
        }});
        for _ in 0..2 {
            session.codex(&record, now.date_naive(), &mut day);
        }
        for kind in ["task_started", "task_complete", "token_count"] {
            session.codex(
                &json!({"timestamp":stamp,"type":"event_msg","payload":{"type":kind}}),
                now.date_naive(),
                &mut day,
            );
        }
        assert!(session.ended);
        assert_eq!((day.total.input, day.total.output), (53, 8));
    }

    #[test]
    fn claude_streaming_and_gemini_thoughts() {
        let now = Local::now();
        let stamp = now.to_rfc3339();
        let mut session = Session::default();
        let mut day = Day::default();
        for n in [2, 9] {
            session.claude(
                &json!({"timestamp":stamp,"type":"assistant","message":{
                    "id":"one","usage":{"input_tokens":2,"cache_read_input_tokens":8,
                    "cache_creation_input_tokens":3,"output_tokens":n}
                }}),
                now.date_naive(),
                &mut day,
            );
        }
        assert_eq!(day.claude["one"], (13, 9));
        assert_eq!((day.total.input, day.total.output), (13, 9));
        let mut day = Day::default();
        session.gemini(
            &json!({"timestamp":stamp,"type":"gemini",
            "tokens":{"input":6,"output":7,"thoughts":4}}),
            now.date_naive(),
            &mut day,
        );
        assert_eq!((day.total.input, day.total.output), (6, 11));
    }
}
