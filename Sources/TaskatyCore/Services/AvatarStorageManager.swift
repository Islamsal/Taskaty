import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Errors thrown while validating or persisting an original profile avatar file.
public enum AvatarStorageError: Error, LocalizedError, Equatable, Sendable {
    case isDirectory
    case emptyFile
    case unreadableImage
    case fileTooLarge

    public var errorDescription: String? {
        switch self {
        case .isDirectory:
            return "Please choose an image file rather than a folder."
        case .emptyFile:
            return "The selected image file is empty."
        case .unreadableImage:
            return "The selected file is not a valid readable image."
        case .fileTooLarge:
            return "The selected image file exceeds the 25 MB size limit."
        }
    }
}

/// Persists user profile avatar files verbatim (byte-for-byte) with zero re-encoding,
/// zero compression, and zero downsampling under `<baseDirectoryURL>/Avatars/`
/// using owner-only POSIX permissions (`0700`/`0600`) and strict symlink/bomb defenses.
public final class AvatarStorageManager: Sendable {
    public static let avatarsFolderName: String = "Avatars"
    public static let maxFileSizeBytes: Int = 25 * 1024 * 1024
    public static let maxPixelDimension: Int = 16_384
    public static let maxTotalPixels: Int = 100_000_000

    private static let filePrefix: String = "profile_avatar_"
    private static let dangerousExtensions: Set<String> = [
        "html", "htm", "xhtml", "svg", "svgz", "xml",
        "js", "mjs", "cjs", "php", "py", "rb", "pl",
        "sh", "bash", "zsh", "command", "app", "scpt", "applescript",
        "plist", "exe", "dmg", "pkg", "bat", "cmd", "ps1", "pdf"
    ]

    public let baseDirectoryURL: URL
    public let avatarsDirectoryURL: URL

    public init(baseDirectoryURL: URL? = nil) {
        let base: URL
        if let baseDirectoryURL {
            base = baseDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            base = appSupport.appendingPathComponent("Taskaty", isDirectory: true)
        }
        self.baseDirectoryURL = base
        self.avatarsDirectoryURL = base.appendingPathComponent(Self.avatarsFolderName, isDirectory: true)
    }

    /// Copies the exact raw bytes of `sourceURL` atomically into `Avatars/profile_avatar_<uuid>.<ext>`,
    /// validates regular-file/size/raster-UTType/pixel-dimension bounds read-only via ImageIO
    /// (respecting EXIF orientation 5–8), and optionally cleans up previous avatar files.
    public func saveOriginalImage(
        from sourceURL: URL,
        cleanupPrevious: Bool = true
    ) throws -> (filename: String, pixelWidth: Int?, pixelHeight: Int?, fileSizeBytes: Int) {
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let values = try? sourceURL.resourceValues(
            forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        if values?.isDirectory == true {
            throw AvatarStorageError.isDirectory
        }
        guard values?.isSymbolicLink != true,
              values?.isRegularFile == true else {
            // Double-check directories that may not report resourceValues identically
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir), isDir.boolValue {
                throw AvatarStorageError.isDirectory
            }
            throw AvatarStorageError.unreadableImage
        }

        if let size = values?.fileSize {
            if size <= 0 {
                throw AvatarStorageError.emptyFile
            }
            if size > Self.maxFileSizeBytes {
                throw AvatarStorageError.fileTooLarge
            }
        }

        let rawData = try Data(contentsOf: sourceURL)
        guard !rawData.isEmpty else {
            throw AvatarStorageError.emptyFile
        }
        guard rawData.count <= Self.maxFileSizeBytes else {
            throw AvatarStorageError.fileTooLarge
        }

        // Validate real raster image header WITHOUT decoding pixel buffers or re-encoding.
        let validationOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let imageSource = CGImageSourceCreateWithData(rawData as CFData, validationOptions as CFDictionary),
              CGImageSourceGetCount(imageSource) >= 1,
              let utiString = CGImageSourceGetType(imageSource) as String?,
              let sourceType = UTType(utiString),
              sourceType.conforms(to: .image),
              !sourceType.conforms(to: .pdf),
              !sourceType.conforms(to: .svg) else {
            throw AvatarStorageError.unreadableImage
        }

        // Require readable positive dimensions and reject decompression bombs.
        guard let dimensions = Self.readPixelDimensions(from: imageSource),
              dimensions.width <= Self.maxPixelDimension,
              dimensions.height <= Self.maxPixelDimension,
              Int64(dimensions.width) * Int64(dimensions.height) <= Int64(Self.maxTotalPixels) else {
            throw AvatarStorageError.unreadableImage
        }

        let rawExt = sourceURL.pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let sanitizedExt = rawExt.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let fileExt: String
        if sanitizedExt.isEmpty {
            fileExt = "img"
        } else if Self.dangerousExtensions.contains(sanitizedExt) {
            fileExt = sourceType.preferredFilenameExtension ?? "img"
        } else {
            fileExt = sanitizedExt
        }
        let filename = "\(Self.filePrefix)\(UUID().uuidString.lowercased()).\(fileExt)"

        try PersistenceManager.ensureSecureDirectory(at: avatarsDirectoryURL)
        let destinationURL = avatarsDirectoryURL.appendingPathComponent(filename, isDirectory: false)
        try PersistenceManager.writeAtomicallySecure(data: rawData, to: destinationURL)

        if cleanupPrevious {
            cleanupPreviousAvatars(keeping: filename)
        }

        return (
            filename: filename,
            pixelWidth: dimensions.width,
            pixelHeight: dimensions.height,
            fileSizeBytes: rawData.count
        )
    }

    /// Resolves the on-disk file URL for `config` if a valid, regular, non-symlink avatar file exists
    /// strictly inside `avatarsDirectoryURL`.
    public func avatarURL(for config: ProfileAvatarConfig) -> URL? {
        guard let filename = config.filename, Self.isSafeFilename(filename) else {
            return nil
        }
        let candidate = avatarsDirectoryURL.appendingPathComponent(filename, isDirectory: false)
        guard let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isSymbolicLink == false,
              values.isRegularFile == true,
              FileManager.default.isReadableFile(atPath: candidate.path) else {
            return nil
        }
        let resolvedDir = avatarsDirectoryURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedFile = candidate.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedFile.hasPrefix(resolvedDir + "/") else {
            return nil
        }
        return candidate
    }

    /// Deletes the specified avatar file (or any stored avatar files if `filename` is `nil`).
    public func removeAvatar(filename: String?) {
        if let filename {
            guard Self.isSafeFilename(filename) else { return }
            let target = avatarsDirectoryURL.appendingPathComponent(filename, isDirectory: false)
            guard let values = try? target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink == false,
                  values.isRegularFile == true else {
                return
            }
            let resolvedDir = avatarsDirectoryURL.resolvingSymlinksInPath().standardizedFileURL.path
            let resolvedFile = target.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedFile.hasPrefix(resolvedDir + "/") else { return }
            try? FileManager.default.removeItem(at: target)
        } else {
            cleanupPreviousAvatars(keeping: nil)
        }
    }

    /// Deletes any previous `profile_avatar_*` files inside `avatarsDirectoryURL` except `keptFilename`.
    public func cleanupPreviousAvatars(keeping keptFilename: String?) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: avatarsDirectoryURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for fileURL in entries {
            let name = fileURL.lastPathComponent
            if name == keptFilename { continue }
            if name.hasPrefix(Self.filePrefix) {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    // MARK: - Private Helpers

    private static func isSafeFilename(_ filename: String) -> Bool {
        guard !filename.isEmpty,
              filename.hasPrefix(filePrefix),
              !filename.hasPrefix("."),
              !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains(".."),
              !filename.unicodeScalars.contains(where: { $0.value <= 0x1F || $0.value == 0x7F }) else {
            return false
        }
        return true
    }

    /// Read-only inspection of pixel dimensions using `CGImageSourceCopyPropertiesAtIndex`
    /// without decoding pixel buffers or re-encoding. Swaps width/height for EXIF orientations 5–8.
    private static func readPixelDimensions(from imageSource: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let rawWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let rawHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }

        let width = rawWidth.intValue
        let height = rawHeight.intValue
        guard width > 0, height > 0 else { return nil }

        let orientationNumber: NSNumber? =
            (properties[kCGImagePropertyOrientation] as? NSNumber)
            ?? ((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? NSNumber)

        if let orientation = orientationNumber?.intValue, (5...8).contains(orientation) {
            return (width: height, height: width)
        }
        return (width: width, height: height)
    }
}
