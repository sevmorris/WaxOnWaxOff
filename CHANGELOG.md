# Changelog

All notable changes to WaxOn/WaxOff are documented here. Every version below has a matching `v*` git tag. Not every version has a GitHub **release** page: `release.sh` keeps only the ten most recent, so older versions are reachable by tag but their release pages have been pruned.

## [Unreleased]

## [2.26.1] — 2026-12-29

A small change to the signal chain bar: easier-to-read knobs, and a clearer name for the one that sets Loud Spots.

**Changed**
- **The lit ticks around each knob are blue**, in both light and dark, so the setting stands apart from the orange knob. Amber still means that a stage is on, and a knob whose stage is off stays grey.
- **Loud Spots' knob is now called Threshold**, not Above Typical, which didn't say what it did. It works as before: a stretch more than that far over the typical speech level is turned down to that line. Help, the manual and the theory page use the new name.

**Developer**
- `release.sh` no longer waits for CI. It stops only when the commit's CI run has failed, or a job in an unfinished run has, and warns when CI has no result yet, or when GitHub had no runner for a job and marked the run as failed for it. It still runs the test suite itself before it builds.
- CI skips the Mac tests when the same app code has already passed on every Mac. A merge, a release's version bump, and notes or docs no longer repeat them. `scripts/ci-changes.sh` decides, and runs the tests whenever it can't tell.
- The shared-files check compares against Downlord too, the tenth app that carries them.
- A test run that hangs in CI stops after 15 minutes, as in the other apps.

## [2.26.0] — 2026-12-24

Quitting or closing the window in the middle of a batch now asks first, and saving to another drive works when macOS misreports its free space.

**Fixed**
- **Quitting or closing the window during a batch asks first.** Quitting stopped the batch without a word. Closing the window left it running where nothing could cancel it, and a file that failed was never reported. The app now asks whether to stop processing or keep going. During WaxOff's verification, when every file is already saved, quitting and closing still go ahead at once.
- **Quitting never leaves part of a file behind.** When the output folder is on another drive, quitting while a finished file was being copied there could leave a hidden, incomplete copy in the folder. The app now finishes that copy first, for up to 30 seconds.
- **Saving to another drive is no longer refused with "0 MB free".** The figure macOS gives for free space can be 0 on a volume other than the startup disk, however much is free, and both WaxOn and WaxOff then refused the batch. When it is 0, the app goes by the plain free-space figure.
- **WaxOff delivers a file whose tags are not UTF-8**, such as an accented title written in Latin-1 by older software. It failed with "ffmpeg produced no stderr", because one such byte in FFmpeg's log discarded the whole log, and the loudness reading with it.
- **Stopping WaxOff's verification clears its progress.** The toolbar could go on showing "Verifying delivered files…" after the stop.
- **An app kept on another drive can update itself.** The updater read its free space as 0 there and said there wasn't enough disk space to install the new version. It goes by the plain free-space figure when macOS gives 0 for the other one.

**Documentation**
- The manual says what happens when you quit or close the window during a batch, and where each file's processing stage shows.
- The theory page cites AES77-2023, the current Audio Engineering Society recommendation. The link to the guideline it replaces had stopped working.

## [2.25.0] — 2026-12-19

Each file in WaxOn's list can now have its own mono or stereo output, so one batch can hold a stereo room recording and mono voice tracks.

**Added**
- **Mono or stereo for each file in WaxOn.** Right-click a file and open **Output Channels** to choose Stereo, Mono — Left or Mono — Right. **Follow Settings** goes back to the Channels setting, which is what every new file uses. The choice applies to every selected file, as in ClipHack, and a file with its own choice shows a badge beside its name. Such a file is written once, even when Channels is Split L/R. The choice stays with the file in the list: it is not saved, and no preset holds or changes it. It can't be changed during a batch or once the file is processed.

**Fixed**
- The free disk space WaxOn asks for before a batch counts a mono source written in stereo at two channels. It counted one, half of what such a file needs.

**Documentation**
- The manual, the theory page, the README and the app's help describe the per-file choice.
- The manual mentions the SOURCE badge on the format line, which 2.24.0 added.
- The theory page said Dynamic Leveling's `c=0` turned channel coupling off. In FFmpeg 9.0.3, `c` is DC correction, and coupling stays on: a stereo file gets one gain for both channels. The page and a code comment now say so. The audio is unchanged.

**Developer**
- `WaxOnChannelMode` is the choice, held on `FileItem` and passed in `JobInput`. `WaxOnSettings.applying(_:)` is the one place that says what it means against the batch's settings; the processor, the disk estimate, the row's badge and playback's source channel all use it.

## [2.24.1] — 2026-12-18

A wording change in WaxOn's control bar.

**Changed**
- **Dynamic Leveling's caption says what it does:** it lifts quiet voices and lowers loud ones, for panels and Q&As. The pumping warning moves to its tooltip, which now points a solo voice to Loud Spots.

## [2.24.0] — 2026-12-18

WaxOn can now turn down only the loud spots of a recording: a laugh, a shout, a guest who leaned in. Nothing is turned up, so the pauses of a solo voice do not pump the way they can under Dynamic Leveling.

**Added**
- **Loud Spots.** WaxOn finds the typical speech level of the file, the median of its short-term loudness, and turns each stretch more than **Above Typical** over it (+2 to +8 LU, default +4) down to that line. The cut starts about a second before the stretch and ends about a second after it. Silence keeps the gain of the speech around it. The rest of the file leaves the stage sample for sample as it came in. The Console says how much was turned down and where the deepest cut is. On a 67-minute interview it turned a 20-second burst 12 LU over typical down by up to 7.8 dB, moved under six minutes of the file, and added about 7 seconds to the run.

**Changed**
- **The leveling stage has three choices: Off, Loud Spots and Dynamic.** A separate Loud Spots stage would not fit the control bar at the window's narrowest, and the two levelers are alternatives. Settings and presets saved with Dynamic Leveling on keep it.
- The free disk space WaxOn asks for before a batch allows for Loud Spots' intermediate file.

**Fixed**
- **Switching between source and output no longer moves the waveform.** The OUTPUT badge on the line under the file's name made that line a little taller, so the line and the waveform below it moved down whenever the output showed. The badge no longer changes the line's height, and the source now gets a SOURCE badge of the same width, so the text after it stays put too.

**Documentation**
- The manual, the theory page and the app's help describe Loud Spots, and point a solo voice to it rather than to Dynamic Leveling.

**Developer**
- `LoudSpotLeveler` holds the measurement parsing, the gain curve and the control signal, as pure functions with tests of their own. `AudioProcessor.levelLoudSpots` runs it between the filters and Dynamic Leveling. `WaxOnSettings` gains `loudSpotsEnabled` and `loudSpotsThreshold`, and `leveling`, which the control bar sets. `SignalChainChoiceCell` is the bar's new three-way cell. `DiskSpaceChecker`'s WaxOn multiplier is 5.

## [2.23.0] — 2026-12-12

WaxOff now applies one gain to the whole file, every time. Before, it could change the level from moment to moment in a mix with a loud peak or a wide loudness range. Such a mix can sound different from the one 2.22.2 made, most of all in a quiet opening.

**Changed**
- **WaxOff no longer compresses any mix.** It asked FFmpeg's `loudnorm` filter for one constant gain, but the filter refused when the loudness range was over 9 LU, or when the gain would have put even one peak slightly over the ceiling. It then varied the gain through the file. In one real episode it raised a quiet opening by about 7 dB and let it slide back over 35 seconds. WaxOff now applies the gain itself. The limiter takes care of the peaks, and the rest of the file is left alone. A mix that already got one constant gain comes out the same as before.
- **An uneven mix stays uneven.** The old behaviour narrowed a wide loudness range without being asked. To bring quiet and loud parts closer together, level the mix, or use WaxOn's Dynamic Leveling on the recordings.
- **The true-peak limiter holds its ceiling better.** When a peak would go past the ceiling, a second limiter at 4× oversampling follows the first. On the sharpest test sounds, the output had gone up to 0.9 dB over the ceiling; it now stays within about 0.3 dB.
- **The Console warnings say what to expect.** One appears when the loudness range is over 9 LU, and one when a peak would be more than 3 dB over the ceiling, since the output can then be quieter than the target.

**Documentation**
- The website, the manual, the theory page and the app's help describe the one gain, and no longer the cases where it did not apply.

**Developer**
- `LoudnormMeasurements` holds only measurements, with `gain(toReach:)`, `peakExcess(targetLUFS:ceiling:)` and `advice(targetLUFS:ceiling:)`. The prediction of `loudnorm`'s fallback and the check against its `normalization_type` are gone. `FFmpegFilters.truePeakLimiter` builds WaxOff's WAV limiter. `WaxOffSettings.lra` is gone; saved settings and presets that hold one still load.

## [2.22.2] — 2026-12-11

A recording that the app could not read no longer counts as a success, recordings that were cut off are caught in more formats, and loud mixes are no longer clipped on the way through. If you use **Move originals to Trash when done**, then before you empty the Trash, look in it for any original whose output is empty or shorter than you expect.

**Fixed**
- **A recording with an unfinished header gave an empty output that showed as complete.** RF64 is the version of WAV for large files, and a recorder that loses power, or a tool that writes to a pipe, can leave its size blank. FFmpeg reads nothing from such a file and reports no error, and with **Move originals to Trash when done** on, the original went to the Trash. A file that gives no audio now fails, in both modes, writes no output and keeps its original. The audio can still be in that file, so do not delete it.
- **Some recordings that were cut off still passed as whole.** 2.22.1 warns about a file that ends too early, but it missed most uncompressed `.caf` files, an occasional 16-bit or 24-bit WAV, depending on where the cut fell, some fragmented MP4s, and an AIFF that lost less than half a second. With **Move originals to Trash when done** on, the original could go to the Trash. Both modes now read the file's own header to see whether the audio it promises is there. A file that does not store its length still gives nothing to check against.
- **A complete WAV from a streaming recorder was reported as cut short.** Tools such as SoX and `arecord` leave a placeholder where the size goes when they write to a pipe, and 2.22.1 took it for a real one.
- **The filters clipped loud mixes.** The high-pass filter and phase rotation can lift the peaks of a loud, limited mix past full scale, and in a 16-bit or 24-bit file those peaks were cut flat. Both modes now run the whole chain in floating point, where the peaks survive until the gain or the limiter brings them down. An ordinary voice track comes out the same as before. The mixes this changes are those around −10 LUFS or louder with peaks near full scale; with Loudness Norm off, WaxOn's output of such a mix can be quieter than before, by 1.8 dB in one very loud test, because its true peaks now count toward the −1.0 dBTP ceiling.
- **A surround file folded to mono could come out about 10 dB too loud.** WaxOn scaled the downmix of a 16-bit or 24-bit file but not of an AAC or float one. The two now come out at the same level.
- **Help ▸ Send Feedback… opened a part of the website that no longer exists.** It is now one item with Report an Issue…, which opens a new issue on GitHub.

**Documentation**
- The manual's Damaged Files sections mention the check on the file's header, and a file that gives no audio.
- The theory page said the whole chain ran in floating point, which was not so for 16-bit and 24-bit files. It now explains how it does.

**Developer**
- `FFmpegFilters.floatInput` starts every chain that reads a source, and WaxOn's intermediates are `pcm_f32le`; `DiskSpaceChecker` allows for their size. `FFmpegFilters.downmix(to:)` sets `rematrix_maxval=1.0`, since FFmpeg scales its downmix matrix for integer audio only, and moving to float alone would have made every surround source louder. WaxOff's two passes share one definition of what comes before loudnorm. `FloatChainTests` compares integer sources with the same audio as float.
- `FFmpegRunner.renderedDuration` measures a WAV the app has rendered, and throws `ProcessingError.noAudioRead` for one with less than a millisecond of audio. Dynamic Leveling's fallback for an unknown length is gone, since the length is now always known.
- `SourceEnd` reads the chunk sizes of WAV (with RF64, BW64 and RIFX), Wave64, AIFF, CAF and fragmented MP4 files, and replaces the rule that looked for FFmpeg's "corrupt input packet" line.

## [2.22.1] — 2026-12-11

Four ways a batch could lose audio and still report success are fixed. If you have put raw `.aac` files or MP3s through Dynamic Leveling, check that the outputs are as long as the originals.

**Fixed**
- **Dynamic Leveling could cut a recording short.** A raw `.aac` file, or an MP3 that does not store its length, was trimmed to FFmpeg's estimate of its length, which can be wrong by half: a 3-minute recording came out at 94 seconds, and another with several seconds of reversed audio at the end. WaxOn now measures the audio itself. WaxOff had the same fault with chapters, and dropped marks near the end of such a file.
- **Two files whose names differ only in capital letters overwrote each other.** With one output folder, `Interview.wav` and `interview.wav` both reported success and left one output, and with **Move originals to Trash when done** on, both originals went to the Trash. The second now gets a tag in its name, as two identical names already did. Both modes had it.
- **A damaged recording was delivered short with no warning.** When a file was cut off, or had a part that could not be read, the output left that audio out and the file still showed as complete. An alert now names it, the Console says how much is missing when that can be measured, and WaxOn never moves such a file to the Trash. A raw `.aac` file, or an MP3 that does not store its length, gives nothing to compare with, so a missing part there can still go unnoticed.
- **A WAV over 4 GB had a broken header**, so Apple's audio tools read only the first part of it. That is about 4 hours of stereo at 48 kHz. Such a file is now written as RF64, the version of WAV for large files. Smaller files stay plain WAVs.

**Documentation**
- The manual has a Damaged Files section for each mode, and says which names count as the same and when a file is RF64. The theory page explains where Dynamic Leveling's trim length comes from, and RF64.

**Developer**
- `SourceIssue` decides whether a source lost audio, from the length its stream claims, the measured length of the WAV made from it, and the log of the run that read it. Errors alone do not count: an MP3 with junk after its last frame prints them and loses nothing, and a truncated MP3 prints none. `FFmpegRunner.captureLog` returns that log, with level tags. `OutputNaming.fileKey` is the case-insensitive key that `OutputAllocator` and `sourcesToTrash` compare. `FFmpegFilters.wavMuxerOptions` (`-rf64 auto`) goes on every WAV the app writes. `AudioLossTests` runs each case through the real processors, and `SourceIssueTests` covers the rules with logs taken from FFmpeg.

## [2.22.0] — 2026-12-11

The waveform panel can show a spectrogram, which zooms, plays and compares the source and the output as the waveform does.

**Added**
- **A spectrogram of the selected file.** Choose **Spectrogram** (⌘2) in the View menu, or **Waveform** (⌘1) to go back; the choice is kept between launches, for both modes. Each channel has a lane, L above R. Frequency runs up the side on a log scale from 20 Hz to the file's Nyquist frequency, labelled in Hz and kHz, and level is colour, from black at −120 dBFS through purple, red and orange to pale yellow at 0 dBFS, with a legend in the corner. It shows what a waveform cannot: mains hum and its harmonics, a whine, hiss, and the frequency where a file's bandwidth stops.
- **It works as the waveform does.** Zoom, the time ruler and the small view of the file, the playhead, a click to seek, and **S** to switch between the source and the output all work on it, and the clipping, dropout and silence marks are drawn over it. The playhead and the ▼ over the loudest stretch turn white with a dark edge over it, so they show on its black in light mode too. The hover readout gives the frequency and level under the pointer, such as `1.25 kHz  −48.0 dBFS`. Zoomed in, the app reads the stretch in view from the file for finer detail, which fills in a moment after the zoom.

**Documentation**
- The manual has a Spectrogram section in the Waveform Panel. The theory page explains the short-time Fourier transform behind it (2048-frame Hann-windowed segments, one every 1024 frames), how a long file's segments are averaged into at most 4,096 columns, the 256 log-spaced bands, the half-decibel levels from −120 to 0 dBFS, how a tone and noise read on it, the colour map, and reading the file at close zoom. The in-app Help and the README list the keys.

**Developer**
- `Spectrogram` (`Spectrogram.swift`) is kept by the analysis pass, from the same stream of samples as the stats and the waveform. `SpectrogramBuilder` feeds `SpectrogramAnalyzer` (vDSP's `fft_zrip` with a denormalised Hann window, power scaled so a sine on a bin reads its peak level), averages each column's segments with `SpectrogramColumnSum`, reduces them to `SpectrogramBands` and stores the levels as `UInt8`, column-major, for at most two channels (L and R of a file with more). `WaveformData.spectrogram` carries it. A 2-hour stereo file at 48 kHz costs 2.1 MB and about 0.7 s of analysis. `SpectrogramStretch.compute` reads a stretch from the file in 32,768-frame chunks, off the main actor and cancellable, and matches the stored columns exactly on their grid. `SpectrogramView.swift` holds the lanes, the image cache, the inferno-in-OKLab colour table, the frequency scale, the legend, the readout and the rules for when to read a stretch; `WaveformDisplay` is the View menu's choice, kept as `waveformDisplay` in `UserDefaults.app`. The two files need only `WaveformViewport`'s `TimeWindow` and `ProcessingError.analysisError`, which ClipHack has too, so it can copy them. `SpectrogramTests` covers a tone's level on and between bins, the bands, the channels, chunk-size independence, the column cap, a stretch against the stored columns, cancellation, the request rules, the colours, the image's orientation and the readout.
- `release.sh` checks, before the version bump, each commit and the push, that HEAD is still on main where the release started, and names the files of each commit it makes, so another session switching branches or staging a change in the clone during a release can no longer send its work to main. `build-ffmpeg.sh` and `parity-corpus-gen.sh` pass shellcheck 0.12: no `grep -q` or `awk '…; exit'` ends a pipe, where under `pipefail` it could fail a pipeline that had matched.

## [2.21.0] — 2026-12-10

The waveform zooms, down to the single samples, and follows playback. MP3s are encoded with LAME 4.1.

**Added**
- **Zoom the waveform.** Pinch on the trackpad, or hold ⌘ and scroll, to zoom in or out at the pointer; a two-finger double-tap zooms in, or shows the whole file again. The View menu has **Zoom In** (⌘=), **Zoom Out** (⌘−) and **Show Whole File** (⌘0), which zoom at the playhead when it is in view. At the closest zoom 10 ms fills the waveform and each sample shows, so the flat top of a clipped wave or the gap of a dropout is there to see. A two-finger swipe or a mouse's scroll wheel moves along the file. Both modes have it.
- **A time ruler and a small view of the whole file** show under a zoomed waveform. A box in the small view marks what the waveform shows: drag it, or click elsewhere in the small view, to move. The hover readout gives the time to the precision of the zoom, down to milliseconds.
- **The view follows playback**, turning a page when the playhead passes the right edge. Moving the view by hand during playback stops the following until the playhead is back in view.
- **Click CLIPPED or DROPOUTS to zoom in on the first place** as it plays. For a dropout, which plays from a second before, the view stays on the dropout until playback reaches it.

**Changed**
- **LAME 4.1.** The MP3 encoder in the bundled FFmpeg moves up from LAME 4.0. WAV output is unchanged: in a comparison of the two builds over 17 test files, every stage of both chains came out bit-identical. MP3 exports change, as LAME 4.1 intends: at a constant bitrate it no longer strengthens its noise shaping. On speech an MP3's loudness and true peak are the same as before, within 0.01 LU and 0.06 dB. On white noise, a harsher signal than any recording, the MP3 comes out 0.6 LU louder and its true peak 2.8 dB higher. The build is otherwise the same FFmpeg 9.0.3, now recipe revision r6 (`ffmpeg-deps-9.0.3-audio-arm64-r6`).
- The waveform keeps the sign of the audio: it draws each channel's lowest and highest sample, where it used to draw the peak magnitude mirrored about the centre line, so it shows which rail a clipped stretch sits on. The red bars, red lines and grey bands stay on what they mark at any zoom; zoomed in until a dropout is wider than a few points, it shows as a red line on each side of the gap with a pale red between them.

**Documentation**
- The manual has a Zoom section in the Waveform Panel, and its clipping and dropout paragraphs say a click zooms in. The theory page explains the detail the waveform draws, its coarser levels, reading samples from the file at the closest zoom, and how following works. The in-app Help and the README list the gestures and keys.

**Developer**
- `WaveformDetail` (`WaveformDetail.swift`) is a min/max pyramid kept by the analysis pass: each channel's lowest and highest sample of every 512 frames (wider for files over about 1M bins), as `Int16`, with levels each half the one below down to 256 bins. `columns(channel:start:end:count:)` reads the coarsest level with a bin per column. `WaveformData.detail` carries it. Closer than a bin, `WaveformSamples` reads the stretch in view, and half as much again on each side, from the file. `WaveformViewport` holds the visible window in seconds, so the source and its output share it, and does the zoom, pan, reveal and follow arithmetic; each mode's root view owns one and resets it when the selection changes. `WaveformZoom.swift` holds the ruler, the overview strip, the scroll and magnify monitor (scoped to the waveform's window and bounds), and the menu commands' `FocusedValue`. `WaveformZoomTests` covers the pyramid, chunk-size independence, the analyzer, sample reads, the viewport and the ruler.

## [2.20.0] — 2026-12-10

The waveform plays, and after processing it switches between the source and the output at the same moment, at matched loudness. The app also finds where a recording clips, drops out or goes silent.

**Added**
- **Play a file from the waveform.** A row above the waveform holds a play button and the time. **Space** plays and pauses, a click on the waveform moves the playhead there, and **←** and **→** move five seconds back or forward. A line on the waveform shows the position. Both modes have it.
- **Click the ▼ or the LOUDEST stat to play the loudest stretch**, the place to check a compressor.
- **Compare the source and the output at the same moment.** After processing, a **SOURCE** tag comes first in the playback row, before **OUTPUT** (or **L** and **R**, or **WAV** and **MP3**). Click it, or press **S**, to switch between the source and the output you selected last: playback carries on from the same position, and the waveform, the stats and the format line follow. When the output is one channel of the source, as WaxOn's Mono and Split L/R make, SOURCE plays that channel alone, in both speakers, and the row says which.
- **Match Loudness**, on by default, turns the louder of the two down to the quieter one's integrated loudness, so switching compares the processing rather than the level. It never turns anything up. Its caption says which side it turned down and by how much, such as `source −13.6 dB`. The setting is kept between launches.
- **Find where a recording clips.** A **CLIPPED** stat after PEAK counts the places where three or more samples in a row sit at full scale, and gives the time of the first, such as `2 @ 0:04`. Click it to play from there. Red bars along the top and bottom of the waveform mark each place, in the lane of the channel that clipped, and a red waveform icon beside the filename flags the file in the list. Runs less than half a second apart count as one place. After processing, the output shows its source's figure as **CLIPPED (src)**: the limiter keeps an output's peaks below full scale, but the distortion is still in the audio. For an output made from one channel, it counts that channel only. Both modes have it. The app only finds clipping. Repair it in an editor such as iZotope RX.
- **Find dropouts.** A **DROPOUTS** stat after CLIPPED counts the places where the audio falls to digital silence for 1 ms or more in the middle of sound, as a recorder, a USB interface or a card that missed buffers leaves, and gives the time of the first. Click it to play from a second before. A red line through the waveform marks each one, in the lane of the channel that dropped out, and the red icon in the file list covers dropouts as well as clipping. A fade, a gate's release or silence at the start or end of a file goes quiet gradually, so it does not count. The stat shows only when there are dropouts. An output shows its source's as **DROPOUTS (src)**, since processing smears a gap's edges enough to hide a short one from the output's own count.
- **See long silences.** A grey band on the waveform marks each stretch of 2 seconds or more where the file stays at least 30 LU below its integrated loudness, or below −60 LUFS: pre-roll, dead air, a track gone quiet. Point at a band to read how long it is. It is a neutral mark, not a warning, and it never trims anything: trimming would knock double-ender tracks out of sync.
- **The hover readout names what is under the pointer:** clipped, dropout, or silent for so long.

**Changed**
- **The stats wrap onto a second row** when the waveform pane is too narrow for them. They used to scroll sideways, which hid the last one, FLOOR, off the edge with nothing to show it was there.

**Documentation**
- The manual describes playback, the keys, the SOURCE tag and Match Loudness in the Waveform Panel section, and has a tip on hearing what the processing did. The theory page explains how the two files are matched: by what reaches the listener, which counts a mono file in both speakers 3 dB above its LUFS, and by the one channel an output was made from. The in-app Help and the README list the keys.
- The manual describes clipping in the Waveform Panel, the stats strip and the file list, with a tip on finding it before processing, and the theory page explains the rule the app uses.
- The manual describes dropouts and silence in the Waveform Panel, DROPOUTS in the stats strip, and the icon's dropouts in the file list, with tips on finding dropouts before processing and dead air in a delivery. The theory page explains both rules.

**Developer**
- `PlaybackController` plays the selected file through one `AVAudioEngine` with two player nodes, the source and the output, started at the same host time; switching sides ramps their volumes, so the two never drift. `PlaybackStream` reads a file from disk in half-second chunks and hands the mixer stereo: stereo as it is, mono or one extracted channel as dual mono, more than two channels as their average. `PlaybackPair` says what each side plays and how loud it is heard, and `LoudnessMatch` turns that into gains. An engine configuration change, such as unplugged headphones, stops playback.
- `AudioStats.channelLUFS` holds each channel's own gated loudness for files of two or more channels, from the same pass as the integrated figure. `OutputFile.sourceChannel` records which source channel an output was made from (`WaxOnSettings.sourceChannels`), and `FileItem.showingSource` shows the source of a processed file, through `selectedOutput`, so the waveform, the stats and the format line need no change of their own.
- The keys are `onKeyPress` handlers on each mode's root view rather than keyboard shortcuts, so a focused rotary knob keeps its arrows and Full Keyboard Access keeps Space. The file list's outline view takes ← and → in its own `keyDown` before SwiftUI sees them, so a local event monitor, scoped to its window and active only while a table there is first responder, takes them first. A key press's modifiers always include the function and numeric-pad flags for an arrow key, so the handlers test for ⌘, ⌥, ⌃ and ⇧ rather than for none.
- `PlaybackTests` covers the loudness math, the source channel, the source toggle and the analyzer's per-channel loudness, and renders the streams offline through `AVAudioEngine`'s manual rendering mode, so it needs no audio device.
- `ClipDetector` (`Clipping.swift`) follows Audacity's Find Clipping: a sample is clipped at |x| ≥ 32767/32768, a run starts at 3 clipped samples in a row and ends at 3 that are not, and runs within 0.5 s of each other are grouped into one stretch. It is fed every chunk of the analysis pass, and a chunk whose peak is below full scale costs one `vDSP_maxmgv` per channel. Its `StretchReport` is `AudioStats.clipping`: each channel's stretches, the stretches merged across channels, and the duration. `ClippingTests` covers the run rules, both rails and values past them, a run across two chunks, the grouping, the channels, which report CLIPPED shows, and the analyzer on a 16-bit file.
- `DropoutDetector` (`Dropouts.swift`) looks for runs of samples below −120 dBFS at least 1 ms long whose 0.5 ms on each side peak at −50 dBFS or more, carrying its state and the last 0.5 ms across chunks; a chunk with no sample that quiet costs one `vDSP_minmgv` per channel. `SilenceFinder` works from the BS.1770 400 ms block energies the pass already keeps, after integrated loudness is known. `StretchReport` holds what either finds, and `StretchCollector` groups runs within 0.5 s for the clip and dropout detectors alike. `AudioStats` gains `dropouts` and `silence`. `WaveformFindings` carries the three to the waveform, where `FindingMarks` draws them and the hover readout names them, and `StatsFlow` is the wrapping layout of the stats strip. `DropoutTests` covers the gap rules, fades and file edges, chunking at several sizes, grouping, channels, the silence thresholds, the analyzer on 16-bit files, and what the strip, the row icon and the readout say; `TestAudio` holds the test audio helpers both test files use.

## [2.19.0] — 2026-12-04

The bar across the bottom now draws the signal chain, stage by stage, and the rest of the window is tidied around it.

**Changed**
- **The processing controls show the signal flow.** The bar across the bottom of the window draws each stage as a box, from left to right in the order the stages process the audio, with an arrow from each stage to the next. A stage's knob is in the same box as its switch, and the box has an orange border while the stage is on, so the bar shows at a glance which stages the audio goes through. In WaxOff, Target LUFS now comes before True Peak, because loudness normalization runs before the limiter.
- **WaxOff's bar shows its whole chain.** Phase rotation, which WaxOff always applies, is now the first stage, marked ALWAYS ON instead of a switch. An Output card ends the chain and shows the files it writes, such as `WAV 24-bit · 44.1 kHz` and `MP3 160 kbps · 44.1 kHz`. Their controls stay in the settings panel, beside Sample Rate and Channels.
- **An empty window says where to drop files.** While the file list is empty, the middle of the window is a drop zone that names what the mode takes in, with an **Add Files…** button. Its border turns orange while files are dragged over the window, and a drop anywhere in the window still adds them. The file list's own empty text is now two short lines.
- **A file's format is one line under its name**, such as `WAV · 48 kHz · Mono · 24-bit · 0:30 · 1.2 Mbps`. FORMAT, SR, CH, BIT, DUR and BR were a row of six boxes above the stats, and the waveform gets the height they took. After processing, an OUTPUT badge starts the line.
- **The Console and Settings toggles sit together at the right of the toolbar.** The Console button used to float over the top-right corner of the waveform, and the Settings button had the same sliders icon as the Preset menu beside it. Each toggle's icon turns orange while its pane shows, and the Settings toggle has the standard sidebar icon.
- **Every either/or setting in the settings panel is a segmented control.** Sample Rate, WaxOn's Source Channel and WaxOff's Channels were an on/off switch between two labels, which did not say which side was on. They now work like WAV/MP3/Both and Mono/Stereo/Split L/R, and every one lines up with the panel's headings.
- **Original Files is a checkbox:** "Move originals to Trash when done", off by default as Keep was.
- **Process is an orange button** while it can start a batch.
- **The bar's labels, controls and captions line up.** The labels over the knobs sat well above the labels over the switches. Every label now shares one line, and the switches, the knob centres and the arrows share another.
- **The bar is the same height in WaxOn and WaxOff**, so the middle of the window no longer moves when you switch modes.
- **A disabled knob turns grey** as well as faint, instead of brown.
- **The divider beside the file list is a thin line** like the window's other dividers. It still drags to resize the list.
- **WaxOff's list bar shows Clear All by name**, as WaxOn's does. Its Metadata button shows only its tag icon, so the bar fits.

**Fixed**
- **The MP3 Bitrate control fits the settings panel.** "192 kbps" ran past the panel's edge. The choices now read 128, 160 and 192, with the unit in the heading.
- **WaxOff's Output caption describes the selected choice.** It always said "Both writes a WAV file and an MP3 file.", even with WAV or MP3 selected.
- **A disabled setting keeps its heading and caption readable.** The whole row used to fade, which hid the heading and the caption that says why the setting is off. Now only the control fades, and WaxOff's Channels caption says when that setting applies.
- **VoiceOver names every control in the settings panel.** Its pickers had empty labels.

**Documentation**
- The manual describes the bar's stage order, arrows and borders, and lists WaxOff's Target LUFS before True Peak, as the bar does. The manual and the README describe the Original Files checkbox and the toolbar's Console toggle. The manual describes the drop zone, the Add Files… button and the format line, and names the Settings sidebar toggle where it still said "the sliders icon". It also describes WaxOff's phase rotation stage and Output box.
- The README's and the landing page's screenshots show the new layout: the signal-chain bar, the segmented settings, the format line and the toolbar toggles, and in WaxOff the phase rotation stage and the Output card. They keep the old composition (the same window size, presets and synthesized recordings).

**Developer**
- `SignalChain.swift` holds the bar's pieces on one grid — `SignalChainBar`, `SignalChainStage`, `SignalFlowArrow` and the switch and knob cells — and both control bars are built from them. `PaneResizeHandle` replaces the two copies of the file list's drag divider, and `WindowPaneToggles` holds the two toolbar toggles for both modes. `LabeledToggleSwitch`, the switch between two labels, is gone: nothing uses it. `DropZoneView` is the empty window's drop zone, `EmptyFileListView` (was `EmptyStateView`) is the empty file list, and `FileFormatLine` with `FileInfoText` draws the format line, for both modes. `SignalChainFixedCell` draws a stage that always runs, `SignalChainSummaryCell` a stage that reports settings kept elsewhere, and `WaxOffOutputSummary` writes the Output card's lines, which `WaxOffOutputSummaryTests` covers.
- **The self-updater's disk image tests skip when hdiutil cannot mount the image**, as they already did when it could not build one. On macOS 27, hdiutil sometimes stalls while it mounts an image (once for ten minutes on a local run). On GitHub's macOS 27 runner, a mount that stalled reached its two-minute deadline, and `testACopyPastItsDeadlineFailsStagingAndCleansUp` failed, because the mount's timeout looked like the copy's timeout that the test expects.

## [2.18.0] — 2026-12-03

The waveform now shows where a recording is loudest.

**Added**
- **The waveform is coloured by loudness.** Its colour follows short-term loudness, measured over 3-second windows, against the file's own integrated loudness: blue for the quietest stretches, through violet and magenta, to red in light mode or orange and yellow in dark mode for the loudest. The scale runs from 12 LU below the file's average to 6 LU above it, and a legend in the corner of the waveform shows it. Lightness changes with loudness as well as colour, so the order reads with colour-blind vision too. A file shorter than 3 seconds keeps the plain waveform.
- **A ▼ marks the loudest stretch, and a new LOUDEST stat names it.** The stat gives that stretch's short-term loudness and where it starts, such as `−11.6 @ 0:15`: the place to check a compressor, and the time to jump to in a DAW.
- **Hover over the waveform** to read the time, the short-term loudness in LUFS, and how far that is above or below the file's average.

**Changed**
- **Each source file is read once when it loads, not twice.** Its stats and waveform now come from the same pass over the file, as they already did for output files, so the waveform appears together with the stats. A file still waiting for its turn shows the waveform's spinner until its analysis starts.
- **A file that fails analysis says "No waveform"** instead of showing a spinner that never stops.

**Documentation**
- The manual describes the loudness colours, the ▼ marker and the hover readout, adds LOUDEST to the stats it lists, and has a tip on finding the loudest stretch to set a compressor. The theory page explains how short-term loudness is measured and laid over the waveform, and which processing changes the colours. The README lists the colours and the new stat, and both screenshots are reshot to show them: WaxOn on a raw interview, WaxOff on a levelled mix, where the colours stay in the middle of the scale.

**Developer**
- `ShortTermLoudness` builds the 3-second series from the K-weighted energy of each 100 ms hop, which `AudioAnalyzer` already computed for its gating blocks and then discarded. Sources use `analyzeWithWaveform`, so `WaveformGenerator.generate` and its separate decode are gone. `LoudnessMapTests` covers the series, the mapping onto waveform buckets, the colour scale and the analyzer end to end.

## [2.17.2] — 2026-11-30

WaxOn/WaxOff now bundles FFmpeg 9.0.3, and updating works while a sheet is open.

**Changed**
- **FFmpeg 9.0.3.** The bundled FFmpeg moves up from 9.0.2 to the newest bug-fix release on its branch. What WaxOn and WaxOff write is unchanged: in a comparison of the two builds over 17 test files, every stage of both chains came out bit-identical, and MP3 exports differ only in the FFmpeg version written into their tag.

**Fixed**
- **An update finishes even with a sheet open.** If a sheet, alert or save panel was open when an update was ready to restart WaxOn/WaxOff, macOS refused to quit the old copy: the new version was already in place, but the old one kept running and never restarted. The update now quits and restarts WaxOn/WaxOff whatever is open. This takes effect from the update after this one, since the version you have now installs this one.

**Developer**
- `SelfUpdater.swift`, shared verbatim with the sibling apps, asks AppKit to quit for the relaunch and, when an open sheet is what refused, finishes the quit itself. A refusal from the app's own delegate still stands.
- **`release.sh` cleans up when a step inside a function fails.** It sets `POSIX_TRAPS` before its trap, so a failure there no longer leaves the version bump behind.

## [2.17.1] — 2026-11-13

Updating is sturdier. Most of this takes effect from the update after this one, because the version you have now installs this one.

**Changed**
- **Cancel stops an update at once.** While WaxOn/WaxOff was checking a download, Cancel waited for the check to finish.
- **A download that stalls is given up.** An update stops waiting when the download makes no progress for 30 seconds, or runs past 15 minutes, and offers the download instead. A slow connection could leave it waiting indefinitely.
- **An update stops early when the disk can't hold it.** It checks the free space as the download starts and again before the new version is unpacked, rather than failing partway.
- **A copy that can't update itself where it is says so up front.** On a drive that can't swap an app in one step, such as an exFAT or network drive, the prompt explains and offers **Download**. It used to download everything first and then fail.
- **The update prompt at launch no longer lands on work you've just started.** If you start a batch while the check at launch is still getting ready, it says nothing, and the next launch offers the update again.

**Documentation**
- **The manual and the theory page no longer describe WaxOn running a two-pass loudnorm.** WaxOn has measured once with `ebur128` and applied one constant gain since 2.9.0, but the manual's WaxOn pipeline still walked through two passes and a dynamic-mode fallback, and the theory page said "both WaxOn and WaxOff" run two passes and request `linear=true`, credited WaxOn with `LRA=20`, explained silent input through a loudnorm pass WaxOn never runs, and named loudnorm in WaxOn's stage-order rationale. The 2.9.0 correction fixed some sentences in these pages and missed these. The theory page also called WaxOn's ceiling a −1.0 dBTP true-peak ceiling in four places, including the limiter's own parameter list; with Loudness Norm on, it holds sample peaks at −1.0 dBFS, as the same page says elsewhere. A leftover comparison with the RNNoise stage, removed in 2.8.0, is gone.
- **The manual's tip for two microphones in one stereo file now recommends Split L/R**, the mode 2.10.0 added for exactly that recording, instead of Stereo.
- **The in-app Help describes WaxOn's presets**: the Preset setting, with "(Modified)" and what a preset leaves alone, and the three built-in presets. Only WaxOff's were there.
- The README and the landing page list Split L/R, and the README lists Original Files. The manual and Help show Split L/R's output names, the manual lists the `MULTI→STEREO` and `1 FILE` badges, and both say Source Channel is unavailable in Split L/R as well as Stereo. The WaxOn screenshot shows the Original Files switch.
- `audit/DOC-DRIFT-2026-11-06.md` records the review.

**Developer**
- `SelfUpdater.swift`, shared verbatim with the sibling apps, runs hdiutil and ditto with a deadline and real cancellation, and limits downloads by stall time, size and free space. All ten copies changed together.
- `release.sh` prunes no release pages unless the list of releases it must keep proves itself, and the shared-files check compares against Transcoder, the newest sibling app.

## [2.17.0] — 2026-11-01

**Added**
- **WaxOn/WaxOff updates itself.** The update prompt now offers **Update and Relaunch**. WaxOn/WaxOff downloads the new version, checks that it's a signed release, replaces itself and reopens, with no disk image to open or app to drag. This starts with the update after this one: to get this version, download it as usual.
- **An update never interrupts a batch.** If you start an update while WaxOn/WaxOff is working, it waits for the work to finish, then asks before relaunching, since a relaunch clears the results on screen.

**Changed**
- **If WaxOn/WaxOff can't update itself, it says why.** A copy running from the disk image, or one you don't have permission to change, still offers **Download**, with the reason. So does any update that fails, and the installed app is left as it was.

**Developer**
- `SelfUpdater.swift` is shared verbatim with the sibling apps and needs no update feed or new key: it relies on the Developer ID signature that release DMGs and apps already carry.

## [2.16.0] — 2026-10-23

**Added**
- **WaxOn can move the source files to the Trash.** A new **Original Files** switch in WaxOn's settings sidebar, Keep or Trash, is Keep by default. Set to Trash, WaxOn moves each source file to the Trash when the batch is complete, if it wrote all of that file's output files. A file that fails keeps its original, and so does every file in a batch that you cancel. If a source file's volume has no Trash, WaxOn leaves the file where it is and says so on the Console; it never deletes a file. A preset does not change the switch. The manual and the in-app Help describe it.

**Changed**
- **A preset no longer includes the output folder.** Choosing a preset leaves the output folder as it is, and choosing a folder does not count as a change to the preset. A preset you save or update no longer stores the folder. A custom preset saved before this change keeps the folder it stored, but the app ignores it. The manual and the in-app Help describe this change and the next.

**Fixed**
- **A change made after choosing a preset is no longer lost when you restart the app.** WaxOn and WaxOff applied the selected preset again at every launch, which replaced every setting changed since you chose it. For example, after you chose a preset and then an output folder, the next launch put the folder back to the source folder. Now the app opens with the settings you last had. When they differ from the selected preset, the Preset menu shows the preset name followed by "(Modified)". Choosing the preset again goes back to it.

## [2.15.0] — 2026-10-04

**Changed**
- **WaxOn/WaxOff now requires macOS 15 (Sequoia) or later.** It ran on macOS 14 until now. GitHub no longer offers macOS 14 to test on, so nothing could check WaxOn/WaxOff there any more. On macOS 14, use [2.14.1](https://github.com/sevmorris/WaxOnWaxOff/releases/tag/v2.14.1), the last version for it. From 2.14.1 on, the update check sees that this release needs macOS 15 and doesn't offer it.

**Developer**
- The deployment target is 15.0 in every configuration, and the README, landing page and manual say macOS 15 (Sequoia) or later.
- The manual's Updates section says what Check for Updates… does with a release that needs a newer macOS than the Mac has.

## [2.14.1] — 2026-10-04

**Changed**
- **Check for Updates won't offer a version this Mac can't run.** From this release on, every WaxOn/WaxOff release says which macOS it needs, and the update check reads it. When a newer version needs a newer macOS than this Mac has, Check for Updates… says which macOS that is instead of offering the download, and the check at launch says nothing. This is in place before any release needs macOS 15: without it, an older Mac would be offered that release, and dragging the app into Applications would replace the working copy with one that does not open.

**Developer**
- `release.sh` runs the test suite before the version bump, with the Xcode that builds the release. CI tests with Xcode 26.3, and its Xcode 27 leg is a preview. `--skip-tests` skips it for an emergency release. FFmpeg is now fetched before the tests, since the integration tests run it.
- `release.sh` reads the minimum macOS from the built app's `LSMinimumSystemVersion` and ends every release's notes with it: a "Requires macOS" line, and a `<!-- minimum-macos: … -->` marker that the update check reads and GitHub does not show.
- CI also builds and tests on GitHub's `xcode-27` runner, macOS 27 with Xcode 27.0, which is the toolchain releases are built with. The job that ran FFmpeg on `macos-14` is gone: GitHub retires that image on 2026-11-02.

## [2.14.0] — 2026-09-29

**Changed**
- **WaxOff accepts mono or stereo sources only.** A file with more than two channels now fails with an error in its row, and the rest of the batch continues. Before, WaxOff processed such a file and folded it down to stereo after the limiter, so the delivered file was far below the target loudness. The manual, the theory page and the in-app Help now give the limit.

**Fixed**
- **Cancel followed quickly by Process no longer loses the new batch.** In WaxOn and WaxOff, Process takes the place of Cancel, so a double-click on Cancel started a new batch while the cancelled one was still stopping. When the cancelled batch stopped, it reset the state of the new one: the new batch continued, but the toolbar showed Process and there was no Cancel to stop it. Now each batch changes only its own state.
- **A cancelled or failed WaxOff render no longer leaves a temporary WAV file.** FFmpeg keeps what it wrote before it stopped. That partial file, up to the size of the delivered WAV, stayed in the app's temporary folder until you quit the app. Now WaxOff deletes it.
- **WaxOff's disk-space check now counts the files that it processes at the same time.** WaxOff delivers many files at once, and each one writes its own temporary WAV. The check counted only one, so it could accept a batch that then filled the startup disk. It also counts a mono source at stereo size, because WaxOff writes a stereo temporary file for it.
- **A failed save no longer deletes the existing output file.** When a file with the same name was already there, WaxOn and WaxOff deleted it before they moved the new file into place. If the move then failed, for example on a full external disk, neither file was left. Now the new file replaces the old one in one step, and a failure leaves the old file as it was.

**Interface**
- **The "ISP (est.)" statistic is gone.** The stats panel showed it only when its inter-sample peak estimate was above the sample peak. The estimate was the midpoint of two adjacent samples, which can never be above the higher of the two, so the statistic never showed. The README, the manual and the theory page no longer list it.

**Developer**
- `release.sh` releases only from `main`. It stops unless the branch you are on and the branch it pushes to are both `main`. Before, a release from a work branch passed every check, because the pull request for that branch had green CI for the same commit.

## [2.13.1] — 2026-09-24

Nothing changes in how WaxOn/WaxOff works. This release is for anyone who builds it.

**Developer**
- **Running the tests no longer touches your settings.** The tests run inside the app, and a test run used to change the settings of whoever ran it. It saved a temporary folder as the WaxOff output folder and then deleted the WaxOff settings altogether. Every test that built a view model re-applied the selected preset and saved it back, and the launch re-saved the last mode. Now a test run starts the app with no window, and every setting a test saves goes to a scratch store in the temporary folder.
- `scripts/check-shared.sh` looks for the sibling repos beside the main checkout, so a release made from a worktree compares the shared files. Before, it compared none and still reported them in sync.

## [2.13.0] — 2026-09-24

**Changed**
- **The bundled FFmpeg is 9.0.2**, the newest line, up from 8.0.3, with **LAME 4.0**, up from 3.100. FFmpeg's 8.0 line has had no release since June, while 8.1 and 9.0 have had theirs in September, so the pin moves to the maintained newest line. WAV, FLAC, AIFF, CAF and MP3 sources process bit-identically to 2.12.5, and so did a 70-minute phone recording in M4A. The exception is AAC that FFmpeg itself wrote: 9.0 now reads the encoder delay such files record, so they decode 59 samples (1.3 ms) shorter, with loudness and true peak unchanged. MP3 exports under LAME 4.0 differ very slightly from 3.100's: decoded, the difference peaks at −66 to −72 dBFS on real recordings, far below the codec's own noise, and loudness and true peak are identical. (214 of 221 parity checks pass; the rest are the timing differences of FFmpeg-written AAC.) The source verified against FFmpeg's release signing key, the licence files are unchanged, and the build is still this project's own reproducible, LGPL, audio-only recipe, now revision r5 (`ffmpeg-deps-9.0.2-audio-arm64-r5`).

**Developer**
- `release.sh` now says when a locked screen, not a missing profile, stops notarization: the notary credentials sit in a keychain that locks with the screen.

## [2.12.5] — 2026-09-23

**Changed**
- **The bundled FFmpeg is 8.0.3**, the third point release on the 8.0 branch, up from 8.0. It carries about 500 fixes, many of them hardening the file readers every input goes through — MOV/MP4, Matroska, WAV and AAC — against overflows, out-of-bounds reads and use-after-frees on malformed files. Processing is unchanged: run through the app's actual WaxOn and WaxOff chains, the new build's output is bit-identical to the old one's (221 parity gates pass, every null residual at −inf, every loudness and true-peak delta 0.0000), and MP3 exports decode to identical audio — the file differs only in the encoder string in its ID3 tag. The source verified against FFmpeg's release signing key, the licence files are unchanged, and the build is still this repo's own reproducible, LGPL, audio-only recipe (`ffmpeg-deps-8.0.3-audio-arm64-r4`).

**Fixed**
- **The app keeps its notarization once it is out of the disk image.** Only the DMG was stapled, so the copy dragged into Applications — the only one anyone runs — carried no ticket of its own, and Gatekeeper had to ask Apple about it on first launch, which needs a working network. The app is now notarized and stapled by itself before the image is built around it, and the release checks the ticket on the copy that ships.
- **The disk image is signed.** Only the app inside it was, so `spctl` reported the download itself as having "no usable signature" even with a valid ticket stapled to it.

**Developer**
- CI runs the tests on macOS 26 as well as 15, and runs the bundled FFmpeg on macOS 14, the deployment target. Until now it only ever ran on macOS 15, which is how the r2 binaries shipped green while aborting at launch on macOS 26.7.
- `release.sh` no longer bumps the Homebrew cask, which is deprecated — the app updates itself from GitHub — and an interrupted release no longer leaves its version bump in the working tree.

## [2.12.4] — 2026-09-17

**Fixed**
- **A broken FFmpeg no longer passes itself off as a file with no audio.** Whenever the bundled ffprobe could not run — missing, unlaunchable, crashed or timed out — the file was reported as "No audio stream found — file may be misnamed or unsupported." That is how 2.11.1 through 2.12.1 described every file on macOS 26.7, where the fault was ffprobe being refused at launch; only the debug log said otherwise, and the first diagnosis went after the files. Those cases now say the bundled ffprobe failed to run, give the reason, and say the file was not checked. A file ffprobe reads and finds no audio in is reported exactly as before.

## [2.12.3] — 2026-09-17

**Fixed**
- **The installer window is back.** The 2.12.1 and 2.12.2 disk images open as a plain folder holding only the app — no background, no layout, and no Applications shortcut to drag it onto. On the Mac they were built on, the Python that runs dmgbuild crashed on its first subprocess (it had been compiled against Xcode 27's macOS 27 SDK, on macOS 26.7), and a fallback added that day built a bare image instead while still reporting a styled one. The fallback is gone. `release.sh` now tests the interpreter before building anything, fails rather than ships an image without its layout, and checks the mounted image for it.

**Developer**
- **The bundled FFmpeg is this repo's own build again, and reproducible.** 2.12.2 borrowed ClipHack's r3 build to get the `LC_UUID` load command back, along with a copy of ClipHack's manifest that named the wrong app and dropped this repo's provenance records. `ffmpeg-deps-8.0-audio-arm64-r4`, built here by `scripts/build-ffmpeg.sh`, replaces it: the recipe keeps `LC_UUID`, stays reproducible through `ZERO_AR_DATE=1`, and refuses a binary without the load command. Parity against r3 over the WaxOn and WaxOff chains: 221 gates pass, every null residual at −inf. `Vendor/ffmpeg-manifest.env` has its own text back and lists every earlier pin that older tags still need.
- **`release.sh` can no longer publish half a release.** It checked only this clone's tags, so a version already tagged on GitHub passed, was built, notarized and pushed to `main`, and only then had its tag refused — which is how a second "Bump version to 2.12.1" reached `main` with nothing tagging it. It now fetches the remote's tags first, stops when a local tag disagrees with one or the remote branch has commits this one lacks, and pushes the branch and the tag in one atomic push. It also checks the notarytool profile up front (`notarytool`, or `NOTARY_PROFILE`), and builds for `generic/platform=macOS`.
- Builds with Xcode 27 without warnings. Swift 6.4 flags main-actor code reached from `DeliveryProcessor` and from the chapter table's nonisolated helpers, and `Chapter`, `ChapterParser` and `ChapterMetadataFile` are now `nonisolated`.

## [2.12.2] — 2026-09-16

**Fixed**
- **FFmpeg runs on macOS 26.7 again.** 2.11.1 through 2.12.1 bundled `ffmpeg` and `ffprobe` built without an `LC_UUID` load command — that is what made the r2 build reproducible — and dyld on macOS 26.7 refuses to load an executable without one, so neither WaxOn nor WaxOff could process anything there. This release bundles binaries with the load command, borrowed from ClipHack's `ffmpeg-deps-8.0-audio-arm64-r3`.

## [2.12.1] — 2026-09-16

**Changed**
- **A bundled tool that is not executable is no longer run in place.** WaxOn/WaxOff checked only that `ffmpeg` and `ffprobe` existed inside the app. It now requires them to be executable too, and otherwise runs a copy from its temporary folder with the permission set.
- `release.sh` refuses a version that sorts below the highest tag, which would leave GitHub serving an older build as "latest". `ALLOW_DOWNGRADE=1` overrides it.

**Documentation**
- Both screenshots are reshot for the 2.12.0 interface.
- The README and the landing page described a WaxOn that stopped existing in 2.9.0. Both called its loudness normalization two-pass — it has measured once with `ebur128` since that release — and both quoted a single −1.0 dBTP true-peak ceiling for a stage that holds sample peaks at −1.0 dBFS when Loudness Norm is on and only reaches a true-peak target, by attenuation and without limiting, when it is off. The README also credited WaxOn with 2× oversampled limiting, which is WaxOff's. The 2.9.0 correction reached the manual, the theory page and the in-app Help and never these two files; the wording now follows the theory page, which was right all along. One sentence in the theory page that still called both modes two-pass is corrected with them.
- The README and the landing page now list episode metadata among WaxOff's features. It shipped in 2.12.0 as the release's headline and was documented only in the manual and Help, so the two documents a new reader sees first did not mention it.

## [2.12.0] — 2026-08-25

**Fixed**
- **Adding a folder no longer reports an error over a file nobody meant to add.** A folder holding anything besides audio — a `readme.txt`, a session file, a cover image — raised a modal titled "Error" reading "1 file skipped — unsupported format", even when every audio file in it had loaded. Skipping the stray file is the correct outcome rather than a failure, and a modal in front of it interrupts a success, so the count now goes to the console. The alert is kept for the add that genuinely needs one: when nothing loaded at all, the file list simply looks unchanged, and without an alert the add appears to have silently done nothing. The same in both WaxOn and WaxOff, and on every route in — a drop, the File menu, and the `+` button — because all three arrive at the one entry point.

**Interface**
- Managing the file list moved out of the toolbar and into a bar pinned under the list itself, which is where macOS puts this kind of control — the `+`/`−` strip beneath a table in System Settings, Mail's rule list, Xcode's scheme editor. The toolbar was mixing two unrelated things: Process, the mode switcher and the preset picker act on the whole document, while Remove, Clear and Metadata act on whichever row happens to be selected. The bar holds `+`, `−`, **Metadata** (WaxOff only) and **Clear All**; the toolbar keeps Process/Cancel, the mode switcher, the preset picker, the verification readout and the settings toggle. Every enablement rule is unchanged, including the ⌘⌥⌫ shortcut on Clear All, and WaxOn gets no Metadata button because podcast metadata is a WaxOff concept
- The `+` button is new. 2.7.0 put adding files on the menu bar, which closed the hole where a keyboard-only user could not load anything at all; this puts it where someone is already looking. The file list is the thing you are working with, and the empty state tells you to drag onto the window — so the affordance for filling it belongs against the list, not two levels into a menu whose other entries are about documents. `+` opens a standard open panel that takes exactly what a drop takes: several files at once, any of the eleven supported formats, and folders, which are expanded and filtered the same way a dropped folder is. It stays available while a batch is running, because dropping files mid-batch always was — refusing at the button what the drop still accepts would be the inconsistency, not the safeguard
- The list pane is resizable from 150 to 600 pt and four titled buttons do not fit at the narrow end, so the bar drops its titles and shows icons alone when the width demands it. That is decided by measurement rather than by a hard-coded breakpoint, which would have been a guess about font metrics that goes stale the first time any of them changes. Every button carries a real accessibility label rather than relying on its title or on its tooltip: a tooltip becomes VoiceOver's *hint*, which is spoken only if the user has left "Speak hints automatically" on, so an icon-only button described only by `.help()` is an unlabeled button for anyone who has turned that off
- WaxOff writes per-episode podcast metadata into the MP3s it delivers. A **Metadata** button — available when exactly one file is selected, and not while a batch is delivering, though it returns for the verification tail where the files are already on disk — opens a sheet for that file with four fields: Podcast Name, Episode Title, Artwork and Chapters, written as ID3v2.3 `TALB`, `TIT2`, `APIC` and `CHAP`/`CTOC`. Until now the only tag WaxOff set was the title, taken from the delivered filename; everything else an episode carries in the file had to be added afterwards by a second tool, on a file WaxOff had just finished writing. The metadata is per file rather than part of a preset or the Settings sidebar — none of it is a processing setting, and a preset that carried one episode's chapters into the next would be worse than having no preset. Leaving Episode Title empty keeps what WaxOff has always done and tags the output filename stem, so a file nobody tags delivers exactly as it did before
- Chapters have two editing surfaces: a table first, one row per chapter — change a time, retitle a chapter, remove a row, add a row — and below it a paste box taking `MM:SS Title` or `HH:MM:SS Title`, one per line. Show notes are where chapter marks come from and they arrive as text, so pasting is how a list usually starts; but a paste box on its own means retyping a whole line to fix one timestamp, and the list is what a returning episode comes back to. The two stay in sync in both directions. Times must increase, no chapter may sit at or past the end of the audio, and every chapter needs a title. An error names the line at fault and Save is unavailable while it shows, because saving there would commit the last chapters that parsed rather than the ones on screen
- Artwork takes a PNG or JPEG, dragged onto the artwork well or picked with `Choose…`, and the sheet reports the pixel size, noting an image that is not square or that falls outside Apple Podcasts' 1400–3000 px range. Those are notes, not refusals — the file still delivers. A dropped file that is not a single PNG or JPEG is refused with the reason shown next to the well, and the check reads the file's own header rather than its extension, so something renamed to `.png` is caught at the drop instead of failing the encode much later
- A tag badge appears on the row of any file carrying metadata, with a tooltip listing what it has. It stays visible after delivery, which is the moment a batch is most worth scanning to confirm every episode was tagged
- Metadata applies to MP3 output only, and the sheet says so when the output mode writes no MP3. Anything that cannot be written degrades rather than failing the delivery, with a console line recording it: artwork that is missing, unreadable or a directory is skipped, chapters starting past the end of the audio are dropped, and chapters are skipped altogether when the file's length cannot be determined or when the chapter file cannot be written to the temp directory. Losing a whole delivery over cover art is the wrong trade
- Episode descriptions are deliberately not written, and no field offers to — this is a limitation rather than an oversight. FFmpeg's MP3 muxer maps `description`, `comment` and `podcast_desc` alike to `TXXX` user-defined frames, and neither `TDES` nor `COMM` is reachable through its metadata interface; that was checked against the bundled binary rather than assumed. A description field would therefore embed the text in a frame most players ignore while appearing to have done the job, which is worse than not offering one. The RSS feed is what podcast apps read episode descriptions from, and it remains the authoritative source

- The chapter paste box is never rewritten while its text does not parse. Editing one line's time past the next line's makes the whole list out of order, which is the ordinary way to retype a chapter time — and while that error showed, touching any control in the table replaced the text with the last list that parsed. The typed time went, the error cleared, and the sheet looked as though the edit had worked; the delivered file kept the old time. The text now stays until you fix it or clear it, and the table is read-only while it is broken, so there is one thing to correct in the one place that can be wrong

**Documentation**
- The manual and the in-app Help document the metadata sheet: the procedure for tagging an episode, the four fields and the ID3 frame each one writes, the chapter format and its rules, the Apple Podcasts artwork sizes as guidance, what happens when part of the metadata cannot be written, and why there is no description field

**Developer**
- The File menu and the file list's `+` button had each built their own open panel. They now share one, so the two routes into the same queue cannot offer different filters or different wording — the menu's panel picks up the `UTType.isDeclared` guard, without which an extension the system has no declaration for would be invisible in the picker while drag-and-drop still accepted it.

## [2.11.1] — 2026-08-23

**Fixed**
- **WaxOff's console reported the wrong gain figure.** The delivery log's Δ line read loudnorm's `target_offset` — a residual correction that stays near zero however far the source sits from the target — so it printed nonsense like "Δ -0.0 dB applied  |  -23.1 LUFS → -16 LUFS" on a real 7.1 dB move. It now reports the gain the target implies, which is what WaxOn has always shown. The verbose `offset:` line still prints `target_offset`, where that is the right number.
- **The large-gain warning could never appear.** "Large gain change — verify the source level and output before delivery" is meant to flag a source more than 12 dB from target, but it tested the same near-zero residual, so no file could trip it. A badly mis-leveled recording now raises it as intended.

**Developer**
- **The bundled FFmpeg is now reproducible, and repinned.** `scripts/build-ffmpeg.sh` pinned its working directory and passed `-Wl,-no_uuid`, so two runs on the same toolchain produce byte-identical binaries and the checksums in `Vendor/ffmpeg-manifest.env` can be verified rather than taken on trust — previously the published recipe produced a binary that did not match its own published checksums. Repinned to `ffmpeg-deps-8.0-audio-arm64-r2`. No change to delivered audio: parity against the old binaries over the full corpus was 221 gates passed, 0 failed, with null residuals at `-inf` and every LUFS and true-peak delta 0.0000.

## [2.11.0] — 2026-08-20

**Fixed**
- **A row now shows every file its job wrote.** Split L/R renders two files, and WaxOff's Both format renders a WAV and an MP3, but a row could only hold one of them — so the right channel and the MP3 existed on disk and in the console with no representation in the list. Both are now first-class: when a job writes more than one file, small tags above the waveform (**L** / **R**, or **WAV** / **MP3**) switch the panel between them, each with its own waveform, stats and file info. Reveal in Finder selects every output rather than just the first, and the row's status line names them all. Outputs after the first are measured the first time you look at them, so a split render costs no extra analysis unless you use it.

**Interface**
- **A styled installer window.** The disk image now opens to a laid-out window with the app, an arrow, and the Applications folder, instead of a bare list of two icons.

**Developer**
- The ffmpeg process machinery — watchdog, capture, cancellation, and telling a crash from a cancel — is now a single file shared verbatim with the sibling app repos rather than a copy in each. That code's drift had already cost something: hardening that landed here never reached ClipHack, leaving two latent crashes there for months. `release.sh` now refuses to publish when a shared file has diverged from its siblings.
- The DMG tooling is likewise byte-identical across repos; everything that had made the copies differ was a comment or a default argument.

## [2.10.0] — 2026-08-20

**Features**
- **Split L/R — per-speaker files from a two-microphone recording.** Field recorders and two-input interfaces routinely put one speaker on the left channel and another on the right. That file is not a stereo image; it is two mono takes sharing a container. Channels gains a third mode that treats it that way: WaxOn runs the whole pipeline once per channel and writes two mono files, tagged `-L-` and `-R-`. Each channel is measured and gained **independently**, which is the point of the mode — two people rarely sit the same distance from their microphones, and a shared gain would carry that imbalance into the edit. Previously the only way to do this was to run the file twice with Source Channel flipped, which produced the same output name both times and silently overwrote the first result unless you renamed in between. Split L/R needs a two-channel source; a mono or multichannel file falls back to a single mono file and says so, and the file list flags both cases before the batch runs.

**Interface**
- **Larger text throughout the settings panels and control bars.** Section labels, values, stat readouts and help text were all set small enough to be hard to read at a normal viewing distance, in panels with room to spare. Every size grew, and they now live in one place rather than as magic numbers duplicated across six view files — which is how they had drifted apart.
- **The Channels caption explains only the mode you have selected**, rather than all of them at once. The control already names the options; the caption only has to say what the selected one does.
- **The Loudness Norm caption says what the control does for you** — "consistent levels across files" — matching its neighbours, instead of describing its internals.
- **A knob dims when its toggle is off.** The Strength knob rendered at full colour whenever Dynamic Leveling was off, so a slot in the middle of the control bar looked live while doing nothing. Its label and value already faded; the knob now does too.
- The Loudness Norm tooltip no longer describes a two-pass analysis that WaxOn stopped performing in 2.9.0.

## [2.9.0] — 2026-08-19

**Performance & Core Processing**
- **Edit Prep is about three times faster.** WaxOn ran FFmpeg's two-pass `loudnorm` to compute what its own settings had already reduced to a single constant gain — it asked for linear mode, which by definition applies one gain and nothing dynamic. WaxOn now measures integrated loudness once with `ebur128` and applies that gain directly. On a ten-minute source the Edit Prep run drops from 8.99 s to 2.80 s, with the analysis stage alone falling from 7.14 s to 1.59 s.
- **Loudness accuracy improved rather than degraded.** Across quiet, normal, hot, speech-like and transient-heavy sources rendered to −30 LUFS, the largest miss was 0.23 LU with the old two-pass path and 0.00 LU with the new one. `loudnorm` gives up loudness accuracy when it pulls gain back to respect its soft true-peak target; applying the full gain and letting the limiter handle peaks lands closer to target, and on transient material it produced a lower true peak as well.
- **Silence is handled explicitly.** Where `loudnorm` reported `-inf` for silent input, `ebur128` floors at exactly −70 LUFS — the ITU-R BS.1770 absolute gate. WaxOn treats that floor as "nothing to measure" and passes the audio through ungained, rather than boosting silence by 40 dB.

**Documentation**
- WaxOn's −1.0 ceiling is now described accurately. With Loudness Norm on it is a brick-wall limiter holding **sample** peaks at −1.0 dBFS, not a true-peak limiter — 2.8.0 removed the 2× oversampling that made it true-peak accurate. Measured on an fs/4 inter-sample-peak tone: in at +0.41 dBTP, out at −0.14 dBTP, because the limiter never engaged while sample peaks sat 3 dB below the threshold. With Loudness Norm off the route is genuinely true-peak: WaxOn measures true peak and applies one downward gain to −1.0 dBTP. The asymmetry is deliberate for an ingest stage, and WaxOff enforces the strict oversampled true-peak ceiling at delivery.
- The manual, the theory document and the in-app Help no longer describe WaxOn as running a two-pass `loudnorm`, and the manual's limiter description no longer walks through the 2× upsampling that 2.8.0 removed.
- Remaining RNNoise references are gone from the manual and the vendor notes, which still claimed WaxOn ran it during analysis and documented a bundled model file that no longer ships. The `arnndn` BSD-2-Clause attribution is deliberately kept: the filter is still compiled into the bundled FFmpeg binary, so the notice obligation outlives the app's use of it.

**Developer**
- The test suite builds and runs again. A cleanup in 2.8.0 removed the test bundle's product reference and the XCTest framework entry from the project file alongside the RNNoise wiring, leaving dangling references that made the whole suite unbuildable. The app target was unaffected, so 2.8.0 built, notarized and shipped without the breakage surfacing — `release.sh` does not run tests, and the red CI it produced was overridden.
- Two scalar reference DSP engines and the hidden `WaxPerfLog` instrumentation are out of the shipping app. The engines were roughly 330 lines of duplicated DSP compiled into the binary purely so tests could diff the vectorized versions against them; the instrumentation existed for performance audits, not for users.

## [2.8.0] — 2026-08-19

**Performance & Core Processing**
- **Concurrency Scaling:** WaxOn batches now scale up to `cores - 1` parallel jobs (matching WaxOff's delivery model). The previous half-the-cores cap artificially limited throughput on deep queues.
- **Edit Prep Path Speedup:** WaxOn's EBU R128 Loudness Normalization no longer uses an RNNoise pass for measurement. Raw audio is passed directly to the EBU R128 analysis, bypassing model loading and complex filter graphs for a significant speed boost.
- **Limiter Simplification:** WaxOn now uses a standard sample-rate peak limiter instead of a 2x oversampled limiter. Edit prep does not require delivery-grade true-peak compliance, and dropping the oversampling saves nearly 10 seconds per 10 minutes of audio.
- **Default Path Optimization:** WaxOn's default "loudnorm off" path now measures true peak using a lightweight `ebur128` pass rather than a heavy `loudnorm` analysis pass.

## [2.7.0] — 2026-08-10

**Interface**
- You can add files from the menu bar. File ▸ Add Files or Folder…, or ⌘O. Until now dragging was the only way to get audio into the app: there was no button, no menu item, and ⌘O did nothing — so a keyboard-only user could not load anything at all. The panel takes files or a folder, and a folder chosen here is scanned exactly as a folder dropped on the window is, because both go through the same code
- WaxOn explains when to use Stereo, at the control rather than in the manual. The Channels toggle offered Mono and Stereo as equal options and said nothing about which applies, so Stereo read as the more faithful choice and a single-voice recording landed in a two-channel file for no benefit. The reasoning was already correct in the manual, three screens away; two sentences of it now sit under the toggle
- WaxOn's two channel controls no longer differ by one letter. CHANNELS (Mono/Stereo) and CHANNEL (Left/Right) rendered directly above one another, with the second enabled only when the first is Mono. The second is now SOURCE CHANNEL, which is what it selects

**Fixed**
- The file list cannot be edited while a batch is delivering. Disabling the toolbar's Remove and Clear covered one route and left three — swipe-to-delete and the Delete key, in both modes — so pressing Delete mid-batch removed rows the delivery was still writing to. The guard now sits in the view models, where every route reaches it. Reordering is still allowed: it removes nothing, and the batch matches its rows by identity rather than position
- WaxOff shows why a file failed. It was handed the reason and displayed a fixed "see Console" string instead, so the row said less than it knew. WaxOn has always shown the reason
- Four error alerts no longer send you to a "Console tab" that does not exist. The console is a toggle at the top right of the waveform area, and the alerts now say so
- WaxOff lists the formats it accepts when it skips a file, as WaxOn does
- The caption under WaxOff's output picker described the Channels control two rows below it, which already carries that explanation itself
- The Save Preset sheet accepts Return
- Console text can be selected and copied — it is where every processing error now points
- Tooltips showing the full path on truncated filenames and output folders, present in WaxOn and missing in WaxOff, are in both

**Accessibility**
- The settings and console toggles in both modes have accessibility labels. They are icon-only buttons, and a tooltip is not read as a name
- The knob no longer claims to be a button. It is adjustable, and reported itself with a trait that says otherwise

**Documentation**
- The Homebrew install is documented in the README, the app page, and the manual. `brew install --cask sevmorris/tap/waxonwaxoff`
- The manual documents the WaxOff verification pass — what it is, why every row reads Complete while it runs, and what Stop verifying stops

**Developer**
- `release.sh` bumps the Homebrew cask when it publishes

## [2.6.1] — 2026-08-10

Fixes and documentation. No audio processing changed — nothing in the signal chain, the filter graphs, or the delivered files is different from 2.6.0.

**Fixed**
- WaxOff no longer starts a second delivery if you press Process twice while it switches batches. Starting a batch during the verification tail cancels the outstanding one and restarts once it has unwound, and in between the app looked idle: Process was enabled and nothing said otherwise. A second press there began a batch that the outstanding one's cleanup then orphaned — it kept rendering to disk with no progress shown, no working Cancel, and a further press able to start yet another batch over the same output paths. The toolbar now reads "Starting next batch…" during that gap and refuses the second press
- The toolbar no longer looks stuck after the first batch you ever process. Both modes waited for the completion notification before clearing their running state, and on a Mac that has not yet answered the notification permission prompt that wait does not end until you answer it. A finished delivery sat behind a system prompt that is easy not to connect to the app. Nothing waits for the notification now
- Clear and Remove are unavailable while a batch is delivering. Both stayed live mid-run, and a batch works from the file list as it stood when you pressed Process — so clearing it stopped nothing. Files kept landing on disk while the rows tracking them disappeared. Both stay available during verification, where the files are already written

**Documentation**
- The manual and in-app Help document the verification pass: what it is, why every row reads Complete while it runs, what Stop verifying stops, and that the next batch can start during it. 2.6.0 shipped the behaviour with nothing describing it
- `Vendor/README.md` no longer contradicts itself about the withdrawn FFmpeg binaries. A rule near the top said not to delete the `ffmpeg-deps-*` releases, on the grounds that older ones remain the corresponding artifact for older app versions — while a later section records that one was deliberately removed for the opposite reason. The rule now names the release it protects, and the withdrawn tag is marked as not to be restored
- "Why Two Passes?" is converted to Simplified Technical English. It was the one paragraph the 2.5.1 conversion missed

**Developer**
- The WaxOff toolbar no longer works out its own state. It walked the same flags the view model already tracked, so "Process appears exactly when a batch can start" held only because two pieces of code happened to agree — and it had already drifted, with `canStartNewBatch` reading true during a restart while `process()` refused. A named state decides now, and tests pin the correspondence
- CI lints the shell scripts. `shellcheck` runs over `scripts/*.sh` at full strictness, and `release.sh` gets `zsh -n` — `shellcheck` cannot parse it at all, so the script that publishes releases, deletes GitHub resources and rewrites docs was the one file nothing checked
- CI runs on pull requests whatever their base branch. A PR based on anything but `main` triggered no workflow, so a stacked PR could reach ready-for-review having never been built
- `dev/deferred.md` no longer lists four issues as open that had all been closed

## [2.6.0] — 2026-08-10

**Interface**
- WaxOff shows a distinct state while it verifies delivered files. Verification runs after every row already reads Complete, and the toolbar used to keep showing a red Cancel for the whole of it — offering to abort work that was already written to disk. There is now a "Verifying delivered files… N done" readout with a Cancel scoped to what it actually stops: the remaining verification passes, not the delivery
- You can start a new WaxOff batch while the previous one is still verifying. Verification is advisory re-measurement of files already on disk, so there is no reason to wait it out — on a batch of hour-long files that was over a minute of nothing to do. Process is now available during that window and starting a batch ends the outstanding verification. It stays unavailable while a batch is genuinely still delivering, where a restart would abandon renders in progress

**Diagnostics**
- WaxOn reports which normalization `loudnorm` applied — linear or dynamic — in the Console at Verbose, matching what WaxOff gained in 2.5.0. WaxOn's wider `LRA=20` makes the dynamic fallback far less likely, but "less likely" is not "never", and the console now says which one your file got. Both modes also log when that outcome disagrees with what the pass-1 measurements predicted

**Licensing**
- The FFmpeg binaries bundled through v2.3.0 have been withdrawn from distribution. They came from a third-party static build made with `--enable-gpl`, and the exact Corresponding Source for it could not be obtained, so the GPL obligations attached to distributing it could not be met. The `ffmpeg-deps-8.0-arm64` binaries and the app DMGs for v2.2.1 through v2.3.0 have been removed. Copies already distributed keep the rights the GPL granted at the time; this ends further distribution, which is the part this project controls. Current builds are unaffected — they use the audio-only LGPL FFmpeg introduced in 2.4.0. See `Vendor/README.md`

**Documentation**
- The platform loudness targets in the Theory of Operation are corrected and sourced. Every figure now cites the platform's own documentation or the governing specification, and the undated "approximate as of early 2026" hedge is gone. Buzzsprout's target was listed as a single figure when it is two (−19 LUFS mono, −16 LUFS stereo); Apple's −16 LKFS is an authoring recommendation rather than playback normalization; Spotify's −14 LUFS is its music figure and it publishes none for podcasts; and YouTube publishes no loudness target at all, so the widely-quoted −14 LUFS is marked as unconfirmed rather than repeated. The AES citation now points at TD1008 (2021) instead of the superseded TD1004

**Developer**
- `release.sh` reverts the version bump on any failure, not only on a failed notarization. A dozen other exits — a build error, an expired certificate, a stapling failure one line below the branch that did revert — left the bump stranded in the working tree, which then blocked the next run on the dirty-tree preflight
- `release.sh` reverts the README, manual and landing-page rewrites the same way. They were rewritten in place twenty lines before being committed, and nothing restored them if anything in between failed
- Pruning old releases no longer deletes their git tags. It removed the release page, its assets and the tag, so a pruned version became unbuildable from a clean clone and unreachable from its own changelog entry — while `CHANGELOG.md` said older versions stay reachable by tag. The tag now survives; only the release page is pruned
- The duplicated desktop-fallback alert is factored into one definition shared by both modes

## [2.5.1] — 2026-07-31

Documentation and interface text only. No audio processing changed and no app behaviour changed — every edit in this release is text the app or the manual displays.

**Documentation**
- The manual (`docs/manual/index.html`) is rewritten in ASD-STE100 Simplified Technical English: short sentences, simple present, active voice, and one approved word for each meaning. Procedures, reference sections, and both processing pipelines are converted. Passages that explain *why* the app behaves as it does are deliberately kept as prose — Simplified Technical English states a mechanism well and carries an argument badly. The Theory of Operation (`docs/manual/theory.html`) is unchanged for the same reason
- Long reference entries that would have crowded a settings table now sit in a short subsection below it, and the table cell points to it

**Interface**
- The in-app Help is rewritten in Simplified Technical English, matching the manual
- Error messages and inline interface text are rewritten in Simplified Technical English. Two hedges are kept deliberately: the **Already Processed?** and **Already Delivered?** warnings still say a file *appears* to have been processed and that processing it again *may* degrade it, because that check reads filenames and can be wrong

## [2.5.0] — 2026-07-30

**Diagnostics**
- WaxOff and WaxOn now warn when `loudnorm` falls back to dynamic normalization. `linear=true` is a request FFmpeg may refuse; when it refuses, the file lands under its target with its loudness range compressed — which is exactly what linear mode exists to prevent. 2.4.0 documented that this can happen but gave no way to tell whether it happened to your file. The pass-1 measurements are now checked against FFmpeg's own condition before pass 2 runs, and the console names which one failed: loudness range above the target, or insufficient true-peak headroom. Detection only — no audio is changed
- WaxOn warns and badges when a source with more than two channels is downmixed to stereo. A 5.1 or 7.1 source under Channels = Stereo is folded to two channels by FFmpeg's default matrix; the mono path already announced the equivalent conversion, and the stereo path was silent. The file list now shows a `MULTI→STEREO` badge alongside the existing `MULTI→MONO` and `STEREO→MONO` badges

**Correctness**
- WaxOff MP3-only deliveries get a clean ID3 title. In MP3-only mode the encoder read the title from an internal temp filename, leaving a fragment like `episode-lev-18LUFS.1a2b3c4d` in the tag — which then travelled into the podcast feed and every player. The title now comes from the delivered filename in both output modes. Both mode was never affected

**Interface**
- WaxOff shows each file's processing stage on its own row. Delivery runs several files at once, and a single shared readout displayed whichever file reported last, attributed to none of them. Each row now reads its own stage — "Analyzing loudness…", "Normalizing…", "Encoding MP3…" — and clears when that file finishes
- WaxOff shows verification progress in the toolbar. Output verification runs after files are written, so rows read Complete while work continues; on hour-long files that gap is over a minute. The toolbar now reads "Verifying delivered files… N done" next to Cancel, and no longer leaves a stale "Encoding MP3…" on screen after the encode has finished

**Robustness**
- Corrected the WaxOn disk-space reservation. The pre-flight check reserved temp space for five intermediate files per concurrent job; only four have existed since 2.2.0 removed one. On a nearly-full disk it could block a batch that would have fit

**Documentation**
- The manual documents WaxOff metadata handling: source metadata is carried through, and the title tag is replaced with the delivered filename
- The build floor is stated in the README and `Vendor/README.md` — Xcode 26 or later (Swift 6.2+). A fresh clone opened with an older Xcode fails to compile, and nothing said so
- Corrected the bug-tracking and version-mapping claims, resolved a stats-timing claim that could not be supported from the source, and removed an unreferenced image and anchor

**Developer**
- CI runs green again. It had been red since 2026-07-09 and through two releases: the Xcode pin was 16.4, which ships Swift 6.1, while the code requires Swift 6.2 for `nonisolated deinit`. Pinned to Xcode 26.3 — the toolchain `release.sh` builds from — so CI now compiles against the same SDK that ships
- `release.sh` refuses to release from a commit CI has not proven green, with `--allow-red-ci` to override
- The build is warning-free, 188 → 0 across both targets. The test target did not set `SWIFT_DEFAULT_ACTOR_ISOLATION`, so every cross-target access reported an isolation warning that Swift 6 language mode would make an error
- `actions/checkout` bumped to v5, off the deprecated Node 20 runtime

**Structural**
- Restored twelve missing `v*` tags for 2.0.0 through 2.2.0, and added the `[2.1.0]` entry this file never carried
- Internal working files moved out of the published Pages root; `docs/` now holds only user-facing material
- Removed dead code: unreachable error cases, unused computed properties, unused imports, and an inert `sed` rule in `release.sh`

## [2.4.0] — 2026-07-23

**Bundled FFmpeg**
- Bundled FFmpeg replaced — output verified bit-identical at identical settings. The app now ships an audio-only build of FFmpeg 8.0 produced from a recipe committed to this repository (`scripts/build-ffmpeg.sh`) instead of a third-party GPL binary. Parity was checked over a 17-fixture corpus: every WaxOn and WaxOff output matched the previous binary byte for byte
- The DMG is ~25 MB, down from ~51 MB. The bundled `ffmpeg` and `ffprobe` binaries a developer fetches while building are ~44 MB combined, down from ~103 MB. Both shrank because the video and image encoders are gone, and nothing in WaxOn or WaxOff used them
- No GPL-licensed components remain: x264, x265 and libvidstab are not compiled in. FFmpeg core is LGPL-2.1-or-later, LAME (MP3 encoding) is LGPL-2.0-or-later, and the `arnndn` filter is BSD-2-Clause. Complete source directions are in `Vendor/README.md` and on the release pages
- Build reproducibility: the recipe compiles with `-ffp-contract=off`. Without it the compiler is free to fuse multiply-add operations, and inside the recursive filters that difference accumulates — output would depend on the toolchain rather than on the source
- The build refuses to ship a binary that links anything outside the system: `--disable-autodetect` plus a hard `otool -L` check. An earlier build silently picked up a Homebrew library and failed to launch on machines without it

**Documentation**
- Documentation audit across the manual, theory doc, in-app Help, and README — a full claim-by-claim pass against the implementation raised 31 findings. 26 documentation corrections ship here; 1 is held pending [#4](https://github.com/sevmorris/WaxOnWaxOff/issues/4) (documenting the current behavior would publish a claim the code doesn't honor); 4 are code defects rather than doc errors, filed as [#2](https://github.com/sevmorris/WaxOnWaxOff/issues/2), [#3](https://github.com/sevmorris/WaxOnWaxOff/issues/3), [#4](https://github.com/sevmorris/WaxOnWaxOff/issues/4) and [#11](https://github.com/sevmorris/WaxOnWaxOff/issues/11)
- Corrected the `linear=true` claim in fourteen places. The docs stated that WaxOn and WaxOff never apply dynamic normalization; in fact `linear=true` is a request FFmpeg may refuse, and when it does, the filter falls back to dynamic normalization silently. The theory doc now carries a dedicated explanation of when that happens and what it looks like
- Known gap, deliberately shipped: the app still gives no in-app signal when the fallback occurs. A file affected by it reads noticeably below its target LUFS in the stats panel with no explanation. Detection is tracked as [#11](https://github.com/sevmorris/WaxOnWaxOff/issues/11)

## [2.3.0] — 2026-07-09

**Performance**
- WaxOff delivery is substantially faster with identical output: a 60-minute "Both" run completes ~26% sooner, and deep batches finish up to 2.25× faster (delivery now scales to nearly all CPU cores instead of half)
- File rows complete the moment their outputs are written; the post-render verification readout runs in the background and its console lines trail in per file
- File analysis on load is ~20× faster (Accelerate/vDSP), so long files reach "ready" in seconds instead of minutes; the post-processing stats/waveform refresh shares a single decode and is similarly vectorized
- Delivered-WAV verification uses FFmpeg's ebur128 meter at full precision; MP3 verification deliberately stays on loudnorm, whose true-peak measurement proved more accurate on hot lossy audio (see dev/perf-2026-07/)

**Developer**
- Hidden WaxPerfLog flag (`defaults write io.github.sevmorris.WaxOnWaxOff WaxPerfLog -bool YES`) emits per-stage timings to the unified log (category "Perf") for future performance audits

## [2.2.4] — 2026-07-01

**Documentation**
- Documentation audit remediation across the manual, theory doc, and README — nine findings fixed: MP3 channel claim made conditional under mono delivery, Strength step count corrected to 9 positions, naming drift resolved (Aggressiveness → Strength, Phase Alignment → Phase Rotation, Output → Channels), missing ISP (est.) stat / LUFS (src) label / OUTPUT badge and file-list channel badges documented, helper-line overgeneralization corrected, output-directory fallback chain completed (~/Desktop last resort), phase-label conditionality clarified
- WaxOn presets table "Output" column renamed to "Channels" to match the UI label
- Screenshots restored (WaxOn + WaxOff) with current v2.2.x UI

## [2.2.3] — 2026-07-01

**Interface**
- Rotary knobs no longer show the square system focus ring when clicked — the ring is suppressed on the circular controls in both WaxOn and WaxOff; keyboard focusability and arrow-key nudging are unchanged

## [2.2.2] — 2026-07-01

**Presets**
- WaxOn's "Edit Prep EBU" preset replaced with "ATSC A/85" — retargeted from −23 to −24 LUFS to match the US broadcast/video dialog reference level (ATSC A/85). WaxOn's fixed −1.0 dBTP true-peak ceiling is unchanged and remains stricter than ATSC A/85's −2.0 dBTP requirement

## [2.2.1] — 2026-06-30

**Interface**
- Stereo waveform view draws the dB scale labels per channel — L and R each get their own 0 / −6 / −12 / −24 / −48 anchored to their own waveform, instead of a single full-height scale that left the R channel's 0 dBFS unlabeled. Mono is unchanged

## [2.2.0] — 2026-06-30

**Processing**
- WaxOn with Loudness Norm off now linearly peak-normalizes instead of brick-wall limiting: the true peak of the post-leveling signal is measured and a single attenuate-only gain brings it to the −1.0 dBTP ceiling (a transparent pass-through when the source is already under it). Source dynamics are preserved at ingest — limiting is no longer applied at the prep stage unless Loudness Norm is on, where the 2× oversampled limiter remains the inter-sample-peak backstop

**Diagnostics**
- WaxOff re-measures each rendered output (the WAV, and the MP3 when produced) after render and logs the delivered values — "delivered <name>: <I> LUFS · <TP> dBTP" at info level, raw measured loudness/true-peak at verbose. The WAV/MP3 render chains are unchanged; this is a verification-only pass

**Interface**
- Waveform dB axis switched to a fixed sparse tick set (0, −6, −12, −24, −48 dBFS); the previous 1-dB spacing crowded the top 6 dB and dropped labels inconsistently
- WaxOn multi-file phase-rotation hint escalated from a passive note to an active recommendation — with 2+ files queued and phase rotation on, it now suggests applying phase rotation at the mix bus rather than per-track for same-room recordings; the default (phase rotation on) is unchanged
- WaxOff gains a mono delivery option for mono sources — a Mono/Stereo channel toggle in the Output Format panel (mirroring WaxOn's) that delivers a true single-channel WAV/MP3 instead of the dual-mono-stereo upmix. Enabled only when every loaded source is mono; defaults to off (dual-mono stereo unchanged); never downmixes a stereo source
- FLOOR noise-floor warning styling is suppressed in WaxOff — the stats-panel value and the file-list badge still appear, but the warning/critical coloring no longer fires, since a finished delivery mix may legitimately carry continuous low-level content (music beds, room tone under a mix). WaxOn's −40/−50 dBFS thresholds are unchanged

**Robustness**
- Update checker distinguishes a GitHub API rate-limit response (403 with a rate-limit body) from a genuine connectivity failure, surfacing an accurate "rate limit reached" message instead of "check your internet connection"

**Structural**
- Brand-accent and metering warning/critical colors routed through named semantic tokens (`brandAccent`, `meterWarning`, `meterCritical`); ~20 call sites across the view layer repointed with no change to any rendered color
- WaxOn's Loudness-Norm-on path fuses the pass-2 linear normalize and the 2× oversampled limiter into a single ffmpeg filter chain, eliminating one intermediate WAV write/read — internal only, with no change to the rendered result (verified loudness/true-peak-equivalent to the prior two-process approach)
- `moveAtomically` cross-volume branch (copy → rename → source cleanup) now covered by a RAM-disk fixture test (`hdiutil` / `diskutil`), skipping cleanly where a RAM disk can't be created
- DeliveryProcessor Both-mode partial-failure path (WAV succeeds, MP3 encode fails) now covered by a test asserting the file lands in successes with a non-nil `mp3FailureMessage` and the WAV present at its output path

## [2.1.0] — 2026-06-11

**Correctness**
- WaxOff accepts mono sources — a mono input is upmixed to dual-mono as the first filter in both the analysis and normalization passes, ahead of phase rotation and loudnorm, so the output lands on the configured target. 2.0.9 rejected mono files outright to avoid the ~3 LU overshoot caused by upmixing after normalization; upmixing first removes the cause instead of the file
- Analyzer RLB high-pass numerator coefficients corrected — the stage-2 biquad normalized `b0/b1/b2` by `d2`, giving 1/d2 gain rather than unity, and integrated loudness read ~0.04–0.05 LU below reference in a sample-rate-dependent way. Per BS.1770-4 only the denominator is normalized
- FFmpeg stream selection pinned to `-map 0:a:0` on the three invocations that read the original input, matching the stream the probe measures. Without it FFmpeg selects the highest-channel-count stream, so a file with stereo `a:0` and 5.1 `a:1` was probed as 2-channel and processed as 6
- loudnorm pass-1 measurements clamped to their documented option ranges before pass 2 — a clipped or full-scale source can report `input_i` above 0 LUFS, which loudnorm rejects with an opaque error
- WaxOn ignores the Left/Right channel pick on mono input — `pan=1c|c0=c1` referenced a channel that does not exist on a 1-channel source and failed at filter-graph configuration with nothing pointing at the Channel toggle as the cause
- OGG, Opus and WMA removed from the accepted extensions — they pass the ffprobe stream check but AVFoundation cannot open them, leaving files permanently stuck in an analysis error with no path to processing

**Robustness**
- Cancelling a batch no longer reports a failure — FFmpeg installs its own SIGTERM handler and exits with code 255 and reason `.exit` rather than `.uncaughtSignal`, so the cancel branch was never reached and the job was recorded as an ffmpeg error. Crash detection on the non-cancelled path is unchanged
- Fixed a crash when a process was terminated before it finished launching — `terminate()` from the watchdog and from the cancel handler is now guarded on a launch flag set only after `run()` succeeds
- Probed durations are range-checked before conversion — a corrupt or crafted container header reporting a non-finite, negative, or astronomically large duration trapped on overflow, taking down the whole batch at start. Values outside a 30-day ceiling are discarded and the existing fallback applies
- Commas and semicolons escaped in filtergraph values — both are chain and option separators, so either character in a path or metadata value broke the graph syntax
- Disk-space pre-flight estimates decoded PCM size rather than container size — a 64 kbps MP3 is ~17× smaller than its decoded 24-bit PCM, so the check could under-report required space by an order of magnitude
- Analysis concurrency bounded when files are dropped — N files previously launched 3N unbounded tasks (ffprobe, decode, waveform), creating file-descriptor and thread pressure proportional to batch size
- Cross-volume output moves are atomic — copy to a same-directory temp, then rename
- Per-file status is set on completion, cancellation state is preserved, a partial Both-mode result is reported rather than discarded, and a cancel guard was added
- WaxOff fails closed when a file's analysis has not completed — a nil `fileInfo` now sets an error state directing the user to wait, instead of passing the file through to normalization

**Documentation**
- Theory of Operation synced with the implementation — mono handling, the FLOOR / High Pass toggle coupling, the ISP (est.) stat, and the RMS fold-down
- Manual, theory doc and in-app Help updated to describe mono upmixing, and the removed formats dropped from the supported-format lists
- theory.html hero paragraphs no longer capped at 600px while the rest of the page uses 960px

**Structural**
- Swift 6.2 concurrency warnings resolved in `OutputAllocator` and `FileQueueCoordinator`
- Removed a duplicate MP3-failure log line, a redundant `fileExists` guard, and three stale audit labels
- Corrected comments that overstated the startup temp purge (it covers only the running PID's subtree), the loudnorm JSON brace fallback, and the `=` stripping rationale in metadata values
- Tests added for loudnorm measurement clamping, `effectiveTimeoutSeconds` bounds, and the spawn-failure launch guard

## [2.0.9] — 2026-06-02

**Correctness**
- WaxOff rejects mono input files before processing — a mono→dual-mono upmix would inflate integrated loudness by ~3 LUFS and silently miss the target
- Dithering removed from all output paths — triangular HP dither was applied where no word-length reduction occurs; 24-bit PCM output requires no dithering (documented in theory.html §Dithering)
- ffmpeg crash on a single file no longer silently cancels every other in-flight batch job (SIGTERM from user cancel is now distinguished from SIGSEGV/SIGABRT/OOM kill)
- Temp directory is now PID-scoped — a second app instance can no longer destroy the first instance's in-flight files at launch

**Audio-correctness documentation**
- theory.html: limiter-after-loudnorm LUFS undershoot documented as deliberate trade-off for both WaxOn and WaxOff
- theory.html: Buzzsprout target updated to −16 LUFS (current recommendation, removing stale mono/stereo distinction)
- AudioAnalyzer: ISP estimation comment — 2× linear interpolation, up to ~1–2 dB below true peak for near-Nyquist content
- AudioProcessor: int24 intermediate file choice documented (quantization floor ~−144 dBFS, no dither needed)
- DeliveryProcessor: sample-rate consistency assumption documented — pass-1 and pass-2 must run at the same rate

**Robustness**
- Proportional ffmpeg timeouts: max(300 s, duration × 4) so long recordings don't time out under load
- Symlink loop protection and 8-level depth cap in folder expansion
- Sub-400 ms files return −144 LUFS (honest "no valid measurement" sentinel) instead of a biased partial-block estimate
- Desktop fallback confirmation when a batch of more than one file would land on ~/Desktop
- Channel count upper bound: channel counts above 64 are rejected with a clear error
- `WaxOffSettings` gains a custom `init(from decoder:)` — a new property in a future version won't invalidate existing user settings
- AudioStreamProbe ffprobe errors logged to verbose log (distinguishes process failure from genuine no-audio-stream result)
- FFmpegManager cleans up stale versioned binary directories from prior app releases (~50 MB each)

**Structural**
- `ProcessingConfig.maxConcurrentJobs` centralizes the concurrency formula (was duplicated in three places)
- `runBoundedConcurrent` helper extracts the addNext+drain task-group pattern shared by both processors
- `OutputAllocator` consolidates the output-path reservation and collision-avoidance logic
- Phase rotation multi-file hint shown inline in the WaxOn file queue
- `DiskSpaceChecker` multiplier constants documented with intermediate file counts
- `FFmpegFiltersTests`: four `metadataValue` tests added; backslash-preservation contract pinned
- `release.sh`: version bump commit deferred until after notarization; `trap cleanup EXIT` registered

## [2.0.8] — 2026-05-31

- Fix silent update checks skipping new releases for up to 24 hours after launch
- Ignore non-app GitHub releases (`ffmpeg-deps-*`) when resolving the latest version

## [2.0.7] — 2026-05-31

- Cancel in-flight processing when the app quits
- WaxOn prep WAVs preserve metadata (`-map_metadata 0`)
- Triangular HP dither on final 24-bit PCM exports
- ffprobe audio-stream validation before analysis
- Swift 6: `OutputDirectory` helpers marked `nonisolated`
- CI: macOS 15 + Xcode 16.4; protect `ffmpeg-deps-*` releases from pruning
- Expanded integration tests; `CHANGELOG.md` added

## [2.0.6] — 2026-05-30

- WaxOff re-delivery warning for files matching `-lev*LUFS` output naming
- WaxOn re-prep warning fixed to detect `44kwaxon` / `48kwaxon` filenames
- README: clarify RNNoise is analysis-only; document sandbox-off security model
- Fix Release build (concrete preset stores; Swift 6.2 optimizer crash)
- CI: macOS 15 + Xcode 16.4 for project format 77
- Restore and protect `ffmpeg-deps-8.0-arm64` release assets

## [2.0.5] — 2026-05-30

- Apple Silicon (arm64) only — marketing and build settings aligned with bundled FFmpeg
- Loudnorm: NR analysis temp written at output sample rate (44.1 / 48 kHz)
- Parallel WaxOff batch processing; output directory fallback chain
- BS.1770-correct stereo LUFS in analyzer; ISP (est.) labeling
- WaxOff metadata preservation (`-map_metadata 0`); output collision avoidance
- Preset management UI; rotary knob accessibility; GPL source pinning in Vendor docs
- CI workflow and FFmpeg integration tests

## [2.0.4] — 2026-05-30

- Maintenance and documentation alignment

## [2.0.3] — 2026-05-27

- Asset optimization; version bump

## [2.0.2] — 2026-05-27

- Batch processing hardening; externalized FFmpeg binaries; expanded tests

## [2.0.1] — 2026-05-27

- App icon update

## [2.0.0] — 2026-05-27

- v2 UI: rotary knobs, unified toggles, WaxOn/WaxOff mode split
