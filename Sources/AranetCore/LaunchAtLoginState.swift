import Foundation

public enum LaunchAtLoginMode: Equatable, Sendable {
    case managedByLaunchd
    case nixManagedUnconfigured
    case smAppService
}

public enum LaunchAtLoginDetector {
    public static func resolve(
        bundleURL: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        launchAgentDirectories: [URL] = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/LaunchAgents", isDirectory: true),
            URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true)
        ]
    ) -> LaunchAtLoginMode {
        if isLaunchedByLaunchAgent(environment: environment)
            || hasEnabledLaunchAgentPlist(in: launchAgentDirectories)
        {
            return .managedByLaunchd
        }

        if bundleURL.resolvingSymlinksInPath().path.hasPrefix("/nix/store/") {
            return .nixManagedUnconfigured
        }

        return .smAppService
    }

    static func isLaunchedByLaunchAgent(environment: [String: String]) -> Bool {
        guard let serviceName = environment["XPC_SERVICE_NAME"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !serviceName.isEmpty
        else {
            return false
        }

        return serviceName != "0"
            && !serviceName.hasPrefix("application.")
            && !serviceName.hasPrefix("com.apple.xpc.launchd.oneshot.")
    }

    private static func hasEnabledLaunchAgentPlist(in directories: [URL]) -> Bool {
        let fileManager = FileManager.default
        for directory in directories {
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for fileURL in files where fileURL.pathExtension == "plist" {
                guard let data = try? Data(contentsOf: fileURL),
                    let plist = try? PropertyListSerialization.propertyList(
                        from: data,
                        options: [],
                        format: nil
                    ) as? [String: Any]
                else {
                    continue
                }

                if isEnabledLaunchAgentPlist(plist) {
                    return true
                }
            }
        }
        return false
    }

    static func isEnabledLaunchAgentPlist(_ plist: [String: Any]) -> Bool {
        guard (plist["Disabled"] as? Bool) != true else { return false }

        let autoStarts = (plist["RunAtLoad"] as? Bool) == true
            || (plist["KeepAlive"] as? Bool) == true
        guard autoStarts else { return false }

        let candidates = ([plist["Program"] as? String].compactMap { $0 })
            + ((plist["ProgramArguments"] as? [String]) ?? [])

        return candidates.contains { arg in
            let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasSuffix("/AranetMonitor")
                || trimmed.hasSuffix("/AranetMonitor.app")
                || trimmed.contains("/AranetMonitor.app/")
        }
    }
}
