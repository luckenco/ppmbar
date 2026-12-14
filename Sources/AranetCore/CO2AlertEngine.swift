import Foundation

public enum CO2AlertPhase: Sendable, Equatable {
    case normal
    case pendingHigh(consecutive: Int)
    case alerting(clearingCount: Int, notified: Bool = false)

    public var isAlerting: Bool {
        if case .alerting = self { return true }
        return false
    }
}

/// Debounced per-sensor CO2 alert state machine.
///
/// Ignores repeated BLE ads for the same on-device measurement, requires `requiredReadings`
/// consecutive distinct measurements >= `highThresholdPPM` to enter `.alerting`, and latches
/// until `requiredReadings` consecutive distinct measurements drop <= (`highThresholdPPM - hysteresisPPM`).
public struct CO2AlertEngine: Sendable {
    private struct SensorState: Sendable {
        var phase: CO2AlertPhase = .normal
        var lastCounter: UInt8?
        var lastMeasuredAt: Date?
    }

    public var highThresholdPPM: Int {
        didSet {
            if highThresholdPPM != oldValue {
                for id in states.keys {
                    states[id]?.phase = .normal
                }
            }
        }
    }
    public let hysteresisPPM: Int
    public let requiredReadings: Int

    private var states: [String: SensorState] = [:]

    public init(highThresholdPPM: Int = 800, hysteresisPPM: Int = 50, requiredReadings: Int = 2) {
        self.highThresholdPPM = highThresholdPPM
        self.hysteresisPPM = hysteresisPPM
        self.requiredReadings = requiredReadings
    }

    public var clearThresholdPPM: Int {
        highThresholdPPM - hysteresisPPM
    }

    @discardableResult
    public mutating func ingest(sensorID: String, reading: AranetReading, at now: Date) -> CO2AlertPhase {
        var state = states[sensorID] ?? SensorState()
        let measuredAt = now.addingTimeInterval(-TimeInterval(reading.ageSeconds))
        guard let co2 = reading.co2, isDistinctMeasurement(reading, measuredAt: measuredAt, previous: state) else {
            return state.phase
        }

        state.lastCounter = reading.counter
        state.lastMeasuredAt = measuredAt
        state.phase = nextPhase(from: state.phase, co2: co2)
        states[sensorID] = state
        return state.phase
    }

    public func phase(for sensorID: String) -> CO2AlertPhase {
        states[sensorID]?.phase ?? .normal
    }

    public mutating func claimNotification(for sensorID: String, currentCO2: Int) -> Bool {
        guard currentCO2 >= highThresholdPPM,
              case .alerting(let clearingCount, notified: false) = states[sensorID]?.phase else {
            return false
        }
        states[sensorID]?.phase = .alerting(clearingCount: clearingCount, notified: true)
        return true
    }

    private func nextPhase(from phase: CO2AlertPhase, co2: Int) -> CO2AlertPhase {
        let consecutive: Int
        switch phase {
        case .normal:
            consecutive = 0
        case .pendingHigh(let count):
            consecutive = count
        case .alerting(let clearingCount, let notified):
            guard co2 <= clearThresholdPPM else {
                return .alerting(clearingCount: 0, notified: notified)
            }
            let next = clearingCount + 1
            return next >= requiredReadings ? .normal : .alerting(clearingCount: next, notified: notified)
        }

        guard co2 >= highThresholdPPM else { return .normal }
        let next = consecutive + 1
        return next >= requiredReadings
            ? .alerting(clearingCount: 0, notified: false)
            : .pendingHigh(consecutive: next)
    }

    private func isDistinctMeasurement(_ reading: AranetReading, measuredAt: Date, previous: SensorState) -> Bool {
        guard let lastMeasuredAt = previous.lastMeasuredAt else {
            return true
        }

        let minStep = TimeInterval(max(reading.intervalSeconds, 60)) * 0.5

        if let counter = reading.counter, let lastCounter = previous.lastCounter {
            return counter != lastCounter || measuredAt.timeIntervalSince(lastMeasuredAt) >= minStep * 2
        }

        return measuredAt.timeIntervalSince(lastMeasuredAt) >= minStep
    }
}
