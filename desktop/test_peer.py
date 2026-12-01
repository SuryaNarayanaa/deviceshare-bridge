import hashlib
import io
import os
from pathlib import Path
import socket
import tempfile
import threading
import unittest

import peer


class TransferTests(unittest.TestCase):
    def test_bidirectional_transfer_preserves_bytes_and_existing_files(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            windows, omarchy = root / "windows", root / "omarchy"
            windows.mkdir()
            omarchy.mkdir()
            windows_file = windows / "a big ü image.png"
            windows_file.write_bytes(os.urandom(9 * peer.BLOCK))
            omarchy_file = omarchy / "empty file"
            omarchy_file.touch()
            peer.enqueue(windows / "outbox", [windows_file])
            peer.enqueue(omarchy / "outbox", [omarchy_file])
            (omarchy / "downloads").mkdir()
            (omarchy / "downloads" / windows_file.name).write_bytes(b"keep me")
            # Delivery should use the queued copy even if the original changes.
            original_hash = hashlib.sha256(windows_file.read_bytes()).digest()
            windows_file.unlink()

            first, second = socket.socketpair()
            first.settimeout(10)
            second.settimeout(10)
            errors = []

            def remote():
                try:
                    with second, second.makefile("rb") as reader, second.makefile("wb") as writer:
                        peer.exchange(omarchy / "outbox", omarchy / "downloads", reader, writer, False)
                except Exception as error:
                    errors.append(error)

            thread = threading.Thread(target=remote)
            thread.start()
            try:
                with first, first.makefile("rb") as reader, first.makefile("wb") as writer:
                    peer.exchange(windows / "outbox", windows / "downloads", reader, writer, True)
            finally:
                thread.join(timeout=12)
            self.assertFalse(thread.is_alive())
            self.assertEqual(errors, [])
            self.assertEqual(list((windows / "outbox").iterdir()), [])
            self.assertEqual(list((omarchy / "outbox").iterdir()), [])
            self.assertEqual((windows / "downloads" / omarchy_file.name).read_bytes(), b"")
            conflict, = (omarchy / "downloads").glob("a big ü image (*).png")
            self.assertEqual(hashlib.sha256(conflict.read_bytes()).digest(), original_hash)
            self.assertEqual((omarchy / "downloads" / windows_file.name).read_bytes(), b"keep me")

    def test_interrupted_transfer_and_replayed_acknowledgement(self):
        with tempfile.TemporaryDirectory() as temp:
            downloads = Path(temp)
            header = b'["01234567890123456789012345678901", "test.bin", 3]\n'
            with self.assertRaises(EOFError):
                peer.receive(downloads, io.BytesIO(header + b"x"), io.BytesIO())
            self.assertFalse((downloads / "test.bin").exists())
            reply = io.BytesIO()
            peer.receive(downloads, io.BytesIO(header + b"xyzdone\n"), reply)
            self.assertEqual(reply.getvalue(), b"send\nsaved\n")
            replay = io.BytesIO()
            peer.receive(downloads, io.BytesIO(header + b"done\n"), replay)
            self.assertEqual(replay.getvalue(), b"saved\n")
            self.assertEqual(list(downloads.glob("*.bin")), [downloads / "test.bin"])
            self.assertEqual((downloads / "test.bin").read_bytes(), b"xyz")


if __name__ == "__main__":
    unittest.main()
