import AppKit
import SwiftUI
import TaskatyCore

// MARK: - Native Taskaty Brand Icon

/// Crisp Retina brand mark backed directly by `AppIconRenderer` so the in-app header mark
/// always matches the user's selected macOS app icon concept & theme (defaulting to
/// Prototype #2: `.perimeterHalo` · `.obsidianWhite`).
public struct TaskatyBrandIcon: View {
    public let size: CGFloat
    public let config: AppIconConfig

    /// Primary initializer accepting an explicit `AppIconConfig` (defaults to Perimeter Halo · Obsidian White).
    public init(size: CGFloat = 28, config: AppIconConfig = AppIconConfig()) {
        self.size = size
        self.config = config
    }

    /// Source-compatible initializer mapping `AccentLight` onto the default Perimeter Halo icon.
    public init(size: CGFloat = 28, accent: AccentLight?) {
        self.size = size
        switch accent {
        case .iceBlue:
            self.config = AppIconConfig(concept: .perimeterHalo, theme: .midnightIce)
        case .antho:
            self.config = AppIconConfig(concept: .perimeterHalo, theme: .nocturneChampagne)
        case .white, .none:
            self.config = AppIconConfig(concept: .perimeterHalo, theme: .obsidianWhite)
        }
    }

    public var body: some View {
        // Compensate gently for the standard 824/1024 macOS Dock icon margin so the squircle
        // fills compact UI slots cleanly without looking undersized beside typography.
        let renderPointSize = size * (1024.0 / 824.0)
        let image = AppIconRenderer.previewNSImage(
            concept: config.concept,
            theme: config.theme,
            pointSize: renderPointSize
        )

        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: renderPointSize, height: renderPointSize)
            .frame(width: size, height: size)
    }
}
