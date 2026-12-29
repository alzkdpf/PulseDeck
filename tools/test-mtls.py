#!/usr/bin/env python3
"""Exercise PulseDeck enrollment, mutual TLS, and live revocation over TCP or simulated usbmuxd."""

import argparse
import base64
from contextlib import contextmanager
from dataclasses import dataclass
import hashlib
import json
import os
import plistlib
from pathlib import Path
import re
import secrets
import shutil
import socket
import ssl
import subprocess
import struct
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]
ADDRESS = ("127.0.0.1", 8744)
EXPORT_HOST = "192.168.1.11"
TIMEOUT = 4
CONNECTION_CLOSED = (
    ssl.SSLError,
    ConnectionAbortedError,
    ConnectionResetError,
    BrokenPipeError,
)


class TestFailure(Exception):
    pass


def require(condition, message):
    if not condition:
        raise TestFailure(message)


def run(command, env, label, *, stdin=None):
    result = subprocess.run(
        command, input=stdin, capture_output=True, cwd=ROOT, env=env, timeout=30
    )
    require(result.returncode == 0, f"{label} exited with status {result.returncode}")
    return result.stdout + result.stderr


@dataclass(frozen=True)
class Device:
    device_id: str
    pin: str
    pem: Path
    binding: str


def issue(name, tls_dir, scratch, cli, openssl, usb=False):
    export_dir = tls_dir / "exports"
    before = set(export_dir.glob("*.pulsedeck"))
    target = ("--usb",) if usb else ("--host", EXPORT_HOST)
    output = cli("issue", name, *target)
    created = set(export_dir.glob("*.pulsedeck")) - before
    require(len(created) == 1, "issue did not create one enrollment file")
    export = created.pop()
    passwords = re.findall(rb"^Password:[ \t]*([^\r\n]+)", output, re.MULTILINE)
    require(len(passwords) == 1 and passwords[0].strip(), "issue did not print one password")
    password = passwords[0].strip()
    data = export.read_bytes()
    require(password not in data, "enrollment file includes its password")
    enrollment = json.loads(data)
    require(enrollment.get("version") == 1, "unexpected enrollment version")
    require(enrollment.get("host") == ("usb" if usb else EXPORT_HOST), "incorrect enrollment host")
    require(enrollment.get("port") == ADDRESS[1], "incorrect enrollment port")
    server_name = enrollment.get("name")
    require(isinstance(server_name, str) and server_name.strip(), "missing enrollment server name")
    require(enrollment.get("id") == export.stem, "incorrect enrollment device ID")
    pin = enrollment.get("serverPin")
    require(isinstance(pin, str) and re.fullmatch(r"[0-9a-f]{64}", pin), "invalid server pin")

    pkcs12 = scratch / f"{name}.p12"
    pem = scratch / f"{name}.pem"
    pkcs12.write_bytes(base64.b64decode(enrollment["identity"], validate=True))
    openssl(
        "pkcs12", "-in", str(pkcs12), "-out", str(pem), "-clcerts", "-noenc",
        "-passin", "stdin", stdin=password + b"\n",
    )
    pem.chmod(0o600)
    return Device(export.stem, pin, pem, secrets.token_hex(32))


def tls_context(tls_dir, device=None):
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.load_verify_locations(cafile=str(tls_dir / "ca.pem"))
    # Enrollment pins the leaf independently of the network address used to connect.
    context.check_hostname = False
    if device is not None:
        context.load_cert_chain(str(device.pem))
    return context


def send_json(sock, message):
    sock.sendall(json.dumps(message).encode() + b"\n")


def read_json(stream, label):
    line = stream.readline(1024 * 1024)
    require(line.endswith(b"\n"), f"{label} did not send a newline-terminated response")
    try:
        return json.loads(line)
    except (UnicodeError, ValueError):
        raise TestFailure(f"{label} did not send JSON") from None


def ping(sock, stream):
    send_json(sock, {"action": "ping"})
    reply = read_json(stream, "ping")
    require(isinstance(reply, dict) and reply.get("ok") is True, "ping was not acknowledged")


def tcp_connection():
    return socket.create_connection(ADDRESS, timeout=TIMEOUT)


@contextmanager
def usb_connection(listener):
    """Simulate a network device and a USB device listening on the iPad port."""
    def reply(conn, value):
        data = plistlib.dumps(value)
        conn.sendall(struct.pack("<4I", 16 + len(data), 1, 8, 1) + data)

    while True:
        connection, _ = listener.accept()
        with connection:
            connection.settimeout(TIMEOUT)
            with connection.makefile("rb") as stream:
                size, version, kind, tag = struct.unpack("<4I", stream.read(16))
                require((version, kind, tag) == (1, 8, 1), "incorrect usbmuxd header")
                request = plistlib.loads(stream.read(size - 16))
            if request["MessageType"] == "ListDevices":
                reply(connection, {"DeviceList": [
                    {"DeviceID": 4, "Properties": {"ConnectionType": "Network"}},
                    {"DeviceID": 7, "Properties": {"ConnectionType": "USB"}},
                ]})
            else:
                require(request["MessageType"] == "Connect", "unexpected usbmuxd request")
                require(request["DeviceID"] == 7, "PulseDeck dialed a non-USB device")
                require(request["PortNumber"] == socket.htons(8745), "incorrect iPad port")
                reply(connection, {"MessageType": "Result", "Number": 0})
                yield connection
                return


@contextmanager
def authorized(context, device, connect=tcp_connection):
    with connect() as connection:
        with context.wrap_socket(connection, server_hostname=ADDRESS[0]) as sock:
            actual_pin = hashlib.sha256(sock.getpeercert(binary_form=True)).hexdigest()
            require(actual_pin == device.pin, "enrollment pin differs from the TLS server leaf")
            send_json(sock, {"binding": device.binding})
            with sock.makefile("rb") as stream:
                state = read_json(stream, "authorized connection")
                require(isinstance(state, dict) and {"mac", "plugins"} <= state.keys(),
                        "authorized connection did not receive PulseDeck state")
                ping(sock, stream)
                yield sock, stream


def rejected(context, binding, label, connect=tcp_connection):
    with connect() as connection:
        try:
            with context.wrap_socket(connection, server_hostname=ADDRESS[0]) as sock:
                send_json(sock, {"binding": binding})
                require(sock.recv(1) == b"", f"{label} received application data")
        except CONNECTION_CLOSED:
            return
        except TimeoutError:
            raise TestFailure(f"{label} remained connected") from None


def check_plaintext():
    with socket.create_connection(ADDRESS, timeout=TIMEOUT) as sock:
        try:
            sock.sendall(b"GET / HTTP/1.1\r\nHost: localhost\r\n\r\n")
            response = sock.recv(1)
        except CONNECTION_CLOSED:
            return
        except TimeoutError:
            raise TestFailure("plaintext connection remained connected") from None
        require(response in (b"", b"\x15"), "plaintext connection received an application response")


def check_revoked_live(sock, stream):
    deadline = time.monotonic() + 2
    while True:
        remaining = deadline - time.monotonic()
        require(remaining > 0, "revoked session remained connected after two seconds")
        sock.settimeout(remaining)
        try:
            line = stream.readline(1024 * 1024)
        except CONNECTION_CLOSED:
            return
        except TimeoutError:
            raise TestFailure("revoked session remained connected after two seconds") from None
        if not line:
            return


def wait_for_server(process):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        require(process.poll() is None, "PulseDeck exited before it could accept connections")
        try:
            with socket.create_connection(ADDRESS, timeout=0.15):
                return
        except (ConnectionRefusedError, TimeoutError):
            time.sleep(0.05)
    raise TestFailure("PulseDeck did not listen on loopback port 8744")


def integration_test(binary, scratch, usb=False):
    tls_dir = scratch / "tls"
    env = {**os.environ, "PULSE_TLS_DIR": str(tls_dir), "PULSE_TEST": "1"}
    openssl_cmd = env.get("PULSE_OPENSSL") or next(
        (path for path in (
            "/opt/homebrew/bin/openssl",
            "/usr/local/opt/openssl@3/bin/openssl",
            shutil.which("openssl"),
        ) if path and os.access(path, os.X_OK)),
        "openssl",
    )

    def cli(*args):
        return run([sys.executable, str(ROOT / "tools" / "devices.py"), *args], env,
                   f"devices.py {args[0]}")

    def openssl(*args, stdin=None):
        return run([openssl_cmd, *args], env, f"OpenSSL {args[0]}", stdin=stdin)

    require(openssl("version").startswith(b"OpenSSL 3."), "this test requires OpenSSL 3")
    require(binary.is_file() and os.access(binary, os.X_OK), "PulseDeck server binary is not executable")
    cli("init")
    first = issue("Test-First", tls_dir, scratch, cli, openssl, usb=usb)
    second = issue("Test-Second", tls_dir, scratch, cli, openssl)
    registry = tls_dir / "registry.json"
    registered = registry.read_bytes()
    unregistered = issue("Test-Unregistered", tls_dir, scratch, cli, openssl)

    # Preserve a valid CA-signed identity whose fingerprint the server has never seen.
    registry.write_bytes(registered)
    names = {entry["id"]: entry["name"] for entry in json.loads(registered)["devices"]}
    require(names == {first.device_id: "Test-First", second.device_id: "Test-Second"},
            "registry has unexpected device IDs or labels")
    listing = cli("list")
    require(first.device_id.encode() in listing and second.device_id.encode() in listing,
            "device list omitted a registered device")
    require(unregistered.device_id.encode() not in listing, "device list exposed an unregistered device")

    first_context = tls_context(tls_dir, first)
    second_context = tls_context(tls_dir, second)
    stranger_context = tls_context(tls_dir, unregistered)
    anonymous_context = tls_context(tls_dir)

    if usb:
        mux_path = scratch / "mux"
        env["PULSE_TEST_USB_SOCKET"] = str(mux_path)
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as mux:
            mux.bind(str(mux_path))
            mux.listen()
            mux.settimeout(TIMEOUT)
            with running_server(binary, scratch, env):
                def connect():
                    return usb_connection(mux)

                with authorized(first_context, first, connect) as (sock, stream):
                    cli("revoke", first.device_id)
                    check_revoked_live(sock, stream)
                rejected(first_context, first.binding, "revoked USB device", connect)
                with authorized(second_context, second, connect):
                    pass
        print("PASS: USB-only dial, TLS state and ping, live revocation, and reconnect")
        return

    try:
        with socket.create_connection(ADDRESS, timeout=0.2):
            raise TestFailure("loopback port 8744 is occupied; stop that listener before testing")
    except ConnectionRefusedError:
        pass

    with running_server(binary, scratch, env) as process:
        wait_for_server(process)
        with authorized(first_context, first):
            pass
        print("PASS: enrolled device received state and its server pin matched")

        rejected(anonymous_context, first.binding, "connection without a certificate")
        rejected(stranger_context, unregistered.binding, "same-CA unregistered device")
        rejected(first_context, secrets.token_hex(32), "registered device with the wrong binding")
        check_plaintext()
        print("PASS: anonymous, unregistered, wrong-binding, and plaintext connections were rejected")

        with authorized(second_context, second) as (second_sock, second_stream):
            with authorized(first_context, first) as (first_sock, first_stream):
                cli("revoke", first.device_id)
                check_revoked_live(first_sock, first_stream)
                rejected(first_context, first.binding, "revoked device reconnect")
                ping(second_sock, second_stream)
        with authorized(second_context, second):
            pass
        print("PASS: revocation closed the active session within two seconds and denied reconnect")
        print("PASS: the second device stayed connected and could reconnect")


@contextmanager
def running_server(binary, scratch, env):
    process = subprocess.Popen(
        [str(binary)], cwd=scratch, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
    )
    try:
        yield process
    finally:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server", type=Path, default=ROOT / "pulsedeck", help="built PulseDeck binary")
    parser.add_argument("--usb", action="store_true", help="exercise USB-only mode with simulated usbmuxd")
    args = parser.parse_args()
    try:
        with tempfile.TemporaryDirectory(prefix="pulsedeck-mtls-") as directory:
            integration_test(args.server.resolve(), Path(directory), usb=args.usb)
    except TestFailure as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"FAIL: {type(error).__name__} while running the integration test", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
