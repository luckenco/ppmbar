import Foundation

@MainActor
final class SettingsStore {
    private enum Key {
        static let highThresholdPPM = "highThresholdPPM"
        static let scanIntervalSeconds = "scanIntervalSeconds"
        static let alertsMuted = "alertsMuted"
        static let pinnedSensorID = "pinnedSensorID"
        static let customNames = "customNames"
    }

    private let defaults = UserDefaults.standard

    var highThresholdPPM: Int {
        get {
            let stored = defaults.integer(forKey: Key.highThresholdPPM)
            return stored > 0 ? stored : 800
        }
        set { defaults.set(newValue, forKey: Key.highThresholdPPM) }
    }

    var scanIntervalSeconds: Int {
        get {
            let stored = defaults.integer(forKey: Key.scanIntervalSeconds)
            return stored > 0 ? stored : 300
        }
        set { defaults.set(newValue, forKey: Key.scanIntervalSeconds) }
    }

    var alertsMuted: Bool {
        get { defaults.bool(forKey: Key.alertsMuted) }
        set { defaults.set(newValue, forKey: Key.alertsMuted) }
    }

    var pinnedSensorID: String? {
        get { defaults.string(forKey: Key.pinnedSensorID) }
        set { defaults.set(newValue, forKey: Key.pinnedSensorID) }
    }

    func displayName(for sensorID: String, fallback: String) -> String {
        let names = defaults.dictionary(forKey: Key.customNames) as? [String: String]
        return names?[sensorID] ?? fallback
    }

    func setCustomName(_ name: String, for sensorID: String) {
        var names = defaults.dictionary(forKey: Key.customNames) as? [String: String] ?? [:]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        names[sensorID] = trimmed.isEmpty ? nil : trimmed
        defaults.set(names, forKey: Key.customNames)
    }
}
