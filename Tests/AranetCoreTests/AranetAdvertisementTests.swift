import Foundation
import XCTest
@testable import AranetCore

final class AranetAdvertisementTests: XCTestCase {
    // Captured Aranet4 manufacturer data (company ID 0x0702 + 22-byte payload):
    // CO2=700, Temp=20.80C, Pressure=1000.0hPa, Humidity=37%, Battery=80%, Interval=300s, Age=156s, Counter=0xF3.
    private let validBytes: [UInt8] = [
        0x02, 0x07,
        0x21, 0x07, 0x00, 0x02, 0x00, 0x12, 0x0f, 0x01,
        0xbc, 0x02, 0xa0, 0x01, 0x10, 0x27, 0x25, 0x50, 0x01, 0x2c, 0x01,
        0x9c, 0x00,
        0xf3
    ]

    func testDecodesWorkedExampleWithAndWithoutLocalName() {
        let data = Data(validBytes)
        guard case .reading(let reading) = AranetAdvertisementParser.parse(
            manufacturerData: data, localName: "Aranet4 12345"
        ) else {
            return XCTFail("Expected reading")
        }

        XCTAssertEqual(reading.co2, 700)
        XCTAssertEqual(reading.temperatureC ?? 0, 20.80, accuracy: 0.01)
        XCTAssertEqual(reading.pressureHPa ?? 0, 1000.0, accuracy: 0.05)
        XCTAssertEqual(reading.humidity, 37)
        XCTAssertEqual(reading.battery, 80)
        XCTAssertEqual(reading.intervalSeconds, 300)
        XCTAssertEqual(reading.ageSeconds, 156)
        XCTAssertEqual(reading.counter, 0xf3)
        XCTAssertFalse(reading.isStale)

        // Same packet still decodes by length when macOS omits localName.
        XCTAssertEqual(AranetAdvertisementParser.parse(manufacturerData: data, localName: nil), .reading(reading))
    }

    func testReportsSmartHomeDisabledWhenBit5Unset() {
        let data = Data([0x02, 0x07, 0x01, 0x07, 0x00, 0x02, 0x00, 0x12, 0x0f])
        XCTAssertEqual(
            AranetAdvertisementParser.parse(manufacturerData: data, localName: "Aranet4 99999"),
            .smartHomeDisabled
        )
    }

    func testIgnoresOtherVendorsAndNonAranet4Devices() {
        // Otherwise valid 24-byte packet with wrong company ID (0x004c = Apple).
        var wrongVendor = validBytes
        wrongVendor[0] = 0x4c
        wrongVendor[1] = 0x00
        XCTAssertEqual(
            AranetAdvertisementParser.parse(manufacturerData: Data(wrongVendor), localName: "Aranet4 12345"),
            .ignored
        )

        // Otherwise valid 24-byte packet advertised by an Aranet2 sensor.
        XCTAssertEqual(
            AranetAdvertisementParser.parse(manufacturerData: Data(validBytes), localName: "Aranet2 11111"),
            .ignored
        )
    }

    func testHandlesInvalidSentinelValuesDuringCalibration() {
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
            return XCTFail("Expected reading")
        }

        XCTAssertNil(reading.co2)
        XCTAssertNil(reading.temperatureC)
        XCTAssertNil(reading.pressureHPa)
        XCTAssertNil(reading.humidity)
    }
}
