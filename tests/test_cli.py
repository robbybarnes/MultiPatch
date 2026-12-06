"""Exercise the shipped CLI on synthetic files. Pass its executable as argv[1]."""
import hashlib
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

CLI = Path(__file__).resolve().parents[1] / "build/Build/Products/Release/cmdMultiPatch"
if __name__ == "__main__" and len(sys.argv) > 1 and not sys.argv[1].startswith("-"):
    CLI = Path(sys.argv.pop(1)).resolve()


SIGNATURES = {"ips": b"PATCH", "bps": b"BPS1", "ppf": b"PPF3", "delta": b"\xd6\xc3\xc4\x00",
              "bsdiff": b"BSDIFF40"}


def crc(data):
    return struct.pack("<I", zlib.crc32(data))


def apply_only_fixture(ext):
    # Change the first byte of abc to A. Each format stores an XOR edit.
    old, new = b"abc", b"Abc"
    if ext == "ups":
        record = b"UPS1\x83\x83\x80\x20\x00" + crc(old) + crc(new)
        return record + crc(record)
    header = b"NINJA2".ljust(2048, b"\0")
    file_record = b"\x01\x00\x00\x01\x03\x01\x03"
    hashes = hashlib.md5(old).digest() + hashlib.md5(new).digest()
    return header + file_record + hashes + b"\x02\x00\x01\x01\x20\x00"


class PatchTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dir = Path(temp.name)
        self.source = self.dir / "original.bin"
        self.modified = self.dir / "modified.bin"
        self.output = self.dir / "result.bin"
        data = bytes(range(256)) * 256
        self.source.write_bytes(data)
        self.modified.write_bytes(data[:29000] + bytes(reversed(range(256))) + data[29256:])

    def cli(self, *args, success=True):
        env = dict(os.environ, TMPDIR=str(self.dir) + "/")
        result = subprocess.run([CLI, *args], cwd=self.dir, env=env, capture_output=True, timeout=30)
        # A crash exits with a negative signal number. Only a handled error counts as an expected failure.
        self.assertEqual(result.returncode, 0 if success else 1, result)
        return result

    def test_lzma_compressed_xdelta(self):
        # xdelta3 3.1.0 with XD3_SEC_LZMA | XD3_NOCOMPRESS | XD3_ADLER32.
        # NOCOMPRESS forces literal data into the LZMA-compressed VCDIFF section.
        patch = Path(__file__).resolve().parent / "fixtures" / "secondary-lzma.delta"
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), (b"MultiPatch LZMA fixture" * 90)[:2048])

    def test_apply_only_creation_is_rejected(self):
        for ext in ("ups", "rup"):
            with self.subTest(ext=ext):
                patch = self.dir / ("edit." + ext)
                self.cli("--create", self.source, self.modified, patch, success=False)
                self.assertFalse(patch.exists())

    def test_round_trips(self):
        for ext in ("ips", "bps", "ppf", "delta", "bsdiff"):
            with self.subTest(ext=ext):
                patch = self.dir / ("edit." + ext)
                self.cli("--create", self.source, self.modified, patch)
                # Applying detects content, so check the extension selected the matching encoder.
                self.assertTrue(patch.read_bytes().startswith(SIGNATURES[ext]), ext)
                renamed = patch.rename(self.dir / "renamed.patch")
                self.cli("--apply", renamed, self.source, self.output)
                self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())
                self.output.unlink()

    def test_extensions_and_cli_usage(self):
        for ext in ("xdelta", "DAT", "BDF", "BSDIFF", "IPS"):
            patch = self.dir / ("alternate." + ext)
            self.cli("--create", self.source, self.modified, patch)
            disguised = patch.rename(self.dir / "different.bps")
            self.cli("--apply", disguised, self.source, self.output)
            self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())
            self.output.unlink()
        self.cli("--create", self.source, self.modified, self.dir / "unknown.txt", success=False)
        flagged = self.dir / "flagged.bps"
        result = self.cli("--create", "--ignore-checksum", self.source, self.modified, flagged, success=False)
        self.assertIn(b"Usage", result.stdout + result.stderr)
        self.assertFalse(flagged.exists())

    def test_xdelta_override_warning(self):
        patch = self.dir / "checksummed.delta"
        self.cli("--create", self.source, self.modified, patch)
        self.source.write_bytes(bytes(self.source.stat().st_size))
        self.cli("--apply", patch, self.source, self.output, success=False)
        result = self.cli("--apply", "--ignore-checksum", patch, self.source, self.output)
        self.assertIn(b"disabled", result.stderr)
        self.assertEqual(self.output.stat().st_size, self.modified.stat().st_size)

    def test_missing_output_directory(self):
        patch = self.dir / "edit.delta"
        self.cli("--create", self.source, self.modified, patch)
        for args in (("--create", self.source, self.modified, self.dir / "missing/out.delta"),
                     ("--apply", patch, self.source, self.dir / "missing/output.bin")):
            self.assertEqual(self.cli(*args, success=False).returncode, 1)

    def test_unknown_format(self):
        patch = self.dir / "unrecognized.bps"
        patch.write_bytes(b"unrecognized file")
        self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertFalse(self.output.exists())

    def test_bps_verification_and_explicit_override(self):
        patch = self.dir / "edit.bps"
        # Known BPS instructions copy the first two source bytes and emit a literal C.
        body = b"BPS1" + bytes([0x83, 0x83, 0x80, 0x84, 0x81]) + b"C" + crc(b"abc") + crc(b"abC")
        patch.write_bytes(body + crc(body))
        self.source.write_bytes(b"xbc")
        self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertFalse(self.output.exists())
        result = self.cli("--apply", "--ignore-checksum", patch, self.source, self.output)
        self.assertIn(b"Warning", result.stderr)
        self.assertEqual(self.output.read_bytes(), b"xbC")

    def test_apply_only_formats(self):
        self.source.write_bytes(b"abc")
        for ext in ("ups", "rup"):
            with self.subTest(ext=ext):
                patch = self.dir / ("edit." + ext)
                patch.write_bytes(apply_only_fixture(ext))
                renamed = patch.rename(self.dir / "renamed.patch")
                self.cli("--apply", renamed, self.source, self.output)
                self.assertEqual(self.output.read_bytes(), b"Abc")
                self.output.unlink()


if __name__ == "__main__":
    unittest.main(verbosity=2)
