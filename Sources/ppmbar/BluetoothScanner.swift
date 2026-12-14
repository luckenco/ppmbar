import AppKit
import AranetCore
import CoreBluetooth
import Foundation

@MainActor
final class BluetoothScanner: NSObject, CBCentralManagerDelegate {
    private enum ScanPhase {
        case inactive
        case discovering(Timer)
        case scanningWindow(Timer)
        case idleWindow(Timer)
    }

    private let discoveryTimeoutSeconds: TimeInterval = 30.0
    private let scanWindowSeconds: TimeInterval = 6.0

    private var central: CBCentralManager?
    private var phase: ScanPhase = .inactive

    var scanIntervalSeconds: Int = 300 {
        didSet {
            guard scanIntervalSeconds != oldValue else { return }
            switch phase {
            case .scanningWindow, .idleWindow:
                enterScanningWindow()
            case .inactive, .discovering:
                break
            }
        }
    }

    private(set) var bluetoothState: CBManagerState = .unknown
    var onStateChange: ((CBManagerState) -> Void)?
    var onAdvertisement: ((String, String?, Int, SensorPayload) -> Void)?

    func start() {
        guard central == nil else { return }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        central?.delegate = nil
        transition(to: .inactive)
        central = nil
    }

    @objc private func handleWake() {
        guard central?.state == .poweredOn else { return }
        // Force a clean scan restart because CoreBluetooth can stay wedged after sleep.
        if central?.isScanning == true {
            central?.stopScan()
        }
        switch phase {
        case .discovering, .inactive:
            enterDiscovering()
        case .scanningWindow, .idleWindow:
            enterScanningWindow()
        }
    }

    private func enterDiscovering() {
        let timer = Timer.scheduledTimer(withTimeInterval: discoveryTimeoutSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.enterIdleWindow()
            }
        }
        transition(to: .discovering(timer))
    }

    private func enterScanningWindow() {
        let timer = Timer.scheduledTimer(withTimeInterval: scanWindowSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.enterIdleWindow()
            }
        }
        transition(to: .scanningWindow(timer))
    }

    private func enterIdleWindow() {
        let idleSeconds = max(10.0, TimeInterval(scanIntervalSeconds) - scanWindowSeconds)
        let timer = Timer.scheduledTimer(withTimeInterval: idleSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.enterScanningWindow()
            }
        }
        transition(to: .idleWindow(timer))
    }

    private func transition(to newPhase: ScanPhase) {
        switch phase {
        case .discovering(let timer), .scanningWindow(let timer), .idleWindow(let timer):
            timer.invalidate()
        case .inactive:
            break
        }

        phase = newPhase

        switch newPhase {
        case .discovering, .scanningWindow:
            if let central, central.state == .poweredOn, !central.isScanning {
                central.scanForPeripherals(
                    withServices: nil,
                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
                )
            }
        case .inactive, .idleWindow:
            if central?.isScanning == true {
                central?.stopScan()
            }
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            bluetoothState = state
            onStateChange?(state)
            if state == .poweredOn {
                enterDiscovering()
            } else {
                transition(to: .inactive)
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
        guard let payload = AranetAdvertisementParser.parse(manufacturerData: mfgData, localName: localName) else {
            return
        }

        let id = peripheral.identifier.uuidString
        let rssiValue = RSSI.intValue

        MainActor.assumeIsolated {
            if case .discovering = phase, case .reading = payload {
                enterScanningWindow()
            }
            onAdvertisement?(id, localName, rssiValue, payload)
        }
    }
}
