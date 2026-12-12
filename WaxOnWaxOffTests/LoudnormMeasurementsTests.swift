import XCTest
@testable import WaxOnWaxOff

final class LoudnormMeasurementsTests: XCTestCase {

    func testInitParsesNumericAndStringValues() {
        let json: [String: Any] = [
            "input_i": "-23.5",
            "input_tp": -1.2,
            "input_lra": "5.0",
            "input_thresh": "-33.0",
            "target_offset": 4.5
        ]
        let measurements = LoudnormMeasurements(json: json)
        XCTAssertNotNil(measurements)
        XCTAssertEqual(measurements?.inputI, -23.5)
        XCTAssertEqual(measurements?.inputTP, -1.2)
    }

    func testIsFiniteRejectsNonFiniteValues() {
        let json: [String: Any] = [
            "input_i": "-inf",
            "input_tp": "-1.2",
            "input_lra": "5.0",
            "input_thresh": "-33.0"
        ]
        var measurements = LoudnormMeasurements(json: json)!
        XCTAssertFalse(measurements.isFinite)

        measurements.inputI = -23.5
        XCTAssertTrue(measurements.isFinite)

        measurements.inputTP = .infinity
        XCTAssertFalse(measurements.isFinite)
    }

    // MARK: - The gain, and what it costs

    private func measured(i: Double, tp: Double, lra: Double = 5) throws -> LoudnormMeasurements {
        try XCTUnwrap(LoudnormMeasurements(json: [
            "input_i": i, "input_tp": tp, "input_lra": lra, "input_thresh": -33.0
        ]))
    }

    func testGainIsTheDistanceToTheTarget() throws {
        let m = try measured(i: -25.5, tp: -10)
        XCTAssertEqual(m.gain(toReach: -18), 7.5)
        XCTAssertEqual(m.gain(toReach: -30), -4.5)
    }

    func testPeakExcessIsWhatTheLimiterHasToTakeOff() throws {
        let m = try measured(i: -24, tp: -3)
        XCTAssertEqual(m.peakExcess(targetLUFS: -18, ceiling: -1), 4)
        XCTAssertEqual(m.peakExcess(targetLUFS: -22, ceiling: -1), 0, "exactly at the ceiling")
        XCTAssertEqual(m.peakExcess(targetLUFS: -23, ceiling: -1), 0, "under it")
    }

    func testAdviceNamesWhatOneGainWillNotDo() throws {
        XCTAssertEqual(try measured(i: -20, tp: -6, lra: 9).advice(targetLUFS: -18, ceiling: -1), [])
        // 3 dB over, the most that passes without a word.
        XCTAssertEqual(try measured(i: -20, tp: 0).advice(targetLUFS: -18, ceiling: -1), [])

        let wide = try measured(i: -20, tp: -6, lra: 9.5).advice(targetLUFS: -18, ceiling: -1)
        XCTAssertEqual(wide.count, 1)
        XCTAssertTrue(wide[0].contains("Loudness range 9.5 LU"), wide[0])

        let peaky = try measured(i: -22, tp: 0).advice(targetLUFS: -18, ceiling: -1)
        XCTAssertEqual(peaky.count, 1)
        XCTAssertTrue(peaky[0].contains("5.0 dB over the -1.0 dBTP ceiling"), peaky[0])
    }
}
