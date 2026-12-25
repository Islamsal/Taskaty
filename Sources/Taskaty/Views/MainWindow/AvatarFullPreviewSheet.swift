import AppKit
import ImageIO
import SwiftUI
import TaskatyCore

// MARK: - Full Uncropped Original Avatar Lightbox (Settings-Only)

/// Displays the entire uncropped original full-resolution profile image.
/// Strictly reachable ONLY from inside `ProfileSettingsView` — never from the Main Menu.
public struct AvatarFullPreviewSheet: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let imageURL: URL

    private var l10n: TaskatyL10n { TaskatyL10n(language) }
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    public let fileSizeBytes: Int?
    public let onAdjustFocus: () -> Void
    public let onChangePhoto: () -> Void
    public let onRemove: () -> Void
    public let onDone: () -> Void

    @ViewState private var nsImage: NSImage?
    @ViewState private var loadFailed = false

    public init(
        imageURL: URL,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        fileSizeBytes: Int? = nil,
        onAdjustFocus: @escaping () -> Void,
        onChangePhoto: @escaping () -> Void,
        onRemove: @escaping () -> Void,
        onDone: @escaping () -> Void
    ) {
        self.imageURL = imageURL
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSizeBytes = fileSizeBytes
        self.onAdjustFocus = onAdjustFocus
        self.onChangePhoto = onChangePhoto
        self.onRemove = onRemove
        self.onDone = onDone
    }

    private var metadataBadgeText: String {
        var parts: [String] = []
        if let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 {
            parts.append("\(w) × \(h)")
        }
        if let bytes = fileSizeBytes, bytes > 0 {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            parts.append(formatter.string(fromByteCount: Int64(bytes)))
        }
        parts.append("Original")
        return parts.joined(separator: " · ")
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top bar with resolution badge
            HStack {
                Text(l10n.isArabic ? "الصورة الشخصية" : "Profile Photo")
                    .font(TaskatyTypography.cardTitle)
                    .foregroundStyle(Color(hex: 0xF5F5F7))

                Spacer()

                Text(metadataBadgeText)
                    .font(TaskatyTypography.numericSmall)
                    .foregroundStyle(Color(hex: 0xB8B8C2))
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: TaskatyMetrics.radiusKeycap, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            // Full uncropped image stage on deep obsidian backdrop
            ZStack {
                Color(hex: 0x050507)

                if let image = nsImage {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(18)
                } else if loadFailed {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Color(hex: 0x8E8E93))
                        Text("Original image could not be loaded")
                            .font(TaskatyTypography.caption)
                            .foregroundStyle(Color(hex: 0xB8B8C2))
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color(hex: 0x8E8E93))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
            }

            // Action toolbar
            HStack(spacing: 10) {
                toolbarButton(title: l10n.adjustFocus, icon: "viewfinder.circle", action: onAdjustFocus)
                toolbarButton(title: l10n.changePhoto, icon: "photo", action: onChangePhoto)
                toolbarButton(title: l10n.remove, icon: "trash", isDestructive: true, action: onRemove)

                Spacer()

                Button(l10n.isArabic ? "تم" : "Done") {
                    onDone()
                }
                .buttonStyle(.plain)
                .font(TaskatyTypography.taskTitleMedium)
                .foregroundStyle(Color(hex: 0x0E0E10))
                .padding(.horizontal, 18)
                .frame(height: 32)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .fill(Color(hex: 0xF5F5F7))
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 460, idealHeight: 540)
        .background(Color(hex: 0x0B0B0E))
        .onAppear {
            loadOriginalImage()
        }
        .onChange(of: imageURL) { _, _ in
            loadOriginalImage()
        }
        .onExitCommand {
            onDone()
        }
    }

    private func toolbarButton(
        title: String,
        icon: String,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(TaskatyTypography.caption.weight(.medium))
            }
            .foregroundStyle(isDestructive ? Color(hex: 0xE5584F) : Color(hex: 0xE2E2E8))
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                    .fill(isDestructive ? Color(hex: 0xE5584F).opacity(0.12) : Color.white.opacity(0.08))
            }
            .overlay {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                    .strokeBorder(
                        isDestructive ? Color(hex: 0xE5584F).opacity(0.26) : Color.white.opacity(0.12),
                        lineWidth: 0.75
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadOriginalImage() {
        let targetURL = imageURL
        loadFailed = false
        nsImage = nil

        Task.detached(priority: .userInitiated) {
            let loaded: NSImage?
            // Bounded Retina-grade decode prevents 200-400MB uncompressed spikes on 50MP RAW/HEIC
            // and guarantees EXIF orientation matches ProfileAvatarView 1:1.
            if let source = CGImageSourceCreateWithURL(targetURL as CFURL, nil),
               CGImageSourceGetCount(source) >= 1 {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    loaded = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                } else {
                    loaded = nil
                }
            } else {
                loaded = nil
            }

            await MainActor.run {
                guard self.imageURL == targetURL else { return }
                if let loaded {
                    self.nsImage = loaded
                    self.loadFailed = false
                } else {
                    self.loadFailed = true
                }
            }
        }
    }
}
