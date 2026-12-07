import SwiftUI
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

    func testClosedOutlineChangesWhileOpenOutlineStaysStable() {
        let start = Date(timeIntervalSinceReferenceDate: 100)
        let id = UUID()
        let drift = MapDrift(start: start)
        let first = Blob(contour: drift.contour(for: id, at: start))
        let later = Blob(contour: drift.contour(for: id, at: start.addingTimeInterval(2)))
        let closed = CGRect(x: 0, y: 0, width: 218, height: 78)
        let open = CGRect(x: 0, y: 0, width: 290, height: 315)

        XCTAssertNotEqual(first.path(in: closed), later.path(in: closed))
        XCTAssertEqual(first.path(in: open), later.path(in: open))
        for shape in [first, later] {
            let path = shape.path(in: closed)
            XCTAssertTrue(path.contains(CGPoint(x: closed.midX, y: closed.midY)))
            XCTAssertTrue(closed.contains(path.boundingRect))
        }
    }

    func testPauseFreezesTheContourAndResumesAtTheSameShape() {
        let start = Date(timeIntervalSinceReferenceDate: 100)
        let id = UUID()
        var drift = MapDrift(start: start)
        let frozen = drift.contour(for: id, at: start)
        drift.setPaused([id], at: start)
        let resumedAt = start.addingTimeInterval(5)
        XCTAssertEqual(drift.contour(for: id, at: resumedAt), frozen)
        drift.setPaused([], at: resumedAt)
        XCTAssertEqual(drift.contour(for: id, at: resumedAt), frozen)
        XCTAssertNotEqual(drift.contour(for: id, at: resumedAt.addingTimeInterval(1)), frozen)
    }
}
