import Foundation

/// Whether a file stops inside audio that its own container says is longer,
/// which is what an incomplete copy or a pulled memory card leaves.
///
/// A cut WAV, CAF or fragmented MP4 claims only the length that is left of it,
/// so comparing lengths shows nothing. FFmpeg's log is no better: it mentions a
/// partial last packet, which a cut between two packets does not leave, and
/// which a complete file with a placeholder size does. Every other format the
/// app takes keeps its real length somewhere, or has none to find.
///
/// Answers false when the file can't be read or isn't one of these.
nonisolated enum SourceEnd {

    static func isCutShort(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return false }
        let file = Reader(handle: handle, size: size)
        guard let head = file.bytes(at: 0, count: 12) else { return false }

        let form = id(head[0..<4])
        if ["RIFF", "RIFX", "RF64", "BW64"].contains(form), id(head[8..<12]) == "WAVE" {
            return wavDataIsCut(file, form: form)
        }
        if form == "FORM", ["AIFF", "AIFC"].contains(id(head[8..<12])) { return aiffDataIsCut(file) }
        if form == "caff" { return cafDataIsCut(file) }
        if ["ftyp", "styp", "moov", "moof"].contains(id(head[4..<8])) { return mp4FragmentIsCut(file) }
        if head.elementsEqual(w64RIFF.prefix(12)) { return w64DataIsCut(file) }
        return false
    }

    /// More chunks than any real file has, so a crafted one can't hold a batch up.
    private static let maxChunks = 1_000_000

    /// RIFX has its sizes big-endian. RF64, and BW64 after it, keep the real
    /// size of the audio in a `ds64` chunk, which comes first.
    private static func wavDataIsCut(_ file: Reader, form: String) -> Bool {
        var longSize: UInt64?
        if form == "RF64" || form == "BW64", let ds64 = file.bytes(at: 12, count: 24), id(ds64[0..<4]) == "ds64" {
            longSize = littleEndian(ds64[16..<24])
        }
        var at: UInt64 = 12
        for _ in 0..<maxChunks {
            guard let header = file.bytes(at: at, count: 8) else { return false }
            let length = form == "RIFX" ? bigEndian(header[4..<8]) : littleEndian(header[4..<8])
            let left = file.size - at - 8
            if id(header[0..<4]) == "data" {
                if length == 0xFFFF_FFFF, let longSize { return longSize > left && longSize < UInt64(Int64.max) }
                return length > left && !isPlaceholder(length)
            }
            guard length < left else { return false }
            at += 8 + length + length % 2
        }
        return false
    }

    /// Its length is right however much is gone, but a cut of less than half a
    /// second is under what `SourceIssue` allows between two lengths.
    private static func aiffDataIsCut(_ file: Reader) -> Bool {
        var at: UInt64 = 12
        for _ in 0..<maxChunks {
            guard let header = file.bytes(at: at, count: 8) else { return false }
            let length = bigEndian(header[4..<8])
            let left = file.size - at - 8
            if id(header[0..<4]) == "SSND" { return length > left && !isPlaceholder(length) }
            guard length < left else { return false }
            at += 8 + length + length % 2
        }
        return false
    }

    /// What recorders and pipes write for a size they don't know yet, and leave
    /// there when they never learn it: the most the field or a signed reader of
    /// it can hold, less a little for the header or a block. Some write 0, which
    /// is never longer than the file.
    private static func isPlaceholder(_ length: UInt64) -> Bool {
        length >= 0xFFFF_F000 || (0x7FFF_F000...0x8000_0000).contains(length)
    }

    /// Sony Wave64: each chunk has a 16-byte ID, then a size that counts the
    /// 24-byte header, and starts on a multiple of 8. FFmpeg writes the largest
    /// signed size when it can't come back to fill in the real one.
    private static func w64DataIsCut(_ file: Reader) -> Bool {
        var at: UInt64 = 40
        for _ in 0..<maxChunks {
            guard let header = file.bytes(at: at, count: 24) else { return false }
            let length = littleEndian(header[16..<24])
            let left = file.size - at
            if id(header[0..<4]) == "data" { return length > left && length < UInt64(Int64.max) }
            guard length >= 24, length < left else { return false }
            at += (length + 7) / 8 * 8
        }
        return false
    }

    /// A data chunk of size −1 runs to the end of the file. That is what a
    /// recorder writes while it records, so it isn't a cut.
    private static func cafDataIsCut(_ file: Reader) -> Bool {
        var at: UInt64 = 8
        for _ in 0..<maxChunks {
            guard let header = file.bytes(at: at, count: 12) else { return false }
            let length = bigEndian(header[4..<12])
            let left = file.size - at - 12
            if id(header[0..<4]) == "data" { return length > left && length <= UInt64(Int64.max) }
            guard length < left else { return false }
            at += 12 + length
        }
        return false
    }

    /// Only a file in fragments: an ordinary one has a table of all its audio,
    /// so its length is right, and what it lost may be only picture.
    private static func mp4FragmentIsCut(_ file: Reader) -> Bool {
        var at: UInt64 = 0
        var hasFragments = false
        for _ in 0..<maxChunks {
            guard let header = file.bytes(at: at, count: 8) else { return false }
            let type = id(header[4..<8])
            var length = bigEndian(header[0..<4])
            if length == 1 {
                guard let long = file.bytes(at: at + 8, count: 8) else { return false }
                length = bigEndian(long[0..<8])
            }
            // A size of 0 runs to the end of the file.
            guard length >= 8 else { return false }
            hasFragments = hasFragments || type == "moof"
            // Junk after the last box can read as a huge one, so only these count.
            if length > file.size - at { return hasFragments && ["moof", "mdat"].contains(type) }
            at += length
        }
        return false
    }

    // MARK: - Reading

    /// "riff" and the GUID tail that every Wave64 file starts with.
    private static let w64RIFF: [UInt8] = [
        0x72, 0x69, 0x66, 0x66, 0x2E, 0x91, 0xCF, 0x11, 0xA5, 0xD6, 0x28, 0xDB, 0x04, 0xC1, 0x00, 0x00,
    ]

    private static func id(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    private static func bigEndian(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func littleEndian(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }

    private struct Reader {
        let handle: FileHandle
        let size: UInt64

        /// Exactly `count` bytes, or nil when the file ends first.
        func bytes(at offset: UInt64, count: Int) -> [UInt8]? {
            guard offset <= size, size - offset >= UInt64(count),
                  (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        }
    }
}
