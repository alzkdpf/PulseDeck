#!/usr/bin/env python3
"""Local quota adapters. Run with --help for the supported operations."""
import argparse
import json
import math
import os
from pathlib import Path
import shlex
import stat
import subprocess
import sys
import tempfile
import time

BASE = Path.home() / ".config" / "pulsedeck"
INSTALLED = BASE / "claude-statusline.py"
COLLECTOR_STATE = BASE / "claude-collector.json"
SETTINGS = Path(os.environ.get("CLAUDE_CONFIG_DIR", Path.home() / ".claude")) / "settings.json"


def atomic_write(path, content, mode=0o600):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as output:
        tmp = output.name
        try:
            output.write(content)
            output.flush()
            os.fchmod(output.fileno(), mode)
            os.replace(tmp, path)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)


def encoded(obj):
    return (json.dumps(obj, indent=2, ensure_ascii=False) + "\n").encode()


def capture_claude(raw):
    try:
        data = json.loads(raw)
    except (ValueError, UnicodeError):
        data = None
    if not isinstance(data, dict):
        atomic_write(COLLECTOR_STATE, encoded({"state": "invalid"}))
        return
    rate_limits = data.get("rate_limits")
    if not isinstance(rate_limits, dict):
        rate_limits = {}
    limits = {}
    for key in ("five_hour", "seven_day", "seven_day_fable", "spend_limit"):
        bucket = rate_limits.get(key)
        if not isinstance(bucket, dict):
            continue
        value = bucket.get("used_percentage")
        if type(value) in (int, float) and 0 <= value <= 100:
            reset = bucket.get("resets_at")
            limits[key] = {"used_percentage": value, "resets_at": reset if type(reset) is int else None}
    if limits:
        atomic_write(BASE / "claude-statusline.json", encoded({"rate_limits": limits, "at": int(time.time())}))
    atomic_write(COLLECTOR_STATE, encoded({"state": "received" if limits else "no_limits"}))


def wrapped_command(previous):
    return " ".join(shlex.quote(arg) for arg in [
        sys.executable, str(INSTALLED), "claude", json.dumps(previous, ensure_ascii=False)
    ])


def configure(install):
    if SETTINGS.is_symlink():
        raise ValueError("심볼릭 링크 설정 파일은 자동으로 편집할 수 없습니다.")
    original = SETTINGS.read_bytes() if SETTINGS.exists() else None
    settings = json.loads(original) if original is not None else {}
    previous = settings.get("statusLine")
    if previous is not None and not (
        isinstance(previous, dict) and previous.get("type") == "command"
        and isinstance(previous.get("command"), str)
    ):
        raise ValueError("기존 상태 표시줄 형식을 보존할 수 없습니다.")
    command = (previous or {}).get("command", "")
    try:
        args = shlex.split(command)
    except ValueError:
        args = []
    ours = len(args) == 4 and args[1:3] == [str(INSTALLED), "claude"]
    if install:
        atomic_write(INSTALLED, Path(__file__).read_bytes(), 0o700)
        saved = json.loads(args[3]) if ours else previous
        settings["statusLine"] = dict(previous or {}, type="command", command=wrapped_command(saved))
    elif ours:
        saved = json.loads(args[3])
        if saved is None:
            settings.pop("statusLine")
        else:
            settings["statusLine"] = dict(previous, command=saved["command"])
    else:
        return
    if (SETTINGS.read_bytes() if SETTINGS.exists() else None) != original:
        raise ValueError("설정 파일이 변경되었습니다. 다시 실행해 주세요.")
    if settings.get("statusLine") != previous:
        mode = stat.S_IMODE(SETTINGS.stat().st_mode) if original is not None else 0o600
        atomic_write(SETTINGS, encoded(settings), mode)
    if install:
        if not ours or not COLLECTOR_STATE.exists():
            atomic_write(COLLECTOR_STATE, encoded({"state": "waiting"}))
    else:
        COLLECTOR_STATE.unlink(missing_ok=True)


def gemini():
    data = json.load(sys.stdin)
    clean = []
    for bucket in data["buckets"]:
        model = bucket.get("modelId")
        fraction = bucket.get("remainingFraction")
        if isinstance(model, str) and type(fraction) in (int, float) and math.isfinite(fraction) and 0 <= fraction <= 1:
            reset = bucket.get("resetTime")
            clean.append({"modelId": model, "remainingFraction": fraction, "resetTime": reset if isinstance(reset, str) else None})
    if not clean:
        raise ValueError("모델별 remainingFraction 값이 필요합니다.")
    atomic_write(BASE / "gemini-quota.json", encoded({"buckets": clean}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    sub.add_parser("install-claude", help="Claude 사용자 설정에 상태 표시줄 수집기 연결")
    sub.add_parser("uninstall-claude", help="기존 Claude 상태 표시줄 복구")
    sub.add_parser("gemini", help="표준 입력의 Gemini 할당량 JSON 가져오기")
    sub.add_parser("claude", help="Claude 상태 표시줄 JSON 수집").add_argument("previous", nargs="?", default="null")
    args = parser.parse_args()
    if args.action == "claude":
        raw = sys.stdin.buffer.read()
        try:
            capture_claude(raw)
        except (OSError, ValueError, TypeError, AttributeError):
            pass  # The user's status line must run even if the cache cannot be written.
        previous = json.loads(args.previous)
        if previous:
            return subprocess.run(["/bin/sh", "-c", previous["command"]], input=raw).returncode
    elif args.action == "gemini":
        gemini()
    else:
        configure(args.action == "install-claude")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, KeyError, ValueError, TypeError, AttributeError) as exc:
        sys.exit(str(exc))
