import AppKit
import AranetCore
import Foundation
import ServiceManagement

@MainActor
extension AppDelegate {
    private static let thresholdOptions = [700, 800, 900, 1000, 1200]
    private static let scanIntervalOptions = [30, 60, 120, 300, 600]
    private static let maxDisplayedSensors = 15

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()

        switch statusPresentation(at: now) {
        case .bluetoothUnavailable(let message, _):
            addLabel(message)
            menu.addItem(.separator())
        case .scanning:
            addLabel("Scanning for Aranet4 sensors...")
            addLabel("Ensure Smart Home integrations are enabled in Aranet Home.")
            menu.addItem(.separator())
        case .waitingForPinnedSensor(let name):
            addLabel("Waiting for pinned sensor: \(name)...")
            menu.addItem(.separator())
        case .smartHomeDisabled:
            addLabel("Enable \"Smart Home integrations\" in Aranet Home app")
            menu.addItem(.separator())
        case .awaitingCO2, .reading:
            break
        }

        appendSensorListSection(at: now)
        appendSensorSubmenu(at: now)
        menu.addItem(.separator())
        appendPreferencesSection()
        menu.addItem(.separator())
        addAction("Quit Aranet Monitor", action: #selector(quitApp), key: "q")
    }

    private func appendSensorSubmenu(at now: Date) {
        guard let active = selector.activeSensor else { return }

        let sensorItem = NSMenuItem(title: "Sensor", action: nil, keyEquivalent: "")
        let sub = NSMenu()

        let name = settings.displayName(for: active.id, fallback: active.advertisedName)
        let mode = settings.pinnedSensorID == active.id ? "Pinned" : "Nearest"
        addLabel("\(name) (\(mode))", to: sub)

        if let reading = active.reading {
            switch alertEngine.phase(for: active.id) {
            case .alerting(let clearingCount, _):
                if clearingCount > 0 {
                    addLabel(
                        "Open a window - clearing (\(clearingCount)/\(alertEngine.requiredReadings))",
                        to: sub
                    )
                } else {
                    addLabel("Open a window - CO2 >= \(settings.highThresholdPPM) ppm", to: sub)
                }
            case .pendingHigh(let count):
                let req = alertEngine.requiredReadings
                addLabel("CO2 >= \(settings.highThresholdPPM) ppm (confirming \(count)/\(req)...)", to: sub)
            case .normal:
                break
            }

            if let co2 = reading.co2 {
                addLabel("CO2: \(co2) ppm", to: sub)
            }
            if let tempC = reading.temperatureC {
                let humStr = reading.humidity.map { "  Humidity: \($0)%" } ?? ""
                addLabel(String(format: "Temp: %.1f °C%@", tempC, humStr), to: sub)
            }
            let pressStr = reading.pressureHPa.map { String(format: "%.1f hPa", $0) } ?? "--"
            addLabel("Pressure: \(pressStr)  Battery: \(reading.battery)%", to: sub)

            let totalAge = reading.totalAgeSeconds(observedAt: active.lastSeen, now: now)
            addLabel("Measured \(formatAge(totalAge)) ago  Signal: \(active.lastRSSI) dBm", to: sub)
        }

        sub.addItem(.separator())
        addAction("Rename...", action: #selector(renameActiveSensor), to: sub)

        sensorItem.submenu = sub
        menu.addItem(sensorItem)
    }

    private func appendSensorListSection(at now: Date) {
        let pinnedID = settings.pinnedSensorID
        addAction("Auto (Nearest Sensor)", action: #selector(selectSensor(_:)), checked: pinnedID == nil)

        var remaining = Self.maxDisplayedSensors
        if let pinnedID, selector.sensors[pinnedID] == nil {
            let name = settings.displayName(for: pinnedID, fallback: "Pinned Sensor")
            let item = addAction(
                "\(name) - waiting...",
                action: #selector(selectSensor(_:)),
                checked: true
            )
            item.representedObject = pinnedID
            remaining -= 1
        }

        let sorted = selector.sortedSensors
        let prioritized = sorted.filter { $0.id == pinnedID || selector.isReachable($0, at: now) }
            + sorted.filter { $0.id != pinnedID && !selector.isReachable($0, at: now) }

        for sensor in prioritized.prefix(remaining) {
            let name = settings.displayName(for: sensor.id, fallback: sensor.advertisedName)
            let co2Text: String
            switch sensor.payload {
            case .reading(let reading):
                co2Text = reading.co2.map { "\($0) ppm" } ?? "--"
            case .smartHomeDisabled:
                co2Text = "Smart Home off"
            }
            let reach = selector.isReachable(sensor, at: now) ? "\(sensor.lastRSSI) dBm" : "offline"
            let marker = (pinnedID == nil && selector.activeSensorID == sensor.id) ? " *" : ""

            let item = addAction(
                "\(name)\(marker) - \(co2Text) (\(reach))",
                action: #selector(selectSensor(_:)),
                checked: pinnedID == sensor.id
            )
            item.representedObject = sensor.id
        }
    }

    private func appendPreferencesSection() {
        addOptionSubmenu(
            title: "Alert Threshold (\(settings.highThresholdPPM) ppm)",
            options: Self.thresholdOptions,
            selected: settings.highThresholdPPM,
            format: { $0 == 800 ? "\($0) ppm (Default)" : "\($0) ppm" },
            action: #selector(selectThreshold(_:))
        )
        addOptionSubmenu(
            title: "Scan Interval (\(formatInterval(settings.scanIntervalSeconds)))",
            options: Self.scanIntervalOptions,
            selected: settings.scanIntervalSeconds,
            format: { $0 == 300 ? "\(formatInterval($0)) (Default)" : formatInterval($0) },
            action: #selector(selectScanInterval(_:))
        )

        addAction("Mute Alerts", action: #selector(toggleMute), checked: settings.alertsMuted)

        if Bundle.main.bundleURL.pathExtension == "app" {
            switch LaunchAtLoginDetector.resolve(bundleURL: Bundle.main.bundleURL) {
            case .managedByLaunchd:
                addLabel("Launch at Login (launchd)", checked: true)
            case .nixManagedUnconfigured:
                addLabel("Launch at Login (configure via Nix)")
            case .smAppService:
                addAction(
                    "Launch at Login",
                    action: #selector(toggleLaunchAtLogin),
                    checked: SMAppService.mainApp.status == .enabled
                )
            }
        }
    }

    private func addOptionSubmenu(
        title: String,
        options: [Int],
        selected: Int,
        format: (Int) -> String,
        action: Selector
    ) {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for value in options {
            let option = NSMenuItem(title: format(value), action: action, keyEquivalent: "")
            option.target = self
            option.tag = value
            option.state = selected == value ? .on : .off
            sub.addItem(option)
        }
        parent.submenu = sub
        menu.addItem(parent)
    }

    private func addLabel(_ title: String, checked: Bool = false, to targetMenu: NSMenu? = nil) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.state = checked ? .on : .off
        item.isEnabled = false
        (targetMenu ?? menu).addItem(item)
    }

    @discardableResult
    private func addAction(
        _ title: String,
        action: Selector,
        key: String = "",
        checked: Bool = false,
        to targetMenu: NSMenu? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.state = checked ? .on : .off
        (targetMenu ?? menu).addItem(item)
        return item
    }

    private func formatInterval(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)s" : "\(seconds / 60) min"
    }

    private func formatAge(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        let remainder = seconds % 60
        if minutes < 60 {
            return remainder == 0 ? "\(minutes)m" : "\(minutes)m \(remainder)s"
        }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}
