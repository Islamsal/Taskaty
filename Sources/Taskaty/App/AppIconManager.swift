import AppKit
import CoreServices
import Foundation
import TaskatyCore

// MARK: - Live Dock & App Bundle Icon Manager

/// Applies the user's chosen `AppIconConfig` instantaneously to the running macOS Dock bar / `⌘Tab`
/// switcher and persists the icon onto verified, writable `Taskaty.app` bundles using
/// `NSWorkspace.setIcon(_:forFile:options:)` off the main thread so the UI never freezes and the
/// bundle's cryptographic code signature remains intact.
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

    private let ioQueue = DispatchQueue(label: "com.esodevelops.taskaty.icon-persist", qos: .utility)
    private var applyGeneration: UInt64 = 0
    private var isDemoMode: Bool {
        CommandLine.arguments.contains("--demo")
    }

    private init() {}

    /// Renders and applies `config` to the live Dock icon immediately, and (when `persistToBundle == true`
    /// and not running in `--demo` mode) asynchronously writes the custom icon onto verified writable
    /// `Taskaty.app` bundles matching our bundle identifier.
    @discardableResult
    public func apply(
        config: AppIconConfig,
        persistToBundle: Bool = true,
        language: AppLanguage = .english
    ) -> ApplyResult {
        applyGeneration &+= 1
        let generation = applyGeneration
        let image = AppIconRenderer.renderMultiRepNSImage(concept: config.concept, theme: config.theme)

        // 1. Instant Bottom Dock Bar & ⌘Tab update (explicitly flush Dock tile redraw)
        NSApplication.shared.applicationIconImage = image
        NSApplication.shared.dockTile.display()

        guard persistToBundle, !isDemoMode else {
            return ApplyResult(dockUpdated: true, updatedBundlePaths: [], readOnlyFallbackNote: nil)
        }

        // 2. Discover strictly verified, non-symlink, matching-bundle-ID Taskaty.app bundles.
        let candidates = candidateBundleURLs()
        let isArabic = language == .arabic

        if candidates.isEmpty {
            return ApplyResult(
                dockUpdated: true,
                updatedBundlePaths: [],
                readOnlyFallbackNote: isArabic
                    ? "مفعّلة في Dock. ثبّت Taskaty في مجلد التطبيقات لحفظها بعد الإغلاق."
                    : "Active in the Dock. Install Taskaty in Applications to keep this icon when closed."
            )
        }

        var writableURLs: [URL] = []
        var sawTranslocated = false
        var sawReadOnlyVolume = false
        var sawNotWritable = false
        let fm = FileManager.default

        for url in candidates {
            if url.path.contains("/AppTranslocation/") {
                sawTranslocated = true
                continue
            }
            if isVolumeReadOnly(url) {
                sawReadOnlyVolume = true
                continue
            }
            guard fm.isWritableFile(atPath: url.path) else {
                sawNotWritable = true
                continue
            }
            writableURLs.append(url)
        }

        if writableURLs.isEmpty {
            let note: String
            if sawTranslocated {
                note = isArabic
                    ? "مفعّلة في Dock. انقل Taskaty إلى مجلد التطبيقات لحفظ الأيقونة في Finder."
                    : "Active in the Dock. Move Taskaty into Applications to keep this icon in Finder."
            } else if sawReadOnlyVolume {
                note = isArabic
                    ? "مفعّلة في Dock. انقل Taskaty خارج صورة القرص للقراءة فقط لحفظها في Finder."
                    : "Active in the Dock. Move Taskaty out of the read-only disk image to keep this icon in Finder."
            } else if sawNotWritable {
                note = isArabic
                    ? "مفعّلة في Dock. لا توجد صلاحية كتابة لتحديث الأيقونة في Finder."
                    : "Active in the Dock. You do not have permission to update the app icon in Finder."
            } else {
                note = isArabic
                    ? "مفعّلة في Dock. تعذر تحديث الأيقونة في Finder."
                    : "Active in the Dock. macOS prevented updating the app icon in Finder."
            }
            return ApplyResult(dockUpdated: true, updatedBundlePaths: [], readOnlyFallbackNote: note)
        }

        // Snapshot raw TIFF bytes on MainActor so background queue never touches non-Sendable NSImage.
        guard let tiffData = image.tiffRepresentation else {
            return ApplyResult(dockUpdated: true, updatedBundlePaths: [], readOnlyFallbackNote: nil)
        }
        let pathsToUpdate = writableURLs.map(\.path)

        ioQueue.async { [weak self] in
            guard let self else { return }
            let bgImage = NSImage(data: tiffData)
            guard let bgImage else { return }
            let bgWorkspace = NSWorkspace.shared
            let bgFM = FileManager.default

            for path in pathsToUpdate {
                // Abort stale queued writes if the user switched themes again.
                let isCurrent = DispatchQueue.main.sync { [weak self] in
                    self?.applyGeneration == generation
                }
                guard isCurrent else { return }

                let ok = bgWorkspace.setIcon(bgImage, forFile: path, options: [])
                if ok {
                    bgWorkspace.noteFileSystemChanged(path)
                    try? bgFM.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
                    let fileURL = URL(fileURLWithPath: path, isDirectory: true)
                    LSRegisterURL(fileURL as CFURL, true)
                }
            }
        }

        return ApplyResult(
            dockUpdated: true,
            updatedBundlePaths: pathsToUpdate,
            readOnlyFallbackNote: nil
        )
    }

    // MARK: - Bundle Discovery (No Symlink Traversal, Strict Bundle ID Verification)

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

        let expectedBundleID = Bundle.main.bundleIdentifier
        var seenPaths = Set<String>()
        var result: [URL] = []

        for url in rawURLs {
            let standardized = url.standardizedFileURL
            guard !seenPaths.contains(standardized.path) else { continue }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            // Security: reject symlinks so arbitrary target directories are never modified/registered.
            if let values = try? standardized.resourceValues(forKeys: [.isSymbolicLinkKey]),
               values.isSymbolicLink == true {
                continue
            }

            // Security: require matching bundle identifier when running as a bundled app.
            if let expectedBundleID,
               let candidateID = Bundle(url: standardized)?.bundleIdentifier,
               candidateID != expectedBundleID {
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
