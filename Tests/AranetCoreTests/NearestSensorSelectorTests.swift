import Foundation
import Testing
@testable import AranetCore

struct NearestSensorSelectorTests {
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
            payload: smartHomeDisabled ? .smartHomeDisabled : .reading(sample),
            at: start.addingTimeInterval(seconds)
        )
    }

    @Test
    func picksStrongestSensorAndResistsSmallFluctuations() {
        var selector = NearestSensorSelector(rssiAlpha: 0.5, switchHoldSeconds: 30.0)

        observe(&selector, "office", rssi: -60)
        observe(&selector, "hall", rssi: -65)
        #expect(selector.activeSensorID == "office")

        // CoreBluetooth unavailable RSSI sentinel (127) must not corrupt smoothed RSSI.
        observe(&selector, "office", rssi: 127, after: 5)
        #expect(selector.sensors["office"]?.smoothedRSSI == -60.0)

        // Hall briefly gets slightly stronger (-57.5 vs -60 < 6 dB margin): should NOT switch.
        observe(&selector, "hall", rssi: -55, after: 10)
        observe(&selector, "hall", rssi: -55, after: 50)
        #expect(selector.activeSensorID == "office")
    }

    @Test
    func switchesAfterSustainedStrongerSignal() {
        var selector = NearestSensorSelector(rssiAlpha: 1.0, switchHoldSeconds: 30.0)

        observe(&selector, "office", rssi: -75)
        observe(&selector, "bedroom", rssi: -55, after: 10)
        #expect(selector.activeSensorID == "office")

        observe(&selector, "bedroom", rssi: -55, after: 35)
        #expect(selector.activeSensorID == "office")

        observe(&selector, "bedroom", rssi: -55, after: 41)
        #expect(selector.activeSensorID == "bedroom")
    }

    @Test
    func failsOverWhenActiveSensorGoesStaleOrDisablesSmartHome() {
        var selector = NearestSensorSelector(rssiAlpha: 1.0, switchHoldSeconds: 30.0)

        observe(&selector, "office", rssi: -55)
        observe(&selector, "hall", rssi: -80)
        #expect(selector.activeSensorID == "office")

        // Office turns off Smart Home: stale reading is cleared and selection falls back to hall.
        observe(&selector, "office", rssi: -55, after: 10, smartHomeDisabled: true)
        #expect(selector.sensors["office"]?.reading == nil)
        #expect(selector.activeSensorID == "hall")

        // Re-enable office, then let it go silent past activeTimeoutSeconds (120s).
        observe(&selector, "office", rssi: -55, after: 20)
        observe(&selector, "office", rssi: -55, after: 60)
        #expect(selector.activeSensorID == "office")
        observe(&selector, "hall", rssi: -80, after: 190)
        #expect(selector.activeSensorID == "hall")
    }

    @Test
    func singlePacketDoesNotPromoteViaTimerOnlySelection() {
        var selector = NearestSensorSelector(rssiAlpha: 1.0, switchHoldSeconds: 30.0, activeTimeoutSeconds: 300.0)

        observe(&selector, "office", rssi: -75, after: 0)
        observe(&selector, "spoof", rssi: -45, after: 10)
        #expect(selector.activeSensorID == "office")

        // Timer re-evaluations past switchHoldSeconds must not promote without a fresh challenger observation.
        #expect(selector.select(at: start.addingTimeInterval(45)) == "office")
        #expect(selector.select(at: start.addingTimeInterval(100)) == "office")

        // A fresh observation at/after hold deadline confirms sustained proximity and promotes.
        observe(&selector, "spoof", rssi: -45, after: 42)
        #expect(selector.activeSensorID == "spoof")
    }

    @Test
    func unseenPinnedSensorDoesNotFallBackToOtherSensors() {
        var selector = NearestSensorSelector(rssiAlpha: 1.0)
        selector.pinnedSensorID = "home-sensor"

        observe(&selector, "stranger", rssi: -40, after: 0)
        #expect(selector.activeSensorID == nil)

        observe(&selector, "home-sensor", rssi: -80, after: 10)
        #expect(selector.activeSensorID == "home-sensor")
    }

    @Test
    func prunesStaleSensorsAndEnforcesCapacityCap() {
        var selector = NearestSensorSelector(
            rssiAlpha: 1.0,
            activeTimeoutSeconds: 60.0,
            retentionTimeoutSeconds: 120.0,
            maxSensors: 3
        )
        selector.pinnedSensorID = "pinned"

        observe(&selector, "pinned", rssi: -70, after: 0)
        observe(&selector, "nearby-1", rssi: -60, after: 0)
        observe(&selector, "nearby-2", rssi: -65, after: 0)
        #expect(selector.sensors.count == 3)

        // Weaker newcomer while full of reachable sensors is rejected.
        observe(&selector, "weak-flood", rssi: -85, after: 5)
        #expect(selector.sensors.count == 3)
        #expect(selector.sensors["weak-flood"] == nil)

        // Stronger newcomer evicts the weakest non-pinned reachable sensor.
        observe(&selector, "strong-new", rssi: -50, after: 6)
        #expect(selector.sensors.count == 3)
        #expect(selector.sensors["pinned"] != nil)
        #expect(selector.sensors["strong-new"] != nil)
        #expect(selector.sensors["nearby-2"] == nil)

        // After retention window elapses, non-pinned/non-active stale sensors are pruned.
        selector.prune(at: start.addingTimeInterval(200))
        #expect(selector.sensors.count == 1)
        #expect(selector.sensors["pinned"] != nil)
    }

    @Test
    func sanitizesAdvertisedSensorNames() {
        #expect(NearestSensorSelector.sanitizeAdvertisedName("Aranet4\nFake\r\t\u{202E}Name\u{0007}") == "Aranet4 Fake Name")
        #expect(NearestSensorSelector.sanitizeAdvertisedName("   \n\u{202E}\u{0000}  ") == nil)
        #expect(NearestSensorSelector.sanitizeAdvertisedName(String(repeating: "A", count: 100))?.count == 64)

        var selector = NearestSensorSelector()
        selector.observe(
            id: "s1",
            advertisedName: "\u{202E}\n\r",
            rssi: -60,
            payload: .reading(sample),
            at: start
        )
        #expect(selector.sensors["s1"]?.advertisedName == "Aranet4")
    }
}
