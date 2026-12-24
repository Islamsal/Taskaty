import Foundation
import ImageIO

/// Errors thrown while validating or persisting an original profile avatar file.
public enum AvatarStorageError: Error, LocalizedError, Equatable, Sendable {
    case isDirectory
    case emptyFile
    case unreadableImage

    public var errorDescription: String? {
        switch self {
        case .isDirectory:
            return "Please choose an image file rather than a folder."
        case .emptyFile:
            return "The selected image file is empty."
        case .unreadableImage:
            return "The selected file is not a valid readable image."
        }
    }
}

/// Persists user profile avatar files verbatim (byte-for-byte) with zero re-encoding,
/// zero compression, and zero downsampling under `<baseDirectoryURL>/Avatars/`.
public final class AvatarStorageManager: Sendable {
    public static let avatarsFolderName: String = "Avatars"
    private static let filePrefix: String = "profile_avatar_"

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
    /// inspects pixel dimensions read-only via ImageIO (respecting EXIF orientation 5–8),
    /// and cleans up any previous avatar files only after the new file is safely written.
    public func saveOriginalImage(
        from sourceURL: URL
    ) throws -> (filename: String, pixelWidth: Int?, pixelHeight: Int?, fileSizeBytes: Int) {
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir),
              !isDir.boolValue else {
            throw AvatarStorageError.isDirectory
        }

        let rawData = try Data(contentsOf: sourceURL)
        guard !rawData.isEmpty else {
            throw AvatarStorageError.emptyFile
        }

        // Validate that the bytes represent a real image with at least 1 readable frame
        // WITHOUT decoding pixel buffers or re-encoding the original file.
        let validationOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let imageSource = CGImageSourceCreateWithData(rawData as CFData, validationOptions as CFDictionary),
              CGImageSourceGetCount(imageSource) >= 1 else {
            throw AvatarStorageError.unreadableImage
        }

        let rawExt = sourceURL.pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let sanitizedExt = rawExt.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let fileExt = sanitizedExt.isEmpty ? "img" : sanitizedExt
        let filename = "\(Self.filePrefix)\(UUID().uuidString.lowercased()).\(fileExt)"

        try FileManager.default.createDirectory(
            at: avatarsDirectoryURL,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let destinationURL = avatarsDirectoryURL.appendingPathComponent(filename, isDirectory: false)
        try rawData.write(to: destinationURL, options: [.atomic])

        let dimensions = Self.readPixelDimensions(from: imageSource)
        cleanupPreviousAvatars(keeping: filename)

        return (
            filename: filename,
            pixelWidth: dimensions?.width,
            pixelHeight: dimensions?.height,
            fileSizeBytes: rawData.count
        )
    }

    /// Resolves the on-disk file URL for `config` if a valid, readable regular avatar file exists.
    public func avatarURL(for config: ProfileAvatarConfig) -> URL? {
        guard let filename = config.filename, Self.isSafeFilename(filename) else {
            return nil
        }
        let candidate = avatarsDirectoryURL.appendingPathComponent(filename, isDirectory: false)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir),
              !isDir.boolValue,
              FileManager.default.isReadableFile(atPath: candidate.path) else {
            return nil
        }
        return candidate
    }

    /// Deletes the specified avatar file (or any stored avatar files if `filename` is `nil`).
    public func removeAvatar(filename: String?) {
        if let filename {
            guard Self.isSafeFilename(filename) else { return }
            let target = avatarsDirectoryURL.appendingPathComponent(filename, isDirectory: false)
            if FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.removeItem(at: target)
            }
        } else {
            cleanupPreviousAvatars(keeping: nil)
        }
    }

    // MARK: - Private Helpers

    private func cleanupPreviousAvatars(keeping keptFilename: String?) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: avatarsDirectoryURL,
            includingPropertiesForKeys: nil,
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

    private static func isSafeFilename(_ filename: String) -> Bool {
        guard !filename.isEmpty,
              !filename.contains("/"),
              !filename.contains("\\"),
              !filename.contains("..") else {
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
