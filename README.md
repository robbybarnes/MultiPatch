# MultiPatch
MultiPatch is an all-in-one file patching utility for macOS. 

## Supported formats
Apply recognizes the file header, even if the patch was renamed. The app's
save dialog selects the encoder. The CLI chooses it by output extension.

| Format | Create | Common extensions |
| --- | --- | --- |
| BPS | Delta or Linear in the app, Delta in the CLI | .bps |
| IPS | Yes | .ips |
| PPF | Yes | .ppf |
| XDelta | Yes | .delta, .xdelta, .dat |
| BSDiff | Yes | .bdf, .bsdiff |
| UPS | Apply only | .ups |
| Ninja 2 | Apply only | .rup |

```sh
cmdMultiPatch --apply edit.bps original.bin patched.bin
cmdMultiPatch --create original.bin modified.bin edit.bps
cmdMultiPatch --create --format bps-linear original.bin modified.bin edit.patch
cmdMultiPatch --detect edit.patch
```

BPS and XDelta check the source when the patch provides a checksum.
To deliberately produce unverified output, use the app's session-only
checksum preference or `--apply --ignore-checksum` in the CLI.

Create and Apply stage the result beside the destination. Existing files are
replaced after the codec finishes. New files use an exclusive rename or a hard
link so a file that appears during the operation is preserved, falling back to
a checked rename on volumes such as FAT32/ExFAT that support neither.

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

This personal fork targets macOS 12 or later. It does not check for updates; rebuild
from this repository to update. Install Xcode, select it with
`xcode-select`, and install the XZ headers with `brew install xz`. Both
executables link against the macOS SDK's liblzma.

```sh
git submodule update --init --recursive
scripts/build-and-test.sh
scripts/install.sh          # builds, tests, ad-hoc signs, and installs ~/Applications/MultiPatch.app
scripts/install.sh --with-cli  # also installs cmdMultiPatch to ~/.local/bin
```

The script builds universal (Apple Silicon and Intel) unsigned Release products in `build/Build/Products/Release`
and runs the patch tests. Standard Homebrew installations also work directly
in Xcode. For a custom XZ installation, set `XZ_INCLUDE_DIR` to the directory
containing `lzma.h` when invoking the script or `xcodebuild`. Set
`DERIVED_DATA_DIR` to place the script's build products elsewhere. CI builds
both architectures and exercises the CLI on its native macOS 15 runner.
