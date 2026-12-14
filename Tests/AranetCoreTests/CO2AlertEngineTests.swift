import Foundation
import Testing
@testable import AranetCore

struct CO2AlertEngineTests {
    private let start = Date(timeIntervalSince1970: 1000)
    private var engine = CO2AlertEngine()

    @discardableResult
    private mutating func ingest(
        _ co2: Int,
        sensorID: String = "a",
        counter: UInt8?,
        after seconds: TimeInterval,
        age: Int = 5
    ) -> CO2AlertPhase {
        let reading = AranetReading(
            co2: co2, temperatureC: 21.0, pressureHPa: 1012.0, humidity: 45,
            battery: 85, intervalSeconds: 300, ageSeconds: age, counter: counter
        )
        return engine.ingest(sensorID: sensorID, reading: reading, at: start.addingTimeInterval(seconds))
    }

    @Test
    mutating func fluctuatingAround800DoesNotAlert() {
        #expect(ingest(792, counter: 1, after: 0) == .normal)
        #expect(ingest(805, counter: 2, after: 300) == .pendingHigh(consecutive: 1))
        #expect(ingest(795, counter: 3, after: 600) == .normal)
        #expect(ingest(810, counter: 4, after: 900) == .pendingHigh(consecutive: 1))
        #expect(ingest(798, counter: 5, after: 1200) == .normal)
    }

    @Test
    mutating func duplicateAdvertisementsDoNotDoubleCount() {
        #expect(ingest(830, counter: 10, after: 0, age: 5) == .pendingHigh(consecutive: 1))
        #expect(ingest(830, counter: 10, after: 60, age: 65) == .pendingHigh(consecutive: 1))
        #expect(ingest(845, counter: 11, after: 300, age: 2) == .alerting(clearingCount: 0))
    }

    @Test
    mutating func hysteresisLatchesUntilTwoReadingsAtOrBelow750() {
        ingest(820, counter: 1, after: 0)
        #expect(ingest(850, counter: 2, after: 300).isAlerting)

        // Wobbling between 760 and 825 stays latched.
        #expect(ingest(775, counter: 3, after: 600).isAlerting)
        #expect(ingest(825, counter: 4, after: 900).isAlerting)

        // One reading <= 750 followed by a bounce resets clearing count.
        #expect(ingest(740, counter: 5, after: 1200) == .alerting(clearingCount: 1))
        #expect(ingest(765, counter: 6, after: 1500) == .alerting(clearingCount: 0))

        // Two consecutive readings <= 750 clear back to normal.
        ingest(730, counter: 7, after: 1800)
        #expect(ingest(680, counter: 8, after: 2100) == .normal)
    }

    @Test
    mutating func fallbackDistinctDetectionWithoutCounterByte() {
        #expect(ingest(820, counter: nil, after: 0, age: 10) == .pendingHigh(consecutive: 1))
        #expect(ingest(820, counter: nil, after: 30, age: 40) == .pendingHigh(consecutive: 1))
        #expect(ingest(835, counter: nil, after: 295, age: 3) == .alerting(clearingCount: 0))
    }

    @Test
    mutating func notificationLatchResetsOnClearOrThresholdChangeAndSkipsBelowThreshold() {
        ingest(820, counter: 1, after: 0)
        ingest(850, counter: 2, after: 300)

        // Below-threshold reading is rejected without consuming the latch; valid claim fires once.
        #expect(engine.claimNotification(for: "a", currentCO2: 740) == false)
        #expect(engine.claimNotification(for: "a", currentCO2: 850) == true)
        #expect(engine.claimNotification(for: "a", currentCO2: 850) == false)

        // Hysteresis wobble preserves notified state; full clear resets it for the next episode.
        ingest(740, counter: 3, after: 600)
        #expect(engine.phase(for: "a") == .alerting(clearingCount: 1, notified: true))
        ingest(730, counter: 4, after: 900)
        #expect(engine.phase(for: "a") == .normal)

        ingest(830, counter: 5, after: 1200)
        ingest(860, counter: 6, after: 1500)
        #expect(engine.claimNotification(for: "a", currentCO2: 860) == true)

        // Changing threshold resets both phase and notification latch.
        engine.highThresholdPPM = 900
        #expect(engine.phase(for: "a") == .normal)
        #expect(engine.claimNotification(for: "a", currentCO2: 950) == false)
    }

    @Test
    mutating func rejectsRapidCounterCyclingWithinWallClockFloor() {
        #expect(ingest(900, counter: 1, after: 0) == .pendingHigh(consecutive: 1))
        #expect(ingest(900, counter: 2, after: 1) == .pendingHigh(consecutive: 1))
        #expect(ingest(900, counter: 3, after: 29) == .pendingHigh(consecutive: 1))

        // Distinct measurement at or after wall-clock floor advances normally.
        #expect(ingest(900, counter: 4, after: 30) == .alerting(clearingCount: 0, notified: false))
    }

    @Test
    mutating func enforcesNotificationCooldownAndPrunesEvictedSensors() {
        ingest(900, counter: 1, after: 0)
        ingest(900, counter: 2, after: 30)
        #expect(engine.claimNotification(for: "a", currentCO2: 900, at: start.addingTimeInterval(30)) == true)

        // Rapid clear + re-alert within cooldown window cannot re-notify.
        ingest(500, counter: 3, after: 60)
        ingest(500, counter: 4, after: 90)
        ingest(950, counter: 5, after: 120)
        ingest(950, counter: 6, after: 150)
        #expect(engine.phase(for: "a").isAlerting)
        #expect(engine.claimNotification(for: "a", currentCO2: 950, at: start.addingTimeInterval(150)) == false)

        // Once cooldown elapses, notification is allowed again.
        #expect(engine.claimNotification(for: "a", currentCO2: 950, at: start.addingTimeInterval(630)) == true)

        // Pruning drops evicted sensor states while keeping retained ones.
        ingest(900, sensorID: "b", counter: 1, after: 640)
        #expect(engine.trackedSensorCount == 2)
        engine.prune(retaining: ["a"])
        #expect(engine.trackedSensorCount == 1)
        #expect(engine.phase(for: "b") == .normal)
    }
}
