import Foundation
import XCTest
@testable import AranetCore

final class NearestSensorSelectorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1000)
    private let sample = AranetReading(
        co2: 650, temperatureC: 21.0, pressureHPa: 1013.0, humidity: 45,
        battery: 90, intervalSeconds: 300, ageSeconds: 10, counter: 1
    )

    private func observe(
        _ selector: inout NearestSensorSelector,
        _ id: String,
        rssi: Int,
        after seconds: TimeInterval = 0,
        smartHomeDisabled: Bool = false
    ) {
        selector.observe(
            id: id,
            advertisedName: nil,
            rssi: rssi,
            reading: smartHomeDisabled ? nil : sample,
            smartHomeDisabled: smartHomeDisabled,
            at: start.addingTimeInterval(seconds)
        )
    }

    func testPicksStrongestSensorAndResistsSmallFluctuations() {
        var selector = NearestSensorSelector(rssiAlpha: 0.5, switchHoldSeconds: 30.0)

        observe(&selector, "office", rssi: -60)
        observe(&selector, "hall", rssi: -65)
        XCTAssertEqual(selector.activeSensorID, "office")

        // CoreBluetooth unavailable RSSI sentinel (127) must not corrupt smoothed RSSI.
        observe(&selector, "office", rssi: 127, after: 5)
        XCTAssertEqual(selector.sensors["office"]?.smoothedRSSI, -60.0)

        // Hall briefly gets slightly stronger (-57.5 vs -60 < 6 dB margin): should NOT switch.
        observe(&selector, "hall", rssi: -55, after: 10)
        observe(&selector, "hall", rssi: -55, after: 50)
        XCTAssertEqual(selector.activeSensorID, "office")
    }

    func testSwitchesAfterSustainedStrongerSignal() {
        var selector = NearestSensorSelector(rssiAlpha: 1.0, switchHoldSeconds: 30.0)

        observe(&selector, "office", rssi: -75)
        observe(&selector, "bedroom", rssi: -55, after: 10)
        XCTAssertEqual(selector.activeSensorID, "office")

        observe(&selector, "bedroom", rssi: -55, after: 35)
        XCTAssertEqual(selector.activeSensorID, "office")

        observe(&selector, "bedroom", rssi: -55, after: 41)
        XCTAssertEqual(selector.activeSensorID, "bedroom")
    }

    func testFailsOverWhenActiveSensorGoesStaleOrDisablesSmartHome() {
        var selector = NearestSensorSelector(rssiAlpha: 1.0, switchHoldSeconds: 30.0)

        observe(&selector, "office", rssi: -55)
        observe(&selector, "hall", rssi: -80)
        XCTAssertEqual(selector.activeSensorID, "office")

        // Office turns off Smart Home: stale reading is cleared and selection falls back to hall.
        observe(&selector, "office", rssi: -55, after: 10, smartHomeDisabled: true)
        XCTAssertNil(selector.sensors["office"]?.reading)
        XCTAssertEqual(selector.activeSensorID, "hall")

        // Re-enable office, then let it go silent past activeTimeoutSeconds (120s).
        observe(&selector, "office", rssi: -55, after: 20)
        observe(&selector, "office", rssi: -55, after: 60)
        XCTAssertEqual(selector.activeSensorID, "office")
        observe(&selector, "hall", rssi: -80, after: 190)
        XCTAssertEqual(selector.activeSensorID, "hall")
    }
}
