import XCTest
@testable import JukenCore

/// Unit test ring buffer riwayat AFR (chart Live).
final class AfrHistoryTests: XCTestCase {

    func testDefaultCapIsSixtySecondsAtFourHz() {
        let h = AfrHistory()
        XCTAssertEqual(h.cap, 240)          // 60 dtk × 4 sampel/dtk (tick 250 ms)
        XCTAssertTrue(h.points.isEmpty)
        XCTAssertNil(h.last)
    }

    func testAppendKeepsOrderAndLast() {
        var h = AfrHistory(cap: 10)
        for i in 0..<5 {
            h.append(AfrPoint(timeMs: Int64(i), value: Double(i) / 10))
        }
        XCTAssertEqual(h.points.count, 5)
        XCTAssertEqual(h.points.first?.timeMs, 0)
        XCTAssertEqual(h.last?.timeMs, 4)
        XCTAssertEqual(h.last?.value ?? -1, 0.4, accuracy: 0.0001)
    }

    func testCapDropsOldestPoints() {
        var h = AfrHistory(cap: 3)
        for i in 0..<8 {
            h.append(AfrPoint(timeMs: Int64(i), value: Double(i)))
        }
        XCTAssertEqual(h.points.count, 3)
        // yang tersisa = 3 titik terakhir (5,6,7) — titik terlama dibuang
        XCTAssertEqual(h.points.map(\.timeMs), [5, 6, 7])
        XCTAssertEqual(h.last?.value, 7)
    }

    func testRemoveAllKeepsCapacityUsable() {
        var h = AfrHistory(cap: 4)
        for i in 0..<4 { h.append(AfrPoint(timeMs: Int64(i), value: 1)) }
        h.removeAll()
        XCTAssertTrue(h.points.isEmpty)
        XCTAssertNil(h.last)
        h.append(AfrPoint(timeMs: 99, value: 12.5))
        XCTAssertEqual(h.points.count, 1)
        XCTAssertEqual(h.last?.timeMs, 99)
    }

    func testCapClampedToAtLeastOne() {
        let h = AfrHistory(cap: 0)
        XCTAssertEqual(h.cap, 1)
    }
}
