#!/usr/bin/env bash
# GeForce NOW — HDR/EDR fix for Apple displays (XDR / HDR-capable Macs)
#
# GeForce NOW's video renderer (libGeronimo.dylib, MetalAsyncVideoFrameRenderer)
# only switches its Metal layer into EDR/HDR mode when it detects PQ transfer-
# function metadata on each decoded frame. On macOS that per-frame metadata is
# absent, so HDR streams are composited onto a standard-dynamic-range layer and
# look washed out / blown-out — even with "HDR" selected in the streaming
# settings. (Workaround without this patch: manually forcing the macOS display
# preset to "HDR Video.")
#
# This patch flips one ARM64 conditional branch (cbz x0 -> b) so the EDR path
# always runs. The renderer then sets wantsExtendedDynamicRangeContent = YES,
# uses the 10-bit pixel format, and attaches proper ITU-R BT.2100 PQ colorspace
# metadata to the layer.
#
# macOS seals app bundles in /Applications (SIP + com.apple.provenance), so the
# original cannot be modified in place. Instead we maintain a patched copy in
# ~/Applications and launch from there. Re-run this script after every GeForce
# NOW update.
#
# Usage:   ./patch-gfn-hdr.sh
# Revert:  delete ~/Applications/GeForceNOW.app and use /Applications as normal
#
# Tested with: GeForce NOW 2.0.85.x on Apple Silicon, macOS 15–26.
# Not affiliated with or endorsed by NVIDIA. Use at your own risk.

set -euo pipefail

SRC="/Applications/GeForceNOW.app"
DST="$HOME/Applications/GeForceNOW.app"
DYLIB_REL="Contents/Frameworks/libGeronimo.dylib"

# --- obtain a writable copy ------------------------------------------------
if [ -d "$SRC" ]; then
    echo "→ Copying clean install to a writable location:"
    echo "    $SRC → $DST"
    rm -rf "$DST"
    mkdir -p "$(dirname "$DST")"
    cp -r "$SRC" "$DST"
elif [ -d "$DST" ]; then
    echo "→ No /Applications install found; re-patching existing copy in place:"
    echo "    $DST"
else
    echo "ERROR: GeForce NOW not found in /Applications or ~/Applications."
    echo "Install GeForce NOW (https://www.nvidia.com/en-us/geforce-now/), then re-run."
    exit 1
fi

# --- strip quarantine / provenance so the copy is writable & launchable -----
echo "→ Stripping quarantine/provenance attributes"
xattr -rc "$DST" 2>/dev/null || true
find "$DST" -exec xattr -d com.apple.provenance {} + 2>/dev/null || true

# --- patch the renderer (signature-based, offset-independent) ----------------
echo "→ Patching libGeronimo.dylib (enable EDR)"
python3 - "$DST/$DYLIB_REL" << 'PYEOF'
import sys, re
path = sys.argv[1]
data = open(path, 'rb').read()

ORIG  = bytes([0xa0, 0x02, 0x00, 0xb4])  # cbz x0, +0x54  (branch only if PQ found)
PATCH = bytes([0x15, 0x00, 0x00, 0x14])  # b   +0x54      (always take EDR path)
# Stable instructions immediately after the branch: ldr x8,[x22,#0x108]; ldr x0,[x8,#0x48]
TAIL  = bytes([0xc8, 0x86, 0x40, 0xf9, 0x00, 0x25, 0x40, 0xf9])

# Anchor on (branch + following loads): unique in the binary and independent of
# file offset, so it keeps matching across GeForce NOW updates.
sig  = re.compile(b'(' + re.escape(ORIG) + b'|' + re.escape(PATCH) + b')' + re.escape(TAIL))
hits = list(sig.finditer(data))

if len(hits) != 1:
    print(f"  WARNING: expected exactly 1 signature match, found {len(hits)}.")
    print("  GeForce NOW may have changed this code path on your version.")
    print("  Patch NOT applied — please open an issue with your GFN version.")
    sys.exit(1)

pos = hits[0].start()
if data[pos:pos+4] == PATCH:
    print("  Already patched.")
    sys.exit(0)

with open(path, 'r+b') as f:
    f.seek(pos)
    f.write(PATCH)
print(f"  ✓ Patched at 0x{pos:x}: cbz x0 → b (EDR always enabled)")
PYEOF

# --- ad-hoc re-sign so macOS will launch the modified bundle -----------------
echo "→ Re-signing (ad-hoc)"
codesign -f -s - "$DST"

echo
echo "✅ Done. Launch GeForce NOW from ~/Applications/GeForceNOW.app"
echo "   (Right-click → Open the first time if macOS shows a security prompt.)"
