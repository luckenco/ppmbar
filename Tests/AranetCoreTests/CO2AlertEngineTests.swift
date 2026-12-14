import Foundation
import XCTest
@testable import AranetCore

final class CO2AlertEngineTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1000)
    private var engine = CO2AlertEngine()

    @discardableResult
    private func ingest(_ co2: Int, counter: UInt8?, after seconds: TimeInterval, age: Int = 5) -> CO2AlertPhase {
        let reading = AranetReading(
            co2: co2, temperatureC: 21.0, pressureHPa: 1012.0, humidity: 45,
            battery: 85, intervalSeconds: 300, ageSeconds: age, counter: counter
        )
        return engine.ingest(sensorID: "a", reading: reading, at: start.addingTimeInterval(seconds))
    }

    func testFluctuatingAround800DoesNotAlert() {
        XCTAssertEqual(ingest(792, counter: 1, after: 0), .normal)
        XCTAssertEqual(ingest(805, counter: 2, after: 300), .pendingHigh(consecutive: 1))
        XCTAssertEqual(ingest(795, counter: 3, after: 600), .normal)
        XCTAssertEqual(ingest(810, counter: 4, after: 900), .pendingHigh(consecutive: 1))
        XCTAssertEqual(ingest(798, counter: 5, after: 1200), .normal)
    }

    func testDuplicateAdvertisementsDoNotDoubleCount() {
        XCTAssertEqual(ingest(830, counter: 10, after: 0, age: 5), .pendingHigh(consecutive: 1))
        XCTAssertEqual(ingest(830, counter: 10, after: 60, age: 65), .pendingHigh(consecutive: 1))
        XCTAssertEqual(ingest(845, counter: 11, after: 300, age: 2), .alerting(clearingCount: 0))
    }

    func testHysteresisLatchesUntilTwoReadingsAtOrBelow750() {
        ingest(820, counter: 1, after: 0)
        XCTAssertTrue(ingest(850, counter: 2, after: 300).isAlerting)

        // Wobbling between 760 and 825 stays latched.
        XCTAssertTrue(ingest(775, counter: 3, after: 600).isAlerting)
        XCTAssertTrue(ingest(825, counter: 4, after: 900).isAlerting)

        // One reading <= 750 followed by a bounce resets clearing count.
        XCTAssertEqual(ingest(740, counter: 5, after: 1200), .alerting(clearingCount: 1))
        XCTAssertEqual(ingest(765, counter: 6, after: 1500), .alerting(clearingCount: 0))

        // Two consecutive readings <= 750 clear back to normal.
        ingest(730, counter: 7, after: 1800)
        XCTAssertEqual(ingest(680, counter: 8, after: 2100), .normal)
    }

    func testFallbackDistinctDetectionWithoutCounterByte() {
        XCTAssertEqual(ingest(820, counter: nil, after: 0, age: 10), .pendingHigh(consecutive: 1))
        XCTAssertEqual(ingest(820, counter: nil, after: 30, age: 40), .pendingHigh(consecutive: 1))
        XCTAssertEqual(ingest(835, counter: nil, after: 295, age: 3), .alerting(clearingCount: 0))
    }
}
