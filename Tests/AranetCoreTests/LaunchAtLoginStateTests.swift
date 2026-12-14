import Foundation
import Testing
@testable import AranetCore

struct LaunchAtLoginStateTests {
    @Test
    func detectsLaunchdFromXPCServiceName() {
        #expect(LaunchAtLoginDetector.isLaunchedByLaunchAgent(
            environment: ["XPC_SERVICE_NAME": "org.nixos.aranet-monitor"]
        ))
        for ignored in ["", "0", "application.com.luckenbach.aranet-monitor.1.2", "com.apple.xpc.launchd.oneshot.1"] {
            #expect(!LaunchAtLoginDetector.isLaunchedByLaunchAgent(environment: ["XPC_SERVICE_NAME": ignored]))
        }
        #expect(!LaunchAtLoginDetector.isLaunchedByLaunchAgent(environment: [:]))
    }

    @Test
    func evaluatesLaunchAgentPlistRules() {
        let valid: [String: Any] = [
            "ProgramArguments": ["/usr/bin/open", "-a", "/Applications/AranetMonitor.app"],
            "RunAtLoad": true
        ]
        #expect(LaunchAtLoginDetector.isEnabledLaunchAgentPlist(valid))

        var disabled = valid
        disabled["Disabled"] = true
        #expect(!LaunchAtLoginDetector.isEnabledLaunchAgentPlist(disabled))

        var noAutoStart = valid
        noAutoStart["RunAtLoad"] = false
        #expect(!LaunchAtLoginDetector.isEnabledLaunchAgentPlist(noAutoStart))

        let unrelated: [String: Any] = [
            "Program": "/nix/store/xyz-aerospace/Applications/AeroSpace.app/Contents/MacOS/AeroSpace",
            "RunAtLoad": true
        ]
        #expect(!LaunchAtLoginDetector.isEnabledLaunchAgentPlist(unrelated))
    }

    @Test
    func resolvesNixStoreStandardAndOnDiskPlist() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aranet-launchd-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let nixAppURL = URL(fileURLWithPath: "/nix/store/deadbeef-aranet-monitor-0.1.0/Applications/AranetMonitor.app")
        let stdAppURL = URL(fileURLWithPath: "/Applications/AranetMonitor.app")
        let guiEnv = ["XPC_SERVICE_NAME": "application.com.luckenbach.aranet-monitor.1.2"]
        let mode = { LaunchAtLoginDetector.resolve(bundleURL: $0, environment: guiEnv, launchAgentDirectories: [tempDir]) }

        #expect(mode(nixAppURL) == .nixManagedUnconfigured)
        #expect(mode(stdAppURL) == .smAppService)

        let plist: [String: Any] = [
            "Label": "org.nixos.aranet-monitor",
            "ProgramArguments": [nixAppURL.appendingPathComponent("Contents/MacOS/AranetMonitor").path],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: tempDir.appendingPathComponent("org.nixos.aranet-monitor.plist"))

        #expect(mode(nixAppURL) == .managedByLaunchd)
    }
}
