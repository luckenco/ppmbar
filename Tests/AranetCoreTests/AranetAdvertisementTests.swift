import Foundation
import Testing
@testable import AranetCore

struct AranetAdvertisementTests {
    // Captured Aranet4 manufacturer data (company ID 0x0702 + 22-byte payload):
    // CO2=700, Temp=20.80C, Pressure=1000.0hPa, Humidity=37%, Battery=80%, Interval=300s, Age=156s, Counter=0xF3.
    private let validBytes: [UInt8] = [
        0x02, 0x07,
        0x21, 0x07, 0x00, 0x02, 0x00, 0x12, 0x0f, 0x01,
        0xbc, 0x02, 0xa0, 0x01, 0x10, 0x27, 0x25, 0x50, 0x01, 0x2c, 0x01,
        0x9c, 0x00,
        0xf3
    ]

    @Test
    func decodesWorkedExampleWithAndWithoutLocalName() {
        let data = Data(validBytes)
        guard case .reading(let reading) = AranetAdvertisementParser.parse(
            manufacturerData: data, localName: "Aranet4 12345"
        ) else {
            Issue.record("Expected reading")
            return
        }

        #expect(reading.co2 == 700)
        #expect(abs((reading.temperatureC ?? 0) - 20.80) <= 0.01)
        #expect(abs((reading.pressureHPa ?? 0) - 1000.0) <= 0.05)
        #expect(reading.humidity == 37)
        #expect(reading.battery == 80)
        #expect(reading.intervalSeconds == 300)
        #expect(reading.ageSeconds == 156)
        #expect(reading.counter == 0xf3)

        // Same packet still decodes by length when macOS omits localName.
        #expect(AranetAdvertisementParser.parse(manufacturerData: data, localName: nil) == .reading(reading))
    }

    @Test
    func reportsSmartHomeDisabledWhenBit5Unset() {
        let data = Data([0x02, 0x07, 0x01, 0x07, 0x00, 0x02, 0x00, 0x12, 0x0f])
        #expect(
            AranetAdvertisementParser.parse(manufacturerData: data, localName: "Aranet4 99999")
                == .smartHomeDisabled
        )
    }

    @Test
    func ignoresOtherVendorsAndNonAranet4Devices() {
        // Otherwise valid 24-byte packet with wrong company ID (0x004c = Apple).
        var wrongVendor = validBytes
        wrongVendor[0] = 0x4c
        wrongVendor[1] = 0x00
        #expect(
            AranetAdvertisementParser.parse(manufacturerData: Data(wrongVendor), localName: "Aranet4 12345") == nil
        )

        // Otherwise valid 24-byte packet advertised by an Aranet2 sensor.
        #expect(
            AranetAdvertisementParser.parse(manufacturerData: Data(validBytes), localName: "Aranet2 11111") == nil
        )
    }

    @Test
    func handlesInvalidSentinelValuesDuringCalibration() {
        let data = Data([
            0x02, 0x07,
            0x21, 0x07, 0x00, 0x02, 0x00, 0x12, 0x0f, 0x01,
            0x00, 0x80, // invalid CO2 (bit 15)
            0x00, 0x40, // invalid Temp (bit 14)
            0x00, 0x80, // invalid Pressure (bit 15)
            0xff,       // invalid Humidity (>100)
            0x50, 0x00, 0x2c, 0x01, 0x00, 0x00, 0x01
        ])

        guard case .reading(let reading) = AranetAdvertisementParser.parse(
            manufacturerData: data, localName: "Aranet4 12345"
        ) else {
            Issue.record("Expected reading")
            return
        }

        #expect(reading.co2 == nil)
        #expect(reading.temperatureC == nil)
        #expect(reading.pressureHPa == nil)
        #expect(reading.humidity == nil)
    }

    @Test
    func elapsedTimeStalenessAccountsForTimeSinceObservation() {
        let reading = AranetReading(
            co2: 700, temperatureC: 21.0, pressureHPa: 1013.0, humidity: 45,
            battery: 80, intervalSeconds: 300, ageSeconds: 10, counter: 1
        )
        let observedAt = Date(timeIntervalSince1970: 1000)

        #expect(!reading.isStale(observedAt: observedAt, now: observedAt.addingTimeInterval(350)))
        #expect(reading.isStale(observedAt: observedAt, now: observedAt.addingTimeInterval(351)))
        #expect(!reading.isStale(observedAt: observedAt, now: observedAt.addingTimeInterval(650), scanIntervalSeconds: 300))
        #expect(reading.isStale(observedAt: observedAt, now: observedAt.addingTimeInterval(651), scanIntervalSeconds: 300))

        let overdueOnArrival = AranetReading(
            co2: 700, temperatureC: 21.0, pressureHPa: 1013.0, humidity: 45,
            battery: 80, intervalSeconds: 300, ageSeconds: 361, counter: 1
        )
        #expect(overdueOnArrival.isStale(observedAt: observedAt, now: observedAt, scanIntervalSeconds: 300))
    }
}
