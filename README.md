# MultiPatch

MultiPatch applies and creates file patches on macOS. The app and the
`cmdMultiPatch` command share the same patch engine.

## Using the app

Choose **Apply** or **Create** in the toolbar. Both modes remember their
own inputs and last save folder. Drag a file onto either input row or use
**Choose**. In Create, select the patch format at the bottom of the window.
Use **Save As** (⇧⌘S) to choose a destination and press Return to run.

- **Open Patch** (⌘O) switches to Apply. MultiPatch recognizes the header
  even if the patch has been renamed.
- **Patch Information** (⌘I) shows the patch size and, when available,
  declared input and output sizes, checksums and a description. Verification
  takes place during Apply.
- **Settings** (⌘,) controls the session-only checksum override. The Apply
  window shows a warning while it is on.
- **Cancel** (Esc) discards staged work before publication. Some codec
  operations must finish their current step before they can stop. The sheet
  shows a percentage when the codec reports measurable progress.
- After a successful job, including one that produced a warning, choose a
  fresh save location. Changing an input or the creation format also clears
  the previous selection. **Show in Finder** reveals the completed file.

The window uses native AppKit toolbar tabs on macOS 27 and system controls
on earlier releases. Switching modes requires no flip animation.

## Formats and verification

| Format | Create in app and CLI | Extensions | Checks during Apply |
| --- | --- | --- | --- |
| BPS | Delta (default) or Linear | .bps | CRC32 of source, output and patch |
| IPS | Yes | .ips | No file checksum |
| PPF | Yes, equal-size inputs | .ppf | Source validation block when present, no output checksum |
| XDelta | Yes | .delta, .xdelta, .dat | Adler-32 on reconstructed output windows when present |
| BSDiff | Yes | .bdf, .bsdiff | No file checksum |
| UPS | Apply only | .ups | CRC32 of source, output and patch |
| Ninja 2 | Apply only | .rup | MD5 of the normalized source and output |

XDelta can accept a different source when the patch does not use the
changed bytes. An output with missing window checksums is marked unverified.
The checksum override applies only to BPS and XDelta. It can produce
incorrect output. Keep the original and check the result independently.

BPS and UPS patches are limited to 256 MiB with a 1 GiB output limit.
BPS creation omits 512-byte copier headers on `.smc` and `.sfc` files whose
remaining size is a multiple of 32 KiB. Apply normally retains the original
header. Creation warns when a header changes. Use XDelta for exact header
changes or larger files. IPS creation supports targets up to 16 MiB and
cannot truncate a larger file to exactly 16 MiB. MultiPatch rejects RUP
size changes to normalized UNIF data because the patch does not specify
how to resize the ROM banks.

## Command line

The output extension selects the encoder unless you supply `--format`.
Run `cmdMultiPatch --help` for the list. Use `--apply --ignore-checksum`
to override BPS or XDelta verification for a single command.

```sh
cmdMultiPatch --apply edit.bps original.bin patched.bin
cmdMultiPatch --create original.bin modified.bin edit.bps
cmdMultiPatch --create --format bps-linear original.bin modified.bin edit.patch
cmdMultiPatch --detect edit.patch
```

Both interfaces write into a temporary directory beside the destination,
flush the staged file and recheck the destination before replacement.
The app also checks for changes between Save As and starting the job.
An existing file must still have the same identity, size, modification time
and change time. New files use an exclusive rename or hard link when
available. On filesystems such as FAT32 and ExFAT the fallback checks
again before renaming. A concurrent writer can still race the final check.

## License
MultiPatch is built using open source code taken from various sources. The code for each patching algorithm used falls under different licenses, and any changes made will need to adhere to the specific license for that code. The MultiPatch application itself is released under the GPL in an effort to be compatible with the licenses of the patching libraries contained within. The licenses employed by each patching library used are listed below:

**UPS, BPS and IPS use Floating IPS (FLIPS) by Alcaro.**  
\- Released under the GPLv3.  
**PPF uses ApplyPPF and MakePPF by Icarus.**  
\- Released under a "feel free to use this source" clause.
**XDelta uses XDelta3 by Josh MacDonald and others.**  
\- Released under the GPL.  
**BSDiff uses BSDiff by Colin Percival**  
\- Released under custom license. See source code for details.  
**Ninja2 uses LibRUP by Paul Kratt, translated from code by Derrick Sobodash**  
\- Released under the GPLv2.  

## Build and test

This personal fork targets macOS 12 or later. Rebuild from this repository
to update. Install Xcode, select it with `xcode-select`, and install the XZ
headers with `brew install xz`. Both products link against the system liblzma.

```sh
git submodule update --init --recursive
scripts/build-and-test.sh
MP_LARGE_TESTS=1 scripts/build-and-test.sh  # include the 256 MiB Linear BPS regression
scripts/install.sh                         # install ~/Applications/MultiPatch.app
scripts/install.sh --with-cli              # also install ~/.local/bin/cmdMultiPatch
```

The build script produces unsigned universal Release binaries in
`build/Build/Products/Release`. It checks both architectures and runs the CLI,
AppKit and installer rollback tests in temporary folders. CI includes the
large-file case. The build writes separate application and dependency warning
reports in the build directory. Set `DERIVED_DATA_DIR` to change that directory
or `XZ_INCLUDE_DIR` to locate a custom `lzma.h`.

Both targets build corrected copies of the pinned Flips sources in Xcode's
DerivedSources directory. The build applies `adapters/flips-patches/*.patch`
without modifying the submodule. Review those changes when updating Flips.

The installer builds, tests, stages and ad-hoc signs the selected products
before replacing them. It keeps the previous app in a unique hidden backup
folder beside the installation and prints its path. If the app or CLI move
fails, it restores the previous app.
