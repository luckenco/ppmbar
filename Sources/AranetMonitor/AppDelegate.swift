import AppKit
import AranetCore
import CoreBluetooth
import Foundation
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let settings = SettingsStore()
    private let notifications = NotificationManager()
    let scanner = BluetoothScanner()

    var selector = NearestSensorSelector()
    var alertEngine = CO2AlertEngine()
    private var notifiedAlertSensors: Set<String> = []

    private var statusItem: NSStatusItem!
    var menu: NSMenu!
    private var refreshTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        selector.pinnedSensorID = settings.pinnedSensorID
        alertEngine.highThresholdPPM = settings.highThresholdPPM
        applyScanInterval(settings.scanIntervalSeconds)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        scanner.onStateChange = { [weak self] _ in
            self?.updateStatusItem()
        }
        scanner.onAdvertisement = { [weak self] sensorID, name, rssi, reading in
            self?.handleAdvertisement(sensorID: sensorID, name: name, rssi: rssi, reading: reading)
        }

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.selector.select(at: Date())
                self?.maybeNotifyActiveSensor()
                self?.updateStatusItem()
            }
        }

        updateStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        scanner.stop()
    }

    // MARK: - BLE & Alert Handling

    private func handleAdvertisement(
        sensorID: String,
        name: String?,
        rssi: Int,
        reading: AranetReading?
    ) {
        let now = Date()
        selector.observe(
            id: sensorID,
            advertisedName: name,
            rssi: rssi,
            reading: reading,
            smartHomeDisabled: reading == nil,
            at: now
        )
        if let reading, alertEngine.ingest(sensorID: sensorID, reading: reading, at: now) == .normal {
            notifiedAlertSensors.remove(sensorID)
        }

        maybeNotifyActiveSensor()
        updateStatusItem()
    }

    private func maybeNotifyActiveSensor() {
        guard !settings.alertsMuted,
              let active = selector.activeSensor,
              alertEngine.phase(for: active.id).isAlerting,
              let co2 = active.reading?.co2,
              notifiedAlertSensors.insert(active.id).inserted else {
            return
        }

        let name = settings.displayName(for: active.id, fallback: active.advertisedName)
        notifications?.sendOpenWindowAlert(co2: co2, sensorName: name, threshold: settings.highThresholdPPM)
    }

    // MARK: - Menu Bar Display

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let now = Date()

        if scanner.bluetoothState == .unauthorized || scanner.bluetoothState == .poweredOff {
            button.image = symbolImage("exclamationmark.circle", color: .systemOrange, pointSize: 12)
            button.title = " BT"
            button.toolTip = bluetoothNotice(scanner.bluetoothState)
            return
        }

        guard let active = selector.activeSensor else {
            button.image = symbolImage("antenna.radiowaves.left.and.right", color: .secondaryLabelColor, pointSize: 11)
            button.title = " --"
            button.toolTip = "Scanning for nearby Aranet4 sensors..."
            return
        }

        let name = settings.displayName(for: active.id, fallback: active.advertisedName)

        if active.smartHomeDisabled && active.reading == nil {
            button.image = symbolImage("exclamationmark.circle", color: .systemOrange, pointSize: 12)
            button.title = " Setup"
            button.toolTip = "\(name): enable Smart Home integrations in Aranet Home app"
            return
        }

        guard let reading = active.reading, let co2 = reading.co2 else {
            button.image = symbolImage("circle.dotted", color: .secondaryLabelColor, pointSize: 10)
            button.title = " --"
            button.toolTip = "\(name): waiting for valid CO2 reading"
            return
        }

        let isStale = !selector.isReachable(active, at: now) || reading.isStale
        button.image = readingIcon(co2: co2, alerting: alertEngine.phase(for: active.id).isAlerting, stale: isStale)
        button.attributedTitle = NSAttributedString(
            string: " \(co2) ppm",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)]
        )
        button.toolTip = "\(name): \(co2) ppm (RSSI \(active.lastRSSI) dBm)"
    }

    private func readingIcon(co2: Int, alerting: Bool, stale: Bool) -> NSImage? {
        if stale {
            return symbolImage("circle.dotted", color: .secondaryLabelColor, pointSize: 10)
        }
        if alerting {
            return symbolImage("exclamationmark.triangle.fill", color: .systemRed, pointSize: 12)
        }
        if co2 >= settings.highThresholdPPM {
            return symbolImage("circle.fill", color: .systemOrange, pointSize: 9)
        }
        return symbolImage("circle.fill", color: .systemGreen, pointSize: 9)
    }

    private func symbolImage(_ name: String, color: NSColor, pointSize: CGFloat) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            return nil
        }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        let image = base.withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }

    func bluetoothNotice(_ state: CBManagerState) -> String? {
        switch state {
        case .poweredOn:
            return nil
        case .poweredOff:
            return "Bluetooth is off - turn it on to read sensors."
        case .unauthorized:
            return "Bluetooth permission needed - enable in System Settings > Privacy & Security > Bluetooth."
        case .unsupported:
            return "Bluetooth LE is not supported on this Mac."
        default:
            return "Waiting for Bluetooth..."
        }
    }

    // MARK: - Actions

    @objc func selectSensor(_ sender: NSMenuItem) {
        let sensorID = sender.representedObject as? String
        settings.pinnedSensorID = sensorID
        selector.pinnedSensorID = sensorID
        selector.select(at: Date())
        updateStatusItem()
    }

    @objc func renameActiveSensor() {
        guard let active = selector.activeSensor else { return }

        let alert = NSAlert()
        alert.messageText = "Rename Sensor"
        alert.informativeText = "Enter a room name for \(active.advertisedName). Leave empty to reset."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        input.stringValue = settings.displayName(for: active.id, fallback: active.advertisedName)
        alert.accessoryView = input

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            settings.setCustomName(input.stringValue, for: active.id)
            updateStatusItem()
        }
    }

    @objc func selectThreshold(_ sender: NSMenuItem) {
        guard sender.tag != settings.highThresholdPPM else { return }
        settings.highThresholdPPM = sender.tag
        alertEngine.highThresholdPPM = sender.tag
        notifiedAlertSensors.removeAll()
        updateStatusItem()
    }

    @objc func selectScanInterval(_ sender: NSMenuItem) {
        settings.scanIntervalSeconds = sender.tag
        applyScanInterval(sender.tag)
        updateStatusItem()
    }

    private func applyScanInterval(_ seconds: Int) {
        scanner.scanIntervalSeconds = seconds
        selector.activeTimeoutSeconds = max(120.0, Double(seconds) * 2.5 + 15.0)
    }

    @objc func toggleMute() {
        settings.alertsMuted.toggle()
    }

    @objc func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            fputs("[AranetMonitor] Launch at login update failed: \(error)\n", stderr)
        }
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }
}
