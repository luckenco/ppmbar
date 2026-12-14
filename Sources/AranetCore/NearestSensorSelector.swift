import Foundation

public struct DiscoveredSensor: Sendable, Equatable {
    public let id: String
    public var advertisedName: String
    public var smoothedRSSI: Double
    public var lastRSSI: Int
    public var lastSeen: Date
    public var reading: AranetReading?
    public var smartHomeDisabled: Bool
}

/// Picks the nearest Aranet4 sensor using smoothed RSSI with hysteresis and hold time so
/// sensors at similar distances do not flap back and forth.
public struct NearestSensorSelector: Sendable {
    public let rssiAlpha: Double
    public let switchMarginDb: Double
    public let switchHoldSeconds: TimeInterval
    public var activeTimeoutSeconds: TimeInterval

    public private(set) var sensors: [String: DiscoveredSensor] = [:]
    public private(set) var activeSensorID: String?
    public var pinnedSensorID: String?

    private var challenger: (id: String, since: Date)?

    public init(
        rssiAlpha: Double = 0.25,
        switchMarginDb: Double = 6.0,
        switchHoldSeconds: TimeInterval = 35.0,
        activeTimeoutSeconds: TimeInterval = 120.0
    ) {
        self.rssiAlpha = rssiAlpha
        self.switchMarginDb = switchMarginDb
        self.switchHoldSeconds = switchHoldSeconds
        self.activeTimeoutSeconds = activeTimeoutSeconds
    }

    @discardableResult
    public mutating func observe(
        id: String,
        advertisedName: String?,
        rssi: Int,
        reading: AranetReading?,
        smartHomeDisabled: Bool = false,
        at now: Date
    ) -> String? {
        // CoreBluetooth reports 127 when RSSI is unavailable.
        let validRSSI = (rssi < 0 && rssi > -127) ? rssi : nil

        if var existing = sensors[id] {
            if let name = advertisedName, !name.isEmpty {
                existing.advertisedName = name
            }
            if let validRSSI {
                existing.smoothedRSSI = rssiAlpha * Double(validRSSI) + (1.0 - rssiAlpha) * existing.smoothedRSSI
                existing.lastRSSI = validRSSI
            }
            existing.lastSeen = now
            if let reading {
                existing.reading = reading
                existing.smartHomeDisabled = false
            } else if smartHomeDisabled {
                existing.reading = nil
                existing.smartHomeDisabled = true
            }
            sensors[id] = existing
        } else {
            let initialRSSI = validRSSI ?? -95
            sensors[id] = DiscoveredSensor(
                id: id,
                advertisedName: advertisedName ?? "Aranet4",
                smoothedRSSI: Double(initialRSSI),
                lastRSSI: initialRSSI,
                lastSeen: now,
                reading: reading,
                smartHomeDisabled: smartHomeDisabled
            )
        }

        return select(at: now)
    }

    @discardableResult
    public mutating func select(at now: Date) -> String? {
        if let pinned = pinnedSensorID, sensors[pinned] != nil {
            activeSensorID = pinned
            challenger = nil
            return pinned
        }

        let reachable = sensors.values.filter { isReachable($0, at: now) }
        let withReadings = reachable.filter { $0.reading != nil }
        let candidates = withReadings.isEmpty ? reachable : withReadings

        guard let strongest = candidates.max(by: isWeaker(_:_:)) else {
            challenger = nil
            return activeSensorID
        }

        guard let currentID = activeSensorID,
              let current = candidates.first(where: { $0.id == currentID }) else {
            activeSensorID = strongest.id
            challenger = nil
            return activeSensorID
        }

        guard strongest.id != current.id,
              strongest.smoothedRSSI - current.smoothedRSSI >= switchMarginDb else {
            challenger = nil
            return activeSensorID
        }

        if let currentChallenger = challenger, currentChallenger.id == strongest.id {
            if now.timeIntervalSince(currentChallenger.since) >= switchHoldSeconds {
                activeSensorID = strongest.id
                challenger = nil
            }
        } else {
            challenger = (id: strongest.id, since: now)
        }

        return activeSensorID
    }

    public var activeSensor: DiscoveredSensor? {
        activeSensorID.flatMap { sensors[$0] }
    }

    public var sortedSensors: [DiscoveredSensor] {
        sensors.values.sorted { isWeaker($1, $0) }
    }

    public func isReachable(_ sensor: DiscoveredSensor, at now: Date) -> Bool {
        now.timeIntervalSince(sensor.lastSeen) <= activeTimeoutSeconds
    }

    private func isWeaker(_ lhs: DiscoveredSensor, _ rhs: DiscoveredSensor) -> Bool {
        lhs.smoothedRSSI != rhs.smoothedRSSI ? lhs.smoothedRSSI < rhs.smoothedRSSI : lhs.id > rhs.id
    }
}
