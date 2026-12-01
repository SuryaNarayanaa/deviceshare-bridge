"""Queue local files and exchange them over an authenticated SSH connection."""

import argparse
import contextlib
import json
import logging
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import uuid


BLOCK = 1024 * 1024
ITEM_ID = re.compile(r"[0-9a-f]{32}")
HELLO = b"DeviceShare desktop 1\n"


def state_directory():
    if os.name == "nt":
        return Path(os.environ["LOCALAPPDATA"]) / "DeviceShare" / "Desktop"
    return Path.home() / ".local" / "state" / "deviceshare"


def download_directory():
    if os.name == "nt":
        import winreg

        with winreg.OpenKey(winreg.HKEY_CURRENT_USER,
                            r"Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders") as key:
            with contextlib.suppress(FileNotFoundError):
                folder, _ = winreg.QueryValueEx(key, "{374DE290-123F-4565-9164-39C4925E467B}")
                return Path(os.path.expandvars(folder)) / "DeviceShare"
    elif shutil.which("xdg-user-dir"):
        folder = subprocess.check_output(["xdg-user-dir", "DOWNLOAD"], text=True).strip()
        if folder and Path(folder) != Path.home():
            return Path(folder) / "DeviceShare"
    return Path.home() / "Downloads" / "DeviceShare"


def make_directory(path):
    path.mkdir(mode=0o700, parents=True, exist_ok=True)


@contextlib.contextmanager
def exclusive(path):
    make_directory(path.parent)
    with path.open("a+b") as lock:
        if os.name == "nt":
            import msvcrt

            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl

            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def save_bytes(source, destination, size=None):
    if size is None:
        shutil.copyfileobj(source, destination, BLOCK)
    else:
        while size:
            block = source.read(min(size, BLOCK))
            if not block:
                raise EOFError("The connection closed during a transfer")
            destination.write(block)
            size -= len(block)
    destination.flush()
    os.fsync(destination.fileno())


def enqueue(outbox, paths):
    make_directory(outbox)
    errors = []
    for raw_path in paths:
        path = Path(raw_path)
        try:
            if not path.is_file():
                raise ValueError("Select a regular file")
            item_id = uuid.uuid4().hex
            with tempfile.TemporaryDirectory(dir=outbox, prefix=".queue-") as temp:
                item = Path(temp) / item_id
                item.mkdir()
                with path.open("rb") as source, (item / "data").open("xb") as destination:
                    if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
                        raise ValueError("Select a regular file")
                    save_bytes(source, destination)
                (item / "name").write_text(json.dumps(path.name), encoding="utf-8")
                item.rename(outbox / item_id)
        except (OSError, ValueError) as error:
            errors.append(f"{path}: {error}")
    if errors:
        raise ValueError("\n".join(errors))


def read_line(stream):
    line = stream.readline(8193)
    if not line.endswith(b"\n") or len(line) > 8192:
        raise ValueError("Invalid DeviceShare message or disconnected peer")
    return line


def write_line(stream, line):
    stream.write(line)
    stream.flush()


def send(outbox, reader, writer):
    make_directory(outbox)
    for item in sorted(outbox.iterdir()):
        if not ITEM_ID.fullmatch(item.name):
            continue
        with (item / "data").open("rb") as source:
            header = [item.name, json.loads((item / "name").read_text(encoding="utf-8")),
                      os.fstat(source.fileno()).st_size]
            write_line(writer, json.dumps(header).encode() + b"\n")
            reply = read_line(reader)
            if reply == b"send\n":
                shutil.copyfileobj(source, writer, BLOCK)
                writer.flush()
                reply = read_line(reader)
            if reply != b"saved\n":
                raise ValueError("Peer did not confirm delivery")
        # Hide the acknowledged item before removing its contents.
        delivered = item.with_name(f".delivered-{item.name}")
        item.rename(delivered)
        shutil.rmtree(delivered)
    write_line(writer, b"done\n")


def safe_name(name):
    # Use names representable on both platforms, including within NTFS paths.
    name = re.sub(r'[<>:"/\\|?*\x00-\x1f\ud800-\udfff]', "_", name).rstrip(". ")
    if re.fullmatch(r"(?i:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³]|CONIN\$|CONOUT\$)",
                    name.partition(".")[0].rstrip()):
        name = "_" + name
    stem, extension = os.path.splitext(name or "file")
    if len(extension.encode()) > 40:
        stem, extension = stem + extension, ""
    stem = stem.encode()[:180].decode(errors="ignore")
    return stem, extension


def publish(staged, downloads, item_id, name):
    stem, extension = safe_name(name)
    for counter in range(1000):
        suffix = "" if counter == 0 else f" ({item_id[:8]}-{counter})"
        destination = downloads / f"{stem}{suffix}{extension}"
        try:
            # Atomic publication on the same filesystem, without overwriting.
            os.link(staged, destination)
            return
        except FileExistsError:
            if staged.samefile(destination):
                return
    raise ValueError(f"Too many conflicting files for {name!r}")


def receive(downloads, reader, writer):
    staging = downloads / ".deviceshare"
    make_directory(staging)
    while (line := read_line(reader)) != b"done\n":
        item_id, name, size = json.loads(line)
        if (not isinstance(item_id, str) or not ITEM_ID.fullmatch(item_id)
                or not isinstance(name, str) or type(size) is not int or size < 0):
            raise ValueError("Invalid transfer metadata")
        receipt = staging / f"{item_id}.saved"
        staged = staging / f"{item_id}.ready"
        if not receipt.exists():
            if not staged.exists():
                write_line(writer, b"send\n")
                partial = staging / f"{item_id}.partial"
                try:
                    with partial.open("wb") as destination:
                        save_bytes(reader, destination, size)
                    partial.rename(staged)
                finally:
                    partial.unlink(missing_ok=True)
            publish(staged, downloads, item_id, name)
            receipt.touch()
        staged.unlink(missing_ok=True)
        write_line(writer, b"saved\n")


def exchange(outbox, downloads, reader, writer, initiator):
    if initiator:
        write_line(writer, HELLO)
    if read_line(reader) != HELLO:
        raise ValueError("Incompatible DeviceShare peer")
    if initiator:
        send(outbox, reader, writer)
        receive(downloads, reader, writer)
    else:
        write_line(writer, HELLO)
        receive(downloads, reader, writer)
        send(outbox, reader, writer)


def poll(alias, outbox, downloads, hostname=None, host_key_alias=None):
    ssh = "ssh"
    if os.name == "nt":
        ssh = str(Path(os.environ["WINDIR"]) / "System32" / "OpenSSH" / "ssh.exe")
    command = [
        ssh, "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes",
        "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=15",
        "-o", "ServerAliveCountMax=2",
    ]
    if hostname:
        command.extend(["-o", f"HostName={hostname}"])
    if host_key_alias:
        command.extend(["-o", f"HostKeyAlias={host_key_alias}"])
    command.extend([
        "--", alias,
        'python3 "$HOME/.local/share/deviceshare/peer.py" exchange',
    ])
    flags = subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0
    # A real temporary file drains SSH diagnostics even from a noisy login.
    with tempfile.TemporaryFile() as diagnostics, subprocess.Popen(
        command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=diagnostics,
        creationflags=flags,
    ) as process:
        try:
            exchange(outbox, downloads, process.stdout, process.stdin, initiator=True)
            process.stdin.close()
            if process.wait(timeout=10):
                raise ValueError("SSH peer exited with an error")
        except BaseException as error:
            if process.poll() is None:
                process.kill()
                process.wait()
            diagnostics.seek(0)
            details = diagnostics.read(4096).decode(errors="replace").strip()
            if details and isinstance(error, Exception):
                raise ValueError(details) from error
            raise


def worker(alias, outbox, downloads, hostname, host_key_alias):
    previous_error = None
    while True:
        try:
            poll(alias, outbox, downloads, hostname, host_key_alias)
            if previous_error is not None:
                logging.info("Connected to %s", alias)
                previous_error = None
            time.sleep(5)
        except (OSError, ValueError, EOFError, subprocess.SubprocessError) as error:
            message = str(error)
            if message != previous_error:
                logging.warning("%s", message)
                previous_error = message
            time.sleep(15)


def main():
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)
    queue = subparsers.add_parser("queue")
    queue.add_argument("files", nargs="+")
    connect = subparsers.add_parser("worker")
    connect.add_argument("alias")
    connect.add_argument("--hostname")
    connect.add_argument("--host-key-alias")
    subparsers.add_parser("exchange")
    args = parser.parse_args()
    state = state_directory()
    outbox = state / "outbox"
    make_directory(state)
    if args.command == "queue":
        enqueue(outbox, args.files)
        return
    downloads = download_directory()
    with exclusive(state / "exchange.lock"):
        if args.command == "exchange":
            exchange(outbox, downloads, sys.stdin.buffer, sys.stdout.buffer, initiator=False)
        else:
            logging.basicConfig(filename=state / "worker.log", level=logging.INFO,
                                format="%(asctime)s %(levelname)s %(message)s")
            worker(args.alias, outbox, downloads, args.hostname, args.host_key_alias)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, EOFError, subprocess.SubprocessError) as error:
        if sys.stderr is not None:
            print(f"DeviceShare: {error}", file=sys.stderr)
        elif "queue" in sys.argv[1:2]:
            import ctypes

            ctypes.windll.user32.MessageBoxW(None, str(error), "DeviceShare", 0x10)
        sys.exit(1)
