#!/usr/bin/env python3
"""Manage PulseDeck's local CA and offline iPad enrollment files."""
import argparse
import base64
import datetime
import fcntl
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import time

ROOT = Path(os.environ.get("PULSE_TLS_DIR", "~/.config/pulsedeck/tls")).expanduser().resolve()
OPENSSL = next((s for s in (
    os.environ.get("PULSE_OPENSSL"),
    "/opt/homebrew/opt/openssl@3/bin/openssl",
    "/usr/local/opt/openssl@3/bin/openssl",
    "/opt/homebrew/bin/openssl",
    shutil.which("openssl"),
) if s and os.path.isfile(s)), "openssl")
REGISTRY = ROOT / "registry.json"
MATERIAL = ("ca.key", "ca.pem", "server.key", "server.pem")


def openssl(*args, data=None):
    return subprocess.run([OPENSSL, *args], input=data, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, check=True).stdout


def write_json(path, obj):
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as f:
        try:
            json.dump(obj, f, ensure_ascii=False, indent=2)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        finally:
            f.close()
    try:
        os.replace(f.name, path)
    finally:
        Path(f.name).unlink(missing_ok=True)


def new_key(path):
    openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", path)


def leaf(folder, stem, common_name, usage, days, ca):
    key, cert = folder / (stem + ".key"), folder / (stem + ".pem")
    new_key(key)
    csr = openssl("req", "-new", "-key", key, "-subj", "/CN=" + common_name)
    ext = folder / "leaf.ext"
    ext.write_text("basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n"
                   "extendedKeyUsage=" + usage + "\n" +
                   ("subjectAltName=DNS:pulsedeck.local\n" if usage == "serverAuth" else ""))
    openssl("x509", "-req", "-CA", ca / "ca.pem", "-CAkey", ca / "ca.key", "-set_serial",
            "0x" + secrets.token_hex(16), "-days", str(days), "-sha256", "-extfile", ext,
            "-out", cert, data=csr)
    return key, cert


def initialize():
    files = [ROOT / name for name in MATERIAL] + [REGISTRY]
    if all(path.is_file() for path in files):
        return
    if any(path.exists() for path in files):
        raise ValueError("인증서 폴더 일부가 누락되었습니다. 백업을 확인하세요.")
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        folder = Path(temp)
        new_key(folder / "ca.key")
        openssl("req", "-new", "-x509", "-key", folder / "ca.key", "-days", "3650",
                "-sha256", "-subj", "/CN=PulseDeck Local CA", "-addext",
                "basicConstraints=critical,CA:TRUE,pathlen:0", "-addext",
                "keyUsage=critical,keyCertSign,cRLSign", "-out", folder / "ca.pem")
        leaf(folder, "server", "pulsedeck.local", "serverAuth", 825, folder)
        write_json(folder / REGISTRY.name, {"devices": []})
        for path in files:
            os.replace(folder / path.name, path)


def fingerprint(cert):
    return hashlib.sha256(openssl("x509", "-in", cert, "-outform", "DER")).hexdigest()


def issue(args, registry):
    name = args.name.strip()
    if not name or len(name) > 100 or not name.isprintable():
        raise ValueError("기기 이름은 1~100자의 표시 가능한 문자로 입력하세요.")
    host = "usb"
    if args.host is not None:
        ip = ipaddress.IPv4Address(args.host)
        if not any(ip in ipaddress.IPv4Network(net) for net in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")):
            raise ValueError("Mac의 사설 IPv4 주소를 입력하세요.")
        host = str(ip)
    device = secrets.token_hex(16)
    password = secrets.token_urlsafe(18)
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        key, cert = leaf(Path(temp), "client", device, "clientAuth", 365, ROOT)
        p12 = openssl("pkcs12", "-export", "-inkey", key, "-in", cert, "-certfile",
                      ROOT / "ca.pem", "-keypbe", "PBE-SHA1-3DES", "-certpbe",
                      "PBE-SHA1-3DES", "-macalg", "sha1", "-passout", "stdin",
                      data=(password + "\n").encode())
        expiry = openssl("x509", "-in", cert, "-noout", "-enddate").decode().strip().split("=", 1)[1]
        entry = dict(id=device, name=name, fingerprint=fingerprint(cert),
                     expires=ssl.cert_time_to_seconds(expiry))
        if args.qr:
            entry["pairBy"] = int(time.time()) + 120
        registry["devices"].append(entry)
    exports = ROOT / "exports"
    exports.mkdir(mode=0o700, exist_ok=True)
    export = exports / (device + ".pulsedeck")
    write_json(export, dict(version=1, host=host, port=8744, name=socket.gethostname(),
                            id=device, serverPin=fingerprint(ROOT / "server.pem"),
                            identity=base64.b64encode(p12).decode()))
    try:
        write_json(REGISTRY, registry)
    except OSError:
        export.unlink()
        raise
    print("File:", export)
    print("Password:", password)
    if args.qr:
        print("Pair by:", entry["pairBy"])
    if args.reveal:
        subprocess.run(["open", "-R", str(export)], check=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    for cmd in ("init", "list"):
        sub.add_parser(cmd)
    p = sub.add_parser("issue")
    p.add_argument("name")
    connection = p.add_mutually_exclusive_group(required=True)
    connection.add_argument("--host")
    connection.add_argument("--usb", action="store_true")
    presentation = p.add_mutually_exclusive_group()
    presentation.add_argument("--reveal", action="store_true")
    presentation.add_argument("--qr", action="store_true")
    sub.add_parser("revoke").add_argument("id")
    args = parser.parse_args()
    os.umask(0o077)
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (ROOT / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        initialize()
        if args.action == "init":
            return
        registry = json.loads(REGISTRY.read_text())
        if args.action == "issue":
            issue(args, registry)
        elif args.action == "list":
            if not registry["devices"]:
                print("등록된 기기가 없습니다.")
            for d in registry["devices"]:
                exp = datetime.datetime.fromtimestamp(d["expires"]).date()
                print(d["id"], d["name"], f"(만료 {exp})", sep="  ")
        else:
            keep = [d for d in registry["devices"] if d["id"] != args.id]
            if len(keep) == len(registry["devices"]):
                raise ValueError("등록 목록에 해당 ID가 없습니다.")
            registry["devices"] = keep
            write_json(REGISTRY, registry)
            (ROOT / "exports" / (args.id + ".pulsedeck")).unlink(missing_ok=True)
            print("등록을 해지했습니다.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as e:
        sys.exit(e.stderr.decode(errors="replace").strip() or "OpenSSL 실행 오류")
    except (OSError, ValueError) as e:
        sys.exit(str(e))
