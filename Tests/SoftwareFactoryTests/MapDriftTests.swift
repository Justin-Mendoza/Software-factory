import XCTest
@testable import SoftwareFactory

final class MapDriftTests: XCTestCase {
    func testOffsetsVaryByNodeAndStayWithinTheDriftBounds() throws {
        let start = Date(timeIntervalSinceReferenceDate: 100)
        let drift = MapDrift(start: start)
        let first = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let second = try XCTUnwrap(UUID(uuidString: "80100000-0000-0000-0000-000000000002"))

        XCTAssertNotEqual(drift.offset(for: first, at: start), drift.offset(for: second, at: start))
        XCTAssertNotEqual(drift.offset(for: first, at: start), drift.offset(for: first, at: start.addingTimeInterval(1)))
        for second in 0..<100 {
            let offset = drift.offset(for: first, at: start.addingTimeInterval(Double(second)))
            XCTAssertLessThanOrEqual(abs(offset.width), 8)
            XCTAssertLessThanOrEqual(abs(offset.height), 10)
        }
    }

    func testPausingHoldsOnlyTheSelectedNodeAndResumesWithoutJumping() {
        let start = Date(timeIntervalSinceReferenceDate: 100)
        let first = UUID()
        let second = UUID()
        let pausedAt = start.addingTimeInterval(2)
        let resumedAt = start.addingTimeInterval(6)
        var drift = MapDrift(start: start)
        let frozen = drift.offset(for: first, at: pausedAt)
        drift.setPaused([first], at: pausedAt)

        XCTAssertEqual(drift.offset(for: first, at: resumedAt), frozen)
        XCTAssertNotEqual(drift.offset(for: second, at: resumedAt), drift.offset(for: second, at: pausedAt))

        drift.setPaused([], at: resumedAt)
        XCTAssertEqual(drift.offset(for: first, at: resumedAt), frozen)
        XCTAssertNotEqual(drift.offset(for: first, at: resumedAt.addingTimeInterval(1)), frozen)
    }
}
