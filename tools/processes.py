"""Owner-scoped process monitoring. Never accept a path, PID or signal from a peer."""
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time

HOME = Path.home()
CLI = {"codex","claude","claude.exe","agy","gemini"}
def listing():
    raw = subprocess.check_output(["/bin/ps","-axww","-o","uid=,pid=,ppid=,lstart=,pcpu=,rss=,tty=,comm="],
                                  env={"LC_ALL":"C"},text=True,errors="replace",timeout=3)
    for line in raw.splitlines():
        a = line.split(None,11)
        if len(a)!=12 or a[0]!=str(os.getuid()):
            continue
        pid,ppid = map(int,a[1:3])
        if pid in (os.getpid(),0,1):
            continue
        exe = a[11]
        name = Path(exe).name
        start = " ".join(a[3:8])
        token = hashlib.sha256(f"{pid}/{start}/{exe}".encode()).hexdigest()
        gui = (exe.startswith(("/Applications/", str(HOME)+"/Applications/")) and
               exe.count(".app/")==1 and exe.endswith(".app/Contents/MacOS/"+name) and
               "Helper" not in name and "Agent" not in name and not name.startswith("PulseDeck"))
        terminal = a[10]!="??" and name not in ("login","zsh","bash","fish","sh","sudo","ps","pulsedeck")
        user_job = exe.startswith((str(HOME)+"/", "/opt/homebrew/", "/usr/local/")) and not exe.startswith((str(HOME)+"/Library/","/usr/local/libexec/")) and ".app/" not in exe and name not in ("pulsedeck","login","sudo","zsh","bash","sh","fish")
        allowed = (gui or terminal or user_job) and pid!=os.getppid() and not exe.startswith(("/System/","/usr/libexec/"))
        yield dict(id=token,pid=pid,parent=ppid,name=name[:100],cpu=float(a[8]),memory=int(a[9]),started=start,
                   allowed=allowed,kind="앱" if gui else "터미널" if terminal else "백그라운드",links=[])

def link(rows):
    targets={r["pid"]:r for r in rows if r["name"] in CLI}
    if not targets:
        return
    for pid,r in targets.items():
        if r["name"].startswith("claude"):
            try:
                p=Path(os.environ.get("CLAUDE_CONFIG_DIR",HOME/".claude"))/"sessions"/(str(pid)+".json")
                if not p.is_symlink() and p.stat().st_size < 65536:
                    d=json.loads(p.read_bytes())
                    if d["pid"]==pid and re.fullmatch("[0-9a-f-]{36}",d["sessionId"]):
                        r["links"].append("claude/"+d["sessionId"])
            except (OSError,ValueError,KeyError,TypeError):
                pass
    try:
        files=subprocess.run(["/usr/sbin/lsof","-nP","-p",",".join(map(str,targets)),"-Fpn"],
            capture_output=True,text=True,errors="replace",timeout=3).stdout
    except subprocess.TimeoutExpired:
        files=""
    r=None
    for line in files.splitlines():
        if line.startswith("p"):
            r=targets.get(int(line[1:]))
        elif r and line.startswith("n/"):
            path=Path(line[1:])
            if r["name"]=="codex" and path.name.startswith("rollout-") and path.suffix==".jsonl" and "sessions" in path.parts:
                r["links"].append("codex/"+path.stem[-36:])
            if r["name"]=="agy" and path.parent==HOME/".gemini/antigravity-cli/conversations" and path.suffix==".db":
                r["links"].append("gemini/"+path.stem)
    for r in targets.values():
        r["links"]=sorted(set(r["links"]))
        if len(r["links"])>1 or (not r["links"] and r["kind"]=="백그라운드"):
            r["allowed"]=False
        # Bind the stop handle to this exact set of sessions.
        r["id"]=hashlib.sha256((r["id"]+str(r["links"])).encode()).hexdigest()

def collect():
    rows=list(listing())
    link(rows)
    return sorted(rows,key=lambda r:(-r["cpu"],-r["memory"]))

def main():
    rows=collect()
    if len(sys.argv)==1:
        return dict(ok=True,processes=rows)
    token=sys.argv[1]
    item=next((r for r in rows if r["id"]==token and r["allowed"]),None)
    if item and any(r["id"]==token and r["allowed"] for r in collect()):
        os.kill(item["pid"],signal.SIGTERM)
        time.sleep(.35)
        if not any(r["pid"]==item["pid"] and r["started"]==item["started"] for r in listing()):
            return dict(ok=True,stopped=token,processes=collect())
        return dict(ok=False,error="종료 요청을 보냈습니다. Mac에서 저장 확인 창이나 실행 상태를 확인하세요.")
    return dict(ok=False,error="보호된 프로세스이거나 실행 상태가 바뀌었습니다.")
if __name__=="__main__":
    print(json.dumps(main(),ensure_ascii=False))
