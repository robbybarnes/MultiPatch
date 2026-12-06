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

    def tearDown(self):
        # A failed or crashed operation must not leave its private staging folder behind.
        self.assertEqual(list(self.dir.glob(".multipatch-*")), [])

    def cli(self, *args, success=True, mask=-1):
        env = dict(os.environ, TMPDIR=str(self.dir) + "/")
        result = subprocess.run([CLI, *args], cwd=self.dir, env=env, capture_output=True, timeout=30, umask=mask)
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

    def test_replacement_and_failed_output_preservation(self):
        for ext in ("ips", "bps", "ppf", "delta", "bsdiff"):
            patch = self.dir / ("edit." + ext)
            patch.write_bytes(b"previous")
            self.cli("--create", self.source, self.modified, patch)
            self.output.write_bytes(b"previous")
            self.cli("--apply", patch, self.source, self.output)
            self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())
        for ext in ("rup", "ups"):
            self.source.write_bytes(b"abc")
            patch = self.dir / ("edit." + ext)
            patch.write_bytes(apply_only_fixture(ext))
            self.cli("--apply", patch.name, self.source.name, self.output.name)
            self.assertEqual(self.output.read_bytes(), b"Abc")
        self.source.write_bytes(b"different")
        for ext in ("bps", "rup", "ups"):
            self.output.write_bytes(b"keep me")
            self.cli("--apply", self.dir / ("edit." + ext), self.source, self.output, success=False)
            self.assertEqual(self.output.read_bytes(), b"keep me")
        existing = self.dir / "existing.ppf"
        existing.write_bytes(b"previous patch")
        self.cli("--create", self.source, self.modified, existing, success=False)
        self.assertEqual(existing.read_bytes(), b"previous patch")
        self.assertEqual(list(self.dir.glob(".multipatch-*")), [])

    def test_rejects_input_aliases(self):
        # Give both inputs a creatable extension so the create cases reach the identity guard.
        self.source = self.source.rename(self.dir / "original.bps")
        self.modified = self.modified.rename(self.dir / "modified.bps")
        patch = self.dir / "edit.bps"
        self.cli("--create", self.source, self.modified, patch)
        for operation, first, second in (("--apply", patch, self.source),
                                         ("--create", self.source, self.modified)):
            for original in (first, second):
                before = original.read_bytes()
                for kind in ("same", "hard", "symbolic"):
                    with self.subTest(operation=operation, kind=kind, original=original.name):
                        alias = original if kind == "same" else self.dir / (kind + ".bps")
                        if kind == "hard":
                            os.link(original, alias)
                        elif kind == "symbolic":
                            alias.symlink_to(original)
                        self.cli(operation, first, second, alias, success=False)
                        self.assertEqual(original.read_bytes(), before)
                        if alias != original:
                            alias.unlink()

    def test_xdelta_source_verification_and_empty_target(self):
        patch = self.dir / "edit.delta"
        self.cli("--create", self.source, self.modified, patch)
        partial = self.dir / "unfinished-download.delta"
        encoded = patch.read_bytes()
        partial.write_bytes(encoded[:len(encoded) // 2])
        self.output.write_bytes(b"previous")
        self.cli("--apply", partial, self.source, self.output, success=False)
        self.assertEqual(self.output.read_bytes(), b"previous")
        self.source.write_bytes(bytes(len(self.source.read_bytes())))
        self.output.write_bytes(b"previous")
        self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertEqual(self.output.read_bytes(), b"previous")
        warning = self.cli("--apply", "--ignore-checksum", patch, self.source, self.output)
        self.assertIn(b"disabled", warning.stderr)
        self.modified.write_bytes(b"")
        self.cli("--create", self.source, self.modified, patch)
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), b"")

    def test_destination_types_and_permissions(self):
        for ext in ("ppf", "rup"):
            patch = self.dir / ("edit." + ext)
            if ext == "rup":
                self.source.write_bytes(b"abc")
                patch.write_bytes(apply_only_fixture(ext))
            else:
                self.cli("--create", self.source, self.modified, patch)
            self.source.chmod(0o444)
            try:
                self.cli("--apply", patch, self.source, self.output, mask=0o027)
                self.assertEqual(self.output.stat().st_mode & 0o777, 0o640)
                self.output.chmod(0o600)
                self.cli("--apply", patch, self.source, self.output)
                self.assertEqual(self.output.stat().st_mode & 0o777, 0o600)
                if os.geteuid() != 0:
                    self.output.chmod(0o444)
                    before = self.output.read_bytes()
                    self.cli("--apply", patch, self.source, self.output, success=False)
                    self.assertEqual(self.output.read_bytes(), before)
            finally:
                self.source.chmod(0o600)
            self.output.unlink()
        self.cli("--apply", patch, self.source, self.dir, success=False)
        other = self.dir / "other"
        self.output.symlink_to(other)
        self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertTrue(self.output.is_symlink())
        self.assertFalse(other.exists())
        other.write_bytes(b"keep")
        self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertEqual(other.read_bytes(), b"keep")
        self.cli("--apply", patch, self.source, str(self.dir / "missing") + "/", success=False)

    def test_rup_normalized_forward_and_reverse(self):
        header = b"NES" + bytes(13)
        self.source.write_bytes(header + b"abc")
        data = bytearray(apply_only_fixture("rup"))
        data[2050] = 1  # iNES cartridge, with a 16-byte header.
        patch = self.dir / "normalized.rup"
        patch.write_bytes(data)
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), header + b"Abc")
        self.cli("--apply", patch, self.output, self.modified)
        self.assertEqual(self.source.read_bytes(), self.modified.read_bytes())

    def test_rup_size_change_and_unif_banks(self):
        patch = self.dir / "size.rup"
        data = apply_only_fixture("rup")
        header = data[:2048]
        self.source.write_bytes(b"abc")
        properties = bytes([1, 0, 0, 1, 3, 1, 4])
        hashes = hashlib.md5(b"abc").digest() + hashlib.md5(b"abcd").digest()
        patch.write_bytes(header + properties + hashes + b"A" + bytes([1, 1, ord("d") ^ 255, 0]))
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), b"abcd")
        self.cli("--apply", patch, self.output, self.modified)
        self.assertEqual(self.modified.read_bytes(), b"abc")

        prefix = b"UNIF".ljust(32, bytes(1)) + b"PRG0" + struct.pack("<I", 3)
        self.source.write_bytes(prefix + b"abc")
        normalized = bytearray(data)
        normalized[2050] = 1
        patch.write_bytes(normalized)
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), prefix + b"Abc")

    def test_rup_directory_patch_is_rejected(self):
        data = apply_only_fixture("rup")
        patch = self.dir / "directory.rup"
        patch.write_bytes(data[:2049] + bytes([3]) + b"rom" + data[2050:])
        self.output.write_bytes(b"keep")
        self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertEqual(self.output.read_bytes(), b"keep")
        self.assertEqual(list(self.dir.glob(".multipatch-*")), [])

    def test_rup_rejects_malformed_records(self):
        header = apply_only_fixture("rup")[:2048]
        hashes = hashlib.md5(b"abc").digest() + hashlib.md5(b"Abc").digest()
        edit = b"\x02\x00\x01\x01\x20\x00"

        def sizes(source, modified):
            def number(value):
                encoded = value.to_bytes(max(1, (value.bit_length() + 7) // 8), "little")
                return bytes([len(encoded)]) + encoded
            return b"\x01\x00\x00" + number(source) + number(modified)

        self.source.write_bytes(b"abc")
        cases = {
            # Before sizes were checked, this built a sparse 1 TiB file and hashed all of it.
            "huge modified size": header + sizes(3, 1 << 40) + hashes + edit,
            "source size disagrees with the file": header + sizes(4, 3) + hashes + edit,
            "edit beyond the file": header + sizes(3, 3) + hashes + b"\x02\x01\x09\x01\x01\x20\x00",
            "truncated edit": header + sizes(3, 3) + hashes + edit[:3],
            "missing end marker": header + sizes(3, 3) + hashes + edit[:-1],
        }
        for name, data in cases.items():
            with self.subTest(name):
                patch = self.dir / "malformed.rup"
                patch.write_bytes(data)
                self.output.write_bytes(b"keep")
                result = self.cli("--apply", patch, self.source, self.output, success=False)
                self.assertIn(b"damaged", result.stderr)
                self.assertEqual(self.output.read_bytes(), b"keep")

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
