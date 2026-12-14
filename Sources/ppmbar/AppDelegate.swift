import AppKit
import AranetCore
import CoreBluetooth
import Foundation
import ServiceManagement

enum StatusPresentation: Equatable {
    case bluetoothUnavailable(message: String, isError: Bool)
    case scanning
    case waitingForPinnedSensor(name: String)
    case smartHomeDisabled(name: String)
    case awaitingCO2(name: String)
    case reading(name: String, co2: Int, rssi: Int, alerting: Bool, aboveThreshold: Bool, stale: Bool)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let settings = SettingsStore()
    private let notifications = NotificationManager()
    let scanner = BluetoothScanner()

    var selector = NearestSensorSelector()
    var alertEngine = CO2AlertEngine()

    private var statusItem: NSStatusItem!
    var menu: NSMenu!
    private var refreshTimer: Timer?
    private var lastPresentation: StatusPresentation?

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
        scanner.onAdvertisement = { [weak self] sensorID, name, rssi, payload in
            self?.handleAdvertisement(sensorID: sensorID, name: name, rssi: rssi, payload: payload)
        }
        scanner.start()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                self.selector.prune(at: now)
                if self.alertEngine.trackedSensorCount > 0 {
                    self.alertEngine.prune(retaining: Set(self.selector.sensors.keys))
                }
                self.selector.select(at: now)
                self.maybeNotifyActiveSensor(at: now)
                self.updateStatusItem(at: now)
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
        payload: SensorPayload
    ) {
        let now = Date()
        selector.observe(id: sensorID, advertisedName: name, rssi: rssi, payload: payload, at: now)
        if selector.sensors[sensorID] != nil, case .reading(let reading) = payload {
            alertEngine.ingest(sensorID: sensorID, reading: reading, at: now)
        }
        if alertEngine.trackedSensorCount > selector.sensors.count {
            alertEngine.prune(retaining: Set(selector.sensors.keys))
        }

        maybeNotifyActiveSensor(at: now)
        updateStatusItem(at: now)
    }

    private func maybeNotifyActiveSensor(at now: Date = Date()) {
        guard !settings.alertsMuted,
              let active = selector.activeSensor,
              let reading = active.reading,
              let co2 = reading.co2,
              selector.isReachable(active, at: now),
              !reading.isStale(observedAt: active.lastSeen, now: now, scanIntervalSeconds: settings.scanIntervalSeconds),
              alertEngine.claimNotification(for: active.id, currentCO2: co2, at: now) else {
            return
        }

        let name = settings.displayName(for: active.id, fallback: active.advertisedName)
        notifications?.sendOpenWindowAlert(
            sensorID: active.id,
            co2: co2,
            sensorName: name,
            threshold: settings.highThresholdPPM
        )
    }

    // MARK: - Menu Bar Display

    func statusPresentation(at now: Date) -> StatusPresentation {
        switch scanner.bluetoothState {
        case .poweredOn:
            break
        case .poweredOff:
            return .bluetoothUnavailable(message: "Bluetooth is off - turn it on to read sensors.", isError: true)
        case .unauthorized:
            return .bluetoothUnavailable(
                message: "Bluetooth permission needed - enable in System Settings > Privacy & Security > Bluetooth.",
                isError: true
            )
        case .unsupported:
            return .bluetoothUnavailable(message: "Bluetooth LE is not supported on this Mac.", isError: true)
        default:
            return .bluetoothUnavailable(message: "Waiting for Bluetooth...", isError: false)
        }

        guard let active = selector.activeSensor else {
            if let pinnedID = settings.pinnedSensorID {
                let name = settings.displayName(for: pinnedID, fallback: "Pinned Sensor")
                return .waitingForPinnedSensor(name: name)
            }
            return .scanning
        }

        let name = settings.displayName(for: active.id, fallback: active.advertisedName)
        switch active.payload {
        case .smartHomeDisabled:
            return .smartHomeDisabled(name: name)
        case .reading(let reading):
            guard let co2 = reading.co2 else {
                return .awaitingCO2(name: name)
            }
            let stale = !selector.isReachable(active, at: now)
                || reading.isStale(observedAt: active.lastSeen, now: now, scanIntervalSeconds: settings.scanIntervalSeconds)
            return .reading(
                name: name,
                co2: co2,
                rssi: active.lastRSSI,
                alerting: alertEngine.phase(for: active.id).isAlerting,
                aboveThreshold: co2 >= settings.highThresholdPPM,
                stale: stale
            )
        }
    }

    private func updateStatusItem(at now: Date = Date()) {
        guard let button = statusItem.button else { return }
        let presentation = statusPresentation(at: now)
        guard presentation != lastPresentation else { return }
        lastPresentation = presentation

        switch presentation {
        case .bluetoothUnavailable(let message, let isError):
            button.image = symbolImage(
                isError ? "exclamationmark.circle" : "antenna.radiowaves.left.and.right",
                color: isError ? .systemOrange : .secondaryLabelColor,
                pointSize: isError ? 12 : 11
            )
            button.title = isError ? " BT" : " --"
            button.toolTip = message

        case .scanning:
            button.image = symbolImage("antenna.radiowaves.left.and.right", color: .secondaryLabelColor, pointSize: 11)
            button.title = " --"
            button.toolTip = "Scanning for nearby Aranet4 sensors..."

        case .waitingForPinnedSensor(let name):
            button.image = symbolImage("antenna.radiowaves.left.and.right", color: .secondaryLabelColor, pointSize: 11)
            button.title = " --"
            button.toolTip = "Waiting for pinned sensor: \(name)..."

        case .smartHomeDisabled(let name):
            button.image = symbolImage("exclamationmark.circle", color: .systemOrange, pointSize: 12)
            button.title = " Setup"
            button.toolTip = "\(name): enable Smart Home integrations in Aranet Home app"

        case .awaitingCO2(let name):
            button.image = symbolImage("circle.dotted", color: .secondaryLabelColor, pointSize: 10)
            button.title = " --"
            button.toolTip = "\(name): waiting for valid CO2 reading"

        case .reading(let name, let co2, let rssi, let alerting, let aboveThreshold, let stale):
            button.image = readingIcon(alerting: alerting, aboveThreshold: aboveThreshold, stale: stale)
            button.attributedTitle = NSAttributedString(
                string: " \(co2) ppm",
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)]
            )
            button.toolTip = "\(name): \(co2) ppm (RSSI \(rssi) dBm)"
        }
    }

    private func readingIcon(alerting: Bool, aboveThreshold: Bool, stale: Bool) -> NSImage? {
        if stale {
            return symbolImage("circle.dotted", color: .secondaryLabelColor, pointSize: 10)
        }
        if alerting {
            return symbolImage("exclamationmark.triangle.fill", color: .systemRed, pointSize: 12)
        }
        if aboveThreshold {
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

    // MARK: - Actions

    @objc func selectSensor(_ sender: NSMenuItem) {
        let now = Date()
        let sensorID = sender.representedObject as? String
        settings.pinnedSensorID = sensorID
        selector.pinnedSensorID = sensorID
        selector.select(at: now)
        maybeNotifyActiveSensor(at: now)
        updateStatusItem(at: now)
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
        maybeNotifyActiveSensor()
    }

    @objc func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            fputs("[ppmbar] Launch at login update failed: \(error)\n", stderr)
        }
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }
}
