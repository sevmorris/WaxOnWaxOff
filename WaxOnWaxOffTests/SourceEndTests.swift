import XCTest
@testable import WaxOnWaxOff

/// Built byte by byte, since what matters is the sizes a file claims.
final class SourceEndTests: XCTestCase {
    private var workDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-end-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workDir { try? FileManager.default.removeItem(at: workDir) }
        try super.tearDownWithError()
    }

    private func isCut(_ bytes: Data) throws -> Bool {
        let url = workDir.appendingPathComponent("file")
        try bytes.write(to: url)
        return SourceEnd.isCutShort(url)
    }

    private func little(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func little(_ value: UInt64) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private func big(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    private func big(_ value: Int64) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    private func tag(_ name: String) -> Data { Data(name.utf8) }

    private func join(_ parts: [Data]) -> Data { parts.reduce(Data(), +) }

    // MARK: WAV

    /// `claimed` is the data chunk's size field, and 1,000 bytes follow it.
    private func wav(claimed: UInt32, before: Data = Data(), after: Data = Data()) -> Data {
        join([
            tag("RIFF"), little(UInt32(1036)), tag("WAVE"),
            tag("fmt "), little(UInt32(16)), Data(count: 16),
            before,
            tag("data"), little(claimed), Data(count: 1000),
            after,
        ])
    }

    func testAWAVIsCutWhenItsDataChunkClaimsMore() throws {
        XCTAssertFalse(try isCut(wav(claimed: 1000)))
        XCTAssertTrue(try isCut(wav(claimed: 1002)))
        XCTAssertTrue(try isCut(wav(claimed: 3_000_000_000)), "most of a 3 GB recording is gone")
    }

    /// Nothing, SoX, the largest signed size, arecord, and the largest size
    /// with and without its header taken off.
    func testAPlaceholderSizeIsNotACut() throws {
        for size: UInt32 in [0, 0x7FFF_F000, 0x7FFF_FFFF, 0x8000_0000, 0xFFFF_FFDB, 0xFFFF_FFFF] {
            XCTAssertFalse(try isCut(wav(claimed: size)), String(size, radix: 16))
        }
    }

    func testChunksAroundTheAudioDoNotMatter() throws {
        let odd = tag("note") + little(UInt32(3)) + Data(count: 4)
        XCTAssertFalse(try isCut(wav(claimed: 1000, before: odd)))
        XCTAssertTrue(try isCut(wav(claimed: 1002, before: odd)), "an odd chunk has a pad byte after it")
        let cutList = tag("LIST") + little(UInt32(500)) + Data(count: 20)
        XCTAssertFalse(try isCut(wav(claimed: 1000, after: cutList)), "a cut tag after the audio loses no audio")
    }

    func testARIFXFileIsReadBigEndian() throws {
        func file(claimed: UInt32) -> Data {
            join([
                tag("RIFX"), big(UInt32(1036)), tag("WAVE"),
                tag("fmt "), big(UInt32(16)), Data(count: 16),
                tag("data"), big(claimed), Data(count: 1000),
            ])
        }
        XCTAssertFalse(try isCut(file(claimed: 1000)))
        XCTAssertTrue(try isCut(file(claimed: 1002)))
    }

    func testAnRF64FileIsCutWhenItsLongSizeClaimsMore() throws {
        func file(_ form: String, claimed: UInt64) -> Data {
            join([
                tag(form), little(UInt32.max), tag("WAVE"),
                tag("ds64"), little(UInt32(28)), little(UInt64(1072)), little(claimed), Data(count: 12),
                tag("fmt "), little(UInt32(16)), Data(count: 16),
                tag("data"), little(UInt32.max), Data(count: 1000),
            ])
        }
        for form in ["RF64", "BW64"] {
            XCTAssertFalse(try isCut(file(form, claimed: 1000)), form)
            XCTAssertTrue(try isCut(file(form, claimed: 1002)), form)
            XCTAssertTrue(try isCut(file(form, claimed: 5_000_000_000)), form)
            XCTAssertFalse(try isCut(file(form, claimed: 0)), "\(form), never filled in")
            XCTAssertFalse(try isCut(file(form, claimed: .max)), "\(form), never filled in")
        }
    }

    func testAWave64FileIsCutWhenItsDataChunkClaimsMore() throws {
        func file(claimed: UInt64) -> Data {
            let riff = Data([0x72, 0x69, 0x66, 0x66, 0x2E, 0x91, 0xCF, 0x11, 0xA5, 0xD6, 0x28, 0xDB, 0x04, 0xC1, 0x00, 0x00])
            return join([
                riff, little(UInt64(0)), Data(count: 16),
                tag("fmt "), Data(count: 12), little(UInt64(42)), Data(count: 24),
                tag("data"), Data(count: 12), little(claimed), Data(count: 1000),
            ])
        }
        XCTAssertFalse(try isCut(file(claimed: 1024)))
        XCTAssertTrue(try isCut(file(claimed: 1025)))
        XCTAssertFalse(try isCut(file(claimed: UInt64(Int64.max))), "FFmpeg, writing to a pipe")
    }

    // MARK: AIFF

    func testAnAIFFIsCutWhenItsSoundChunkClaimsMore() throws {
        func file(claimed: UInt32) -> Data {
            join([
                tag("FORM"), big(UInt32(1046)), tag("AIFF"),
                tag("COMM"), big(UInt32(18)), Data(count: 18),
                tag("SSND"), big(claimed), Data(count: 1000),
            ])
        }
        XCTAssertFalse(try isCut(file(claimed: 1000)))
        XCTAssertTrue(try isCut(file(claimed: 1002)))
        XCTAssertFalse(try isCut(file(claimed: .max)), "a size that was never filled in")
    }

    // MARK: CAF

    func testACAFIsCutWhenItsDataChunkClaimsMore() throws {
        func file(claimed: Int64) -> Data {
            join([
                tag("caff"), Data([0, 1, 0, 0]),
                tag("desc"), big(Int64(32)), Data(count: 32),
                tag("data"), big(claimed), Data(count: 1000),
            ])
        }
        XCTAssertFalse(try isCut(file(claimed: 1000)))
        XCTAssertTrue(try isCut(file(claimed: 1001)))
        XCTAssertFalse(try isCut(file(claimed: -1)), "a recorder that never came back to fill it in")
    }

    // MARK: MP4

    private func box(_ type: String, _ claimed: Int, _ held: Int? = nil) -> Data {
        big(UInt32(claimed)) + tag(type) + Data(count: (held ?? claimed) - 8)
    }

    func testAFragmentedMP4IsCutInsideItsLastFragment() throws {
        let start = box("ftyp", 24) + box("moov", 200) + box("moof", 100) + box("mdat", 500)
        XCTAssertFalse(try isCut(start))
        XCTAssertTrue(try isCut(start + box("moof", 100, 40)))
        XCTAssertTrue(try isCut(start + box("moof", 100) + box("mdat", 500, 499)))
        XCTAssertFalse(try isCut(start + Data(repeating: 0x20, count: 64)), "junk after the last box")
    }

    /// Its table gives the length of the audio, and a video can lose only its
    /// last pictures.
    func testAnOrdinaryMP4IsLeftToItsLength() throws {
        XCTAssertFalse(try isCut(box("ftyp", 24) + box("moov", 200) + box("mdat", 500, 300)))
    }

    func testAnythingElseIsNotCut() throws {
        XCTAssertFalse(try isCut(Data()))
        XCTAssertFalse(try isCut(Data("RIFF".utf8)))
        XCTAssertFalse(try isCut(Data(repeating: 0xFF, count: 5000)))
        XCTAssertFalse(SourceEnd.isCutShort(workDir.appendingPathComponent("missing.wav")))
    }
}
