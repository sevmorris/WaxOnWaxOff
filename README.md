# WaxOn / WaxOff
### Two-Mode Audio Engineering Utility for macOS

<p align="center">
  <strong>Podcast Audio Prep Utility</strong>
  <br />
  <strong>Version:</strong> 2.25.0
  <br />
  <a href="https://github.com/sevmorris/WaxOnWaxOff/releases/latest/download/WaxOnWaxOff-v2.25.0.dmg"><strong>Download Latest (DMG)</strong></a>
  <br />
  <a href="https://sevmorris.github.io/WaxOnWaxOff/">App Page</a>
  ·
  <a href="https://sevmorris.github.io/WaxOnWaxOff/manual/">Manual</a>
  ·
  <a href="https://sevmorris.github.io/WaxOnWaxOff/manual/theory.html">Theory of Operation</a>
  ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

**WaxOn/WaxOff** solves a specific problem: you receive a guest recording that's quiet, uneven, or poorly leveled, and you need a consistent prep WAV before you open your session—or a finished mix normalized to your delivery spec. No import-normalize-export dance. No sending audio to a cloud service.

WaxOn **conditions** level and dynamics (high-pass, optional Loud Spots or Dynamic Leveling, optional EBU R128 gain, a fixed −1.0 peak ceiling). For plosives, clicks, and heavy noise, use a repair tool (e.g. iZotope RX) before WaxOn.

<p align="center">
  <img src="docs/images/waxon-waveform.png" width="49%" alt="WaxOn — waveform audit and signal conditioning" />
  <img src="docs/images/waxoff-complete.png" width="49%" alt="WaxOff — EBU R128 broadcast delivery" />
</p>

The app runs in two stages that map onto the two moments in podcast production where repetitive manual work otherwise lives:

- **WaxOn** runs before you edit. It conditions the raw file — high-pass filter, optional EBU R128 normalization (dynamics fully preserved), and peak control to a fixed −1.0 ceiling — a brick-wall limiter holding samples at −1.0 dBFS when Loudness Norm is on, downward-only true-peak normalization to −1.0 dBTP when off. Output is a prep-ready 24-bit WAV named to stay sortable alongside the source in Finder (e.g., `interview-44kwaxon.wav`).
- **WaxOff** runs after you bounce. It takes your finished mix to broadcast-compliant delivery — EBU R128 to target LUFS, true peak ceiling, WAV and/or MP3 output.

**Local processing:** No upload, no subscription, no audio leaving your machine. Transparent, inspectable signal chain.

**vs. iZotope RX:** Not a replacement for surgical repair — plosives, deep clicks, and spectral cleanup are still RX's job. But for the repetitive normalize → EQ → bounce work on clean-enough files, RX is overkill. WaxOn handles that stage in a single drop.

**vs. a bash script:** The two-stage model and the preset system. WaxOn presets encode your processing decisions so batches are repeatable. WaxOff presets capture your delivery spec per platform.

---

## I. WaxOn — Signal Conditioning (Prep)
*Use on raw recordings prior to non-destructive editing.*

* **High-Pass Filter:** On (80 Hz) or Off (20 Hz DC floor). DC offset always removed.
* **Loud Spots:** Optional downward-only leveling. Stretches more than a set amount (+2 to +8 LU, default +4) above the file's typical speech loudness are turned down to that line; nothing is turned up, and the rest of the file is not touched by this stage. For a solo voice or an interview with a few loud moments.
* **Dynamic Leveling:** Optional `dynaudnorm` with adjustable strength (Gentle → Aggressive) for panel/multi-voice sources with inconsistent levels.
* **Loudness Normalization:** Optional EBU R128 linear gain — integrated loudness measured once with `ebur128`, then one constant gain (dynamics fully preserved; default off). See [Theory of Operation](https://sevmorris.github.io/WaxOnWaxOff/manual/theory.html).
* **Floor Monitoring:** Estimated noise floor detection with color-coded warning badges.
* **Peak Control:** Fixed −1.0 ceiling, applied two ways. With Loudness Norm on, a brick-wall limiter holds sample peaks at −1.0 dBFS. With it off, a single downward gain brings true peak to −1.0 dBTP and nothing is limited (transparent when the source is already under ceiling).
* **Phase Rotation:** Optional 200 Hz allpass filter to reduce peak asymmetry and maximize headroom (default on).
* **Channels:** Mono (left or right channel), Stereo, or **Split L/R** — for one file holding two microphones with a different speaker on each channel. Split L/R preps each channel on its own and writes two mono files, each measured and gained independently, so a speaker who sat farther from the mic arrives at the same level.
* **Channels for One File:** Right-click a file and open **Output Channels** to write it as Stereo, Mono — Left or Mono — Right while the rest of the batch follows the settings. It applies to every selected file, and a badge marks each file that has its own choice. The choice is not saved, and Split L/R stays a setting for the whole batch.
* **Original Files:** Move originals to Trash when done, off by default. When it is on, each source goes to the Trash once all of its output files are written; a file that fails or may be damaged, or a cancelled batch, keeps its originals. Nothing is ever deleted outright.

**Output Logic:** `{name}-{44k|48k}waxon.wav` (24-bit); Split L/R writes `{name}-L-{44k|48k}waxon.wav` and `{name}-R-…`

## II. WaxOff — Broadcast Delivery
*Use on finished mixes to ensure broadcast compliance.*

* **EBU R128 Normalization:** Two passes: measure the whole file, then apply one constant gain. No compression; the limiter only acts on peaks above your ceiling.
* **True Peak Management:** Configurable ceiling (−3.0 to −0.5 dBTP).
* **Multi-Format Delivery:** 24-bit WAV, CBR MP3 (up to 192 kbps), or simultaneous output.
* **Mono Delivery:** Optional true single-channel output for mono sources (defaults to dual-mono stereo); never downmixes a stereo source.
* **Episode Metadata:** Per-file podcast name, episode title, cover art and chapter marks, written into the delivered MP3 as ID3v2.3 `TALB`, `TIT2`, `APIC` and `CHAP`/`CTOC`. Chapters take a pasted `MM:SS Title` list or an editable table. Leave it untouched and the file delivers exactly as before.

**Output Logic:** `{name}-lev{target}LUFS.[wav/mp3]` (target is e.g. `-18LUFS`)

---

## Install

Download the notarized DMG from the link above, open it, and drag **WaxOn/WaxOff** to your Applications folder.

Updates come from the app itself: it checks GitHub for a new version at launch and from **Help → Check for Updates…**. **Update and Relaunch** installs the new version over the old one. A copy that can't replace itself, such as one still running from the disk image, offers the DMG instead, which installs the same way.

Requires macOS 15.0+ on Apple Silicon. On macOS 14 (Sonoma), use [WaxOn/WaxOff 2.14.1](https://github.com/sevmorris/WaxOnWaxOff/releases/tag/v2.14.1), the last version for it.

---

## Operational Specifications
* **Waveform Audit:** Waveform preview with dB scaling, coloured by short-term loudness so the loudest stretches stand out, with clipping, dropouts and silences of 2 s or more marked on it, and a hover readout of time and loudness.
* **Spectrogram:** Switch the waveform panel to a spectrogram (⌘2 in the View menu, ⌘1 for the waveform), one lane per channel, on a log frequency scale from 20 Hz to Nyquist and coloured from −120 to 0 dBFS, with a hover readout of frequency and level. It zooms, plays and switches between source and output as the waveform does, and reads finer detail from the file as you zoom in.
* **Playback and A/B:** Play any file from the waveform (Space, click to seek, ←/→ to skip). Pinch or ⌘-scroll to zoom in, down to the single samples (⌘= / ⌘− / ⌘0 in the View menu). After processing, switch between the source and the output at the same position (S), with Match Loudness turning the louder one down so you hear the processing rather than the level.
* **Metadata Stats:** RMS, Peak, Clipped (where the file clips), Dropouts (gaps of digital silence, when there are any), Crest Factor, Integrated LUFS, Loudest (the loudest 3 s and where it starts), and Floor estimation.
* **Concurrency:** Adaptive batch processing — scales with available CPU cores.
* **Environment:** macOS 15.0+ (Sequoia) on **Apple Silicon (M-series) Macs** (arm64). Intel Macs are not supported.
* **Dependencies:** Bundled FFmpeg; no external installation required.

### Security model
The app ships with **App Sandbox disabled** so it can launch the bundled `ffmpeg` and `ffprobe` binaries via `Process()` (sandboxed apps cannot exec non-sandboxed helpers). That means the app can read and write anywhere your user account can once you grant a path through drag-and-drop or the file picker—same trust model as a typical command-line tool. Download builds from the [official releases](https://github.com/sevmorris/WaxOnWaxOff/releases) only; `release.sh` codesigns and notarizes the DMG. See `WaxOnWaxOff/WaxOnWaxOff.entitlements` for the documented rationale.

## Building from Source

Requires **Xcode 26 or later (Swift 6.2+)**. The app opts several classes out of MainActor-isolated `deinit`, which is [SE-0371](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0371-isolated-synchronous-deinit.md), implemented in Swift 6.2; Xcode 16.4 and earlier gate it behind an experimental flag and fail to compile. CI builds and tests on Xcode 26.3 and 27.3.

```bash
git clone https://github.com/sevmorris/WaxOnWaxOff.git
cd WaxOnWaxOff
open WaxOnWaxOff.xcodeproj
```

Xcode runs `scripts/fetch-ffmpeg.sh` automatically before each build, so the very first build will pull pinned `ffmpeg` and `ffprobe` (~45 MB combined) from a [GitHub release asset](https://github.com/sevmorris/WaxOnWaxOff/releases/tag/ffmpeg-deps-9.0.3-audio-arm64-r6) and verify SHA-256s. You can also run the script standalone for CI or to re-verify checksums. Those binaries are built by `scripts/build-ffmpeg.sh` in this repository — audio-only, LGPL, no GPL components. See `Vendor/README.md` for the manifest, licenses, and update instructions.

## Technical Origin
I designed the signal chain and DSP parameters. The Swift implementation was built with AI assistance. The audio processing logic — one measurement and one constant gain in both modes, and ITU-R BS.1770-compliant K-weighting — reflects deliberate choices, not defaults.

---

### Support
If WaxOn/WaxOff saves you time, [buy me a coffee](https://ko-fi.com/sevmo). Free forever either way.

### License
Copyright © 2026 Seven Morris.
Distributed under the [GNU General Public License v3.0](LICENSE).

Bundled FFmpeg binaries: see [`Vendor/README.md`](Vendor/README.md) for versions, checksums, licenses, and LGPL source directions.
