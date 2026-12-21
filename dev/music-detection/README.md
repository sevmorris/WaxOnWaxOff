# Music detection test

A feasibility test for an optional WaxOff stage that turns down music that
is distractingly loud. Nothing here changes the app.

## Why

The idea for that stage is leveling that only ever turns down. It would
hold music to a lower line than voice, measured against the voice's typical
loudness, because listeners set their volume for the voice. Loud Spots, as
it stands in WaxOn, can't tell music from speech, and its 3-second
measurement spreads a cut onto the words either side of a short loud
stinger. Treating music differently needs to know where the music is.

`MusicDetect.swift` runs Apple's built-in sound classifier (SoundAnalysis,
on-device) over a mix and reports where it hears speech, music or both. The
question is whether it finds music in real podcast mixes with start and end
times accurate enough to place a cut. Answer that before building any
leveling on it.

The classifier says what is present, not how loud it is. A quiet bed is
still "music". Deciding what is too loud would come afterwards, from the
loudness measurement WaxOn already has.

## Running it

macOS 12 or later, with Xcode or its command-line tools:

```bash
swift dev/music-detection/MusicDetect.swift mix.wav
```

```bash
swift dev/music-detection/MusicDetect.swift mix1.wav mix2.wav mix3.wav > report.txt
```

It reads WAV, AIFF, MP3 and M4A. For a quicker start, compile it once:

```bash
swiftc -O dev/music-detection/MusicDetect.swift -o /tmp/music-detect
```

| Option | Default | What it does |
|---|---|---|
| `--window S` | 1.0 | Length of audio the classifier judges at a time, in seconds. Snapped to the nearest length it accepts. |
| `--overlap F` | 0.5 | How much each window overlaps the next. 0.5 with a 1 s window gives a reading every 0.5 s. |
| `--threshold F` | 0.5 | Confidence at which speech or music counts as present. |
| `--csv` | | One row per window, with the raw speech, music and singing confidence and the classifier's top labels, instead of the report. |
| `--top N` | 3 | How many top labels go in each CSV row. |
| `--labels` | | Lists every label the classifier knows, then exits. |

Music counts singing too: a sung passage is as distracting as an
instrumental one.

## Marking where the music is

To score the classifier, put a file named `NAME.truth.txt` beside
`NAME.wav`, with one section per line: start, end and what is there.

```
# intro.truth.txt
0:00    0:20      music        # theme, alone
0:20    0:24      both         # theme fades under the host
0:24    2:10      speech
2:10    2:11.5    music        # stinger
2:11.5  4:00      speech
4:00    4:30      both         # ad read over its bed
```

- Labels are `speech`, `music`, `both` and `none` (silence or room tone).
- Times are seconds, `m:ss` or `h:mm:ss`, and decimals are fine. Take them
  from your DAW's markers. A tenth of a second is plenty.
- Mark a bed under a voice as `both`, even when it is quiet. Mark what is in
  the mix, not what you think the classifier should hear.
- Anything after `#` is a note, and it is shown beside that section in the
  report.
- Gaps between sections are left out of the score.

## Reading the report

For each file:

- **Sections heard:** the speech, music, both and neither stretches, in
  order.
- **Timeline:** one character per second, a minute to a row. `S` is speech,
  `M` music, `B` both and `·` neither. Flicker between letters inside one of
  your sections is worth noting: a cut would flicker with it.
- **Against NAME.truth.txt** (when there is one):
  - **Agreement:** the share of your marked time where the classifier's
    label matches yours.
  - **Seconds table:** your label down the side, what it heard across the
    top. The cells that matter most are speech heard as music, which would
    turn voice down, and music heard as speech or neither, which would leave
    loud music alone.
  - **Each section you marked:** what was heard inside it. For a section
    with music, where the classifier's music started and ended, and how far
    off that is (`+0.5 s` is half a second late). `MUSIC MISSED` means none
    of it was found.
  - **Music heard where you marked none:** false alarms, each one a place
    where voice would be cut.

## Mixes to make

Three to five minutes each is enough. Use music and voices like the ones in
your real shows. Note each one's sections in a truth file as you build it.

1. **Clean structure.** A theme alone, then under the host, then voice only,
   then a music-only bridge, more voice, and an outro. This is the baseline
   for start and end accuracy.
2. **Stingers.** Voice with transitions 0.5 s, 1 s, 2 s and 3 s long, at
   about the voice's level and well above it. This is the hard case: does it
   find short music at all, and does the voice either side stay `speech`?
3. **Hot music.** Intro, bridge and outro mixed 6 to 10 LU above the voice.
   This is the case the stage exists for.
4. **Beds.** Voice over a bed at three levels, for example 20, 12 and 6 LU
   under the voice. Does it call these `both`, and at what level does it
   stop hearing the bed? The design treats `both` as speech, so a bed under
   voice should not come out as `music`.
5. **Things that aren't music.** Laughter, applause, a phone ring, sound
   effects, a guest humming or singing a line, a song with lyrics, and voice
   with nothing but room tone. Mark each in a note, so false alarms are easy
   to trace.

Run each mix once with the defaults. If edges are loose, try
`--window 0.5`, if the classifier allows it; the report header shows the
window it actually used. For a mix that misses music or hears it where
there is none, try `--threshold 0.3` and `0.7`.

## What would make it worth building

- Music starts and ends within about half a second of your marks. With the
  default window and overlap, readings are 0.5 s apart, so that is about as
  close as it can get.
- Stingers of 1 s and longer are found.
- Little or no music is heard in voice-only stretches.
- Beds under voice come out as `both`, not `music`.
- Laughter, applause and effects aren't heard as music. If they are, it may
  not matter: turning those down when they are loud is wanted anyway.

If it falls short, a stage without detection (a sharper measurement and a
minimum length) is the fallback. It would treat loud voice and loud music
alike.
