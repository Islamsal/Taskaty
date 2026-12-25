import AppKit
import ImageIO
import SwiftUI
import TaskatyCore

// MARK: - Circular Avatar Focus / Crop Picker Sheet

/// Theme-aware modal sheet (`480 × 560pt`) allowing users to pan and zoom inside a crisp
/// circular viewport while preserving the exact raw original image file byte-for-byte.
///
/// Normalized offset contract (`cropOffsetX`, `cropOffsetY` in `-1.0 ... 1.0`, `cropScale` in `1.0 ... 6.0`):
/// - At `cropScale == 1.0`, the image fills the square/circular crop aperture via aspect-fill
///   so its shorter dimension equals `apertureDiameter`.
/// - `maxPanX = max(0, (fittedWidth * cropScale - apertureDiameter) / 2)`
/// - `maxPanY = max(0, (fittedHeight * cropScale - apertureDiameter) / 2)`
/// - Displayed pixel translation from center is `(cropOffsetX * maxPanX, cropOffsetY * maxPanY)`.
///   This guarantees the circular viewport is mathematically 100% covered at every pan/zoom
///   and reproduces the exact same crop inside any `ProfileAvatarView` diameter!
public struct AvatarCropSheetView: View {
    @Environment(\.taskatyPalette) private var palette
    @Environment(\.taskatyLanguage) private var language

    public let imageURL: URL

    private var l10n: TaskatyL10n { TaskatyL10n(language) }
    public let initialOffsetX: Double
    public let initialOffsetY: Double
    public let initialScale: Double
    public let pixelDimensions: (width: Int, height: Int)?
    public let onCancel: () -> Void
    public let onSave: (_ offsetX: Double, _ offsetY: Double, _ scale: Double) -> Void

    @ViewState private var nsImage: NSImage?
    @ViewState private var naturalPixelSize: CGSize = .zero
    @ViewState private var loadFailed = false
    @ViewState private var scale: Double
    @ViewState private var offsetX: Double
    @ViewState private var offsetY: Double
    @ViewState private var dragStartOffsetX: Double = 0
    @ViewState private var dragStartOffsetY: Double = 0
    @ViewState private var isDragging = false

    private let stageSize: CGFloat = 340
    private let apertureDiameter: CGFloat = 260
    private let minScale: Double = 1.0
    private let maxScale: Double = 6.0

    public init(
        imageURL: URL,
        initialOffsetX: Double = 0.0,
        initialOffsetY: Double = 0.0,
        initialScale: Double = 1.0,
        pixelDimensions: (width: Int, height: Int)? = nil,
        onCancel: @escaping () -> Void,
        onSave: @escaping (_ offsetX: Double, _ offsetY: Double, _ scale: Double) -> Void
    ) {
        self.imageURL = imageURL
        self.initialOffsetX = min(max(initialOffsetX, -1.0), 1.0)
        self.initialOffsetY = min(max(initialOffsetY, -1.0), 1.0)
        self.initialScale = min(max(initialScale, 1.0), 6.0)
        self.pixelDimensions = pixelDimensions
        self.onCancel = onCancel
        self.onSave = onSave

        _scale = State(initialValue: min(max(initialScale, 1.0), 6.0))
        _offsetX = State(initialValue: min(max(initialOffsetX, -1.0), 1.0))
        _offsetY = State(initialValue: min(max(initialOffsetY, -1.0), 1.0))
    }

    private var aspectRatio: CGFloat {
        if let dims = pixelDimensions, dims.width > 0, dims.height > 0 {
            return CGFloat(dims.width) / CGFloat(dims.height)
        }
        if naturalPixelSize.width > 0, naturalPixelSize.height > 0 {
            return naturalPixelSize.width / naturalPixelSize.height
        }
        if let img = nsImage, img.size.width > 0, img.size.height > 0 {
            return img.size.width / img.size.height
        }
        return 1.0
    }

    private var baseFittedSize: CGSize {
        let ratio = aspectRatio
        if ratio >= 1.0 {
            return CGSize(width: apertureDiameter * ratio, height: apertureDiameter)
        } else {
            return CGSize(width: apertureDiameter, height: apertureDiameter / max(ratio, 0.01))
        }
    }

    private func maxPan(for currentScale: Double) -> CGSize {
        let base = baseFittedSize
        let scaledW = base.width * CGFloat(currentScale)
        let scaledH = base.height * CGFloat(currentScale)
        return CGSize(
            width: max(0, (scaledW - apertureDiameter) * 0.5),
            height: max(0, (scaledH - apertureDiameter) * 0.5)
        )
    }

    private var resolutionLabel: String {
        if let dims = pixelDimensions, dims.width > 0, dims.height > 0 {
            return "Exact original quality preserved · \(dims.width) × \(dims.height)"
        }
        if naturalPixelSize.width > 0, naturalPixelSize.height > 0 {
            return "Exact original quality preserved · \(Int(naturalPixelSize.width)) × \(Int(naturalPixelSize.height))"
        }
        return "Exact original quality preserved"
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            cropStage
            controlsSection
            footerActions
        }
        .frame(width: 480, height: 560)
        .background(palette.canvas)
        .onAppear {
            loadImageMetadata()
        }
        .onChange(of: imageURL) { _, _ in
            loadImageMetadata()
        }
        .onExitCommand {
            onCancel()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Adjust Profile Photo")
                    .font(TaskatyTypography.cardTitle)
                    .foregroundStyle(palette.textPrimary)

                Text("Drag to reposition, zoom to frame the circular focus area.")
                    .font(TaskatyTypography.caption)
                    .foregroundStyle(palette.textSecondary)
            }

            Spacer()

            Button("Reset") {
                withAnimation(TaskatyMetrics.springSnappy) {
                    scale = 1.0
                    offsetX = 0.0
                    offsetY = 0.0
                }
            }
            .buttonStyle(.plain)
            .font(TaskatyTypography.caption.weight(.medium))
            .foregroundStyle(
                (scale > 1.001 || abs(offsetX) > 0.001 || abs(offsetY) > 0.001)
                    ? palette.textPrimary
                    : palette.textMuted
            )
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                    .fill(palette.interactive)
            }
            .overlay {
                RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                    .strokeBorder(palette.hairline, lineWidth: 0.75)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    // MARK: - Interactive Crop Stage

    private var cropStage: some View {
        let base = baseFittedSize
        let pan = maxPan(for: scale)
        let currentTranslationX = CGFloat(offsetX) * pan.width
        let currentTranslationY = CGFloat(offsetY) * pan.height

        return ZStack {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusCard, style: .continuous)
                .fill(Color(hex: 0x070709))

            if let image = nsImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: base.width * CGFloat(scale), height: base.height * CGFloat(scale))
                    .offset(x: currentTranslationX, y: currentTranslationY)
                    .frame(width: stageSize, height: stageSize)
                    .clipped()
            } else if loadFailed {
                VStack(spacing: 6) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                    Text("Unable to read image")
                        .font(TaskatyTypography.caption)
                        .foregroundStyle(palette.textSecondary)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(palette.textSecondary)
            }

            // Even-odd dimmed mask framing the bright circular viewport
            CircularCutoutMask(diameter: apertureDiameter)
                .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
                .frame(width: stageSize, height: stageSize)
                .allowsHitTesting(false)

            // Crisp specular circular focus ring
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.72), Color.white.opacity(0.24), Color.white.opacity(0.50)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
                .frame(width: apertureDiameter, height: apertureDiameter)
                .shadow(color: Color.white.opacity(0.14), radius: 6)
                .allowsHitTesting(false)
        }
        .frame(width: stageSize, height: stageSize)
        .environment(\.layoutDirection, .leftToRight)
        .clipShape(RoundedRectangle(cornerRadius: TaskatyMetrics.radiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: TaskatyMetrics.radiusCard, style: .continuous)
                .strokeBorder(palette.hairlineStrong, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        dragStartOffsetX = offsetX
                        dragStartOffsetY = offsetY
                    }
                    let allowed = maxPan(for: scale)
                    if allowed.width > 0.5 {
                        let nextX = dragStartOffsetX + Double(value.translation.width / allowed.width)
                        offsetX = min(max(nextX, -1.0), 1.0)
                    } else {
                        offsetX = 0.0
                    }
                    if allowed.height > 0.5 {
                        let nextY = dragStartOffsetY + Double(value.translation.height / allowed.height)
                        offsetY = min(max(nextY, -1.0), 1.0)
                    } else {
                        offsetY = 0.0
                    }
                }
                .onEnded { _ in
                    isDragging = false
                }
        )
        .padding(.horizontal, 22)
    }

    // MARK: - Zoom & Quality Caption

    private var controlsSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "minus.magnifyingglass")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.textTertiary)

                Slider(
                    value: Binding(
                        get: { scale },
                        set: { newScale in
                            let clamped = min(max(newScale, minScale), maxScale)
                            scale = clamped
                            // Offsets are normalized [-1, 1], so the circular aperture stays 100% filled automatically.
                            if maxPan(for: clamped).width <= 0.5 { offsetX = 0.0 }
                            if maxPan(for: clamped).height <= 0.5 { offsetY = 0.0 }
                        }
                    ),
                    in: minScale...maxScale
                )
                .tint(palette.isDark ? palette.lightCore : palette.textPrimary)

                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.textTertiary)

                Text(String(format: "%.1f×", scale))
                    .font(TaskatyTypography.numericSmall)
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 34, alignment: .trailing)
            }

            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.textTertiary)

                Text(resolutionLabel)
                    .font(TaskatyTypography.micro)
                    .foregroundStyle(palette.textTertiary)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Footer Actions

    private var footerActions: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)

            HStack {
                Button(l10n.isArabic ? "إلغاء" : "Cancel") {
                    onCancel()
                }
                .buttonStyle(.plain)
                .font(TaskatyTypography.taskTitle)
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .fill(palette.interactive)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 0.75)
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(l10n.isArabic ? "حفظ الصورة" : "Save Photo") {
                    onSave(offsetX, offsetY, scale)
                }
                .buttonStyle(.plain)
                .font(TaskatyTypography.taskTitleMedium)
                .foregroundStyle(palette.isDark ? Color(hex: 0x0E0E10) : Color(hex: 0xFDFBF7))
                .padding(.horizontal, 18)
                .frame(height: 32)
                .background {
                    RoundedRectangle(cornerRadius: TaskatyMetrics.radiusPill, style: .continuous)
                        .fill(palette.isDark ? palette.lightCore : palette.textPrimary)
                }
                .shadow(
                    color: palette.isDark ? palette.lightBloom.opacity(0.24) : .clear,
                    radius: 6,
                    x: 0,
                    y: 0
                )
                .disabled(nsImage == nil || loadFailed)
                .opacity((nsImage == nil || loadFailed) ? 0.45 : 1.0)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
    }

    // MARK: - Asynchronous Lossless Image Loading (Read-Only, Non-Blocking)

    private func loadImageMetadata() {
        let targetURL = imageURL
        loadFailed = false
        nsImage = nil

        Task.detached(priority: .userInitiated) {
            let accessed = targetURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { targetURL.stopAccessingSecurityScopedResource() }
            }

            guard let source = CGImageSourceCreateWithURL(targetURL as CFURL, nil),
                  CGImageSourceGetCount(source) >= 1 else {
                await MainActor.run {
                    if self.imageURL == targetURL {
                        self.loadFailed = true
                    }
                }
                return
            }

            var resolvedSize: CGSize = .zero
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = props[kCGImagePropertyPixelWidth] as? Int,
               let height = props[kCGImagePropertyPixelHeight] as? Int {
                let tiffOrientation = (props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFOrientation] as? Int
                let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? tiffOrientation ?? 1
                if (5...8).contains(orientation) {
                    resolvedSize = CGSize(width: height, height: width)
                } else {
                    resolvedSize = CGSize(width: width, height: height)
                }
            }

            // Bounded high-resolution preview keeps the crop stage smooth even for 50MB RAW/8K files;
            // the original file itself is copied byte-for-byte on Save without touching pixels!
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
            ]
            let decodedCG = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
            let decodedImage = decodedCG.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }

            let finalSize = resolvedSize
            await MainActor.run {
                guard self.imageURL == targetURL else { return }
                if let decodedImage {
                    self.naturalPixelSize = finalSize
                    self.nsImage = decodedImage
                    self.loadFailed = false
                } else {
                    self.loadFailed = true
                }
            }
        }
    }
}

// MARK: - Even-Odd Circular Aperture Mask

private struct CircularCutoutMask: Shape {
    let diameter: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        let circleRect = CGRect(
            x: rect.midX - diameter * 0.5,
            y: rect.midY - diameter * 0.5,
            width: diameter,
            height: diameter
        )
        path.addEllipse(in: circleRect)
        return path
    }
}
