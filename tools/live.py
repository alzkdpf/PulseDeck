"""Local CLI metrics only. No prompt, filename or account identifiers are exported."""
import datetime as dt
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import time

HOME = Path.home()
ROOT = HOME / ".gemini/antigravity-cli"
NOW = time.time()
START = dt.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0).timestamp()

def quota():
    agy = next((p for p in [Path(__file__).parent/"bin/agy", HOME/".local/bin/agy", Path("/opt/homebrew/bin/agy"), Path("/usr/local/bin/agy")] if p.is_file()), None)
    if not agy:
        return {"note":"Antigravity CLI 설치 필요"}
    try:
        out = subprocess.run([str(agy),"usage","--json"], stdin=subprocess.DEVNULL, capture_output=True, timeout=25)
        if out.returncode:
            return {"note":"Antigravity 로그인 필요" if b"sign in" in out.stderr.lower() else "Antigravity 한도 조회 실패"}
        groups = json.loads(out.stdout)["command"]["data"]["groups"]
        windows = []
        for group in groups:
            for b in group["buckets"]:
                if "gemini" not in (group["name"]+b["id"]).lower():
                    continue
                f = b.get("remaining_fraction")
                if type(f) not in (float,int) or not 0 <= f <= 1:
                    continue
                reset = b.get("reset_time")
                epoch = int(dt.datetime.fromisoformat(reset.replace("Z","+00:00")).timestamp()) if reset else None
                label = {"weekly":"주간","daily":"일간"}.get(b.get("window"),b["name"])
                windows.append(dict(label=label,remaining=round(100*f,2),reset=epoch))
        return dict(windows=windows,note="Antigravity · Gemini 모델 공유 한도" if windows else "Gemini 할당량 미제공")
    except (OSError,ValueError,KeyError,TypeError,subprocess.TimeoutExpired):
        return {"note":"Antigravity 한도 조회 실패"}

def fields(data):
    # Protobuf wire fields in Antigravity CLI 1.6 steps.metadata only.
    pos = 0
    def number():
        nonlocal pos
        n = 0
        for shift in range(0,70,7):
            b = data[pos]
            pos += 1
            n |= (b & 127) << shift
            if b < 128:
                return n
        raise ValueError()
    result = {}
    while pos < len(data):
        tag = number()
        kind = tag & 7
        if kind == 0:
            value = number()
        else:
            size = number() if kind == 2 else {1:8,5:4}[kind]
            if size > len(data)-pos:
                raise ValueError()
            value = data[pos:pos+size]
            pos += size
        result[tag >> 3] = value
    return result

def db(path):
    if path.is_symlink():
        raise ValueError()
    uri = path.as_uri()+"?mode=ro"
    if not Path(str(path)+"-wal").exists():
        uri += "&immutable=1"
    return sqlite3.connect(uri,uri=True,timeout=0.15)

def gemini():
    result = dict(agents=[], partial=False)
    if not ROOT.is_dir():
        return result
    try:
        with db(ROOT/"conversation_summaries.db") as con:
            rows = dict((r[0],r[1:]) for r in con.execute("SELECT conversation_id,status,not_fully_idle,killed,has_waiting_steps,nesting_depth FROM conversation_summaries"))
    except (sqlite3.Error,ValueError):
        rows = {}
        result["partial"] = True
    budget = 32000000
    for p in (ROOT/"conversations").glob("*.db"):
        try:
            status, busy, killed, waiting, sub = rows.get(p.stem,("",0,0,0,0))
            wal = Path(str(p)+"-wal")
            updated = max(p.stat().st_mtime,wal.stat().st_mtime if wal.exists() else 0)
            if updated < START and not busy:
                continue
            with db(p) as con:
                latest = 0
                counts = {}
                for (blob,) in con.execute("SELECT metadata FROM steps WHERE length(metadata) BETWEEN 1 AND 262144 ORDER BY idx DESC"):
                    budget -= len(blob)
                    if budget < 0:
                        result["partial"] = True
                        return result
                    meta = fields(blob)
                    stamp = fields(meta.get(1,b"")).get(1,0)
                    latest = max(latest,stamp)
                    if not START <= stamp <= NOW+10 or 9 not in meta:
                        continue
                    usage = fields(meta[9])
                    if 2 in usage and 3 in usage:
                        for key,idx in (("input",2),("output",3)):
                            result[key] = result.get(key,0)+usage[idx]
                            counts[key] = counts.get(key,0)+usage[idx]
                if latest >= START or busy:
                    state = "ended" if killed else "waiting" if waiting else "active" if busy or status.endswith("_RUNNING") else "idle"
                    result["agents"].append(dict(name=("하위 에이전트 " if sub else "세션 ")+p.stem[-6:],status=state,updated=latest,link="gemini/"+p.stem,**counts))
        except (ValueError,IndexError,TypeError,KeyError,OSError,sqlite3.Error):
            result["partial"] = True
    return result

def claude():
    result = []
    for p in (Path(os.getenv("CLAUDE_CONFIG_DIR",HOME/".claude"))/"sessions").glob("*.json"):
        try:
            if p.is_symlink() or not p.stem.isdecimal() or p.stat().st_size > 65536:
                continue
            d = json.loads(p.read_bytes())
            if d["pid"] != int(p.stem) or d["pid"] <= 0:
                continue
            os.kill(d["pid"],0)
            state = {"busy":"active","working":"active","running":"active","active":"active","idle":"idle","waiting":"waiting"}.get(d.get("status"),"open")
            result.append(dict(name="세션 "+d["sessionId"][-6:],status=state,updated=int(d.get("updatedAt") or NOW*1000)//1000,link="claude/"+d["sessionId"]))
        except (KeyError,ValueError,TypeError,OSError,OverflowError):
            continue
    return result

if __name__ == "__main__":
    print(json.dumps(quota() if sys.argv[1]=="quota" else dict(gemini=gemini(),claude=claude()),ensure_ascii=False))
