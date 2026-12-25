import Foundation
import ServiceManagement

/// Safe wrapper around `SMAppService.mainApp` for Launch at Login on macOS 14+.
/// Gracefully no-ops when invoked outside a bundled `.app` (e.g. `swift run` or `swift test`).
public struct LaunchAtLoginManager: Sendable {
    /// Returns `true` when running inside a proper `.app` bundle.
    public static var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    /// Returns whether Taskaty is currently registered to launch at login.
    public static var isEnabled: Bool {
        guard isBundledApp else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    /// Attempts to register or unregister Taskaty as a login item.
    /// Returns `true` if the resulting state matches `enabled`, or `false` if unavailable/failed.
    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> Bool {
        guard isBundledApp else { return false }
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                let status = SMAppService.mainApp.status
                if status == .enabled || status == .requiresApproval {
                    try SMAppService.mainApp.unregister()
                }
            }
            return (SMAppService.mainApp.status == .enabled) == enabled
        } catch {
            return false
        }
    }
}
