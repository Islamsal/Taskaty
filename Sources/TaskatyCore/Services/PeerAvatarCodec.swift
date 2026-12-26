import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Errors raised while encoding, encrypting, decrypting, or defensively decoding peer avatars.
public enum PeerAvatarCodecError: Error, Equatable, Sendable {
    case unreadableSource
    case encodingFailed
    case exceedsByteLimit(actual: Int, limit: Int)
    case unsupportedMagicBytes
    case utiMismatch
    case dimensionsOutOfBounds(width: Int, height: Int)
    case hashMismatch
    case invalidCryptoPayload
    case decryptionFailed
}

/// Plaintext peer-safe 256×256 JPEG thumbnail ready for local preview or E2EE sealing.
public struct EncodedPeerAvatar: Equatable, Sendable {
    public let data: Data
    public let mimeType: String
    public let sha256Hex: String
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(data: Data, mimeType: String, sha256Hex: String, pixelWidth: Int, pixelHeight: Int) {
        self.data = data
        self.mimeType = mimeType
        self.sha256Hex = sha256Hex
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// E2EE payload ready for D1 `profile_avatars` upload + pairwise key wrapping.
public struct EncryptedPeerAvatar: Equatable, Sendable {
    public let avatarHash: String
    public let mimeType: String
    public let ciphertextBlob: Data
    public let avatarKeyData: Data
    public let byteSize: Int

    public init(avatarHash: String, mimeType: String, ciphertextBlob: Data, avatarKeyData: Data, byteSize: Int) {
        self.avatarHash = avatarHash
        self.mimeType = mimeType
        self.ciphertextBlob = ciphertextBlob
        self.avatarKeyData = avatarKeyData
        self.byteSize = byteSize
    }
}

/// Verified incoming peer avatar decoded safely without decompression-bomb exposure.
public struct DecodedPeerAvatar: @unchecked Sendable {
    public let cgImage: CGImage
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sha256Hex: String

    public init(cgImage: CGImage, pixelWidth: Int, pixelHeight: Int, sha256Hex: String) {
        self.cgImage = cgImage
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sha256Hex = sha256Hex
    }
}

/// Two-tier avatar codec producing EXIF-stripped 256×256 sRGB JPEG peer thumbnails (`<= 64 KB`),
/// sealing/unsealing via AES-256-GCM with canonical length-prefixed AAD, and defensively decoding
/// untrusted incoming bytes against magic-byte spoofing, UTType mismatch, and decompression bombs.
public enum PeerAvatarCodec {
    public static let targetPixelDimension: Int = 256
    public static let maxIncomingPixelDimension: Int = 512
    public static let maxPlaintextBytes: Int = 65_536
    public static let maxInlineInviteBytes: Int = 24_576
    public static let maxCiphertextBytes: Int = 65_568
    public static let jpegQualityLadder: [CGFloat] = [0.80, 0.72, 0.62, 0.50]

    private static let aadDomainPrefix = Data("taskaty-avatar-v1".utf8)
    private static let maxSourceThumbPixelSize: Int = 1024

    private enum MagicFormat {
        case jpeg
        case png
        case webp
        case heic

        func matches(_ uti: UTType) -> Bool {
            switch self {
            case .jpeg:
                return uti.conforms(to: .jpeg)
            case .png:
                return uti.conforms(to: .png)
            case .webp:
                if let webpType = UTType("org.webmproject.webp") {
                    return uti.conforms(to: webpType)
                }
                return uti.identifier.lowercased().contains("webp")
            case .heic:
                return uti.conforms(to: .heic) || uti.conforms(to: .heif)
            }
        }
    }

    // MARK: - Tier 1 -> Tier 2 Encoding

    /// Reads the original image file at `sourceURL`, applies exact `ProfileAvatarConfig` crop framing,
    /// renders an opaque 256×256 sRGB bitmap with 100% metadata stripped, and encodes JPEG `<= 64 KB`.
    public static func encodePeerThumbnail(
        from sourceURL: URL,
        crop config: ProfileAvatarConfig
    ) throws -> EncodedPeerAvatar {
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let values = try? sourceURL.resourceValues(
            forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        guard values?.isDirectory != true,
              values?.isSymbolicLink != true,
              values?.isRegularFile == true else {
            throw PeerAvatarCodecError.unreadableSource
        }
        if let size = values?.fileSize, size <= 0 || size > AvatarStorageManager.maxFileSizeBytes {
            throw PeerAvatarCodecError.unreadableSource
        }

        guard let rawData = try? Data(contentsOf: sourceURL) else {
            throw PeerAvatarCodecError.unreadableSource
        }
        return try encodePeerThumbnail(fromData: rawData, crop: config)
    }

    /// Convenience in-memory overload applying exact `ProfileAvatarConfig` crop framing into
    /// an EXIF-stripped 256×256 sRGB JPEG `<= 64 KB`.
    public static func encodePeerThumbnail(
        fromData rawData: Data,
        crop config: ProfileAvatarConfig
    ) throws -> EncodedPeerAvatar {
        guard !rawData.isEmpty, rawData.count <= AvatarStorageManager.maxFileSizeBytes else {
            throw PeerAvatarCodecError.unreadableSource
        }

        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let imageSource = CGImageSourceCreateWithData(rawData as CFData, sourceOptions as CFDictionary),
              CGImageSourceGetCount(imageSource) >= 1,
              let utiString = CGImageSourceGetType(imageSource) as String?,
              let uti = UTType(utiString),
              uti.conforms(to: .image),
              !uti.conforms(to: .pdf),
              !uti.conforms(to: .svg) else {
            throw PeerAvatarCodecError.unreadableSource
        }

        guard let dims = readOrientedDimensions(from: imageSource),
              dims.width <= AvatarStorageManager.maxPixelDimension,
              dims.height <= AvatarStorageManager.maxPixelDimension,
              Int64(dims.width) * Int64(dims.height) <= Int64(AvatarStorageManager.maxTotalPixels) else {
            throw PeerAvatarCodecError.dimensionsOutOfBounds(width: 0, height: 0)
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSourceThumbPixelSize
        ]
        guard let orientedImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary) else {
            throw PeerAvatarCodecError.unreadableSource
        }

        let targetSize = CGFloat(targetPixelDimension)
        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: targetPixelDimension,
                  height: targetPixelDimension,
                  bitsPerComponent: 8,
                  bytesPerRow: targetPixelDimension * 4,
                  space: srgbSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            throw PeerAvatarCodecError.encodingFailed
        }

        // Fill warm-obsidian opaque backdrop so transparent PNGs encode cleanly to JPEG.
        context.setFillColor(red: 24.0 / 255.0, green: 23.0 / 255.0, blue: 21.0 / 255.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: targetSize, height: targetSize))
        context.interpolationQuality = .high

        // Match ProfileAvatarView crop framing math exactly (top-down SwiftUI -> bottom-up CG).
        let ratio = CGFloat(orientedImage.width) / CGFloat(max(orientedImage.height, 1))
        let baseW = ratio >= 1.0 ? targetSize * ratio : targetSize
        let baseH = ratio >= 1.0 ? targetSize : targetSize / max(ratio, 0.01)
        let clampedScale = CGFloat(ProfileAvatarConfig.clampScale(config.cropScale))
        let scaledW = baseW * clampedScale
        let scaledH = baseH * clampedScale
        let maxPanX = max(0, (scaledW - targetSize) * 0.5)
        let maxPanY = max(0, (scaledH - targetSize) * 0.5)
        let offsetX = CGFloat(ProfileAvatarConfig.clampOffset(config.cropOffsetX)) * maxPanX
        let offsetY = CGFloat(ProfileAvatarConfig.clampOffset(config.cropOffsetY)) * maxPanY

        let drawRect = CGRect(
            x: (targetSize - scaledW) * 0.5 + offsetX,
            y: (targetSize - scaledH) * 0.5 - offsetY,
            width: scaledW,
            height: scaledH
        )
        context.draw(orientedImage, in: drawRect)

        guard let rendered = context.makeImage() else {
            throw PeerAvatarCodecError.encodingFailed
        }

        var lastAttemptSize = 0
        for quality in jpegQualityLadder {
            guard let jpegData = encodeJPEG(rendered, quality: quality) else {
                continue
            }
            lastAttemptSize = jpegData.count
            if jpegData.count <= maxPlaintextBytes {
                return EncodedPeerAvatar(
                    data: jpegData,
                    mimeType: "image/jpeg",
                    sha256Hex: sha256Hex(jpegData),
                    pixelWidth: targetPixelDimension,
                    pixelHeight: targetPixelDimension
                )
            }
        }

        if lastAttemptSize > maxPlaintextBytes {
            throw PeerAvatarCodecError.exceedsByteLimit(actual: lastAttemptSize, limit: maxPlaintextBytes)
        }
        throw PeerAvatarCodecError.encodingFailed
    }

    // MARK: - E2EE Seal / Unseal

    /// Encrypts `encoded.data` with a fresh 256-bit random AES-GCM key (or an explicit 32-byte key)
    /// bound to canonical length-prefixed AAD:
    /// `"taskaty-avatar-v1" || LP(ownerUserId) || LP(avatarHash) || LP(mimeType)`.
    public static func encrypt(
        _ encoded: EncodedPeerAvatar,
        ownerUserId: String,
        existingKeyData: Data? = nil
    ) throws -> EncryptedPeerAvatar {
        guard !ownerUserId.isEmpty else {
            throw PeerAvatarCodecError.invalidCryptoPayload
        }
        guard !encoded.data.isEmpty, encoded.data.count <= maxPlaintextBytes else {
            throw PeerAvatarCodecError.exceedsByteLimit(actual: encoded.data.count, limit: maxPlaintextBytes)
        }

        let key: SymmetricKey
        if let existingKeyData {
            guard existingKeyData.count == 32 else {
                throw PeerAvatarCodecError.invalidCryptoPayload
            }
            key = SymmetricKey(data: existingKeyData)
        } else {
            key = SymmetricKey(size: .bits256)
        }
        let keyData = key.withUnsafeBytes { Data($0) }
        let aad = buildAAD(userId: ownerUserId, avatarHash: encoded.sha256Hex, mimeType: encoded.mimeType)

        guard let sealed = try? AES.GCM.seal(encoded.data, using: key, nonce: AES.GCM.Nonce(), authenticating: aad),
              let combined = sealed.combined else {
            throw PeerAvatarCodecError.invalidCryptoPayload
        }
        guard combined.count <= maxCiphertextBytes else {
            throw PeerAvatarCodecError.exceedsByteLimit(actual: combined.count, limit: maxCiphertextBytes)
        }

        return EncryptedPeerAvatar(
            avatarHash: encoded.sha256Hex,
            mimeType: encoded.mimeType,
            ciphertextBlob: combined,
            avatarKeyData: keyData,
            byteSize: combined.count
        )
    }

    /// Decrypts `ciphertextBlob` using `avatarKeyData`, verifies AAD + SHA-256 == `expectedHash`,
    /// then runs `decodeVerifiedAvatar(from:expectedHash:)`.
    public static func decryptAndDecode(
        ciphertextBlob: Data,
        avatarKeyData: Data,
        ownerUserId: String,
        expectedHash: String,
        mimeType: String = "image/jpeg"
    ) throws -> DecodedPeerAvatar {
        try decryptAndDecodeWithPlaintext(
            ciphertextBlob: ciphertextBlob,
            avatarKeyData: avatarKeyData,
            ownerUserId: ownerUserId,
            expectedHash: expectedHash,
            mimeType: mimeType
        ).decoded
    }

    /// Decrypts, verifies AAD + SHA-256 + image safety, and returns both the decoded `CGImage`
    /// and the verified plaintext thumbnail bytes (for disk caching in `PeerAvatarCache`).
    public static func decryptAndDecodeWithPlaintext(
        ciphertextBlob: Data,
        avatarKeyData: Data,
        ownerUserId: String,
        expectedHash: String,
        mimeType: String = "image/jpeg"
    ) throws -> (decoded: DecodedPeerAvatar, plaintext: Data) {
        guard !ownerUserId.isEmpty,
              avatarKeyData.count == 32,
              expectedHash.count == 64,
              ciphertextBlob.count > 28,
              ciphertextBlob.count <= maxCiphertextBytes else {
            throw PeerAvatarCodecError.invalidCryptoPayload
        }

        let aad = buildAAD(userId: ownerUserId, avatarHash: expectedHash, mimeType: mimeType)
        guard let sealedBox = try? AES.GCM.SealedBox(combined: ciphertextBlob) else {
            throw PeerAvatarCodecError.invalidCryptoPayload
        }
        let key = SymmetricKey(data: avatarKeyData)
        guard let plaintext = try? AES.GCM.open(sealedBox, using: key, authenticating: aad) else {
            throw PeerAvatarCodecError.decryptionFailed
        }
        let decoded = try decodeVerifiedAvatar(from: plaintext, expectedHash: expectedHash)
        return (decoded: decoded, plaintext: plaintext)
    }

    // MARK: - Defensive Incoming Decoding

    /// Enforces `<= 64 KB`, magic-byte whitelist (JPEG/PNG/WebP/HEIC), UTType cross-check,
    /// pre-decode `<= 512×512` bomb check, optional SHA-256 verification, and bounded `<= 256×256` sRGB output.
    public static func decodeVerifiedAvatar(
        from rawData: Data,
        expectedHash: String? = nil
    ) throws -> DecodedPeerAvatar {
        guard !rawData.isEmpty else {
            throw PeerAvatarCodecError.unreadableSource
        }
        guard rawData.count <= maxPlaintextBytes else {
            throw PeerAvatarCodecError.exceedsByteLimit(actual: rawData.count, limit: maxPlaintextBytes)
        }

        let actualHash = sha256Hex(rawData)
        if let expectedHash, actualHash != expectedHash.lowercased() {
            throw PeerAvatarCodecError.hashMismatch
        }

        guard let magic = detectMagicFormat(rawData) else {
            throw PeerAvatarCodecError.unsupportedMagicBytes
        }

        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let imageSource = CGImageSourceCreateWithData(rawData as CFData, sourceOptions as CFDictionary),
              CGImageSourceGetCount(imageSource) >= 1,
              let utiString = CGImageSourceGetType(imageSource) as String?,
              let uti = UTType(utiString),
              !uti.conforms(to: .pdf),
              !uti.conforms(to: .svg),
              magic.matches(uti) else {
            throw PeerAvatarCodecError.utiMismatch
        }

        // Pre-decode decompression-bomb check before allocating any pixel buffer.
        guard let dims = readOrientedDimensions(from: imageSource) else {
            throw PeerAvatarCodecError.unreadableSource
        }
        guard dims.width >= 1, dims.width <= maxIncomingPixelDimension,
              dims.height >= 1, dims.height <= maxIncomingPixelDimension else {
            throw PeerAvatarCodecError.dimensionsOutOfBounds(width: dims.width, height: dims.height)
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetPixelDimension
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary) else {
            throw PeerAvatarCodecError.unreadableSource
        }

        let outW = min(max(decoded.width, 1), targetPixelDimension)
        let outH = min(max(decoded.height, 1), targetPixelDimension)
        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: outW,
                  height: outH,
                  bitsPerComponent: 8,
                  bytesPerRow: outW * 4,
                  space: srgbSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            throw PeerAvatarCodecError.encodingFailed
        }
        context.setFillColor(red: 24.0 / 255.0, green: 23.0 / 255.0, blue: 21.0 / 255.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        context.interpolationQuality = .high
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        guard let finalImage = context.makeImage() else {
            throw PeerAvatarCodecError.encodingFailed
        }

        return DecodedPeerAvatar(
            cgImage: finalImage,
            pixelWidth: outW,
            pixelHeight: outH,
            sha256Hex: actualHash
        )
    }

    /// Canonical lowercase 64-character SHA-256 hex digest.
    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Private Helpers

    private static func buildAAD(userId: String, avatarHash: String, mimeType: String) -> Data {
        var aad = Data()
        aad.append(aadDomainPrefix)
        appendLengthPrefixed(userId, to: &aad)
        appendLengthPrefixed(avatarHash, to: &aad)
        appendLengthPrefixed(mimeType, to: &aad)
        return aad
    }

    private static func appendLengthPrefixed(_ value: String, to data: inout Data) {
        let bytes = Data(value.utf8)
        var bigEndianLength = UInt32(bytes.count).bigEndian
        withUnsafeBytes(of: &bigEndianLength) { data.append(contentsOf: $0) }
        data.append(bytes)
    }

    private static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        // Only pass compression quality — zero EXIF/GPS/TIFF/IPTC/XMP dictionaries copied.
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return output as Data
    }

    private static func detectMagicFormat(_ data: Data) -> MagicFormat? {
        let bytes = [UInt8](data.prefix(16))
        // JPEG: FF D8 FF
        if bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return .jpeg
        }
        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if bytes.count >= 8 &&
            bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 &&
            bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A {
            return .png
        }
        // WebP: RIFF....WEBP
        if bytes.count >= 12 &&
            bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
            bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            return .webp
        }
        // HEIC/HEIF: ....ftyp(heic|heix|hevc|hevx|mif1|msf1)
        if bytes.count >= 12 &&
            bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii) ?? ""
            let allowedBrands: Set<String> = ["heic", "heix", "hevc", "hevx", "mif1", "msf1"]
            if allowedBrands.contains(brand) {
                return .heic
            }
        }
        return nil
    }

    private static func readOrientedDimensions(from imageSource: CGImageSource) -> (width: Int, height: Int)? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let rawW = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let rawH = props[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }
        let width = rawW.intValue
        let height = rawH.intValue
        guard width > 0, height > 0 else { return nil }

        let orientation: Int? =
            (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue
            ?? ((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? NSNumber)?.intValue

        if let orientation, (5...8).contains(orientation) {
            return (width: height, height: width)
        }
        return (width: width, height: height)
    }
}
