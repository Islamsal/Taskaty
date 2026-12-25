import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import TaskatyCore

// MARK: - Native CoreGraphics macOS App Icon Renderer

/// Pure CoreGraphics / AppKit high-precision macOS squircle icon renderer
/// reproducing all 5 Taskaty icon concepts × 6 curated hardware themes from
/// `Prototypes/icon-studio.html` with standard macOS Dock & Finder proportions.
@MainActor
public final class AppIconRenderer {
    // MARK: - Theme Palette Specification

    fileprivate struct ThemeSpec: Sendable {
        let isLight: Bool
        let tileTop: UInt32
        let tileMid: UInt32
        let tileBot: UInt32
        let plateTop: UInt32
        let plateBot: UInt32
        let plateEdge: UInt32
        let lightColor: UInt32
        let lightCore: UInt32
        let lightTail: UInt32
        let glyphLight: UInt32
        let glyphDim: UInt32
        let rimColor: UInt32
        let tickColor: UInt32
        let shadowAlpha: CGFloat
        let swatchSurface: UInt32
        let swatchLight: UInt32

        static func spec(for theme: AppIconTheme) -> ThemeSpec {
            switch theme {
            case .obsidianWhite:
                return ThemeSpec(
                    isLight: false,
                    tileTop: 0x16171D, tileMid: 0x0C0C10, tileBot: 0x060608,
                    plateTop: 0x24262E, plateBot: 0x15161B, plateEdge: 0xFFFFFF,
                    lightColor: 0xFFFFFF, lightCore: 0xFFFFFF, lightTail: 0xCFD8EB,
                    glyphLight: 0xFFFFFF, glyphDim: 0xA6ACB9,
                    rimColor: 0xFFFFFF, tickColor: 0xD7DCE8,
                    shadowAlpha: 0.72,
                    swatchSurface: 0x1B1C22, swatchLight: 0xFFFFFF
                )
            case .midnightIce:
                return ThemeSpec(
                    isLight: false,
                    tileTop: 0x111A2C, tileMid: 0x0A101B, tileBot: 0x060911,
                    plateTop: 0x19253A, plateBot: 0x0F1726, plateEdge: 0xBFE4FF,
                    lightColor: 0x8CD3FF, lightCore: 0xF2FBFF, lightTail: 0x3A95FF,
                    glyphLight: 0xEDF8FF, glyphDim: 0x7FA8CC,
                    rimColor: 0xA8D9FF, tickColor: 0x9ECBFF,
                    shadowAlpha: 0.76,
                    swatchSurface: 0x0D1626, swatchLight: 0x8BD2FF
                )
            case .warmIvory:
                return ThemeSpec(
                    isLight: true,
                    tileTop: 0xFAF8F3, tileMid: 0xF2EEE6, tileBot: 0xE3DDD0,
                    plateTop: 0x2F2E2B, plateBot: 0x1E1D1B, plateEdge: 0xFFFFFF,
                    lightColor: 0xFFFDF7, lightCore: 0xFFFFFF, lightTail: 0xD9C6A3,
                    glyphLight: 0xFBF9F4, glyphDim: 0x4D4A44,
                    rimColor: 0xFFFFFF, tickColor: 0x5C5850,
                    shadowAlpha: 0.34,
                    swatchSurface: 0xF6F3EC, swatchLight: 0x2C2B28
                )
            case .brushedTitanium:
                return ThemeSpec(
                    isLight: false,
                    tileTop: 0x343740, tileMid: 0x24272F, tileBot: 0x191B21,
                    plateTop: 0x454954, plateBot: 0x2B2E37, plateEdge: 0xEEF2FA,
                    lightColor: 0xF0F4FC, lightCore: 0xFFFFFF, lightTail: 0xB9C4D8,
                    glyphLight: 0xFFFFFF, glyphDim: 0xB8BFCE,
                    rimColor: 0xE4E9F5, tickColor: 0xD0D6E4,
                    shadowAlpha: 0.58,
                    swatchSurface: 0x434752, swatchLight: 0xDCE1EC
                )
            case .nocturneChampagne:
                return ThemeSpec(
                    isLight: false,
                    tileTop: 0x1A1612, tileMid: 0x100D0B, tileBot: 0x090706,
                    plateTop: 0x27211C, plateBot: 0x171310, plateEdge: 0xFAE3BC,
                    lightColor: 0xF5D49C, lightCore: 0xFFF9ED, lightTail: 0xC98E46,
                    glyphLight: 0xFFF6E6, glyphDim: 0xBDA689,
                    rimColor: 0xF7DDB1, tickColor: 0xE4C798,
                    shadowAlpha: 0.76,
                    swatchSurface: 0x1A1511, swatchLight: 0xF4D39C
                )
            case .stealthMatte:
                return ThemeSpec(
                    isLight: false,
                    tileTop: 0x111114, tileMid: 0x0B0B0D, tileBot: 0x060608,
                    plateTop: 0x191A1F, plateBot: 0x111216, plateEdge: 0x9EA4B2,
                    lightColor: 0x9CA3B3, lightCore: 0xD8DDE8, lightTail: 0x5A606E,
                    glyphLight: 0xCFD4DF, glyphDim: 0x6F7480,
                    rimColor: 0x9EA4B2, tickColor: 0x7A808D,
                    shadowAlpha: 0.82,
                    swatchSurface: 0x0B0B0D, swatchLight: 0x6D727E
                )
            }
        }
    }

    // MARK: - Caches

    private struct CGImageCacheKey: Hashable {
        let concept: AppIconConcept
        let theme: AppIconTheme
        let pixelSize: Int
    }

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static var cgImageCache: [CGImageCacheKey: CGImage] = [:]
    private static var multiRepCache: [AppIconConfig: NSImage] = [:]
    private static var previewCache: [CGImageCacheKey: NSImage] = [:]
    private static let grainImage: CGImage? = makeGrainImage(size: 256)

    private static let multiRepPixelSizes: [Int] = [16, 32, 64, 128, 256, 512, 1024]

    // MARK: - Public API

    /// Renders a single crisp sRGB `CGImage` at `pixelSize × pixelSize` with standard macOS squircle inset.
    public static func renderCGImage(
        concept: AppIconConcept,
        theme: AppIconTheme,
        pixelSize: Int
    ) -> CGImage {
        let clampedSize = max(16, min(2048, pixelSize))
        let key = CGImageCacheKey(concept: concept, theme: theme, pixelSize: clampedSize)
        if let cached = cgImageCache[key] {
            return cached
        }
        let image = renderIcon(concept: concept, theme: theme, pixelSize: clampedSize)
        cgImageCache[key] = image
        return image
    }

    /// Renders a multi-representation `NSImage` (512×512pt) populated with 16, 32, 64, 128, 256, 512, and 1024px
    /// bitmap representations for razor-sharp output in the Dock, Finder, `/Applications`, Spotlight, and `⌘Tab`.
    public static func renderMultiRepNSImage(
        concept: AppIconConcept,
        theme: AppIconTheme
    ) -> NSImage {
        let config = AppIconConfig(concept: concept, theme: theme)
        if let cached = multiRepCache[config] {
            return cached
        }
        let image = NSImage(size: NSSize(width: 512, height: 512))
        for px in multiRepPixelSizes {
            let cg = renderCGImage(concept: concept, theme: theme, pixelSize: px)
            let rep = NSBitmapImageRep(cgImage: cg)
            rep.size = NSSize(width: 512, height: 512)
            image.addRepresentation(rep)
        }
        multiRepCache[config] = image
        return image
    }

    /// Returns a cached 2× Retina `NSImage` sized for SwiftUI preview slots (Dock showcase, picker rows, brand marks).
    public static func previewNSImage(
        concept: AppIconConcept,
        theme: AppIconTheme,
        pointSize: CGFloat = 128
    ) -> NSImage {
        let clampedPoints = max(16, pointSize)
        // Quantize to clean Retina pixel buckets to maximize cache hit ratio.
        let targetPx = max(32, min(1024, Int((clampedPoints * 2.0).rounded(.up))))
        let key = CGImageCacheKey(concept: concept, theme: theme, pixelSize: targetPx)
        if let cached = previewCache[key] {
            return cached
        }
        let cg = renderCGImage(concept: concept, theme: theme, pixelSize: targetPx)
        let nsImage = NSImage(cgImage: cg, size: NSSize(width: clampedPoints, height: clampedPoints))
        previewCache[key] = nsImage
        return nsImage
    }

    /// Returns crisp surface and directional light swatch colors for a theme.
    public static func themeSwatchColor(for theme: AppIconTheme) -> (surface: Color, light: Color) {
        let spec = ThemeSpec.spec(for: theme)
        return (
            surface: Color(hex: spec.swatchSurface),
            light: Color(hex: spec.swatchLight)
        )
    }

    // MARK: - Core Rendering Pipeline

    private struct ResolvedStyle {
        let spec: ThemeSpec
        let concept: AppIconConcept
        let isLightTile: Bool
        let angleDeg: CGFloat
        let dx: CGFloat
        let dy: CGFloat
        let glow: CGFloat
        let rim: CGFloat
        let isBrushed: Bool
        let tileTop: UInt32
        let tileMid: UInt32
        let tileBot: UInt32
        let plateTop: UInt32
        let plateBot: UInt32
        let unit: CGFloat // pixels per SVG unit (inside 228-unit squircle)
        let rimX1: CGFloat
        let rimY1: CGFloat
        let rimX2: CGFloat
        let rimY2: CGFloat
        let shadowDX: CGFloat // SVG Y-down coordinates
        let shadowDY: CGFloat
    }

    private static func resolveStyle(
        concept: AppIconConcept,
        theme: AppIconTheme,
        unit: CGFloat
    ) -> ResolvedStyle {
        let spec = ThemeSpec.spec(for: theme)
        let angleDeg: CGFloat
        let glow: CGFloat
        let rim: CGFloat
        let isBrushed: Bool

        switch concept {
        case .eclipseDisc:
            angleDeg = 315; glow = 0.76; rim = 0.82; isBrushed = false
        case .perimeterHalo:
            angleDeg = 330; glow = 0.78; rim = 0.80; isBrushed = false
        case .progressionMonolith:
            angleDeg = 315; glow = 0.74; rim = 0.78; isBrushed = false
        case .horizonIsland:
            angleDeg = 270; glow = 0.80; rim = 0.82; isBrushed = false
        case .horologyAperture:
            angleDeg = 310; glow = 0.72; rim = 0.86; isBrushed = true
        }

        let rad = angleDeg * .pi / 180.0
        let dx = cos(rad)
        let dy = sin(rad)

        var tileTop = spec.tileTop
        var tileMid = spec.tileMid
        var tileBot = spec.tileBot
        var plateTop = spec.plateTop
        var plateBot = spec.plateBot

        if isBrushed {
            if spec.isLight {
                tileTop = 0xE5E7EC
                tileMid = 0xCFD4DE
                tileBot = 0xB8BECB
            } else {
                tileTop = mixHex(spec.tileTop, 0x494E5A, 0.42)
                tileMid = mixHex(spec.tileMid, 0x2C303A, 0.42)
                tileBot = mixHex(spec.tileBot, 0x1D2028, 0.42)
                plateTop = mixHex(spec.plateTop, 0x565C6B, 0.35)
                plateBot = mixHex(spec.plateBot, 0x2E323D, 0.35)
            }
        }

        // Convert normalized rim vector (0..1) to SVG 14..242 box coords
        let rimX1 = 14.0 + (0.5 + dx * 0.5) * 228.0
        let rimY1 = 14.0 + (0.5 + dy * 0.5) * 228.0
        let rimX2 = 14.0 + (0.5 - dx * 0.5) * 228.0
        let rimY2 = 14.0 + (0.5 - dy * 0.5) * 228.0

        return ResolvedStyle(
            spec: spec,
            concept: concept,
            isLightTile: spec.isLight,
            angleDeg: angleDeg,
            dx: dx,
            dy: dy,
            glow: glow,
            rim: rim,
            isBrushed: isBrushed,
            tileTop: tileTop,
            tileMid: tileMid,
            tileBot: tileBot,
            plateTop: plateTop,
            plateBot: plateBot,
            unit: unit,
            rimX1: rimX1,
            rimY1: rimY1,
            rimX2: rimX2,
            rimY2: rimY2,
            shadowDX: -dx * 9.0,
            shadowDY: -dy * 9.0 + 4.0
        )
    }

    private static func renderIcon(
        concept: AppIconConcept,
        theme: AppIconTheme,
        pixelSize: Int
    ) -> CGImage {
        let s = CGFloat(pixelSize)
        let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high
        ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

        // Standard macOS icon grid: 824×824 squircle centered inside 1024×1024 canvas
        let inset = s * (100.0 / 1024.0)
        let squircleRect = CGRect(x: inset, y: inset, width: s - inset * 2.0, height: s - inset * 2.0)
        let outerSquircle = makeSuperellipsePath(in: squircleRect, n: 5.8, steps: pixelSize >= 256 ? 512 : 256)
        let unit = squircleRect.width / 228.0
        let style = resolveStyle(concept: concept, theme: theme, unit: unit)

        // 1. Subtle ground elevation shadow (contained cleanly inside canvas margin)
        let outerShadowOpacity: CGFloat = style.isLightTile ? 0.24 : 0.44
        let baseFillColor = cgColor(style.tileBot, 1.0)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * (16.0 / 1024.0)),
            blur: s * (32.0 / 1024.0),
            color: cgColor(0x000000, outerShadowOpacity)
        )
        ctx.addPath(outerSquircle)
        ctx.setFillColor(baseFillColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * (5.0 / 1024.0)),
            blur: s * (10.0 / 1024.0),
            color: cgColor(0x000000, style.isLightTile ? 0.14 : 0.28)
        )
        ctx.addPath(outerSquircle)
        ctx.setFillColor(baseFillColor)
        ctx.fillPath()
        ctx.restoreGState()

        // 2. Transform into SVG 256×256 (Y-down) space mapped precisely onto squircleRect (14..242)
        let svgSquircle = makeSuperellipsePath(
            in: CGRect(x: 14, y: 14, width: 228, height: 228),
            n: 5.8,
            steps: pixelSize >= 256 ? 512 : 256
        )

        ctx.saveGState()
        ctx.translateBy(x: squircleRect.minX, y: squircleRect.maxY)
        ctx.scaleBy(x: unit, y: -unit)
        ctx.translateBy(x: -14.0, y: -14.0)

        // Clip interior to continuous Apple squircle
        ctx.saveGState()
        ctx.addPath(svgSquircle)
        ctx.clip()

        // Base directional smoked-glass / ceramic tile gradient
        let tileStart = CGPoint(
            x: 14.0 + (0.5 + style.dx * 0.25) * 228.0,
            y: 14.0 + (0.10 + style.dy * 0.15) * 228.0
        )
        let tileEnd = CGPoint(
            x: 14.0 + (0.5 - style.dx * 0.25) * 228.0,
            y: 242.0
        )
        drawLinearGradient(
            in: ctx,
            start: tileStart,
            end: tileEnd,
            colors: [
                cgColor(style.tileTop, 1.0),
                cgColor(style.tileMid, 1.0),
                cgColor(style.tileBot, 1.0)
            ],
            locations: [0.0, 0.52, 1.0]
        )

        // Subtle brushed titanium horizontal micro-lines for Horology Aperture
        if style.isBrushed {
            drawBrushedMetalPattern(in: ctx, isLight: style.isLightTile)
        }

        // Ultra-subtle deterministic grain on dark tiles to eliminate radial gradient banding
        if !style.isLightTile, let grain = grainImage {
            ctx.saveGState()
            ctx.setBlendMode(.softLight)
            ctx.setAlpha(0.032)
            ctx.draw(grain, in: CGRect(x: 14, y: 14, width: 228, height: 228))
            ctx.restoreGState()
        }

        // Soft global ambient light bounce along outer bezel
        let spillCenter = CGPoint(x: 128.0 + style.dx * 54.0, y: 128.0 + style.dy * 54.0)
        drawRadialGradient(
            in: ctx,
            center: spillCenter,
            radius: 145.0,
            colors: [
                cgColor(style.spec.lightColor, (style.isLightTile ? 0.14 : 0.16) * style.glow),
                cgColor(style.spec.lightColor, 0.0)
            ],
            locations: [0.0, 0.60]
        )

        // Soft interior vignette for physical depth
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: 128, y: 128),
            radius: 148.0,
            colors: [
                cgColor(0x000000, 0.0),
                cgColor(0x000000, style.isLightTile ? 0.09 : 0.45)
            ],
            locations: [0.55, 1.0]
        )

        // Concept-specific hardware architecture
        switch concept {
        case .eclipseDisc:
            drawEclipseDisc(in: ctx, style: style)
        case .perimeterHalo:
            drawPerimeterHalo(in: ctx, style: style)
        case .progressionMonolith:
            drawProgressionMonolith(in: ctx, style: style)
        case .horizonIsland:
            drawHorizonIsland(in: ctx, style: style)
        case .horologyAperture:
            drawHorologyAperture(in: ctx, style: style)
        }

        // Subtle upper smoked-glass dome reflection sheen
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: 128, y: 14),
            end: CGPoint(x: 128, y: 14 + 228 * 0.55),
            colors: [
                cgColor(0xFFFFFF, style.isLightTile ? 0.62 : 0.11),
                cgColor(0xFFFFFF, style.isLightTile ? 0.12 : 0.015),
                cgColor(0xFFFFFF, 0.0)
            ],
            locations: [0.0, 0.45, 1.0]
        )

        ctx.restoreGState() // End interior squircle clip

        // Precision directional specular glass bezel stroke
        ctx.saveGState()
        ctx.addPath(svgSquircle)
        ctx.setLineWidth(1.3 + style.rim * 0.9)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: style.rimX1, y: style.rimY1),
            end: CGPoint(x: style.rimX2, y: style.rimY2),
            colors: [
                cgColor(style.spec.lightCore, 0.18 + style.rim * 0.52),
                cgColor(style.spec.rimColor, 0.08 + style.rim * 0.24),
                cgColor(style.spec.rimColor, 0.03 + style.rim * 0.08),
                cgColor(style.spec.rimColor, 0.08 + style.rim * 0.20)
            ],
            locations: [0.0, 0.28, 0.68, 1.0]
        )
        ctx.restoreGState()

        // Crisp hairline outer enclosure stroke
        ctx.saveGState()
        ctx.addPath(svgSquircle)
        ctx.setStrokeColor(cgColor(0x000000, style.isLightTile ? 0.09 : 0.45))
        ctx.setLineWidth(0.8)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.restoreGState() // End SVG transform

        return ctx.makeImage()!
    }

    // MARK: - Concept 01: Eclipse Disc

    private static func drawEclipseDisc(in ctx: CGContext, style: ResolvedStyle) {
        let gOp = style.isLightTile ? style.glow * 0.65 : style.glow
        let ex = 128.0 + style.dx * 54.0
        let ey = 128.0 + style.dy * 54.0
        let hotX = 128.0 + style.dx * 58.0
        let hotY = 128.0 + style.dy * 58.0
        let wrapX = 128.0 + style.dx * 46.0
        let wrapY = 128.0 + style.dy * 46.0

        // Wide volumetric backlight bloom
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: ex, y: ey),
            radius: 94.0,
            colors: [
                cgColor(style.spec.lightColor, 0.55 * gOp),
                cgColor(style.spec.lightTail, 0.24 * gOp),
                cgColor(style.spec.lightTail, 0.06 * gOp),
                cgColor(style.spec.lightTail, 0.0)
            ],
            locations: [0.0, 0.32, 0.68, 1.0]
        )

        // Concentrated directional emitter core
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: hotX, y: hotY),
            radius: 34.0,
            colors: [
                cgColor(style.spec.lightCore, 0.98 * min(1.0, gOp + 0.12)),
                cgColor(style.spec.lightColor, 0.84 * gOp),
                cgColor(style.spec.lightTail, 0.22 * gOp),
                cgColor(style.spec.lightTail, 0.0)
            ],
            locations: [0.0, 0.34, 0.72, 1.0]
        )

        // Crisp eclipse corona crescent peeking from behind disc
        let coronaX = 128.0 + style.dx * 56.0
        let coronaY = 128.0 + style.dy * 56.0
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: coronaX, y: coronaY),
            radius: 22.0,
            colors: [
                cgColor(style.spec.lightCore, 0.94 * gOp),
                cgColor(style.spec.lightColor, 0.45 * gOp),
                cgColor(style.spec.lightColor, 0.0)
            ],
            locations: [0.0, 0.46, 1.0]
        )

        let discRect = CGRect(x: 128 - 61, y: 128 - 61, width: 122, height: 122)
        let discPath = CGPath(ellipseIn: discRect, transform: nil)

        // Grounded ambient occlusion shadow + matte foreground disc
        drawDropShadow(in: ctx, path: discPath, style: style, blur: 9.0, fillColor: cgColor(style.plateBot, 1.0))

        ctx.saveGState()
        ctx.addPath(discPath)
        ctx.clip()

        drawPlateGradient(in: ctx, rect: discRect, style: style, tintAmount: style.isLightTile ? 0.06 : 0.14 * style.glow)

        // Light wrap softly kissing the matte disc edge nearest the eclipse
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: wrapX, y: wrapY),
            radius: 56.0,
            colors: [
                cgColor(style.spec.lightCore, 0.28 * gOp),
                cgColor(style.spec.lightColor, 0.09 * gOp),
                cgColor(style.spec.lightColor, 0.0)
            ],
            locations: [0.0, 0.48, 1.0]
        )

        // Outer machined rim catchlight
        let rimRect = CGRect(x: 128 - 59.8, y: 128 - 59.8, width: 119.6, height: 119.6)
        drawPlateRimStroke(in: ctx, path: CGPath(ellipseIn: rimRect, transform: nil), lineWidth: 1.6, style: style)

        // Subtle inner micro-bevel ring
        let innerRect = CGRect(x: 128 - 53.5, y: 128 - 53.5, width: 107.0, height: 107.0)
        ctx.addPath(CGPath(ellipseIn: innerRect, transform: nil))
        ctx.setStrokeColor(cgColor(style.spec.plateEdge, 0.05 + style.rim * 0.06))
        ctx.setLineWidth(0.8)
        ctx.strokePath()

        ctx.restoreGState()

        // Precision focal check glyph
        drawCheckGlyph(
            in: ctx,
            center: CGPoint(x: 128, y: 129),
            scale: 0.96,
            lineWidth: 11.8,
            style: style,
            variant: .bold
        )
    }

    // MARK: - Concept 02: Perimeter Halo (Prototype #2 — Default!)

    private static func drawPerimeterHalo(in ctx: CGContext, style: ResolvedStyle) {
        let gOp = style.isLightTile ? max(0.45, style.glow * 0.85) : style.glow

        // Sample smooth superellipse perimeter path (bounds 46..210, size 164)
        let ringRect = CGRect(x: 46, y: 46, width: 164, height: 164)
        let ringSamples = sampleSuperellipsePoints(in: ringRect, n: 5.2, steps: 512)
        let ringPath = makeClosedPath(from: ringSamples)

        // Compute leading incandescent bead coordinate matching icon-studio.html angle 330°
        let pAngle = style.angleDeg * .pi / 180.0
        let cosA = cos(pAngle)
        let sinA = sin(pAngle)
        let maxC = max(abs(cosA), abs(sinA))
        var bx = (cosA / maxC) * 82.0
        var by = (sinA / maxC) * 82.0
        let cLim: CGFloat = 52.0
        if abs(bx) > cLim && abs(by) > cLim {
            let sx: CGFloat = bx >= 0 ? 1.0 : -1.0
            let sy: CGFloat = by >= 0 ? 1.0 : -1.0
            let vx = abs(bx) - cLim
            let vy = abs(by) - cLim
            let len = max(0.001, hypot(vx, vy))
            bx = sx * (cLim + (vx / len) * 30.0)
            by = sy * (cLim + (vy / len) * 30.0)
        }
        let beadTarget = CGPoint(x: 128.0 + bx, y: 128.0 + by)

        // Snap bead precisely onto sampled superellipse path for zero misalignment
        var headIndex = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (i, pt) in ringSamples.enumerated() {
            let d = hypot(pt.x - beadTarget.x, pt.y - beadTarget.y)
            if d < bestDist {
                bestDist = d
                headIndex = i
            }
        }
        let beadPt = ringSamples[headIndex]

        // 1. Ambient radial spill from leading incandescent light bead
        drawRadialGradient(
            in: ctx,
            center: beadPt,
            radius: 78.0,
            colors: [
                cgColor(style.spec.lightCore, 0.75 * gOp),
                cgColor(style.spec.lightColor, 0.38 * gOp),
                cgColor(style.spec.lightTail, 0.08 * gOp),
                cgColor(style.spec.lightTail, 0.0)
            ],
            locations: [0.0, 0.28, 0.68, 1.0]
        )

        // 2. Recessed perimeter track groove
        ctx.saveGState()
        ctx.addPath(ringPath)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(cgColor(style.isLightTile ? 0x181715 : 0xFFFFFF, style.isLightTile ? 0.12 : 0.075))
        ctx.setLineWidth(11.0)
        ctx.strokePath()

        ctx.addPath(ringPath)
        ctx.setStrokeColor(cgColor(0x000000, style.isLightTile ? 0.09 : 0.66))
        ctx.setLineWidth(7.5)
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Sweeping luminous progress arc (~68% clockwise ending at headIndex)
        let count = ringSamples.count
        let sweepCount = Int((CGFloat(count) * 0.68).rounded())
        var arcPoints: [CGPoint] = []
        arcPoints.reserveCapacity(sweepCount + 1)
        for offset in 0...sweepCount {
            let idx = (headIndex - sweepCount + offset + count * 2) % count
            arcPoints.append(ringSamples[idx])
        }

        // Outer soft optical bloom (true Gaussian-feathered halo via blurred shadow stamping)
        let bloomColorHex = style.isLightTile ? 0x4E4A42 : style.spec.lightColor
        drawGlowArc(
            in: ctx, points: arcPoints, width: 15.0, blur: 7.0, unit: style.unit,
            colorHex: bloomColorHex,
            alpha: { t in (0.10 + pow(t, 1.4) * 0.62) * gOp }
        )

        // Crisp luminous core progress stroke fading smoothly from tail to incandescent bead.
        // Painted opaque (pre-composited over the recessed groove) so overlapping round joins never bead.
        let grooveBase: UInt32 = style.isLightTile ? mixHex(style.tileMid, 0x000000, 0.10) : 0x0A0A0D
        let tailBaseColor = style.isLightTile ? 0x2B2A27 : style.spec.lightColor
        let headCoreColor = style.isLightTile ? 0x1F1E1C : style.spec.lightCore
        func coreColor(_ t: CGFloat) -> UInt32 {
            let blended = mixHex(tailBaseColor, headCoreColor, pow(t, 1.4))
            let alpha = style.isLightTile
                ? (0.34 + 0.66 * pow(t, 0.85))
                : (0.36 + 0.64 * pow(t, 0.75))
            return mixHex(grooveBase, blended, alpha)
        }
        drawSolidArc(in: ctx, points: arcPoints, width: 5.4, color: coreColor)

        // Fine hot filament highlight along the leading portion of the arc
        if !style.isLightTile {
            let startFrac: CGFloat = 0.58
            let filamentStart = Int(CGFloat(arcPoints.count) * startFrac)
            let filamentPts = Array(arcPoints[filamentStart...])
            drawSolidArc(in: ctx, points: filamentPts, width: 1.9, color: { lt in
                let g = startFrac + lt * (1.0 - startFrac)
                return mixHex(coreColor(g), style.spec.lightCore, min(1.0, pow(lt, 0.9) * gOp * 1.15))
            })
        }

        // 4. Leading incandescent light bead
        drawRadialGradient(
            in: ctx,
            center: beadPt,
            radius: 17.5,
            colors: [
                cgColor(style.spec.lightCore, 0.72 * gOp),
                cgColor(style.spec.lightColor, 0.36 * gOp),
                cgColor(style.spec.lightColor, 0.0)
            ],
            locations: [0.0, 0.42, 1.0]
        )

        let beadRect = CGRect(x: beadPt.x - 5.4, y: beadPt.y - 5.4, width: 10.8, height: 10.8)
        let beadPath = CGPath(ellipseIn: beadRect, transform: nil)
        ctx.saveGState()
        ctx.addPath(beadPath)
        ctx.setFillColor(cgColor(style.isLightTile ? 0xFFFFFF : style.spec.lightCore, 1.0))
        ctx.fillPath()
        ctx.addPath(beadPath)
        ctx.setStrokeColor(cgColor(style.isLightTile ? 0x2B2A27 : style.spec.lightColor, 1.0))
        ctx.setLineWidth(style.isLightTile ? 1.8 : 1.2)
        ctx.strokePath()
        ctx.restoreGState()

        // 5. Floating inner obsidian core tablet (bounds 62..194, size 132)
        let coreRect = CGRect(x: 62, y: 62, width: 132, height: 132)
        let corePath = makeSuperellipsePath(in: coreRect, n: 5.2, steps: 256)

        drawDropShadow(in: ctx, path: corePath, style: style, blur: 9.0, fillColor: cgColor(style.plateBot, 1.0))

        ctx.saveGState()
        ctx.addPath(corePath)
        ctx.clip()

        drawPlateGradient(in: ctx, rect: coreRect, style: style, tintAmount: style.isLightTile ? 0.04 : 0.12 * style.glow)

        // Subtle radial light spill across core corner closest to the bead
        drawRadialGradient(
            in: ctx,
            center: beadPt,
            radius: 95.0,
            colors: [
                cgColor(style.spec.lightColor, 0.24 * gOp),
                cgColor(style.spec.lightColor, 0.0)
            ],
            locations: [0.0, 0.55]
        )

        drawPlateRimStroke(in: ctx, path: corePath, lineWidth: 2.2, style: style)
        ctx.restoreGState()

        // 6. Razor-minimal centered focal check
        drawCheckGlyph(
            in: ctx,
            center: CGPoint(x: 128, y: 129),
            scale: 0.88,
            lineWidth: 10.6,
            style: style,
            variant: .minimal
        )
    }

    // MARK: - Concept 03: Progression Monolith

    private static func drawProgressionMonolith(in ctx: CGContext, style: ResolvedStyle) {
        let gOp = style.isLightTile ? max(0.50, style.glow * 0.78) : style.glow
        let seamX = 148.0 + style.dx * 16.0
        let seamY = 104.0 + style.dy * 16.0

        // Back volumetric glow blooming behind stepped monoliths
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: seamX, y: seamY),
            radius: 90.0,
            colors: [
                cgColor(style.spec.lightCore, 0.88 * gOp),
                cgColor(style.spec.lightColor, 0.48 * gOp),
                cgColor(style.spec.lightTail, 0.11 * gOp),
                cgColor(style.spec.lightTail, 0.0)
            ],
            locations: [0.0, 0.30, 0.70, 1.0]
        )

        // Step 1: Lower-left grounded plate
        let p1Rect = CGRect(x: 52, y: 128, width: 92, height: 72)
        let p1Path = CGPath(roundedRect: p1Rect, cornerWidth: 20, cornerHeight: 20, transform: nil)
        drawDropShadow(in: ctx, path: p1Path, style: style, blur: 8.5, fillColor: cgColor(mixHex(style.plateBot, style.tileBot, 0.45), 1.0))

        ctx.saveGState()
        ctx.addPath(p1Path)
        ctx.clip()
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: p1Rect.minX, y: p1Rect.minY),
            end: CGPoint(x: p1Rect.maxX, y: p1Rect.maxY),
            colors: [
                cgColor(mixHex(style.plateTop, style.tileBot, 0.35), 1.0),
                cgColor(mixHex(style.plateBot, style.tileBot, 0.45), 1.0)
            ],
            locations: [0.0, 1.0]
        )
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: p1Rect.insetBy(dx: 0.7, dy: 0.7), cornerWidth: 19.3, cornerHeight: 19.3, transform: nil))
        ctx.setStrokeColor(cgColor(style.spec.plateEdge, 0.12 + style.rim * 0.14))
        ctx.setLineWidth(1.2)
        ctx.strokePath()
        ctx.restoreGState()

        // Subtle inactive step bar on Step 1
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: CGRect(x: 70, y: 176, width: 28, height: 4.5), cornerWidth: 2.25, cornerHeight: 2.25, transform: nil))
        ctx.setFillColor(cgColor(style.spec.plateEdge, 0.22))
        ctx.fillPath()
        ctx.restoreGState()

        // Step 2: Mid-progression frosted plate
        let p2Rect = CGRect(x: 82, y: 92, width: 94, height: 74)
        let p2Path = CGPath(roundedRect: p2Rect, cornerWidth: 21, cornerHeight: 21, transform: nil)
        drawDropShadow(in: ctx, path: p2Path, style: style, blur: 9.0, fillColor: cgColor(style.plateBot, 1.0))

        ctx.saveGState()
        ctx.addPath(p2Path)
        ctx.clip()
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: p2Rect.minX, y: p2Rect.minY),
            end: CGPoint(x: p2Rect.maxX, y: p2Rect.maxY),
            colors: [
                cgColor(mixHex(style.plateTop, style.spec.lightColor, 0.08 * gOp), 1.0),
                cgColor(style.plateBot, 1.0)
            ],
            locations: [0.0, 1.0]
        )
        ctx.restoreGState()

        ctx.saveGState()
        let p2Rim = CGPath(roundedRect: p2Rect.insetBy(dx: 0.7, dy: 0.7), cornerWidth: 20.3, cornerHeight: 20.3, transform: nil)
        drawPlateRimStroke(in: ctx, path: p2Rim, lineWidth: 1.3, style: style, opacityScale: 0.65)
        ctx.restoreGState()

        // Illuminated intermediate edge catchlight bar on Step 2
        ctx.saveGState()
        ctx.move(to: CGPoint(x: 98, y: 156))
        ctx.addLine(to: CGPoint(x: 146, y: 156))
        ctx.setLineCap(.round)
        ctx.setStrokeColor(cgColor(style.spec.lightColor, 0.35 * gOp))
        ctx.setLineWidth(3.2)
        ctx.strokePath()
        ctx.restoreGState()

        // Focused linear light seam glowing directly underneath Step 3
        drawCapsuleGlow(
            in: ctx,
            rect: CGRect(x: 116, y: 115, width: 82, height: 15),
            color: style.spec.lightColor,
            maxAlpha: 0.58 * gOp
        )
        let seamBar = CGPath(roundedRect: CGRect(x: 122, y: 121, width: 70, height: 5.5), cornerWidth: 2.75, cornerHeight: 2.75, transform: nil)
        ctx.saveGState()
        ctx.addPath(seamBar)
        ctx.clip()
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: 122, y: 126.5),
            end: CGPoint(x: 192, y: 121),
            colors: [
                cgColor(style.spec.lightColor, 0.15),
                cgColor(style.spec.lightCore, 0.95 * gOp),
                cgColor(style.spec.lightColor, 0.22)
            ],
            locations: [0.0, 0.48, 1.0]
        )
        ctx.restoreGState()

        // Step 3: Upper-right completed monolith plate
        let p3Rect = CGRect(x: 110, y: 54, width: 94, height: 76)
        let p3Path = CGPath(roundedRect: p3Rect, cornerWidth: 22, cornerHeight: 22, transform: nil)
        drawDropShadow(in: ctx, path: p3Path, style: style, blur: 9.0, fillColor: cgColor(style.plateBot, 1.0))

        ctx.saveGState()
        ctx.addPath(p3Path)
        ctx.clip()
        drawPlateGradient(in: ctx, rect: p3Rect, style: style, tintAmount: 0.22 * gOp)
        ctx.restoreGState()

        let p3Rim = CGPath(roundedRect: p3Rect.insetBy(dx: 0.8, dy: 0.8), cornerWidth: 21.2, cornerHeight: 21.2, transform: nil)
        drawPlateRimStroke(in: ctx, path: p3Rim, lineWidth: 1.6, style: style)

        // Crisp dual-step check glyph anchored on the illuminated top monolith
        drawCheckGlyph(
            in: ctx,
            center: CGPoint(x: 157, y: 93),
            scale: 0.72,
            lineWidth: 12.2,
            style: style,
            variant: .dualStep
        )
    }

    // MARK: - Concept 04: Horizon Island

    private static func drawHorizonIsland(in ctx: CGContext, style: ResolvedStyle) {
        let gOp = style.isLightTile ? max(0.50, style.glow * 0.76) : style.glow
        let tiltX = cos(style.angleDeg * .pi / 180.0) * 26.0
        let emitterX = 128.0 + tiltX * 0.35
        let coneLeftBot = 46.0 + tiltX * 0.55
        let coneRightBot = 210.0 + tiltX * 0.55
        let rimCatchX = 128.0 + tiltX * 0.40

        // Volumetric downward spotlight cone (multi-pass feathered soft edge)
        for pass in 0..<5 {
            let expand = CGFloat(4 - pass) * 7.5
            let alphaScale: CGFloat = [0.06, 0.11, 0.18, 0.28, 0.42][pass]
            let cone = CGMutablePath()
            cone.move(to: CGPoint(x: emitterX - 30.0 - expand * 0.35, y: 67.0))
            cone.addLine(to: CGPoint(x: emitterX + 30.0 + expand * 0.35, y: 67.0))
            cone.addLine(to: CGPoint(x: coneRightBot + expand, y: 218.0))
            cone.addLine(to: CGPoint(x: coneLeftBot - expand, y: 218.0))
            cone.closeSubpath()

            ctx.saveGState()
            ctx.addPath(cone)
            ctx.clip()
            drawLinearGradient(
                in: ctx,
                start: CGPoint(x: 128, y: 67),
                end: CGPoint(x: 128, y: 218),
                colors: [
                    cgColor(style.spec.lightCore, 0.62 * gOp * alphaScale),
                    cgColor(style.spec.lightColor, 0.34 * gOp * alphaScale),
                    cgColor(style.spec.lightTail, 0.12 * gOp * alphaScale),
                    cgColor(style.spec.lightTail, 0.0)
                ],
                locations: [0.0, 0.20, 0.68, 1.0]
            )
            ctx.restoreGState()
        }

        // Elliptical emitter hot bloom just under the Island lower bezel
        ctx.saveGState()
        ctx.translateBy(x: emitterX, y: 70.0)
        ctx.scaleBy(x: 1.0, y: 11.0 / 34.0)
        drawRadialGradient(
            in: ctx,
            center: .zero,
            radius: 44.0,
            colors: [
                cgColor(style.spec.lightCore, 0.95 * gOp),
                cgColor(style.spec.lightColor, 0.45 * gOp),
                cgColor(style.spec.lightTail, 0.0)
            ],
            locations: [0.0, 0.36, 1.0]
        )
        ctx.restoreGState()

        // Glowing linear emitter bar tucked on lower bezel of Island
        drawCapsuleGlow(
            in: ctx,
            rect: CGRect(x: emitterX - 24, y: 64, width: 48, height: 6),
            color: style.spec.lightCore,
            maxAlpha: 0.78 * gOp
        )
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: CGRect(x: emitterX - 20, y: 65, width: 40, height: 3), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        ctx.setFillColor(cgColor(style.spec.lightCore, min(1.0, 0.96 * (gOp + 0.10))))
        ctx.fillPath()
        ctx.restoreGState()

        // Precision Dynamic Island hardware capsule
        let islandRect = CGRect(x: 78, y: 42, width: 100, height: 25)
        let islandPath = CGPath(roundedRect: islandRect, cornerWidth: 12.5, cornerHeight: 12.5, transform: nil)
        drawDropShadow(in: ctx, path: islandPath, style: style, blur: 8.5, fillColor: cgColor(style.isLightTile ? 0x1E1D1B : 0x090A0E, 1.0))

        ctx.saveGState()
        ctx.addPath(islandPath)
        ctx.setFillColor(cgColor(style.isLightTile ? 0x1E1D1B : 0x090A0E, 1.0))
        ctx.fillPath()

        ctx.addPath(CGPath(roundedRect: islandRect.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 11.75, cornerHeight: 11.75, transform: nil))
        ctx.setStrokeColor(cgColor(style.spec.plateEdge, 0.18 + style.rim * 0.25))
        ctx.setLineWidth(1.25)
        ctx.strokePath()

        // Subtle machined optical lens detail inside Island
        let lensRect = CGRect(x: 162 - 4.5, y: 54.5 - 4.5, width: 9.0, height: 9.0)
        ctx.addPath(CGPath(ellipseIn: lensRect, transform: nil))
        ctx.setFillColor(cgColor(0x131620, 1.0))
        ctx.fillPath()
        ctx.addPath(CGPath(ellipseIn: lensRect, transform: nil))
        ctx.setStrokeColor(cgColor(style.spec.lightColor, 0.28))
        ctx.setLineWidth(0.9)
        ctx.strokePath()

        ctx.addPath(CGPath(ellipseIn: CGRect(x: 161 - 1.4, y: 53.5 - 1.4, width: 2.8, height: 2.8), transform: nil))
        ctx.setFillColor(cgColor(style.spec.lightCore, 0.58))
        ctx.fillPath()

        // Left pill sensor detail inside Island
        ctx.addPath(CGPath(roundedRect: CGRect(x: 92, y: 52.5, width: 22, height: 4), cornerWidth: 2, cornerHeight: 2, transform: nil))
        ctx.setFillColor(cgColor(style.spec.lightColor, 0.18 + 0.16 * gOp))
        ctx.fillPath()
        ctx.restoreGState()

        // Illuminated check-circle anchored inside spotlight pool
        let discRect = CGRect(x: 128 - 48, y: 154 - 48, width: 96, height: 96)
        let discPath = CGPath(ellipseIn: discRect, transform: nil)
        drawDropShadow(in: ctx, path: discPath, style: style, blur: 9.0, fillColor: cgColor(style.plateBot, 1.0))

        ctx.saveGState()
        ctx.addPath(discPath)
        ctx.clip()

        drawPlateGradient(in: ctx, rect: discRect, style: style, tintAmount: style.isLightTile ? 0.04 : 0.14 * style.glow)

        // Overhead spotlight pool kissing upper arc of disc
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: rimCatchX, y: 108.0),
            radius: 52.0,
            colors: [
                cgColor(style.spec.lightCore, 0.38 * gOp),
                cgColor(style.spec.lightColor, 0.11 * gOp),
                cgColor(style.spec.lightColor, 0.0)
            ],
            locations: [0.0, 0.50, 1.0]
        )

        // Top-lit bezel stroke
        ctx.saveGState()
        let bezelPath = CGPath(ellipseIn: CGRect(x: 128 - 47, y: 154 - 47, width: 94, height: 94), transform: nil)
        ctx.addPath(bezelPath)
        ctx.setLineWidth(1.8)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: 128, y: 106),
            end: CGPoint(x: 128, y: 202),
            colors: [
                cgColor(style.spec.lightCore, min(1.0, 0.45 + style.rim * 0.55)),
                cgColor(style.spec.lightColor, 0.16 + style.rim * 0.20),
                cgColor(style.spec.plateEdge, 0.06)
            ],
            locations: [0.0, 0.40, 1.0]
        )
        ctx.restoreGState()

        ctx.restoreGState()

        // Crisp illuminated focal check
        drawCheckGlyph(
            in: ctx,
            center: CGPoint(x: 128, y: 155),
            scale: 0.78,
            lineWidth: 11.6,
            style: style,
            variant: .bold
        )
    }

    // MARK: - Concept 05: Horology Aperture

    private static func drawHorologyAperture(in ctx: CGContext, style: ResolvedStyle) {
        let gOp = style.isLightTile ? max(0.50, style.glow * 0.80) : style.glow
        let hlX = 128.0 + style.dx * 56.0
        let hlY = 128.0 + style.dy * 56.0

        // Directional dial bloom
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: hlX, y: hlY),
            radius: 90.0,
            colors: [
                cgColor(style.spec.lightCore, 0.62 * gOp),
                cgColor(style.spec.lightColor, 0.28 * gOp),
                cgColor(style.spec.lightTail, 0.06 * gOp),
                cgColor(style.spec.lightTail, 0.0)
            ],
            locations: [0.0, 0.35, 0.72, 1.0]
        )

        // 24-hour micro-index perimeter ticks catching directional light
        ctx.saveGState()
        ctx.setLineCap(.round)
        for i in 0..<24 {
            let tDeg = CGFloat(i * 15 - 90)
            let tRad = tDeg * .pi / 180.0
            let isCardinal = (i % 6 == 0)
            let isMajor = (i % 2 == 0)
            let rInner: CGFloat = isCardinal ? 79.0 : (isMajor ? 83.0 : 85.5)
            let rOuter: CGFloat = 93.0
            let x1 = 128.0 + cos(tRad) * rInner
            let y1 = 128.0 + sin(tRad) * rInner
            let x2 = 128.0 + cos(tRad) * rOuter
            let y2 = 128.0 + sin(tRad) * rOuter

            let dot = cos(tRad) * style.dx + sin(tRad) * style.dy
            let litBoost = max(0.0, dot)
            let opacity = min(1.0, (isCardinal ? 0.36 : 0.16) + litBoost * (isCardinal ? 0.58 : 0.42) * gOp)
            let strokeHex = litBoost > 0.55 ? style.spec.lightCore : style.spec.tickColor

            ctx.move(to: CGPoint(x: x1, y: y1))
            ctx.addLine(to: CGPoint(x: x2, y: y2))
            ctx.setStrokeColor(cgColor(strokeHex, opacity))
            ctx.setLineWidth(isCardinal ? 2.4 : (isMajor ? 1.5 : 1.05))
            ctx.strokePath()
        }
        ctx.restoreGState()

        // Concentric machined titanium aperture bezel
        let bezelRect = CGRect(x: 128 - 68, y: 128 - 68, width: 136, height: 136)
        let bezelPath = CGPath(ellipseIn: bezelRect, transform: nil)
        drawDropShadow(in: ctx, path: bezelPath, style: style, blur: 9.0, fillColor: cgColor(style.plateBot, 1.0))

        ctx.saveGState()
        ctx.addPath(bezelPath)
        ctx.clip()
        drawPlateGradient(in: ctx, rect: bezelRect, style: style, tintAmount: 0.14 * gOp)
        ctx.restoreGState()

        let bezelRim = CGPath(ellipseIn: CGRect(x: 128 - 67.2, y: 128 - 67.2, width: 134.4, height: 134.4), transform: nil)
        drawPlateRimStroke(in: ctx, path: bezelRim, lineWidth: 1.6, style: style)

        // Luminous catchlight arc on lit quadrant of bezel
        let arcStart = (style.angleDeg - 38.0) * .pi / 180.0
        let arcEnd = (style.angleDeg + 38.0) * .pi / 180.0
        let ar: CGFloat = 66.0
        let arcPts = (0...48).map { step -> CGPoint in
            let t = CGFloat(step) / 48.0
            let a = arcStart + (arcEnd - arcStart) * t
            return CGPoint(x: 128.0 + cos(a) * ar, y: 128.0 + sin(a) * ar)
        }
        drawGlowArc(
            in: ctx, points: arcPts, width: 5.0, blur: 4.0, unit: style.unit,
            colorHex: style.spec.lightCore,
            alpha: { t in 0.85 * sin(t * .pi) * gOp }
        )
        let bezelBase = mixHex(style.plateTop, style.plateBot, 0.4)
        drawSolidArc(in: ctx, points: arcPts, width: 1.8, color: { t in
            mixHex(bezelBase, style.spec.lightCore, min(1.0, pow(sin(t * .pi), 0.65) * 0.96 * gOp))
        })

        // Recessed central optical aperture well
        let wellRect = CGRect(x: 128 - 51, y: 128 - 51, width: 102, height: 102)
        let wellPath = CGPath(ellipseIn: wellRect, transform: nil)
        ctx.saveGState()
        ctx.addPath(wellPath)
        ctx.clip()
        drawRadialGradient(
            in: ctx,
            center: CGPoint(x: 128, y: 128),
            radius: 51.0,
            colors: [
                cgColor(style.isLightTile ? 0x242320 : 0x090A0E, 1.0),
                cgColor(style.isLightTile ? 0x181715 : 0x050608, 1.0),
                cgColor(0x000000, 1.0)
            ],
            locations: [0.0, 0.82, 1.0]
        )
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(CGPath(ellipseIn: CGRect(x: 128 - 50.5, y: 128 - 50.5, width: 101, height: 101), transform: nil))
        ctx.setStrokeColor(cgColor(style.spec.plateEdge, 0.12 + style.rim * 0.22))
        ctx.setLineWidth(1.1)
        ctx.strokePath()
        ctx.restoreGState()

        // Faceted horology check-blade catching directional light
        let blade = CGMutablePath()
        blade.move(to: CGPoint(x: 103, y: 130))
        blade.addLine(to: CGPoint(x: 120, y: 147))
        blade.addLine(to: CGPoint(x: 156, y: 107))

        // Soft optical bloom behind blade
        for (w, a) in [(18.5, 0.12), (14.5, 0.22), (11.5, 0.30)] as [(CGFloat, CGFloat)] {
            ctx.saveGState()
            ctx.addPath(blade)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(cgColor(style.spec.lightColor, a * gOp))
            ctx.setLineWidth(w)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Metallic gradient check-blade
        ctx.saveGState()
        ctx.addPath(blade)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(9.5)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: 156, y: 107),
            end: CGPoint(x: 103, y: 147),
            colors: [
                cgColor(style.spec.lightCore, 1.0),
                cgColor(mixHex(0xFFFFFF, style.spec.lightColor, 0.42), 1.0),
                cgColor(style.spec.glyphDim, 1.0)
            ],
            locations: [0.0, 0.42, 1.0]
        )
        ctx.restoreGState()

        // Razor specular ridge along upper blade arm
        ctx.saveGState()
        ctx.move(to: CGPoint(x: 120, y: 145))
        ctx.addLine(to: CGPoint(x: 154.5, y: 107.5))
        ctx.setLineCap(.round)
        ctx.setStrokeColor(cgColor(style.spec.lightCore, min(1.0, 0.92 * (gOp + 0.15))))
        ctx.setLineWidth(2.2)
        ctx.strokePath()
        ctx.addPath(CGPath(ellipseIn: CGRect(x: 120 - 2.2, y: 147 - 2.2, width: 4.4, height: 4.4), transform: nil))
        ctx.setFillColor(cgColor(style.spec.lightCore, 0.88))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // MARK: - Shared Vector Helpers

    private enum GlyphVariant {
        case bold
        case minimal
        case dualStep
    }

    private static func drawCheckGlyph(
        in ctx: CGContext,
        center: CGPoint,
        scale: CGFloat,
        lineWidth: CGFloat,
        style: ResolvedStyle,
        variant: GlyphVariant
    ) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: scale, y: scale)

        let mainPath = CGMutablePath()
        switch variant {
        case .bold:
            mainPath.move(to: CGPoint(x: -22, y: 2.5))
            mainPath.addLine(to: CGPoint(x: -6.5, y: 18))
            mainPath.addLine(to: CGPoint(x: 23, y: -16))
        case .minimal:
            mainPath.move(to: CGPoint(x: -18, y: 2))
            mainPath.addLine(to: CGPoint(x: -5, y: 15))
            mainPath.addLine(to: CGPoint(x: 20, y: -14))
        case .dualStep:
            let ghost = CGMutablePath()
            ghost.move(to: CGPoint(x: -23, y: 10))
            ghost.addLine(to: CGPoint(x: -11, y: 22))
            ghost.addLine(to: CGPoint(x: 15, y: -7))
            ctx.addPath(ghost)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(cgColor(style.spec.lightColor, 0.32))
            ctx.setLineWidth(lineWidth * 0.78)
            ctx.strokePath()

            mainPath.move(to: CGPoint(x: -15, y: -3))
            mainPath.addLine(to: CGPoint(x: -3, y: 9))
            mainPath.addLine(to: CGPoint(x: 23, y: -20))
        }

        // Subtle glyph grounding shadow
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2.0 * style.unit),
            blur: 3.6 * style.unit,
            color: cgColor(0x000000, 0.42)
        )
        ctx.addPath(mainPath)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(cgColor(style.isLightTile ? 0xFFFFFF : style.spec.lightCore, 1.0))
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
        ctx.restoreGState()

        // Directional metallic gradient across glyph stroke
        ctx.saveGState()
        ctx.addPath(mainPath)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(lineWidth)
        ctx.replacePathWithStrokedPath()
        ctx.clip()

        let gx1 = style.dx * 30.0
        let gy1 = style.dy * 30.0
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: gx1, y: gy1),
            end: CGPoint(x: -gx1, y: -gy1),
            colors: style.isLightTile
                ? [cgColor(0xFFFFFF, 1.0), cgColor(0xF4F0E8, 1.0), cgColor(0xD8D2C6, 1.0)]
                : [
                    cgColor(style.spec.lightCore, 1.0),
                    cgColor(mixHex(style.spec.glyphLight, style.spec.lightColor, 0.22), 1.0),
                    cgColor(style.spec.glyphDim, 1.0)
                ],
            locations: [0.0, 0.55, 1.0]
        )
        ctx.restoreGState()

        ctx.restoreGState()
    }

    private static func drawDropShadow(
        in ctx: CGContext,
        path: CGPath,
        style: ResolvedStyle,
        blur: CGFloat,
        fillColor: CGColor
    ) {
        ctx.saveGState()
        // CGContext shadow offset operates in unflipped base user/device space (Y-up),
        // so SVG Y-down shadowDY flips sign.
        ctx.setShadow(
            offset: CGSize(width: style.shadowDX * style.unit, height: -style.shadowDY * style.unit),
            blur: blur * style.unit * 1.4,
            color: cgColor(0x000000, style.spec.shadowAlpha)
        )
        ctx.addPath(path)
        ctx.setFillColor(fillColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawPlateGradient(
        in ctx: CGContext,
        rect: CGRect,
        style: ResolvedStyle,
        tintAmount: CGFloat
    ) {
        let p1 = CGPoint(
            x: rect.minX + (0.5 + style.dx * 0.5) * rect.width,
            y: rect.minY + (0.5 + style.dy * 0.5) * rect.height
        )
        let p2 = CGPoint(
            x: rect.minX + (0.5 - style.dx * 0.5) * rect.width,
            y: rect.minY + (0.5 - style.dy * 0.5) * rect.height
        )
        drawLinearGradient(
            in: ctx,
            start: p1,
            end: p2,
            colors: [
                cgColor(mixHex(style.plateTop, style.spec.lightColor, tintAmount), 1.0),
                cgColor(style.plateTop, 1.0),
                cgColor(style.plateBot, 1.0)
            ],
            locations: [0.0, 0.5, 1.0]
        )
    }

    private static func drawPlateRimStroke(
        in ctx: CGContext,
        path: CGPath,
        lineWidth: CGFloat,
        style: ResolvedStyle,
        opacityScale: CGFloat = 1.0
    ) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setLineWidth(lineWidth)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        drawLinearGradient(
            in: ctx,
            start: CGPoint(x: style.rimX1, y: style.rimY1),
            end: CGPoint(x: style.rimX2, y: style.rimY2),
            colors: [
                cgColor(style.spec.lightCore, min(1.0, (0.32 + style.rim * 0.62) * opacityScale)),
                cgColor(style.spec.plateEdge, (0.12 + style.rim * 0.26) * opacityScale),
                cgColor(style.spec.plateEdge, (0.03 + style.rim * 0.07) * opacityScale)
            ],
            locations: [0.0, 0.35, 1.0]
        )
        ctx.restoreGState()
    }

    private static func drawBrushedMetalPattern(in ctx: CGContext, isLight: Bool) {
        ctx.saveGState()
        let lightColor = cgColor(0xFFFFFF, isLight ? 0.16 : 0.042)
        let darkColor = cgColor(0x000000, isLight ? 0.04 : 0.068)
        var y: CGFloat = 14.0
        while y < 242.0 {
            ctx.setFillColor(lightColor)
            ctx.fill(CGRect(x: 14, y: y, width: 228, height: 1.0))
            ctx.setFillColor(darkColor)
            ctx.fill(CGRect(x: 14, y: y + 2.0, width: 228, height: 1.0))
            y += 4.0
        }
        ctx.restoreGState()
    }

    private static func drawCapsuleGlow(
        in ctx: CGContext,
        rect: CGRect,
        color: UInt32,
        maxAlpha: CGFloat
    ) {
        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY)
        ctx.scaleBy(x: 1.0, y: max(0.05, rect.height / rect.width))
        drawRadialGradient(
            in: ctx,
            center: .zero,
            radius: rect.width * 0.62,
            colors: [
                cgColor(color, maxAlpha),
                cgColor(color, maxAlpha * 0.35),
                cgColor(color, 0.0)
            ],
            locations: [0.0, 0.45, 1.0]
        )
        ctx.restoreGState()
    }

    /// Opaque tapered stroke (round joins). Colors are pre-composited so overlap never produces beading.
    private static func drawSolidArc(
        in ctx: CGContext,
        points: [CGPoint],
        width: CGFloat,
        color: (CGFloat) -> UInt32
    ) {
        guard points.count >= 2 else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(width)
        let maxIdx = CGFloat(points.count - 1)
        for i in 0..<(points.count - 1) {
            ctx.move(to: points[i])
            ctx.addLine(to: points[i + 1])
            ctx.setStrokeColor(cgColor(color(CGFloat(i) / maxIdx), 1.0))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Gaussian-feathered glow along an arc: strokes are stamped far outside the clip and only
    /// their blurred shadow lands on the tile, giving seamless soft bloom with a tapering alpha.
    private static func drawGlowArc(
        in ctx: CGContext,
        points: [CGPoint],
        width: CGFloat,
        blur: CGFloat,
        unit: CGFloat,
        colorHex: UInt32,
        alpha: (CGFloat) -> CGFloat
    ) {
        guard points.count >= 2 else { return }
        let far: CGFloat = 4000.0
        let chunk = 10
        let maxIdx = CGFloat(points.count - 1)
        var start = 0
        while start < points.count - 1 {
            let end = min(start + chunk, points.count - 1)
            let t = (CGFloat(start) + CGFloat(end)) * 0.5 / maxIdx
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: -far * unit, height: 0),
                blur: blur * unit * 2.0,
                color: cgColor(colorHex, alpha(t))
            )
            ctx.translateBy(x: far, y: 0)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(width)
            ctx.setStrokeColor(cgColor(0x000000, 1.0))
            ctx.move(to: points[start])
            for j in (start + 1)...end {
                ctx.addLine(to: points[j])
            }
            ctx.strokePath()
            ctx.restoreGState()
            start = end
        }
    }

    // MARK: - Superellipse Geometry

    private static func makeSuperellipsePath(in rect: CGRect, n: Double, steps: Int) -> CGPath {
        let points = sampleSuperellipsePoints(in: rect, n: n, steps: steps)
        return makeClosedPath(from: points)
    }

    private static func sampleSuperellipsePoints(in rect: CGRect, n: Double, steps: Int) -> [CGPoint] {
        let cx = rect.midX
        let cy = rect.midY
        let a = rect.width * 0.5
        let b = rect.height * 0.5
        let exp = 2.0 / n
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps)
        // Traverse clockwise in SVG Y-down coordinates starting from 12 o'clock (-π/2)
        for i in 0..<steps {
            let theta = -Double.pi * 0.5 + (Double(i) / Double(steps)) * (2.0 * Double.pi)
            let cosT = cos(theta)
            let sinT = sin(theta)
            let x = cx + a * CGFloat(copysign(pow(abs(cosT), exp), cosT))
            let y = cy + b * CGFloat(copysign(pow(abs(sinT), exp), sinT))
            pts.append(CGPoint(x: x, y: y))
        }
        return pts
    }

    private static func makeClosedPath(from points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for i in 1..<points.count {
            path.addLine(to: points[i])
        }
        path.closeSubpath()
        return path
    }

    // MARK: - Gradient & Color Math

    private static func drawLinearGradient(
        in ctx: CGContext,
        start: CGPoint,
        end: CGPoint,
        colors: [CGColor],
        locations: [CGFloat]
    ) {
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations) else {
            return
        }
        ctx.drawLinearGradient(
            gradient,
            start: start,
            end: end,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    private static func drawRadialGradient(
        in ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        colors: [CGColor],
        locations: [CGFloat]
    ) {
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations) else {
            return
        }
        ctx.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: [.drawsAfterEndLocation]
        )
    }

    private static func cgColor(_ hex: UInt32, _ alpha: CGFloat) -> CGColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return CGColor(colorSpace: colorSpace, components: [r, g, b, max(0.0, min(1.0, alpha))])!
    }

    private static func mixHex(_ hexA: UInt32, _ hexB: UInt32, _ t: CGFloat) -> UInt32 {
        let c = max(0.0, min(1.0, t))
        let ar = CGFloat((hexA >> 16) & 0xFF)
        let ag = CGFloat((hexA >> 8) & 0xFF)
        let ab = CGFloat(hexA & 0xFF)
        let br = CGFloat((hexB >> 16) & 0xFF)
        let bg = CGFloat((hexB >> 8) & 0xFF)
        let bb = CGFloat(hexB & 0xFF)
        let r = UInt32((ar + (br - ar) * c).rounded())
        let g = UInt32((ag + (bg - ag) * c).rounded())
        let b = UInt32((ab + (bb - ab) * c).rounded())
        return (r << 16) | (g << 8) | b
    }

    private static func makeGrainImage(size: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        var seed: UInt64 = 0x5441_534B_4154_5902
        for i in 0..<(size * size) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = UInt8((seed >> 33) & 0xFF)
            let idx = i * 4
            pixels[idx] = v
            pixels[idx + 1] = v
            pixels[idx + 2] = v
            pixels[idx + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
