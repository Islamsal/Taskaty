import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TaskatyCore

@Suite("AvatarStorage & ProfileAvatarConfig")
struct AvatarStorageTests {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskatyAvatarTests-\(UUID().uuidString)", isDirectory: true)
    }

    /// Generates a real PNG file of exact pixel dimensions (and optional EXIF orientation) for testing.
    private func writePNG(
        to url: URL,
        width: Int,
        height: Int,
        orientation: Int? = nil
    ) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "AvatarStorageTests", code: 1)
        }
        context.setFillColor(CGColor(red: 0.25, green: 0.55, blue: 0.85, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = context.makeImage() else {
            throw NSError(domain: "AvatarStorageTests", code: 2)
        }

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw NSError(domain: "AvatarStorageTests", code: 3)
        }

        var props: [CFString: Any] = [:]
        if let orientation {
            props[kCGImagePropertyOrientation] = orientation
        }
        CGImageDestinationAddImage(destination, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "AvatarStorageTests", code: 4)
        }

        return try Data(contentsOf: url)
    }

    @Test("Preserves small and high-res original files byte-for-byte with extension and dimensions")
    func byteForBytePreservationSmallAndHighRes() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let manager = AvatarStorageManager(baseDirectoryURL: tempDir)

        // 1. Small low-res PNG (24x16)
        let smallSource = tempDir.appendingPathComponent("tiny_avatar.PNG")
        let smallBytes = try writePNG(to: smallSource, width: 24, height: 16)
        let smallSaved = try manager.saveOriginalImage(from: smallSource)

        #expect(smallSaved.filename.hasSuffix(".png"))
        #expect(smallSaved.pixelWidth == 24)
        #expect(smallSaved.pixelHeight == 16)
        #expect(smallSaved.fileSizeBytes == smallBytes.count)

        let smallConfig = ProfileAvatarConfig(
            filename: smallSaved.filename,
            pixelWidth: smallSaved.pixelWidth,
            pixelHeight: smallSaved.pixelHeight,
            fileSizeBytes: smallSaved.fileSizeBytes
        )
        let storedSmallURL = try #require(manager.avatarURL(for: smallConfig))
        #expect(try Data(contentsOf: storedSmallURL) == smallBytes)

        // 2. High-res PNG (1200x800) with custom trailing metadata bytes -> MUST be byte-for-byte identical
        let highResSource = tempDir.appendingPathComponent("studio_portrait.png")
        _ = try writePNG(to: highResSource, width: 1200, height: 800)
        // Append custom arbitrary payload bytes to guarantee zero re-encoding occurs
        var highResBytes = try Data(contentsOf: highResSource)
        highResBytes.append(Data("TASKATY-LOSSLESS-SENTINEL-BYTES-1234567890".utf8))
        try highResBytes.write(to: highResSource)

        let highResSaved = try manager.saveOriginalImage(from: highResSource)
        #expect(highResSaved.filename.hasSuffix(".png"))
        #expect(highResSaved.filename != smallSaved.filename)
        #expect(highResSaved.pixelWidth == 1200)
        #expect(highResSaved.pixelHeight == 800)
        #expect(highResSaved.fileSizeBytes == highResBytes.count)

        let highResConfig = ProfileAvatarConfig(filename: highResSaved.filename)
        let storedHighResURL = try #require(manager.avatarURL(for: highResConfig))
        #expect(try Data(contentsOf: storedHighResURL) == highResBytes)

        // Previous avatar file must be cleaned up after replacing
        #expect(!FileManager.default.fileExists(atPath: storedSmallURL.path))
    }

    @Test("Preserves real TIFF/PNG image formats with arbitrary extensions verbatim")
    func preservesOriginalFileExtensionVerbatim() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let manager = AvatarStorageManager(baseDirectoryURL: tempDir)

        // Real PNG payload stored under uppercase extension & extensionless file -> still verbatim!
        let customExtURL = tempDir.appendingPathComponent("IMG_0042.CUSTOM")
        let pngBytes = try writePNG(to: customExtURL, width: 32, height: 32)
        let savedCustom = try manager.saveOriginalImage(from: customExtURL)
        #expect(savedCustom.filename.hasSuffix(".custom"))
        #expect(savedCustom.pixelWidth == 32)
        #expect(savedCustom.pixelHeight == 32)
        #expect(savedCustom.fileSizeBytes == pngBytes.count)
        let storedCustom = try #require(manager.avatarURL(for: ProfileAvatarConfig(filename: savedCustom.filename)))
        #expect(try Data(contentsOf: storedCustom) == pngBytes)

        let noExtURL = tempDir.appendingPathComponent("raw_avatar")
        try pngBytes.write(to: noExtURL)

        let savedNoExt = try manager.saveOriginalImage(from: noExtURL)
        #expect(savedNoExt.filename.hasSuffix(".img"))
        let storedNoExt = try #require(manager.avatarURL(for: ProfileAvatarConfig(filename: savedNoExt.filename)))
        #expect(try Data(contentsOf: storedNoExt) == pngBytes)
    }

    @Test("Rejects directories, empty files, and non-image files cleanly")
    func rejectsInvalidAvatarInputs() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let manager = AvatarStorageManager(baseDirectoryURL: tempDir)

        // Directory
        let folder = tempDir.appendingPathComponent("folder.png", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(throws: AvatarStorageError.isDirectory) {
            try manager.saveOriginalImage(from: folder)
        }

        // Empty file
        let empty = tempDir.appendingPathComponent("empty.png")
        try Data().write(to: empty)
        #expect(throws: AvatarStorageError.emptyFile) {
            try manager.saveOriginalImage(from: empty)
        }

        // Non-image garbage bytes
        let garbage = tempDir.appendingPathComponent("not_an_image.png")
        try Data("definitely not a png image".utf8).write(to: garbage)
        #expect(throws: AvatarStorageError.unreadableImage) {
            try manager.saveOriginalImage(from: garbage)
        }

        // Missing file on disk returns nil safely
        #expect(manager.avatarURL(for: ProfileAvatarConfig(filename: "profile_avatar_missing.png")) == nil)
    }

    @Test("Respects EXIF orientation 5-8 when reporting pixel width and height")
    func respectsRotatedExifOrientation() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let manager = AvatarStorageManager(baseDirectoryURL: tempDir)
        let rotatedSource = tempDir.appendingPathComponent("rotated.png")
        // Raw bitmap is 300x100 with EXIF orientation 6 (90° CW) -> logical display dimensions 100x300
        let rawBytes = try writePNG(to: rotatedSource, width: 300, height: 100, orientation: 6)

        let saved = try manager.saveOriginalImage(from: rotatedSource)
        #expect(saved.pixelWidth == 100)
        #expect(saved.pixelHeight == 300)
        #expect(saved.fileSizeBytes == rawBytes.count)
    }

    @Test("TaskStore avatar lifecycle: set, crop update without rewriting file, reload, and remove")
    @MainActor
    func taskStoreAvatarLifecycle() throws {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let persistence = PersistenceManager(baseDirectoryURL: tempDir)
        let store = TaskStore(persistence: persistence, startTimers: false)
        #expect(store.profileAvatarURL == nil)
        #expect(!store.settings.profileAvatar.hasImage)

        let sourceURL = tempDir.appendingPathComponent("portrait.png")
        let originalBytes = try writePNG(to: sourceURL, width: 640, height: 480)

        try store.setProfileAvatar(from: sourceURL, cropOffsetX: 0.25, cropOffsetY: -0.4, cropScale: 2.2)

        let storedURL = try #require(store.profileAvatarURL)
        #expect(store.settings.profileAvatar.hasImage)
        #expect(store.settings.profileAvatar.cropOffsetX == 0.25)
        #expect(store.settings.profileAvatar.cropOffsetY == -0.4)
        #expect(store.settings.profileAvatar.cropScale == 2.2)
        #expect(store.settings.profileAvatar.pixelWidth == 640)
        #expect(store.settings.profileAvatar.pixelHeight == 480)
        #expect(store.settings.profileAvatar.fileSizeBytes == originalBytes.count)
        #expect(try Data(contentsOf: storedURL) == originalBytes)

        let initialFilename = store.settings.profileAvatar.filename
        let attrsBefore = try FileManager.default.attributesOfItem(atPath: storedURL.path)
        let modDateBefore = attrsBefore[.modificationDate] as? Date

        // Updating crop must clamp values and NEVER rewrite or alter the stored image file
        store.updateProfileAvatarCrop(offsetX: 2.5, offsetY: -3.0, scale: 9.0)
        #expect(store.settings.profileAvatar.filename == initialFilename)
        #expect(store.settings.profileAvatar.cropOffsetX == 1.0)
        #expect(store.settings.profileAvatar.cropOffsetY == -1.0)
        #expect(store.settings.profileAvatar.cropScale == 6.0)

        let attrsAfter = try FileManager.default.attributesOfItem(atPath: storedURL.path)
        let modDateAfter = attrsAfter[.modificationDate] as? Date
        #expect(modDateBefore == modDateAfter)
        #expect(try Data(contentsOf: storedURL) == originalBytes)

        // Reloading from disk preserves exact avatar metadata and URL
        let reloaded = TaskStore(persistence: persistence, startTimers: false)
        #expect(reloaded.settings.profileAvatar == store.settings.profileAvatar)
        #expect(reloaded.profileAvatarURL == storedURL)

        // Removing avatar deletes the file on disk and resets metadata
        reloaded.removeProfileAvatar()
        #expect(!reloaded.settings.profileAvatar.hasImage)
        #expect(reloaded.profileAvatarURL == nil)
        #expect(!FileManager.default.fileExists(atPath: storedURL.path))
    }

    @Test("AppSettings decodes cleanly when profileAvatar key is absent from legacy state.json")
    func backwardCompatibleSettingsDecodingWithoutProfileAvatar() throws {
        let legacyJSON = Data("""
        {
          "themeMode": "dark",
          "accentLight": "iceBlue",
          "sidebarPosition": "right",
          "islandPopupIntervalHours": 2.0,
          "islandHoverEnabled": true,
          "preMidnightAlertEnabled": true,
          "preMidnightThresholdHours": 3.0,
          "launchAtLogin": false,
          "userDisplayName": "Jordan"
        }
        """.utf8)

        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decoded.userDisplayName == "Jordan")
        #expect(decoded.accentLight == .iceBlue)
        #expect(decoded.profileAvatar == ProfileAvatarConfig())
        #expect(!decoded.profileAvatar.hasImage)
        #expect(decoded.profileAvatar.cropOffsetX == 0.0)
        #expect(decoded.profileAvatar.cropOffsetY == 0.0)
        #expect(decoded.profileAvatar.cropScale == 1.0)
    }
}
