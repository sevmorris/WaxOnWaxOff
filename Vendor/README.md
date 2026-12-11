# Vendor dependencies

## FFmpeg / ffprobe (bundled binaries)

WaxOnWaxOff bundles a **static, audio-only FFmpeg 9.0.3** for macOS **arm64 (Apple Silicon only)**, built from a committed recipe in this repository. The binaries are **not** stored in git (~45 MB combined). Instead:

| Artifact | Location |
|----------|----------|
| Build recipe (Corresponding Source) | `scripts/build-ffmpeg.sh` |
| Binary checksums & release tag | `Vendor/ffmpeg-manifest.env` |
| Download script | `scripts/fetch-ffmpeg.sh` |
| GitHub release assets | Tag from manifest |

Xcode runs `scripts/fetch-ffmpeg.sh` as a build phase, and `release.sh` runs it again *before* invoking `xcodebuild`.

That second call is what makes releases correct, not a belt-and-braces extra. `WaxOnWaxOff/` is a synchronized group, so Xcode decides what to bundle when it plans the build — before the phase that downloads the binaries has run. Verified on a clean tree: with the binaries absent, the first build fetches them and still ships an app with no `ffmpeg` inside; a second build picks them up. Fetching ahead of `xcodebuild` means the files already exist when planning starts.

If you have just cloned and want a working app on the first build, run `./scripts/fetch-ffmpeg.sh` before opening Xcode. ClipHack and FilmStrip share this arrangement and this quirk.

**Do not delete** the release named by `FFMPEG_DEPS_TAG` in `Vendor/ffmpeg-manifest.env` — currently `ffmpeg-deps-9.0.3-audio-arm64-r6`. CI and fresh clones fetch the binaries from it, and `scripts/fetch-ffmpeg.sh` has no other source.

The previous pins must also stay published, because older tags verify against their checksums and deleting one makes those tags unbuildable from a clean checkout:

| Pin | Hosted in | Tags |
|-----|-----------|------|
| `ffmpeg-deps-8.0-audio-arm64` | this repo | v2.4.0 – v2.11.0 |
| `ffmpeg-deps-8.0-audio-arm64-r2` | this repo | v2.11.1 – v2.12.1 |
| `ffmpeg-deps-8.0-audio-arm64-r3` | `sevmorris/ClipHack-releases` | v2.12.2 |
| `ffmpeg-deps-8.0-audio-arm64-r4` | this repo | v2.12.3 – v2.12.4 |
| `ffmpeg-deps-8.0.3-audio-arm64-r4` | this repo | v2.12.5 |
| `ffmpeg-deps-9.0.2-audio-arm64-r5` | this repo | v2.13.0 – v2.17.1 |
| `ffmpeg-deps-9.0.3-audio-arm64-r5` | this repo | v2.17.2 – v2.20.0 |

The first is behaviourally identical to r2 — same recipe, before it pinned the build directory and dropped LC_UUID. r2's binaries do not launch on macOS 26.7 (see *The build*). v2.12.2 borrowed ClipHack's r3 during the 2026-09-16 migration, before this repo had a build with LC_UUID of its own; r4 is that build, and there is no r3 here. The suffix is the recipe revision: `ffmpeg-deps-8.0.3-audio-arm64-r4` is the same r4 recipe with its pins moved to FFmpeg 8.0.3. r5 moves them to FFmpeg 9.0.2 and LAME 4.0, and adds `--disable-decoder` to LAME's configure, which from LAME 3.101 otherwise links a Homebrew libmpg123 whenever one is installed. `ffmpeg-deps-9.0.3-audio-arm64-r5` is that same r5 recipe with FFmpeg moved to 9.0.3. r6 moves only LAME, to 4.1, and so names the same FFmpeg as r5: the revision is what tells the two builds apart.

That is a rule about the *current* deps release, not a blanket rule over everything matching `ffmpeg-deps-*`. The superseded `ffmpeg-deps-8.0-arm64` assets were removed deliberately and **must not be restored** — restoring them resumes distributing a GPL binary whose Corresponding Source this project cannot supply. See *Historical builds* below. Its git tag is kept; only the published assets are gone.

### The build

`scripts/build-ffmpeg.sh` builds FFmpeg 9.0.3 against LAME 4.1, both pinned and SHA-256 verified, with **no `--enable-gpl`**, **no `--enable-nonfree`**, **no `--enable-version3`**, and no video or image external libraries. The only external library is `libmp3lame`, for MP3 encoding. The script asserts, fail-closed, that the resulting binaries execute, carry none of those three flags, link `libmp3lame`, target the project's deployment target, carry an `LC_UUID`, and have **no non-system dynamic dependencies**. Execution is asserted *before* the flag checks — a binary that cannot run emits no configuration string, and every "flag absent" assertion would otherwise pass vacuously.

The build is reproducible: two runs on the same toolchain produce byte-identical binaries, so the checksums in `Vendor/ffmpeg-manifest.env` can be independently verified rather than taken on trust. Three things make that true — the fixed working directory (`configure` bakes `--prefix` into the binary), `-ffp-contract=off`, and `ZERO_AR_DATE=1`, which keeps object-file timestamps out of the linker's `LC_UUID`.

Up to r2 the recipe got the same result by dropping `LC_UUID` altogether (`-Wl,-no_uuid`). That stopped working: dyld on macOS 26.7 refuses to load an executable without one ("missing LC_UUID load command"), so the r2 binaries abort on launch there. The script now asserts the load command is present.

Two flags are load-bearing and documented inline in the script: `-fno-stack-check` (macOS clang codegen workaround) and `-ffp-contract=off` (FMA contraction varies by compiler version and accumulates through IIR biquad feedback paths; disabling it makes filter output depend on the source rather than on the toolchain).

### License

| Field | Value |
|-------|--------|
| Upstream release | **FFmpeg 9.0.3** (9.0 “Lei”), released 2026-11-28 |
| Source archive | https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz |
| PGP signature | https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz.asc |
| FFmpeg license | **LGPL-2.1-or-later** (no `--enable-gpl`; verified at `LICENSE.md:3-6` of the pinned source) |
| LAME 4.1 | **LGPL-2.0-or-later** — https://lame.sourceforge.io/ (GNU *Library* GPL v2 "or later"; verified at `include/lame.h:6-9`) |

**No GPL components.** x264, x265 and libvidstab — the GPL-licensed encoders in the previous bundled build — are not compiled in. There is no GPL Corresponding Source obligation for this binary.

**Relationship to the app's own license.** WaxOn/WaxOff is licensed GPL-3.0 (top-level `LICENSE`). The app invokes `ffmpeg`/`ffprobe` as **separate executables** (via `Process()`), so they are aggregated with the app rather than linked into it — under GPL's mere-aggregation provision the app's license and the binaries' licenses apply independently, and there is no combined-work question between them.

### One live source obligation, satisfied

This is not "no obligation". The ffmpeg binary statically links LGPL components — FFmpeg's own core (LGPL-2.1-or-later) and **LAME** (LGPL-2.0-or-later) — and LGPL §6 requires their source be available when they are distributed statically linked.

It is satisfied by construction:

- **The recipe** is `scripts/build-ffmpeg.sh`, committed here, pinning both versions with SHA-256 checksums and recording the exact configure line.
- **FFmpeg 9.0.3 source**: https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz (verify with the PGP signature above).
- **LAME 4.1 source**: https://downloads.sourceforge.net/project/lame/lame/4.1/lame-4.1.tar.gz

Because the binaries are conveyed by network download (bundled in the app DMG, and as raw assets on the deps release), the applicable clause is GPL-3.0 §6(d) / the equivalent LGPL provision: source is offered from the same place, or from the upstream projects with directions accompanying the object code. Those directions appear in the release descriptions as well as here. You can also open a GitHub issue with subject **source request**.

### Updating the bundled binary build

1. Adjust pins in `scripts/build-ffmpeg.sh` if the FFmpeg or LAME version changes.
2. Run `scripts/build-ffmpeg.sh`; it verifies flags, deployment target, dynamic dependencies and prints SHA-256s.
3. Update `Vendor/ffmpeg-manifest.env` (version, tag, SHA-256 sums).
4. Publish a new GitHub release with the tag from the manifest; upload assets named `ffmpeg` and `ffprobe`, and include the source directions in the release description.
5. Re-run the parity harness (`scripts/parity-corpus-gen.sh`, `scripts/parity-check.sh`) against the previous binary before shipping.

---

## RNNoise / `arnndn` (compiled into FFmpeg, not used by the app)

The bundled `ffmpeg` binary is built with FFmpeg's `arnndn` filter — an RNNoise implementation — compiled in. **The app no longer invokes it.** WaxOn previously ran it on a temporary copy during loudnorm pass-1 analysis only; that stage was removed in 2.8.0, along with the bundled model weights file. The attribution below is retained because the filter code still ships inside the binary, so its BSD-2-Clause notice obligation still applies.

The RNNoise algorithm is implemented directly in FFmpeg (`libavfilter/af_arnndn.c`). The app does **not** ship or link Xiph's `librnnoise`, and no model weights file is bundled.

| Field | Value |
|-------|--------|
| Source | FFmpeg `libavfilter/af_arnndn.c` (compiled into the bundled `ffmpeg`) |
| License | **BSD-2-Clause** (verified at `libavfilter/af_arnndn.c:10-19` of the pinned source — two conditions, no advertising clause) |
| Copyright | Gregor Richards (2018); Mozilla (2017); Xiph.Org Foundation (2005–2009); CSIRO (2007–2008); Octasic Inc. (2008–2011); Jean-Marc Valin; Paul B Mahol (2019) — all seven notices at `af_arnndn.c:2-8` |
| Algorithm lineage | RNNoise — https://github.com/xiph/rnnoise (Jean-Marc Valin) |

Because this code is compiled inside the FFmpeg binary, its source is covered by the FFmpeg source pointers above. The BSD-2-Clause attribution requirement is independent of that and is satisfied by naming the copyright holders here.

---

## Historical builds

App releases up to and including **v2.3.0** bundled a third-party static FFmpeg 8.0 built **with** `--enable-gpl`, linking x264, x265 and libvidstab.

Those artifacts have been **withdrawn from distribution**. The exact Corresponding Source for that third-party build could not be obtained, so the GPL obligations attached to distributing it could not be met. Rather than continue distributing a binary we cannot accompany with its source, the affected release assets — the `ffmpeg-deps-8.0-arm64` binaries and the app DMGs for v2.2.1 through v2.3.0 — have been removed.

Withdrawal does not retroactively affect copies already distributed; anyone who obtained those builds keeps the rights the GPL granted them at the time. It ends further distribution, which is what this project is able to control.

Current builds are unaffected. They use the audio-only LGPL FFmpeg described above, built from `scripts/build-ffmpeg.sh` in this repository, with its source obligation satisfied as set out in *One live source obligation, satisfied*.

The git tags for those versions remain in place; only the published release assets are gone. Building those tags from a clean clone will fail, because `scripts/fetch-ffmpeg.sh` can no longer resolve the binaries they pin.

---

## Refresh after clone

Requires **Xcode 26 or later (Swift 6.2+)** — see the build floor in the top-level `README.md`.

```bash
./scripts/fetch-ffmpeg.sh
open WaxOnWaxOff.xcodeproj
```
