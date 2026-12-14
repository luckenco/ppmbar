import Foundation

public struct DiscoveredSensor: Sendable, Equatable {
    public let id: String
    public var advertisedName: String
    public var smoothedRSSI: Double
    public var lastRSSI: Int
    public var lastSeen: Date
    public var payload: SensorPayload

    public var reading: AranetReading? {
        if case .reading(let reading) = payload { return reading }
        return nil
    }
}

/// Picks the nearest Aranet4 sensor using smoothed RSSI with hysteresis and hold time so
/// sensors at similar distances do not flap back and forth.
public struct NearestSensorSelector: Sendable {
    public let rssiAlpha: Double
    public let switchMarginDb: Double
    public let switchHoldSeconds: TimeInterval
    public var activeTimeoutSeconds: TimeInterval
    public var retentionTimeoutSeconds: TimeInterval
    public let maxSensors: Int

    public private(set) var sensors: [String: DiscoveredSensor] = [:]
    public private(set) var activeSensorID: String?
    public var pinnedSensorID: String?

    private var challenger: (id: String, since: Date)?

    public init(
        rssiAlpha: Double = 0.25,
        switchMarginDb: Double = 6.0,
        switchHoldSeconds: TimeInterval = 35.0,
        activeTimeoutSeconds: TimeInterval = 120.0,
        retentionTimeoutSeconds: TimeInterval = 1800.0,
        maxSensors: Int = 64
    ) {
        self.rssiAlpha = rssiAlpha
        self.switchMarginDb = switchMarginDb
        self.switchHoldSeconds = switchHoldSeconds
        self.activeTimeoutSeconds = activeTimeoutSeconds
        self.retentionTimeoutSeconds = retentionTimeoutSeconds
        self.maxSensors = maxSensors
    }

    /// Strips control and Unicode format/BiDi scalars from untrusted BLE names, collapses whitespace, and caps length.
    public static func sanitizeAdvertisedName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let filtered = String(String.UnicodeScalarView(raw.unicodeScalars.filter { scalar in
            if scalar.properties.isWhitespace { return true }
            let category = scalar.properties.generalCategory
            return category != .control && category != .format && category != .lineSeparator && category != .paragraphSeparator
        }))
        let collapsed = filtered.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? nil : String(collapsed.prefix(64))
    }

    @discardableResult
    public mutating func observe(
        id: String,
        advertisedName: String?,
        rssi: Int,
        payload: SensorPayload,
        at now: Date
    ) -> String? {
        // CoreBluetooth reports 127 when RSSI is unavailable.
        let validRSSI = (rssi < 0 && rssi > -127) ? rssi : nil
        let sanitizedName = Self.sanitizeAdvertisedName(advertisedName)

        if var existing = sensors[id] {
            if let name = sanitizedName {
                existing.advertisedName = name
            }
            if let validRSSI {
                existing.smoothedRSSI = rssiAlpha * Double(validRSSI) + (1.0 - rssiAlpha) * existing.smoothedRSSI
                existing.lastRSSI = validRSSI
            }
            existing.lastSeen = now
            existing.payload = payload
            sensors[id] = existing
        } else {
            let initialRSSI = validRSSI ?? -95
            if sensors.count >= maxSensors {
                prune(at: now)
            }
            if sensors.count >= maxSensors {
                guard let victim = evictionCandidate(at: now) else {
                    return select(at: now)
                }
                let victimReachable = isReachable(victim, at: now)
                if id != pinnedSensorID && victimReachable && Double(initialRSSI) <= victim.smoothedRSSI {
                    return select(at: now)
                }
                sensors.removeValue(forKey: victim.id)
                if challenger?.id == victim.id {
                    challenger = nil
                }
            }
            sensors[id] = DiscoveredSensor(
                id: id,
                advertisedName: sanitizedName ?? "Aranet4",
                smoothedRSSI: Double(initialRSSI),
                lastRSSI: initialRSSI,
                lastSeen: now,
                payload: payload
            )
        }

        return select(at: now)
    }

    public mutating func prune(at now: Date) {
        let retention = max(retentionTimeoutSeconds, activeTimeoutSeconds * 2)
        for (id, sensor) in sensors where id != pinnedSensorID && id != activeSensorID {
            if now.timeIntervalSince(sensor.lastSeen) > retention {
                sensors.removeValue(forKey: id)
                if challenger?.id == id {
                    challenger = nil
                }
            }
        }
    }

    @discardableResult
    public mutating func select(at now: Date) -> String? {
        if let pinned = pinnedSensorID {
            activeSensorID = sensors[pinned] != nil ? pinned : nil
            challenger = nil
            return activeSensorID
        }

        var strongestWithReading: DiscoveredSensor?
        var strongestReachable: DiscoveredSensor?
        for sensor in sensors.values where isReachable(sensor, at: now) {
            if strongestReachable.map({ isWeaker($0, sensor) }) ?? true {
                strongestReachable = sensor
            }
            if sensor.reading != nil, strongestWithReading.map({ isWeaker($0, sensor) }) ?? true {
                strongestWithReading = sensor
            }
        }

        let preferReadings = strongestWithReading != nil
        guard let strongest = preferReadings ? strongestWithReading : strongestReachable else {
            challenger = nil
            return activeSensorID
        }

        guard let currentID = activeSensorID,
              let current = sensors[currentID],
              isReachable(current, at: now),
              (!preferReadings || current.reading != nil) else {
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
            if strongest.lastSeen > currentChallenger.since,
               strongest.lastSeen.timeIntervalSince(currentChallenger.since) >= switchHoldSeconds {
                activeSensorID = strongest.id
                challenger = nil
            }
        } else {
            challenger = (id: strongest.id, since: now)
        }

        return activeSensorID
    }

    private func evictionCandidate(at now: Date) -> DiscoveredSensor? {
        let evictable = sensors.values.filter { $0.id != pinnedSensorID && $0.id != activeSensorID }
        if let unreachable = evictable
            .filter({ !isReachable($0, at: now) })
            .min(by: { $0.lastSeen != $1.lastSeen ? $0.lastSeen < $1.lastSeen : $0.id > $1.id }) {
            return unreachable
        }
        return evictable.min(by: isWeaker(_:_:))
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
