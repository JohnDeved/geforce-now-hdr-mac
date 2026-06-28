# GeForce NOW — HDR fix for Apple XDR displays

Make **HDR streaming actually work** on Apple Silicon Macs with XDR / HDR-capable
displays in the native **GeForce NOW** client.

Out of the box, enabling HDR in GeForce NOW on macOS produces a **washed-out,
blown-out** picture: bright areas clip and the image looks wrong. The usual
"fix" people share is to manually switch the macOS display preset to **HDR
Video** — which is clumsy and affects the whole system. This patch fixes the
actual cause so HDR renders correctly with your normal display preset.

> Compare with apps like Stremio, which display HDR correctly on the same XDR
> display — proving the panel is fine and the bug is in GeForce NOW's renderer.

---

## The bug

GeForce NOW's video renderer lives in `libGeronimo.dylib`
(`MetalAsyncVideoFrameRenderer`). It only switches its Metal layer into
**EDR** (Extended Dynamic Range) mode when it detects a **PQ (SMPTE ST 2084)
transfer-function tag** on *each decoded frame*.

On macOS that per-frame metadata isn't present the way the code expects, so the
check never passes:

```text
frame arrives → look for PQ transfer-function tag → NOT FOUND
            → EDR path skipped → HDR data drawn on an SDR layer → washed out
```

The renderer is fully capable of correct HDR — it has the complete EDR path
(`setWantsExtendedDynamicRangeContent: YES`, 10-bit pixel format, ITU-R BT.2100
PQ colorspace metadata). It just never gets there because of one over-strict
per-frame guard.

## The fix

A single ARM64 instruction is flipped so the EDR path **always** runs:

```text
cbz x0, +0x54      →      b +0x54
(branch only if PQ)       (always branch into the HDR/EDR setup)
a0 02 00 b4               15 00 00 14
```

SDR content is unaffected — macOS maps SDR correctly inside an EDR layer.

The patch is applied by **byte signature**, not a hardcoded offset, so it keeps
working across GeForce NOW updates as long as that code path exists.

---

## Requirements

- Apple Silicon Mac (arm64)
- An HDR / XDR-capable display (built-in XDR, Pro Display XDR, or an external HDR display)
- [GeForce NOW](https://www.nvidia.com/en-us/geforce-now/) installed in `/Applications`
- HDR available on your GeForce NOW plan (HDR streaming requires a paid tier)

## Why a copy in `~/Applications`?

macOS seals app bundles in `/Applications` (SIP + `com.apple.provenance`), so the
original can't be modified in place — not even with `sudo`. The script therefore
keeps a **patched copy in `~/Applications`** and you launch from there. Your
original install stays untouched as a clean fallback.

---

## Install

```bash
git clone https://github.com/JohnDeved/geforce-now-hdr-mac.git
cd geforce-now-hdr-mac
chmod +x patch-gfn-hdr.sh
./patch-gfn-hdr.sh
```

Then launch **GeForce NOW from `~/Applications/GeForceNOW.app`**
(in Finder: your home folder → Applications). The first launch may show a
security prompt — **right-click → Open** to approve it once.

In GeForce NOW: **Settings → Streaming Quality**, enable HDR, and stream. The
picture should now look correct (no blown-out highlights) on your XDR display.

## After a GeForce NOW update

GeForce NOW updates its install in `/Applications`. Just re-run the script to
refresh and re-patch your copy:

```bash
./patch-gfn-hdr.sh
```

It's idempotent and safe to run anytime.

## Uninstall / revert

Delete the patched copy and go back to the stock app:

```bash
rm -rf ~/Applications/GeForceNOW.app
```

Use `/Applications/GeForceNOW.app` as normal.

---

## How the script works

1. Copies `/Applications/GeForceNOW.app` → `~/Applications/GeForceNOW.app`
   (or re-patches the copy in place if no `/Applications` install exists).
2. Strips `com.apple.quarantine` / `com.apple.provenance` so the copy is
   writable and launchable.
3. Finds the branch instruction in `libGeronimo.dylib` by a unique byte
   signature and flips `cbz x0` → `b`.
4. Re-signs the bundle ad-hoc (`codesign -f -s -`) so macOS will launch it.

## FAQ

**Does this enable AV1?**
No. AV1 is a separate, server-side feature flag and isn't needed here. On
Apple Silicon before **M3**, AV1 is *software*-decoded only — bad for
low-latency game streaming — so leaving it off is the right call on M1/M2.

**Is this safe? Will it get me banned?**
It only modifies a *local copy* of the client's rendering code; it doesn't touch
streaming, accounts, or anti-cheat. That said, it's an unofficial modification —
use at your own risk.

**Why not just file a bug with NVIDIA?**
Please do! This is clearly a macOS EDR-integration bug on NVIDIA's side. This
patch is a stopgap until they ship a proper fix.

## Tested with

- GeForce NOW `2.0.85.x`
- Apple Silicon (developed on M1 Pro), macOS 15–26

---

## License

[MIT](LICENSE) — not affiliated with or endorsed by NVIDIA. "GeForce NOW" is a
trademark of NVIDIA Corporation.
