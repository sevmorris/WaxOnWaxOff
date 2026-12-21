#!/usr/bin/env swift
// MusicDetect: runs Apple's built-in sound classifier (SoundAnalysis) over
// audio files and reports where it hears speech, music, or both.
//
// A feasibility test for music-aware leveling in WaxOff. It reads files and
// prints; it changes nothing. See README.md in this folder.
//
//   swift MusicDetect.swift mix.wav
//   swift MusicDetect.swift --window 1 --overlap 0.5 mix1.wav mix2.wav
//
// Needs macOS 12 or later. If a file `mix.truth.txt` sits next to `mix.wav`,
// the report also scores the classifier against it.

import AVFoundation
import Foundation
import SoundAnalysis

// MARK: - Options

struct Options {
    var window = 1.0
    var overlap = 0.5
    var threshold = 0.5
    var top = 3
    var csv = false
    var listLabels = false
    var files: [String] = []
}

let usage = """
    Usage: swift MusicDetect.swift [options] file ...

      --window S      Classifier window in seconds (default 1.0; snapped to
                      what the classifier allows)
      --overlap F     Window overlap, 0 to 0.9 (default 0.5)
      --threshold F   Confidence at which speech or music counts as present
                      (default 0.5)
      --top N         How many of the classifier's top labels to show per
                      window with --csv (default 3)
      --csv           Print one row per window instead of the report
      --labels        List every label the classifier knows, then exit

    A file `NAME.truth.txt` next to `NAME.wav` (any audio extension) holds
    where you put speech and music, one section per line:

      0:00    0:22.5  music
      0:22.5  1:10    both
      1:10    2:00    speech
      2:00    2:01.5  music      # stinger

    Labels: speech, music, both, none. Times are seconds, m:ss or h:mm:ss.
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func parseOptions(_ args: [String]) -> Options {
    var o = Options()
    var i = 0
    func value(_ name: String) -> Double {
        i += 1
        guard i < args.count, let v = Double(args[i]) else { fail("\(name) needs a number") }
        return v
    }
    while i < args.count {
        switch args[i] {
        case "--window": o.window = value("--window")
        case "--overlap": o.overlap = value("--overlap")
        case "--threshold": o.threshold = value("--threshold")
        case "--top": o.top = Int(value("--top"))
        case "--csv": o.csv = true
        case "--labels": o.listLabels = true
        case "-h", "--help": print(usage); exit(0)
        default:
            if args[i].hasPrefix("--") { fail("Unknown option \(args[i])\n\n\(usage)") }
            o.files.append(args[i])
        }
        i += 1
    }
    guard o.window > 0 else { fail("--window must be above 0") }
    guard (0...0.9).contains(o.overlap) else { fail("--overlap must be between 0 and 0.9") }
    guard (0...1).contains(o.threshold) else { fail("--threshold must be between 0 and 1") }
    return o
}

// MARK: - Labels and time

enum Label: String, CaseIterable {
    case speech, music, both, none

    var mark: Character {
        switch self {
        case .speech: "S"
        case .music: "M"
        case .both: "B"
        case .none: "·"
        }
    }

    var hasMusic: Bool { self == .music || self == .both }

    init?(word: String) {
        switch word.lowercased() {
        case "speech", "voice": self = .speech
        case "music": self = .music
        case "both": self = .both
        case "none", "silence", "-": self = .none
        default: return nil
        }
    }
}

/// m:ss.s, with minutes running past 60 rather than adding hours.
func clock(_ t: Double) -> String {
    let r = (max(0, t) * 10).rounded() / 10
    let m = Int(r) / 60
    return String(format: "%d:%04.1f", m, r - Double(m * 60))
}

func signed(_ t: Double) -> String { String(format: "%+.1f s", t) }

/// Seconds, m:ss or h:mm:ss.
func parseTime(_ s: String) -> Double? {
    var total = 0.0
    for part in s.split(separator: ":", omittingEmptySubsequences: false) {
        guard let v = Double(part) else { return nil }
        total = total * 60 + v
    }
    return total
}

// MARK: - Classification

struct Window {
    let start: Double
    let end: Double
    let speech: Double
    let music: Double
    let singing: Double
    let top: [(String, Double)]

    var center: Double { (start + end) / 2 }

    /// Music counts singing too: a sung passage is as distracting as an
    /// instrumental one.
    var musicScore: Double { max(music, singing) }

    func label(threshold: Double) -> Label {
        switch (speech >= threshold, musicScore >= threshold) {
        case (true, true): .both
        case (true, false): .speech
        case (false, true): .music
        case (false, false): .none
        }
    }
}

final class Collector: NSObject, SNResultsObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [Window] = []
    private var failure: Error?
    private let topCount: Int

    init(topCount: Int) { self.topCount = topCount }

    var windows: [Window] { lock.withLock { collected.sorted { $0.start < $1.start } } }
    var error: Error? { lock.withLock { failure } }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let r = result as? SNClassificationResult else { return }
        func confidence(_ id: String) -> Double { r.classification(forIdentifier: id)?.confidence ?? 0 }
        let ranked = r.classifications.sorted { $0.confidence > $1.confidence }
        let w = Window(
            start: r.timeRange.start.seconds,
            end: r.timeRange.end.seconds,
            speech: confidence("speech"),
            music: confidence("music"),
            singing: confidence("singing"),
            top: ranked.prefix(topCount).map { ($0.identifier, $0.confidence) }
        )
        lock.withLock { collected.append(w) }
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        lock.withLock { failure = error }
    }

    func requestDidComplete(_ request: SNRequest) {}
}

/// The window length nearest `wanted` that the classifier accepts.
func allowedWindow(_ request: SNClassifySoundRequest, wanted: Double) -> Double {
    let c = request.windowDurationConstraint
    switch c.type {
    case .enumerated:
        let choices = c.enumeratedDurations.map { $0.timeValue.seconds }
        return choices.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted
    case .range:
        return min(max(wanted, c.durationRange.start.seconds), c.durationRange.end.seconds)
    @unknown default:
        return wanted
    }
}

func makeRequest(_ o: Options) -> (SNClassifySoundRequest, Double) {
    let request: SNClassifySoundRequest
    do {
        request = try SNClassifySoundRequest(classifierIdentifier: .version1)
    } catch {
        fail("Could not load Apple's sound classifier: \(error.localizedDescription)")
    }
    let window = allowedWindow(request, wanted: o.window)
    request.windowDuration = CMTime(seconds: window, preferredTimescale: 48_000)
    request.overlapFactor = o.overlap
    return (request, window)
}

// MARK: - Cells and runs

/// The timeline split at the midpoints between window centres, so each
/// window owns one stretch and the stretches tile the file without overlap.
struct Cell {
    let start: Double
    let end: Double
    let label: Label
}

struct Run {
    let start: Double
    let end: Double
    let label: Label
    var length: Double { end - start }
}

func cells(_ windows: [Window], threshold: Double) -> [Cell] {
    windows.indices.map { i in
        let start = i == 0 ? min(0, windows[i].start) : (windows[i - 1].center + windows[i].center) / 2
        let end = i == windows.count - 1 ? windows[i].end : (windows[i].center + windows[i + 1].center) / 2
        return Cell(start: start, end: end, label: windows[i].label(threshold: threshold))
    }
}

/// Neighbouring cells merged while `key` gives the same answer.
func runs(_ cells: [Cell], by key: (Label) -> Label) -> [Run] {
    var out: [Run] = []
    for c in cells {
        let k = key(c.label)
        if let last = out.last, last.label == k, abs(last.end - c.start) < 1e-6 {
            out[out.count - 1] = Run(start: last.start, end: c.end, label: k)
        } else {
            out.append(Run(start: c.start, end: c.end, label: k))
        }
    }
    return out
}

// MARK: - Truth

struct Section {
    let start: Double
    let end: Double
    let label: Label
    let note: String
}

func loadTruth(for audio: URL) -> (URL, [Section])? {
    let url = audio.deletingPathExtension().appendingPathExtension("truth.txt")
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    var sections: [Section] = []
    for (n, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let parts = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let body = parts.first.map(String.init) ?? ""
        let note = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        let fields = body.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if fields.isEmpty { continue }
        guard fields.count >= 3,
              let start = parseTime(fields[0]), let end = parseTime(fields[1]), end > start,
              let label = Label(word: fields[2]) else {
            fail("\(url.lastPathComponent) line \(n + 1): expected `start end speech|music|both|none`")
        }
        sections.append(Section(start: start, end: end, label: label, note: note))
    }
    return (url, sections.sorted { $0.start < $1.start })
}

// MARK: - Report

func duration(of url: URL) -> Double? {
    guard let f = try? AVAudioFile(forReading: url) else { return nil }
    return Double(f.length) / f.processingFormat.sampleRate
}

func pct(_ n: Int, _ d: Int) -> String { d == 0 ? "—" : String(format: "%.0f%%", 100 * Double(n) / Double(d)) }

func printTimeline(_ cells: [Cell], length: Double) {
    print("Timeline, one character per second (S speech, M music, B both, · neither):")
    let seconds = Int(length.rounded(.up))
    guard seconds > 0, !cells.isEmpty else { return }
    var marks: [Character] = []
    var j = 0
    for s in 0..<seconds {
        let t = Double(s) + 0.5
        while j < cells.count - 1, cells[j].end <= t { j += 1 }
        marks.append(cells[j].start <= t && t < cells[j].end ? cells[j].label.mark : " ")
    }
    for row in stride(from: 0, to: marks.count, by: 60) {
        let line = String(marks[row..<min(row + 60, marks.count)])
        print("  \(clock(Double(row)).padding(toLength: 7, withPad: " ", startingAt: 0)) \(line)")
    }
}

func printScore(_ cells: [Cell], truth: [Section], truthName: String) {
    print("\nAgainst \(truthName):")

    func truthLabel(at t: Double) -> Label? {
        truth.first { $0.start <= t && t < $0.end }?.label
    }

    // Every cell, weighted by its length, by what you marked and what was heard.
    var confusion: [Label: [Label: Double]] = [:]
    var agree = 0.0
    var marked = 0.0
    for c in cells {
        guard let mine = truthLabel(at: (c.start + c.end) / 2) else { continue }
        let len = c.end - c.start
        confusion[mine, default: [:]][c.label, default: 0] += len
        marked += len
        if mine == c.label { agree += len }
    }
    print(String(format: "  Agreement: %.0f%% of the %.0f s you marked", marked > 0 ? 100 * agree / marked : 0, marked))
    print("  Seconds by your label (rows) and what the classifier heard (columns):")
    let order = Label.allCases
    print("    " + "".padding(toLength: 8, withPad: " ", startingAt: 0)
          + order.map { $0.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0) }.joined())
    for mine in order where confusion[mine] != nil {
        let row = order.map { String(format: "%-9.1f", confusion[mine]?[$0] ?? 0) }.joined()
        print("    " + mine.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0) + row)
    }

    let musicRuns = runs(cells) { $0.hasMusic ? .music : .none }.filter { $0.label == .music }

    print("\n  Each section you marked:")
    for s in truth {
        let inside = cells.filter { s.start <= ($0.start + $0.end) / 2 && ($0.start + $0.end) / 2 < s.end }
        let total = inside.reduce(0) { $0 + ($1.end - $1.start) }
        var heard: [Label: Double] = [:]
        for c in inside { heard[c.label, default: 0] += c.end - c.start }
        let breakdown = Label.allCases
            .filter { (heard[$0] ?? 0) > 0 }
            .sorted { (heard[$0] ?? 0) > (heard[$1] ?? 0) }
            .map { "\($0.rawValue) \(String(format: "%.0f%%", 100 * (heard[$0] ?? 0) / max(total, 1e-9)))" }
            .joined(separator: ", ")
        var line = "    \(clock(s.start))–\(clock(s.end))  \(s.label.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0))"
            + " heard: \(breakdown.isEmpty ? "nothing (too short for a window)" : breakdown)"
        if s.label.hasMusic {
            let hits = musicRuns.filter { $0.start < s.end && $0.end > s.start }
            if let first = hits.first, let last = hits.last {
                line += "; music from \(clock(first.start)) (\(signed(first.start - s.start)))"
                    + " to \(clock(last.end)) (\(signed(last.end - s.end)))"
                if hits.count > 1 { line += ", in \(hits.count) pieces" }
            } else {
                line += "; MUSIC MISSED"
            }
        }
        if !s.note.isEmpty { line += "  # \(s.note)" }
        print(line)
    }

    let musicSections = truth.filter { $0.label.hasMusic }
    let falseAlarms = musicRuns.filter { r in !musicSections.contains { $0.start < r.end && $0.end > r.start } }
    print("\n  Music heard where you marked none:")
    if falseAlarms.isEmpty {
        print("    none")
    } else {
        for r in falseAlarms {
            print(String(format: "    %@–%@  (%.1f s)", clock(r.start), clock(r.end), r.length))
        }
    }
}

func report(_ url: URL, windows: [Window], window: Double, o: Options) {
    let length = duration(of: url) ?? windows.last?.end ?? 0
    let hop = window * (1 - o.overlap)
    print("== \(url.lastPathComponent)  (\(clock(length)), window \(String(format: "%.2f", window)) s,"
          + " hop \(String(format: "%.2f", hop)) s, threshold \(String(format: "%.2f", o.threshold)))")
    guard !windows.isEmpty else {
        print("  The classifier returned no windows (is the file shorter than one window?)\n")
        return
    }
    let tiled = cells(windows, threshold: o.threshold)

    print("Sections heard:")
    for r in runs(tiled, by: { $0 }) {
        print(String(format: "  %@–%@  %-7@ %6.1f s", clock(r.start), clock(r.end), r.label.rawValue, r.length))
    }
    print("")
    printTimeline(tiled, length: length)

    if let (truthURL, truth) = loadTruth(for: url) {
        printScore(tiled, truth: truth, truthName: truthURL.lastPathComponent)
    } else {
        print("\n(No \(url.deletingPathExtension().lastPathComponent).truth.txt beside it, so nothing to score against.)")
    }
    print("")
}

func printCSV(_ url: URL, windows: [Window], o: Options) {
    let topHeaders = (1...max(1, o.top)).map { "top\($0),top\($0)_conf" }.joined(separator: ",")
    print("file,start,end,speech,music,singing,label,\(topHeaders)")
    for w in windows {
        var row = [url.lastPathComponent, String(format: "%.3f", w.start), String(format: "%.3f", w.end),
                   String(format: "%.3f", w.speech), String(format: "%.3f", w.music),
                   String(format: "%.3f", w.singing), w.label(threshold: o.threshold).rawValue]
        for k in 0..<max(1, o.top) {
            if k < w.top.count {
                row += [w.top[k].0, String(format: "%.3f", w.top[k].1)]
            } else {
                row += ["", ""]
            }
        }
        print(row.joined(separator: ","))
    }
}

// MARK: - Main

let options = parseOptions(Array(CommandLine.arguments.dropFirst()))

if options.listLabels {
    let (request, _) = makeRequest(options)
    request.knownClassifications.sorted().forEach { print($0) }
    exit(0)
}
guard !options.files.isEmpty else { fail(usage) }

do {
    let (probe, _) = makeRequest(options)
    let known = Set(probe.knownClassifications)
    for id in ["speech", "music", "singing"] where !known.contains(id) {
        FileHandle.standardError.write(Data(
            "Warning: this classifier has no `\(id)` label; its score reads 0. Run with --labels to see what it has.\n".utf8))
    }
}

for path in options.files {
    let url = URL(fileURLWithPath: path)
    let (request, window) = makeRequest(options)
    let collector = Collector(topCount: options.top)
    do {
        let analyzer = try SNAudioFileAnalyzer(url: url)
        try analyzer.add(request, withObserver: collector)
        analyzer.analyze()
    } catch {
        FileHandle.standardError.write(Data("\(path): \(error.localizedDescription)\n".utf8))
        continue
    }
    if let error = collector.error {
        FileHandle.standardError.write(Data("\(path): classification failed: \(error.localizedDescription)\n".utf8))
        continue
    }
    if options.csv {
        printCSV(url, windows: collector.windows, o: options)
    } else {
        report(url, windows: collector.windows, window: window, o: options)
    }
}
