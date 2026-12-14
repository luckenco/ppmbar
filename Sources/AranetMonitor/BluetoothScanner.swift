import AppKit
import AranetCore
import CoreBluetooth
import Foundation

@MainActor
final class BluetoothScanner: NSObject, CBCentralManagerDelegate {
    private let scanWindowSeconds: TimeInterval = 6.0

    private var central: CBCentralManager!
    private var cycleTimer: Timer?
    private var hasDiscoveredSensor = false

    var scanIntervalSeconds: Int = 300 {
        didSet {
            if scanIntervalSeconds != oldValue, central.state == .poweredOn {
                startScanWindow()
            }
        }
    }

    private(set) var bluetoothState: CBManagerState = .unknown
    var onStateChange: ((CBManagerState) -> Void)?
    /// Passes a decoded Aranet4 reading, or `nil` when the sensor has Smart Home integrations disabled.
    var onAdvertisement: ((String, String?, Int, AranetReading?) -> Void)?

    override init() {
        super.init()
        self.central = CBCentralManager(delegate: self, queue: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        stopScanning()
    }

    private func stopScanning() {
        cycleTimer?.invalidate()
        cycleTimer = nil
        if central.isScanning {
            central.stopScan()
        }
    }

    @objc private func handleWake() {
        startScanWindow()
    }

    private func startScanWindow() {
        cycleTimer?.invalidate()
        guard central.state == .poweredOn else { return }

        if !central.isScanning {
            central.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
        }

        if hasDiscoveredSensor {
            cycleTimer = Timer.scheduledTimer(withTimeInterval: scanWindowSeconds, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.enterIdleWindow()
                }
            }
        }
    }

    private func enterIdleWindow() {
        cycleTimer?.invalidate()
        if central.isScanning {
            central.stopScan()
        }

        let idleSeconds = max(10.0, TimeInterval(scanIntervalSeconds) - scanWindowSeconds)
        cycleTimer = Timer.scheduledTimer(withTimeInterval: idleSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.startScanWindow()
            }
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            bluetoothState = state
            onStateChange?(state)
            if state == .poweredOn {
                startScanWindow()
            } else {
                stopScanning()
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data else {
            return
        }

        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let reading: AranetReading?
        switch AranetAdvertisementParser.parse(manufacturerData: mfgData, localName: localName) {
        case .reading(let decoded):
            reading = decoded
        case .smartHomeDisabled:
            reading = nil
        case .ignored:
            return
        }

        let id = peripheral.identifier.uuidString
        let rssiValue = RSSI.intValue

        MainActor.assumeIsolated {
            if !hasDiscoveredSensor {
                hasDiscoveredSensor = true
                startScanWindow()
            }
            onAdvertisement?(id, localName, rssiValue, reading)
        }
    }
}
