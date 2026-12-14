import Foundation

public struct AranetReading: Sendable, Equatable {
    public let co2: Int?
    public let temperatureC: Double?
    public let pressureHPa: Double?
    public let humidity: Int?
    public let battery: Int
    public let intervalSeconds: Int
    public let ageSeconds: Int
    public let counter: UInt8?

    public init(
        co2: Int?,
        temperatureC: Double?,
        pressureHPa: Double?,
        humidity: Int?,
        battery: Int,
        intervalSeconds: Int,
        ageSeconds: Int,
        counter: UInt8?
    ) {
        self.co2 = co2
        self.temperatureC = temperatureC
        self.pressureHPa = pressureHPa
        self.humidity = humidity
        self.battery = battery
        self.intervalSeconds = intervalSeconds
        self.ageSeconds = ageSeconds
        self.counter = counter
    }

    public func totalAgeSeconds(observedAt: Date, now: Date) -> Int {
        ageSeconds + max(0, Int(now.timeIntervalSince(observedAt)))
    }

    public func isStale(observedAt: Date, now: Date, scanIntervalSeconds: Int = 0) -> Bool {
        intervalSeconds > 0 && (
            ageSeconds > intervalSeconds + 60
                || totalAgeSeconds(observedAt: observedAt, now: now) > intervalSeconds + scanIntervalSeconds + 60
        )
    }
}

public enum SensorPayload: Sendable, Equatable {
    case reading(AranetReading)
    case smartHomeDisabled
}

public enum AranetAdvertisementParser {
    /// SAF Tehnika Bluetooth SIG company identifier (0x0702, little-endian: 0x02 0x07).
    public static let companyID: UInt16 = 0x0702

    /// Parse CoreBluetooth's `CBAdvertisementDataManufacturerDataKey` blob (starts with 2-byte company ID).
    public static func parse(manufacturerData: Data, localName: String?) -> SensorPayload? {
        guard manufacturerData.count >= 3, u16LE(manufacturerData, at: 0) == companyID else {
            return nil
        }

        if let name = localName,
           name.hasPrefix("Aranet2") || name.hasPrefix("AranetRn") || name.hasPrefix("AranetRad") {
            return nil
        }

        let payloadLength = manufacturerData.count - 2
        let isAranet4 = (localName?.hasPrefix("Aranet4") ?? false) || payloadLength == 7 || payloadLength == 22
        guard isAranet4 else {
            return nil
        }

        // Bit 5 of flags byte (payload offset 0, raw offset 2) indicates Smart Home integrations enabled.
        let flags = manufacturerData[manufacturerData.startIndex + 2]
        guard (flags & 0x20) != 0 else {
            return .smartHomeDisabled
        }

        guard payloadLength >= 21 else {
            return nil
        }

        return .reading(decodeReading(manufacturerData))
    }

    private static func decodeReading(_ data: Data) -> AranetReading {
        // Offsets include the 2-byte company ID prefix (payload starts at offset 2, fields at offset 10).
        let base = data.startIndex
        let co2Raw = u16LE(data, at: 10)
        let tempRaw = u16LE(data, at: 12)
        let pressureRaw = u16LE(data, at: 14)
        let humidityRaw = data[base + 16]
        let battery = Int(data[base + 17])
        let interval = Int(u16LE(data, at: 19))
        let age = Int(u16LE(data, at: 21))
        let counter: UInt8? = data.count >= 24 ? data[base + 23] : nil

        let co2 = ((co2Raw & 0x8000) != 0 || co2Raw == 0) ? nil : Int(co2Raw)
        let temperatureC = (tempRaw & 0xC000) == 0x4000 ? nil : Double(Int16(bitPattern: tempRaw)) * 0.05
        let pressureHPa = (pressureRaw & 0x8000) != 0 ? nil : Double(pressureRaw) * 0.1
        let humidity = humidityRaw <= 100 ? Int(humidityRaw) : nil

        return AranetReading(
            co2: co2,
            temperatureC: temperatureC,
            pressureHPa: pressureHPa,
            humidity: humidity,
            battery: min(battery, 100),
            intervalSeconds: interval,
            ageSeconds: age,
            counter: counter
        )
    }

    private static func u16LE(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }
}
