"""Exercise the shipped CLI on synthetic files. Pass its executable as argv[1]."""
import bz2
import hashlib
import os
from pathlib import Path
import struct
import resource
import signal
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


def bsdiff_patch(newsize, controls, diff=b"", extra=b""):
    # BSDIFF40 stores signed 64-bit values as sign and magnitude.
    def number(value):
        return struct.pack("<Q", abs(value) | (1 << 63 if value < 0 else 0))
    control = bz2.compress(b"".join(number(v) for triple in controls for v in triple))
    data = bz2.compress(diff)
    return (b"BSDIFF40" + number(len(control)) + number(len(data)) + number(newsize) +
            control + data + bz2.compress(extra))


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

    def test_size_limits_before_reading_inputs(self):
        for fmt, path, size in (("ips", self.source, 1 << 32), ("ips", self.modified, (1 << 24) + 1),
                                ("bps", self.modified, (1 << 30) + 1),
                                ("bps-linear", self.modified, (1 << 30) + 1)):
            with self.subTest(fmt=fmt, size=size):
                self.source.write_bytes(b"abc")
                self.modified.write_bytes(b"abcd")
                with path.open("rb+") as file:
                    file.truncate(size)
                self.output.write_bytes(b"keep")
                result = self.cli("--create", "--format", fmt, self.source, self.modified, self.output,
                                  success=False)
                self.assertIn(b"XDelta", result.stderr)
                self.assertEqual(self.output.read_bytes(), b"keep")

    @unittest.skipUnless(os.getenv("MP_LARGE_TESTS") == "1", "set MP_LARGE_TESTS=1 for the 256 MiB case")
    def test_large_linear_patch_limit(self):
        self.source.write_bytes(b"example")
        block = bytes(range(256)) * 4096
        with self.modified.open("wb") as output:
            for _ in range(256):
                output.write(block)
        self.output.write_bytes(b"previous patch")
        result = self.cli("--create", "--format", "bps-linear", self.source, self.modified, self.output,
                          success=False)
        self.assertIn(b"XDelta", result.stderr)
        self.assertEqual(self.output.read_bytes(), b"previous patch")

    def test_valid_ppf_description_trailer(self):
        patch = self.dir / "edit.ppf"
        self.cli("--create", self.source, self.modified, patch)
        with patch.open("ab") as file:
            file.write(b"@BEGIN_FILE_ID.DIZhello@END_FILE_ID.DIZ" + struct.pack("<H", 5))
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())

    def test_bps_embedded_description(self):
        self.source.write_bytes(b"abc")
        description = b"Demo patch"
        body = (b"BPS1" + bytes([0x83, 0x83, 0x80 + len(description)]) + description +
                bytes([0x84, 0x81]) + b"C" + crc(b"abc") + crc(b"abC"))
        patch = self.dir / "metadata.bps"
        patch.write_bytes(body + crc(body))
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), b"abC")
        self.assertEqual(list(self.dir.glob("*.xml")), [])

    def test_ppf_description_marker_in_payload(self):
        patch = self.dir / "edit.ppf"
        for data in (b"directory/file_id".ljust(21, b" ") + b".DIZ\0\0", b".DIZ12",
                     b"@BEGIN_FILE_ID.DIZhello@END_FILE_ID.DIZ\x05\x00"):
            with self.subTest(data=data):
                self.source.write_bytes(b"\xff" * len(data))
                self.modified.write_bytes(data)
                self.cli("--create", self.source, self.modified, patch)
                self.cli("--apply", patch, self.source, self.output)
                self.assertEqual(self.output.read_bytes(), data)

    def test_unif_bank_resize_is_not_silently_truncated(self):
        def bank(name, data):
            return name + struct.pack("<I", len(data)) + data
        header = b"UNIF".ljust(32, bytes(1))
        patch = self.dir / "resize.rup"
        hashes = hashlib.md5(b"abcd").digest() + hashlib.md5(b"Abc").digest()
        patch.write_bytes(b"NINJA2".ljust(2048, bytes(1)) +
                          bytes([1, 0, 1, 1, 4, 1, 3]) + hashes +
                          b"M" + bytes([1, 1, ord("d") ^ 255, 2, 0, 1, 1, 32, 0]))
        for banks in (bank(b"PRG0", b"abc") + bank(b"CHR0", b"d"), bank(b"PRG0", b"Abc")):
            self.source.write_bytes(header + banks)
            self.output.write_bytes(b"keep")
            self.cli("--apply", patch, self.source, self.output, success=False)
            self.assertEqual(self.output.read_bytes(), b"keep")
        patch.write_bytes(apply_only_fixture("rup")[:2050] + b"\x01" + apply_only_fixture("rup")[2051:])
        self.source.write_bytes(header + bank(b"PRG0", b"a") + bank(b"CHR0", b"bc"))
        self.cli("--apply", patch, self.source, self.output)
        self.cli("--apply", patch, self.output, self.modified)
        self.assertEqual(self.source.read_bytes(), self.modified.read_bytes())

    def test_bps_empty_truncated_and_final_runs(self):
        patch = self.dir / "edit.bps"
        data = bytes(range(256)) * 128
        for fmt in ("bps", "bps-linear"):
            for src, dst in [(data, data[:-1] + b"\0"), (b"abc", b""), (b"", b""),
                             (b"abc", b"ab"), (b"", b"x"), (b"a", b"z" * 63),
                             (b"xy", b"abc" + b"xy" * 70 + b"x")]:
                with self.subTest(fmt=fmt, sizes=(len(src), len(dst))):
                    self.source.write_bytes(src)
                    self.modified.write_bytes(dst)
                    made = self.cli("--create", "--format", fmt, self.source, self.modified, patch)
                    if src != dst:
                        self.assertNotIn(b"identical", made.stderr)
                    self.cli("--apply", patch, self.source, self.output)
                    self.assertEqual(self.output.read_bytes(), dst)

    def test_bps_copier_header_changes_warn(self):
        payload = bytes(range(256)) * 128
        source, modified = self.dir / "old.sfc", self.dir / "new.smc"
        for fmt in ("bps", "bps-linear"):
            for before, after in ((b"", b"H"*512), (b"H"*512, b"J"*512),
                                  (b"H"*512, b""), (b"H"*512, b"H"*512)):
                source.write_bytes(before + payload)
                modified.write_bytes(after + b"x" + payload[1:])
                patch = self.dir / "edit.bps"
                made = self.cli("--create", "--format", fmt, source, modified, patch)
                self.assertEqual(b"header" in made.stderr.lower(), before != after)
                self.cli("--apply", patch, source, self.output)
                self.assertEqual(self.output.read_bytes(), before + b"x" + payload[1:])

    def test_ips_fill_changes_later_bytes(self):
        self.source.write_bytes(b"AAAABBBBAAAA")
        patch = self.dir / "fill.ips"
        patch.write_bytes(b"PATCH" + bytes([0, 0, 0, 0, 0, 0, 12, 65]) + b"EOF")
        result = self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), b"A"*12)
        self.assertNotIn(b"did nothing", result.stderr)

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

    def test_xdelta_large_window_and_diagnostics(self):
        # Shifting 256 KiB of high-entropy data by 128 KiB exceeds the old 16 KiB window.
        # With multi-megabyte windows, the patch copies the shifted payload instead of emitting literals.
        payload = b"".join(hashlib.sha256(i.to_bytes(4, "little")).digest() for i in range(8192))  # 256 KiB
        prefix = bytes([0xAA]) * (128 * 1024)
        self.source.write_bytes(payload)
        self.modified.write_bytes(prefix + payload)
        patch = self.dir / "shifted.delta"
        self.cli("--create", self.source, self.modified, patch)
        self.assertLess(patch.stat().st_size, 32 * 1024)
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), prefix + payload)

        # Mismatched source surfaces xdelta3's human-readable diagnostic detail.
        self.source.write_bytes(bytes(len(payload)))
        err = self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertIn(b"checksum", err.stderr.lower())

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

    def test_truncated_patches_fail_cleanly(self):
        # A hang or crash here fails the test through the timeout or the exit status.
        for ext in ("ips", "bps", "ppf", "delta", "bsdiff", "ups", "rup"):
            patch = self.dir / ("edit." + ext)
            if ext in ("ups", "rup"):
                self.source.write_bytes(b"abc")
                patch.write_bytes(apply_only_fixture(ext))
            else:
                self.source.write_bytes(bytes(range(256)) * 256)
                self.cli("--create", self.source, self.modified, patch)
            encoded = patch.read_bytes()
            signature = SIGNATURES.get(ext, encoded[:6] if ext == "rup" else encoded[:4])
            for length in (len(signature), len(encoded) - 1):
                with self.subTest(ext=ext, length=length):
                    truncated = self.dir / ("truncated." + ext)
                    truncated.write_bytes(encoded[:length])
                    self.output.write_bytes(b"keep")
                    self.cli("--apply", truncated, self.source, self.output, success=False)
                    self.assertEqual(self.output.read_bytes(), b"keep")

    def test_bsdiff_rejects_hostile_control_values(self):
        self.source.write_bytes(b"x" * 64)
        cases = {
            # CVE-2014-9862: a negative length passed the bounds check and moved the write position
            # about 4 GB before the output buffer.
            "negative diff length": bsdiff_patch(32, [(-(2**32 - 16), 0, 0), (16, 0, 0)], diff=bytes(32)),
            "negative extra length": bsdiff_patch(32, [(0, -1, 0)]),
            "diff past the output": bsdiff_patch(32, [(33, 0, 0)], diff=bytes(33)),
            "old position overflow": bsdiff_patch(32, [(0, 16, 2**63 - 1), (16, 0, 0)],
                                                  diff=bytes(16), extra=bytes(16)),
            "blocks beyond the file": bsdiff_patch(32, [(32, 0, 0)], diff=bytes(32))[:40],
        }
        for name, data in cases.items():
            with self.subTest(name):
                patch = self.dir / "hostile.bsdiff"
                patch.write_bytes(data)
                result = self.cli("--apply", patch, self.source, self.output, success=False)
                self.assertIn(b"corrupt", result.stderr)
                self.assertFalse(self.output.exists())
        # The header's output size is untrusted. Allocation failure is reported, not fatal.
        patch.write_bytes(bsdiff_patch(2**62, [(0, 0, 0)]))
        result = self.cli("--apply", patch, self.source, self.output, success=False)
        self.assertIn(b"memory", result.stderr)
        patch.write_bytes(bsdiff_patch(32, [(16, 16, 0)], diff=bytes(16), extra=b"y" * 16))
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), b"x" * 16 + b"y" * 16)

    def test_ips_notices_publish_with_a_warning(self):
        patch = self.dir / "edit.ips"
        self.cli("--create", self.source, self.modified, patch)
        # Applying to the already patched file is a Flips notice. The output is still valid.
        result = self.cli("--apply", patch, self.modified, self.output)
        self.assertIn(b"Warning", result.stderr)
        self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())

    def test_ppf_small_files_and_empty_patches(self):
        # Inputs smaller than the 0x9320 validation block once stored uninitialised bytes there.
        small, changed = b"0123456789" * 100, b"0123456789" * 50 + b"ABCDEFGHIJ" * 50
        self.source.write_bytes(small)
        self.modified.write_bytes(changed)
        patch = self.dir / "small.ppf"
        self.cli("--create", self.source, self.modified, patch)
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), changed)
        # A header with no records once looped forever. It changes nothing.
        header = b"PPF30\x02" + b" " * 50 + bytes(4)
        patch.write_bytes(header)
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), small)

    def test_ppf_rejects_hostile_diz_and_sparse_offsets(self):
        self.source.write_bytes(b"0123456789" * 100)
        patch = self.dir / "hostile.ppf"
        cases = {
            # Signed idlen (-256) previously bypassed the >3072 check and wrote before buffer2 on the stack.
            "ppf2 negative diz length": (
                b"PPF20\x01" + b" " * 50 + struct.pack("<I", 1000) + bytes(1024) +
                b".DIZ" + struct.pack("<i", -256)
            ),
            "ppf3 oversized diz length": (
                b"PPF30\x02" + b" " * 50 + bytes(4) + b".DIZ" + struct.pack("<H", 4000)
            ),
            "ppf3 huge sparse offset": (
                b"PPF30\x02" + b" " * 50 + bytes(4) + struct.pack("<QB", 1 << 40, 1) + b"X"
            ),
            "ppf1 huge sparse offset": (
                b"PPF10\x00" + b" " * 50 + struct.pack("<IB", 1 << 30, 1) + b"X"
            ),
            "ppf3 blockcheck on small target": (
                b"PPF30\x02" + b" " * 50 + bytes([0, 1, 0, 0]) + bytes(1024)
            ),
        }
        for name, data in cases.items():
            with self.subTest(name):
                patch.write_bytes(data)
                self.output.write_bytes(b"keep")
                self.cli("--apply", patch, self.source, self.output, success=False)
                self.assertEqual(self.output.read_bytes(), b"keep")

    def test_rup_short_rom_readers(self):
        # Exercises normalized ROM readers (GB=5, SMS=6, Mega=7, PCE=8, Lynx=9) on tiny files.
        self.source.write_bytes(b"abc")
        base = bytearray(apply_only_fixture("rup"))
        for rom_type in (5, 6, 7, 8, 9):
            with self.subTest(rom_type=rom_type):
                data = bytearray(base)
                data[2050] = rom_type
                patch = self.dir / f"type{rom_type}.rup"
                patch.write_bytes(data)
                self.cli("--apply", patch, self.source, self.output)
                self.assertEqual(self.output.read_bytes(), b"Abc")
                self.output.unlink()

    def test_create_write_failures_are_not_published(self):
        # Verify bsdiff and ppf creation also fail cleanly when output writes hit RLIMIT_FSIZE.
        def limit_file_size():
            resource.setrlimit(resource.RLIMIT_FSIZE, (48, 48))
            signal.signal(signal.SIGXFSZ, signal.SIG_IGN)

        env = dict(os.environ, TMPDIR=str(self.dir) + "/")
        for ext in ("bsdiff", "ppf"):
            with self.subTest(ext=ext):
                patch = self.dir / ("limited." + ext)
                patch.write_bytes(b"keep")
                result = subprocess.run([CLI, "--create", self.source, self.modified, patch], cwd=self.dir,
                                        env=env, capture_output=True, timeout=30, preexec_fn=limit_file_size)
                self.assertEqual(result.returncode, 1, result)
                self.assertEqual(patch.read_bytes(), b"keep")

    def test_write_failures_are_not_published(self):
        # 100 bytes past a stdio buffer boundary, so a buffered writer fails only in fclose. The IPS
        # and BPS cases guard Flips' writer. The others confirm no format publishes a short result.
        size = 65536 + 100
        self.source.write_bytes(bytes(range(256)) * 256 + bytes(100))
        self.modified.write_bytes(bytes(reversed(range(256))) * 256 + b"z" * 100)
        patches = {}
        for ext in ("ips", "bps", "ppf", "delta", "bsdiff"):
            patches[ext] = self.dir / ("edit." + ext)
            self.cli("--create", self.source, self.modified, patches[ext])

        def limit_file_size():
            resource.setrlimit(resource.RLIMIT_FSIZE, (size - 50, size - 50))
            signal.signal(signal.SIGXFSZ, signal.SIG_IGN)

        env = dict(os.environ, TMPDIR=str(self.dir) + "/")
        for ext, patch in patches.items():
            with self.subTest(ext=ext):
                self.output.write_bytes(b"keep")
                result = subprocess.run([CLI, "--apply", patch, self.source, self.output], cwd=self.dir,
                                        env=env, capture_output=True, timeout=30, preexec_fn=limit_file_size)
                self.assertEqual(result.returncode, 1, result)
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

    def test_ups_and_bps_reject_hostile_streams(self):
        def varint(value):
            out = bytearray()
            while True:
                b = value & 0x7F
                value >>= 7
                if not value:
                    out.append(b | 0x80)
                    return bytes(out)
                out.append(b)
                value -= 1

        def finalize(body, src=b"abc", dst=b"Abc"):
            payload = body + crc(src) + crc(dst)
            return payload + crc(payload)

        self.source.write_bytes(b"abc")
        cases = {
            "ups unterminated varint": b"UPS1" + b"\x01" * 16 + bytes(12),
            "ups huge outlen": finalize(b"UPS1" + varint(3) + varint(1 << 60)),
            "ups unterminated xor": finalize(b"UPS1" + varint(3) + varint(3) + varint(0) + b"\x01\x02"),
            # Flips steps through skipped bytes one at a time. These 400 bytes took over 30 seconds.
            "ups chained skips past the file": finalize(b"UPS1" + varint(3) + varint(3) +
                                                        (varint(1 << 30) + b"\x01\x00") * 80),
            "ups skip past the file": finalize(b"UPS1" + varint(3) + varint(3) + varint(5000) + b"\x01\x00"),
            # Six-byte sizes that only Flips' wrapping 32-bit shifts read as matching the input.
            "ups sizes beyond the cap": finalize(b"UPS1" + bytes([0x77, 0, 0, 0, 0, 0x80]) +
                                                 bytes([0x7F] * 5 + [0xFF]) + varint(0) + b"\x20\x00"),
            "bps unterminated varint": finalize(b"BPS1" + b"\x01" * 16),
            "bps huge outlen": finalize(b"BPS1" + varint(3) + varint(1 << 60) + varint(0)),
            "bps metadata past end": finalize(b"BPS1" + varint(3) + varint(3) + varint(10000)),
        }
        for name, data in cases.items():
            with self.subTest(name):
                ext = "ups" if name.startswith("ups") else "bps"
                patch = self.dir / f"hostile.{ext}"
                patch.write_bytes(data)
                self.output.write_bytes(b"keep")
                self.cli("--apply", patch, self.source, self.output, success=False)
                self.assertEqual(self.output.read_bytes(), b"keep")

        # The limits above must not reject valid patches that end at, or grow past, the input.
        valid = {
            "last byte": (b"abc", b"abD", varint(3) + varint(3) + varint(2) + bytes([ord("c") ^ ord("D"), 0])),
            "grows": (b"abc", b"abcXY", varint(3) + varint(5) + varint(3) + b"XY\x00"),
            "shrinks": (b"abcde", b"aBc", varint(5) + varint(3) + varint(1) + bytes([ord("b") ^ ord("B"), 0])),
        }
        for name, (src, dst, body) in valid.items():
            with self.subTest(name):
                patch = self.dir / "valid.ups"
                patch.write_bytes(finalize(b"UPS1" + body, src, dst))
                self.source.write_bytes(src)
                self.cli("--apply", patch, self.source, self.output)
                self.assertEqual(self.output.read_bytes(), dst)

    def test_bps_create_clean_stdout_and_no_implicit_xml_manifest(self):
        sentinel = b"<manifest>DO_NOT_EMBED_ME</manifest>"
        sibling_xml = self.modified.with_suffix(".xml")
        sibling_xml.write_bytes(sentinel)
        patch = self.dir / "clean.bps"
        result = self.cli("--create", self.source, self.modified, patch)
        self.assertEqual(result.stdout.strip(), b"Patch created!")
        self.assertNotIn(b"Please wait", result.stdout)
        self.assertNotIn(sentinel, patch.read_bytes())
        self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())

        # Identical inputs publish a valid patch with a warning.
        same = self.dir / "identical.bps"
        warn = self.cli("--create", self.source, self.source, same)
        self.assertIn(b"Warning", warn.stderr)
        self.assertTrue(same.read_bytes().startswith(b"BPS1"))

    def test_cli_help_version_detect_and_format_flag(self):
        help_res = self.cli("--help")
        self.assertIn(b"Usage:", help_res.stdout)
        short_help = self.cli("-h")
        self.assertIn(b"--format", short_help.stdout)
        ver_res = self.cli("--version")
        self.assertIn(b"cmdMultiPatch 2.1", ver_res.stdout)

        # Create Linear BPS and IPS with arbitrary custom extensions via --format.
        for fmt, sig, label in (
            ("bps-linear", b"BPS1", b"BPS"),
            ("ips", b"PATCH", b"IPS"),
            ("xdelta", b"\xd6\xc3\xc4\x00", b"XDelta"),
        ):
            with self.subTest(fmt=fmt):
                patch = self.dir / f"custom-{fmt}.custom"
                self.cli("--create", "--format", fmt, self.source, self.modified, patch)
                self.assertTrue(patch.read_bytes().startswith(sig))
                detected = self.cli("--detect", patch)
                self.assertEqual(detected.stdout.strip(), label)
                self.cli("--apply", patch, self.source, self.output)
                self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())
                self.output.unlink()

        # --format decides the encoder even when the extension names another format.
        for fmt, ext in (("ips", "bps"), ("ppf", "ips"), ("bsdiff", "ppf"), ("bps", "delta")):
            with self.subTest(fmt=fmt, ext=ext):
                patch = self.dir / f"override-{fmt}.{ext}"
                self.cli("--create", "--format", fmt, self.source, self.modified, patch)
                self.assertTrue(patch.read_bytes().startswith(SIGNATURES[fmt]))
        # Both BPS encoders write the same signature, so compare their output to tell them apart.
        linear, delta = self.dir / "linear.bps", self.dir / "delta.bps"
        self.cli("--create", "--format", "bps-linear", self.source, self.modified, linear)
        self.cli("--create", "--format", "bps-delta", self.source, self.modified, delta)
        self.assertNotEqual(linear.read_bytes(), delta.read_bytes())
        self.assertEqual(delta.read_bytes(), (self.dir / "override-bps.delta").read_bytes())

        bad = self.dir / "not-a-patch.bin"
        bad.write_bytes(b"hello world")
        self.cli("--detect", bad, success=False)
        self.cli("--create", "--format", "bogus", self.source, self.modified, self.dir / "out.patch", success=False)
        self.cli("--apply", "--format", "bps", bad, self.source, self.output, success=False)


    def test_ppf_cli_is_quiet_and_never_prompts(self):
        patch = self.dir / "edit.ppf"
        created = self.cli("--create", self.source, self.modified, patch)
        self.assertEqual(created.stdout.strip(), b"Patch created!")
        # A description and file_id.diz from the patch must not be echoed to the terminal.
        data = bytearray(patch.read_bytes())
        data[6:56] = b"\x1b]0;description\x07".ljust(50)
        patch.write_bytes(bytes(data) + b"@BEGIN_FILE_ID.DIZ" + b"\x1b[2Jdiz" + b"@END_FILE_ID.DIZ" + struct.pack("<H", 7))
        applied = self.cli("--apply", patch, self.source, self.output)
        self.assertEqual(applied.stdout.strip(), b"Done patching!")
        self.assertEqual(self.output.read_bytes(), self.modified.read_bytes())
        # The library's command-line build asked "continue ? (y/n)" on stdin when validation
        # failed, and a "y" applied the patch to the wrong file.
        wrong = bytearray(self.source.read_bytes())
        wrong[0x9320] ^= 0xFF
        self.source.write_bytes(wrong)
        self.output.unlink()
        env = dict(os.environ, TMPDIR=str(self.dir) + "/")
        result = subprocess.run([CLI, "--apply", patch, self.source, self.output], cwd=self.dir, env=env,
                                input=b"y\ny\n", capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 1, result)
        self.assertIn(b"failed validation", result.stderr)
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
