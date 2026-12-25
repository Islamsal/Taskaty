import AppKit
import CoreServices
import Foundation
import TaskatyCore

// MARK: - Live Dock & App Bundle Icon Manager

/// Applies the user's chosen `AppIconConfig` instantaneously to the running macOS Dock bar / `⌘Tab`
/// switcher and persists the icon onto installed `Taskaty.app` bundles using `NSWorkspace.setIcon(_:forFile:options:)`
/// so the bundle's code signature remains 100% intact.
@MainActor
public final class AppIconManager {
    public static let shared = AppIconManager()

    public struct ApplyResult: Sendable, Equatable {
        public let dockUpdated: Bool
        public let updatedBundlePaths: [String]
        public let readOnlyFallbackNote: String?

        public init(
            dockUpdated: Bool,
            updatedBundlePaths: [String],
            readOnlyFallbackNote: String? = nil
        ) {
            self.dockUpdated = dockUpdated
            self.updatedBundlePaths = updatedBundlePaths
            self.readOnlyFallbackNote = readOnlyFallbackNote
        }
    }

    private init() {}

    /// Renders and applies `config` to the live Dock icon and (when `persistToBundle == true`)
    /// to any writable `Taskaty.app` bundle in `Bundle.main`, `/Applications`, or `~/Applications`.
    @discardableResult
    public func apply(
        config: AppIconConfig,
        persistToBundle: Bool = true
    ) -> ApplyResult {
        let image = AppIconRenderer.renderMultiRepNSImage(concept: config.concept, theme: config.theme)

        // 1. Instant Bottom Dock Bar & ⌘Tab update (explicitly flush Dock tile redraw)
        NSApplication.shared.applicationIconImage = image
        NSApplication.shared.dockTile.display()

        guard persistToBundle else {
            return ApplyResult(dockUpdated: true, updatedBundlePaths: [], readOnlyFallbackNote: nil)
        }

        // 2. Persist onto installed/active .app bundle(s) via Finder custom icon metadata
        //    (NEVER overwrites Contents/Resources/AppIcon.icns — preserves cryptographic code signature!)
        let candidates = candidateBundleURLs()
        if candidates.isEmpty {
            return ApplyResult(
                dockUpdated: true,
                updatedBundlePaths: [],
                readOnlyFallbackNote: "Active in the Dock. Install Taskaty in Applications to keep this icon when closed."
            )
        }

        var updatedPaths: [String] = []
        var sawReadOnlyVolume = false
        var sawWriteFailure = false
        let workspace = NSWorkspace.shared
        let fm = FileManager.default

        for url in candidates {
            if isVolumeReadOnly(url) {
                sawReadOnlyVolume = true
                continue
            }

            let ok = workspace.setIcon(image, forFile: url.path, options: [])
            if ok {
                // Signal Finder, IconServices, and LaunchServices for ONLY this Taskaty.app URL
                // (never kills Dock/Finder and never touches global IconServices caches).
                workspace.noteFileSystemChanged(url.path)
                try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
                LSRegisterURL(url as CFURL, true)
                updatedPaths.append(url.path)
            } else {
                sawWriteFailure = true
            }
        }

        let fallbackNote: String?
        if !updatedPaths.isEmpty {
            fallbackNote = nil
        } else if sawReadOnlyVolume {
            fallbackNote = "Active in the Dock. Move Taskaty out of the read-only disk image to keep this icon in Finder."
        } else if sawWriteFailure {
            fallbackNote = "Active in the Dock. macOS prevented updating the app icon in Finder."
        } else {
            fallbackNote = nil
        }

        return ApplyResult(
            dockUpdated: true,
            updatedBundlePaths: updatedPaths,
            readOnlyFallbackNote: fallbackNote
        )
    }

    // MARK: - Bundle Discovery

    private func candidateBundleURLs() -> [URL] {
        let fm = FileManager.default
        var rawURLs: [URL] = []

        if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
            rawURLs.append(Bundle.main.bundleURL)
        }

        let systemApps = URL(fileURLWithPath: "/Applications/Taskaty.app", isDirectory: true)
        rawURLs.append(systemApps)

        let userApps = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("Taskaty.app", isDirectory: true)
        rawURLs.append(userApps)

        var seenPaths = Set<String>()
        var result: [URL] = []

        for url in rawURLs {
            let standardized = url.standardizedFileURL.resolvingSymlinksInPath()
            guard !seenPaths.contains(standardized.path) else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            seenPaths.insert(standardized.path)
            result.append(standardized)
        }

        return result
    }

    private func isVolumeReadOnly(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]),
              let isReadOnly = values.volumeIsReadOnly else {
            return false
        }
        return isReadOnly
    }
}
