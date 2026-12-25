import AppKit
import ImageIO
import SwiftUI
import TaskatyCore

// MARK: - Lightweight MainActor Original Image Cache

@MainActor
private final class ProfileAvatarImageCache {
    static let shared = ProfileAvatarImageCache()

    struct CacheKey: Hashable {
        let url: URL
        let modificationDate: Date?
        let fileSize: Int64
    }

    struct Entry {
        let image: NSImage
        let pixelWidth: Int?
        let pixelHeight: Int?
    }

    private var entries: [CacheKey: Entry] = [:]

    func entry(for url: URL) -> Entry? {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            entries = entries.filter { $0.key.url != url }
            return nil
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modDate = attrs?[.modificationDate] as? Date
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
        let key = CacheKey(url: url, modificationDate: modDate, fileSize: fileSize)

        if let cached = entries[key] {
            return cached
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) >= 1 else {
            return nil
        }

        var width: Int?
        var height: Int?
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let rawW = props[kCGImagePropertyPixelWidth] as? Int,
           let rawH = props[kCGImagePropertyPixelHeight] as? Int {
            let tiffOrientation = (props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? Int
            let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? tiffOrientation ?? 1
            if (5...8).contains(orientation) {
                width = rawH
                height = rawW
            } else {
                width = rawW
                height = rawH
            }
        }

        // Decode a crisp bounded Retina thumbnail for tiny circular avatars (avoids 100MB+ RAM spikes on 8K/RAW)
        // while keeping the stored file on disk 100% lossless byte-for-byte!
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let image = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))

        // Keep cache bounded to recent avatar files (prevents stale memory growth on photo swaps)
        if entries.count > 4 {
            entries.removeAll()
        }
        let created = Entry(image: image, pixelWidth: width, pixelHeight: height)
        entries[key] = created
        return created
    }
}

// MARK: - Circular Profile Avatar View

/// Displays the user's lossless original profile image inside a crisp circular frame
/// applying the exact normalized focus/crop transform (`cropOffsetX`, `cropOffsetY`, `cropScale`),
/// or falls back to the backlit monochrome person icon when no photo is set.
public struct ProfileAvatarView: View {
    @Environment(\.taskatyPalette) private var palette

    public let store: TaskStore
    public let size: CGFloat
    public let isActive: Bool
    public let emitterAlignment: UnitPoint
    public let showsFrame: Bool

    public init(
        store: TaskStore,
        size: CGFloat = 28,
        isActive: Bool = true,
        emitterAlignment: UnitPoint = UnitPoint(x: 0.5, y: 0.25),
        showsFrame: Bool = true
    ) {
        self.store = store
        self.size = size
        self.isActive = isActive
        self.emitterAlignment = emitterAlignment
        self.showsFrame = showsFrame
    }

    private var config: ProfileAvatarConfig {
        store.settings.profileAvatar
    }

    public var body: some View {
        if let url = store.profileAvatarURL,
           let cached = ProfileAvatarImageCache.shared.entry(for: url) {
            let ratio = aspectRatio(for: cached)
            let baseW = ratio >= 1.0 ? size * ratio : size
            let baseH = ratio >= 1.0 ? size : size / max(ratio, 0.01)
            let clampedScale = CGFloat(ProfileAvatarConfig.clampScale(config.cropScale))
            let scaledW = baseW * clampedScale
            let scaledH = baseH * clampedScale
            let maxPanX = max(0, (scaledW - size) * 0.5)
            let maxPanY = max(0, (scaledH - size) * 0.5)
            let offsetX = CGFloat(ProfileAvatarConfig.clampOffset(config.cropOffsetX)) * maxPanX
            let offsetY = CGFloat(ProfileAvatarConfig.clampOffset(config.cropOffsetY)) * maxPanY

            ZStack {
                Image(nsImage: cached.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: scaledW, height: scaledH)
                    .offset(x: offsetX, y: offsetY)
                    .frame(width: size, height: size)
                    .clipShape(Circle())

                // Smoked-glass specular rim ring (omitted when frameless)
                if showsFrame {
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(
                                        color: palette.isDark
                                            ? Color.white.opacity(isActive ? 0.36 : 0.20)
                                            : Color.white.opacity(0.90),
                                        location: 0.0
                                    ),
                                    .init(color: palette.specularSide, location: 0.48),
                                    .init(
                                        color: palette.isDark
                                            ? Color.white.opacity(isActive ? 0.16 : 0.08)
                                            : Color.black.opacity(0.14),
                                        location: 1.0
                                    )
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: size >= 44 ? 1.25 : 0.9
                        )
                }
            }
            .frame(width: size, height: size)
            // Keep cropOffsetX strictly physical so RTL never mirrors the chosen focus region
            .environment(\.layoutDirection, .leftToRight)
            .shadow(
                color: showsFrame
                    ? (palette.isDark
                        ? (isActive ? palette.lightBloom.opacity(0.16) : Color.black.opacity(0.35))
                        : Color.black.opacity(0.10))
                    : .clear,
                radius: showsFrame ? (size >= 44 ? 6 : 3) : 0,
                x: 0,
                y: showsFrame ? (size >= 44 ? 2 : 1) : 0
            )
        } else {
            // Circular smoked-glass empty-state avatar with backlit person silhouette
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: palette.isDark
                                ? [Color(hex: 0x0A0A0D), Color(hex: 0x151519)]
                                : [Color(hex: 0xF5F1E9), Color(hex: 0xEAE4D9)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                if isActive && palette.isDark {
                    RadialGradient(
                        stops: [
                            .init(color: palette.lightEmitter.opacity(0.56), location: 0.0),
                            .init(color: palette.lightBloom.opacity(0.22), location: 0.36),
                            .init(color: palette.lightBloom.opacity(0.05), location: 0.68),
                            .init(color: .clear, location: 1.0)
                        ],
                        center: emitterAlignment,
                        startRadius: 0,
                        endRadius: size * 0.60
                    )
                    .clipShape(Circle())
                }

                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(
                        palette.isDark
                            ? (isActive
                               ? AnyShapeStyle(LinearGradient(
                                   stops: [
                                       .init(color: Color(hex: 0xD8DCE4), location: 0.0),
                                       .init(color: Color(hex: 0x5A5A64), location: 0.45),
                                       .init(color: Color(hex: 0x26262E), location: 1.0)
                                   ],
                                   startPoint: .top,
                                   endPoint: .bottom
                               ))
                               : AnyShapeStyle(palette.textSecondary.opacity(0.85)))
                            : AnyShapeStyle(isActive ? palette.lightCore : palette.textSecondary)
                    )
                    .offset(y: size * 0.04)

                if showsFrame {
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(
                                        color: palette.isDark
                                            ? Color.white.opacity(isActive ? 0.30 : 0.16)
                                            : Color.white.opacity(0.88),
                                        location: 0.0
                                    ),
                                    .init(color: palette.specularSide, location: 0.48),
                                    .init(
                                        color: palette.isDark
                                            ? Color.white.opacity(isActive ? 0.16 : 0.08)
                                            : Color.black.opacity(0.12),
                                        location: 1.0
                                    )
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: size >= 44 ? 1.25 : 0.9
                        )
                }
            }
            .frame(width: size, height: size)
        }
    }

    private func aspectRatio(for cached: ProfileAvatarImageCache.Entry) -> CGFloat {
        if let w = config.pixelWidth, let h = config.pixelHeight, w > 0, h > 0 {
            return CGFloat(w) / CGFloat(h)
        }
        if let w = cached.pixelWidth, let h = cached.pixelHeight, w > 0, h > 0 {
            return CGFloat(w) / CGFloat(h)
        }
        let imgSize = cached.image.size
        if imgSize.width > 0, imgSize.height > 0 {
            return imgSize.width / imgSize.height
        }
        return 1.0
    }
}
