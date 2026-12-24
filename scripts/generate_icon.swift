#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates Taskaty's default 1024x1024 macOS squircle icon:
// Prototype #2 — "Perimeter Halo" (Obsidian White Light theme),
// faithfully matching /Users/eso/Downloads/Tasks/Prototypes/icon-studio.html Concept 02.
//
// Usage:
//   swift -module-cache-path /tmp/swift-modcache scripts/generate_icon.swift [preview_output.png]

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let projectRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = projectRoot.appendingPathComponent("Resources", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let optionalPreviewURL: URL? = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
    : nil

let fm = FileManager.default
try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r / 255.0, g / 255.0, b / 255.0, a])!
}

func makeSuperellipsePath(in rect: CGRect, exponent n: Double = 5.6, steps: Int = 512) -> CGPath {
    let cx = rect.midX
    let cy = rect.midY
    let a = rect.width * 0.5
    let b = rect.height * 0.5
    let exp = 2.0 / n

    let path = CGMutablePath()
    for i in 0..<steps {
        let theta = (Double(i) / Double(steps)) * (2.0 * Double.pi)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let x = cx + a * CGFloat(copysign(pow(abs(cosT), exp), cosT))
        let y = cy + b * CGFloat(copysign(pow(abs(sinT), exp), sinT))
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func roundedRectPerimeterPoints(in rect: CGRect, radius r: CGFloat, samples: Int = 1024) -> [CGPoint] {
    // Clockwise starting at top-center (12 o'clock) in CoreGraphics coordinates (y up)
    let cr = min(r, min(rect.width, rect.height) * 0.5)
    let straightW = max(0, rect.width - 2 * cr)
    let straightH = max(0, rect.height - 2 * cr)
    let arcLen = 0.5 * CGFloat.pi * cr
    let halfTop = straightW * 0.5
    let total = 2 * straightW + 2 * straightH + 4 * arcLen

    var pts: [CGPoint] = []
    pts.reserveCapacity(samples + 1)

    for i in 0...samples {
        var d = (CGFloat(i) / CGFloat(samples)) * total
        if d <= halfTop {
            pts.append(CGPoint(x: rect.midX + d, y: rect.maxY))
            continue
        }
        d -= halfTop

        if d <= arcLen {
            let a = CGFloat.pi * 0.5 - (d / arcLen) * (CGFloat.pi * 0.5)
            pts.append(CGPoint(
                x: rect.maxX - cr + cos(a) * cr,
                y: rect.maxY - cr + sin(a) * cr
            ))
            continue
        }
        d -= arcLen

        if d <= straightH {
            pts.append(CGPoint(x: rect.maxX, y: rect.maxY - cr - d))
            continue
        }
        d -= straightH

        if d <= arcLen {
            let a = -(d / arcLen) * (CGFloat.pi * 0.5)
            pts.append(CGPoint(
                x: rect.maxX - cr + cos(a) * cr,
                y: rect.minY + cr + sin(a) * cr
            ))
            continue
        }
        d -= arcLen

        if d <= straightW {
            pts.append(CGPoint(x: rect.maxX - cr - d, y: rect.minY))
            continue
        }
        d -= straightW

        if d <= arcLen {
            let a = -CGFloat.pi * 0.5 - (d / arcLen) * (CGFloat.pi * 0.5)
            pts.append(CGPoint(
                x: rect.minX + cr + cos(a) * cr,
                y: rect.minY + cr + sin(a) * cr
            ))
            continue
        }
        d -= arcLen

        if d <= straightH {
            pts.append(CGPoint(x: rect.minX, y: rect.minY + cr + d))
            continue
        }
        d -= straightH

        if d <= arcLen {
            let a = CGFloat.pi - (d / arcLen) * (CGFloat.pi * 0.5)
            pts.append(CGPoint(
                x: rect.minX + cr + cos(a) * cr,
                y: rect.maxY - cr + sin(a) * cr
            ))
            continue
        }
        d -= arcLen

        pts.append(CGPoint(x: rect.minX + cr + min(d, halfTop), y: rect.maxY))
    }

    return pts
}

func makeSubPath(points: [CGPoint], startFrac: CGFloat, endFrac: CGFloat) -> CGPath {
    let n = points.count - 1
    let startIdx = max(0, min(n, Int(startFrac * CGFloat(n))))
    let endIdx = max(0, min(n, Int(endFrac * CGFloat(n))))
    let path = CGMutablePath()
    if endIdx >= startIdx {
        path.move(to: points[startIdx])
        for i in (startIdx + 1)...endIdx {
            path.addLine(to: points[i])
        }
    } else {
        path.move(to: points[startIdx])
        for i in (startIdx + 1)...n {
            path.addLine(to: points[i])
        }
        for i in 0...endIdx {
            path.addLine(to: points[i])
        }
    }
    return path
}

func samplePoint(points: [CGPoint], frac: CGFloat) -> CGPoint {
    let wrapped = frac - floor(frac)
    let n = points.count - 1
    let idx = max(0, min(n, Int((wrapped * CGFloat(n)).rounded())))
    return points[idx]
}

func drawRadialGlow(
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

func makeGrainImage(size: Int) -> CGImage? {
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

func renderMasterIcon(size: Int = 1024) -> CGImage {
    let s = CGFloat(size)
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // Standard macOS icon grid: 824x824 squircle centered in 1024x1024 canvas
    let inset = s * (100.0 / 1024.0)
    let squircleRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let squirclePath = makeSuperellipsePath(in: squircleRect, exponent: 5.6)
    let center = CGPoint(x: squircleRect.midX, y: squircleRect.midY)

    // 1. Subtle ground elevation shadow (contained cleanly inside canvas)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 32, color: rgba(0, 0, 0, 0.46))
    ctx.addPath(squirclePath)
    ctx.setFillColor(rgba(10, 10, 14, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 10, color: rgba(0, 0, 0, 0.30))
    ctx.addPath(squirclePath)
    ctx.setFillColor(rgba(10, 10, 14, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip everything inside the Obsidian White smoked-glass squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Tile gradient from icon-studio.html Obsidian White: #16171d -> #0c0c10 -> #060608
    let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(22, 23, 29, 1.0),
            rgba(12, 12, 16, 1.0),
            rgba(6, 6, 8, 1.0)
        ] as CFArray,
        locations: [0.0, 0.50, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: center.x, y: squircleRect.maxY),
        end: CGPoint(x: center.x, y: squircleRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Delicate overhead smoked-glass dome sheen
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: center.x, y: squircleRect.maxY - 60),
        radius: 540,
        colors: [rgba(255, 255, 255, 0.055), rgba(255, 255, 255, 0.0)],
        locations: [0.0, 1.0]
    )

    // Subtle micro-grain for physical matte obsidian tactility (eliminates gradient banding)
    if let grain = makeGrainImage(size: 256) {
        ctx.saveGState()
        ctx.setBlendMode(.softLight)
        ctx.setAlpha(0.028)
        ctx.draw(grain, in: squircleRect)
        ctx.restoreGState()
    }

    // 3. Perimeter Halo Geometry (matched to icon-studio.html Concept 02)
    // Scale 824 / 216 ≈ 3.8148x from SVG tile to 1024px canvas
    let ringHalf: CGFloat = 294
    let ringRect = CGRect(
        x: center.x - ringHalf,
        y: center.y - ringHalf,
        width: ringHalf * 2,
        height: ringHalf * 2
    )
    let ringCornerRadius: CGFloat = 128
    // Exact unified path shared by track groove, halo bloom, and progress arc (zero corner drift)
    let ringPoints = roundedRectPerimeterPoints(in: ringRect, radius: ringCornerRadius, samples: 1200)
    let ringPath = CGPath(roundedRect: ringRect, cornerWidth: ringCornerRadius, cornerHeight: ringCornerRadius, transform: nil)

    // Progress arc sweeps 68% clockwise, head resting at the upper-right shoulder (~0.145 from 12 o'clock)
    let headFrac: CGFloat = 0.145
    let sweepFrac: CGFloat = 0.68
    let startFrac: CGFloat = headFrac - sweepFrac + 1.0
    let arcPath = makeSubPath(
        points: ringPoints,
        startFrac: startFrac - floor(startFrac),
        endFrac: headFrac
    )
    let beadCenter = samplePoint(points: ringPoints, frac: headFrac)
    let tailPoint = samplePoint(points: ringPoints, frac: startFrac - floor(startFrac))

    // Ambient volumetric white bloom from the leading bead onto the obsidian chamber
    ctx.saveGState()
    ctx.setBlendMode(.screen)
    drawRadialGlow(
        in: ctx,
        center: beadCenter,
        radius: 310,
        colors: [
            rgba(255, 255, 255, 0.56),
            rgba(240, 244, 252, 0.26),
            rgba(207, 216, 235, 0.06),
            rgba(207, 216, 235, 0.0)
        ],
        locations: [0.0, 0.26, 0.64, 1.0]
    )
    ctx.restoreGState()

    // Recessed perimeter track groove (subtle outer highlight + dark trough)
    ctx.saveGState()
    ctx.addPath(ringPath)
    ctx.setStrokeColor(rgba(255, 255, 255, 0.085))
    ctx.setLineWidth(40)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    ctx.addPath(ringPath)
    ctx.setStrokeColor(rgba(0, 0, 0, 0.72))
    ctx.setLineWidth(28)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Single smooth continuous optical glow behind the active arc (zero caterpillar dots!)
    ctx.saveGState()
    ctx.setBlendMode(.screen)
    ctx.setShadow(offset: .zero, blur: 22, color: rgba(255, 255, 255, 0.44))
    ctx.addPath(arcPath)
    ctx.setLineWidth(22)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let glowArcGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(255, 255, 255, 0.58),
            rgba(232, 238, 250, 0.28),
            rgba(207, 216, 235, 0.05)
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        glowArcGrad,
        start: CGPoint(x: beadCenter.x + 20, y: beadCenter.y + 40),
        end: CGPoint(x: tailPoint.x - 40, y: tailPoint.y - 20),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // Razor-crisp single continuous gradient core stroke inside the recessed channel
    ctx.saveGState()
    ctx.addPath(arcPath)
    ctx.setLineWidth(18.5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let coreArcGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(255, 255, 255, 1.0),
            rgba(244, 247, 252, 0.80),
            rgba(216, 224, 240, 0.36),
            rgba(195, 204, 222, 0.12)
        ] as CFArray,
        locations: [0.0, 0.32, 0.72, 1.0]
    )!
    ctx.drawLinearGradient(
        coreArcGrad,
        start: CGPoint(x: beadCenter.x + 12, y: beadCenter.y + 40),
        end: CGPoint(x: tailPoint.x - 10, y: tailPoint.y - 10),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // Leading incandescent light bead
    ctx.saveGState()
    ctx.setBlendMode(.screen)
    drawRadialGlow(
        in: ctx,
        center: beadCenter,
        radius: 68,
        colors: [
            rgba(255, 255, 255, 0.98),
            rgba(244, 248, 255, 0.54),
            rgba(255, 255, 255, 0.0)
        ],
        locations: [0.0, 0.36, 1.0]
    )
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: rgba(255, 255, 255, 0.92))
    let beadRect = CGRect(x: beadCenter.x - 19, y: beadCenter.y - 19, width: 38, height: 38)
    ctx.setFillColor(rgba(255, 255, 255, 1.0))
    ctx.fillEllipse(in: beadRect)
    ctx.restoreGState()

    // 4. Floating inner obsidian core tablet (matched rounded-rect geometry)
    let coreHalf: CGFloat = 212
    let coreRect = CGRect(
        x: center.x - coreHalf,
        y: center.y - coreHalf,
        width: coreHalf * 2,
        height: coreHalf * 2
    )
    let corePath = CGPath(roundedRect: coreRect, cornerWidth: 92, cornerHeight: 92, transform: nil)

    // Cast shadow onto recessed trough
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: rgba(0, 0, 0, 0.78))
    ctx.addPath(corePath)
    ctx.setFillColor(rgba(22, 23, 28, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(corePath)
    ctx.clip()

    // Obsidian tablet vertical gradient: #24262e -> #15161b
    let coreGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(36, 38, 46, 1.0),
            rgba(26, 27, 33, 1.0),
            rgba(18, 19, 24, 1.0)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        coreGrad,
        start: CGPoint(x: center.x + coreHalf * 0.4, y: coreRect.maxY),
        end: CGPoint(x: center.x - coreHalf * 0.4, y: coreRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Directional white spill washing across upper-right face from the leading bead
    ctx.saveGState()
    ctx.setBlendMode(.screen)
    drawRadialGlow(
        in: ctx,
        center: beadCenter,
        radius: 370,
        colors: [
            rgba(255, 255, 255, 0.25),
            rgba(232, 238, 248, 0.08),
            rgba(255, 255, 255, 0.0)
        ],
        locations: [0.0, 0.42, 1.0]
    )
    ctx.restoreGState()

    // Inner specular rim stroke around the core tablet (strongest facing bead)
    ctx.saveGState()
    ctx.addPath(corePath)
    ctx.setLineWidth(5.5)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let coreRimGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(255, 255, 255, 0.62),
            rgba(255, 255, 255, 0.16),
            rgba(255, 255, 255, 0.05),
            rgba(255, 255, 255, 0.12)
        ] as CFArray,
        locations: [0.0, 0.34, 0.72, 1.0]
    )!
    ctx.drawLinearGradient(
        coreRimGrad,
        start: CGPoint(x: coreRect.maxX, y: coreRect.maxY),
        end: CGPoint(x: coreRect.minX, y: coreRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    ctx.restoreGState() // End core clip

    // 5. Razor-minimal centered focal checkmark (bright pure white grading gently down)
    let checkPath = CGMutablePath()
    let ckScale: CGFloat = 1.06
    checkPath.move(to: CGPoint(x: center.x - 86 * ckScale, y: center.y - 4 * ckScale))
    checkPath.addLine(to: CGPoint(x: center.x - 24 * ckScale, y: center.y - 68 * ckScale))
    checkPath.addLine(to: CGPoint(x: center.x + 92 * ckScale, y: center.y + 62 * ckScale))

    // Subtle soft recess shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 14, color: rgba(0, 0, 0, 0.55))
    ctx.addPath(checkPath)
    ctx.setStrokeColor(rgba(255, 255, 255, 0.92))
    ctx.setLineWidth(38)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Soft pure-white optical bloom
    ctx.saveGState()
    ctx.setBlendMode(.screen)
    ctx.setShadow(offset: .zero, blur: 20, color: rgba(255, 255, 255, 0.38))
    ctx.addPath(checkPath)
    ctx.setStrokeColor(rgba(255, 255, 255, 0.40))
    ctx.setLineWidth(38)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp luminous gradient fill inside checkmark
    ctx.saveGState()
    ctx.addPath(checkPath)
    ctx.setLineWidth(38)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let checkGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(255, 255, 255, 1.0),
            rgba(244, 246, 251, 0.94),
            rgba(196, 202, 214, 0.72)
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawLinearGradient(
        checkGrad,
        start: CGPoint(x: center.x + 98, y: center.y + 72),
        end: CGPoint(x: center.x - 94, y: center.y - 42),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // 6. Smoked-glass outer squircle specular top/bottom rim catchlight
    ctx.saveGState()
    let glassRimPath = makeSuperellipsePath(in: squircleRect.insetBy(dx: 1.8, dy: 1.8), exponent: 5.6)
    ctx.addPath(glassRimPath)
    ctx.setLineWidth(3.6)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let rimVerticalGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            rgba(255, 255, 255, 0.36),
            rgba(255, 255, 255, 0.12),
            rgba(255, 255, 255, 0.03),
            rgba(255, 255, 255, 0.03),
            rgba(255, 255, 255, 0.10),
            rgba(255, 255, 255, 0.24)
        ] as CFArray,
        locations: [0.0, 0.14, 0.35, 0.65, 0.86, 1.0]
    )!
    ctx.drawLinearGradient(
        rimVerticalGrad,
        start: CGPoint(x: center.x, y: squircleRect.maxY),
        end: CGPoint(x: center.x, y: squircleRect.minY),
        options: []
    )

    // Extra soft white kiss along the upper-right glass rim from the Perimeter Halo bead
    ctx.setBlendMode(.screen)
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: squircleRect.maxX - 110, y: squircleRect.maxY - 105),
        radius: 260,
        colors: [rgba(255, 255, 255, 0.30), rgba(255, 255, 255, 0.0)],
        locations: [0.0, 1.0]
    )
    ctx.restoreGState()

    // Fine hairline outer rim definition
    ctx.saveGState()
    let outerHairline = makeSuperellipsePath(in: squircleRect.insetBy(dx: 0.5, dy: 0.5), exponent: 5.6)
    ctx.addPath(outerHairline)
    ctx.setStrokeColor(rgba(255, 255, 255, 0.10))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip
    return ctx.makeImage()!
}

func savePNG(_ image: CGImage, to url: URL, pixelSize: Int) throws {
    let finalImage: CGImage
    if image.width == pixelSize && image.height == pixelSize {
        finalImage = image
    } else {
        let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        finalImage = ctx.makeImage()!
    }

    let rep = NSBitmapImageRep(cgImage: finalImage)
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "TaskatyIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

let master = renderMasterIcon(size: 1024)

if let previewURL = optionalPreviewURL {
    try fm.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try savePNG(master, to: previewURL, pixelSize: 1024)
    print("Wrote preview PNG: \(previewURL.path)")
}

let iconsetDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    .appendingPathComponent("Taskaty-\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconsetDir) }

let slots: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in slots {
    try savePNG(master, to: iconsetDir.appendingPathComponent(name), pixelSize: px)
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icnsURL.path, iconsetDir.path]
let errPipe = Pipe()
iconutil.standardError = errPipe
try iconutil.run()
iconutil.waitUntilExit()

guard iconutil.terminationStatus == 0 else {
    let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Unknown error"
    throw NSError(domain: "TaskatyIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "iconutil failed: \(msg)"])
}

print("Generated AppIcon.icns (Perimeter Halo · Obsidian White): \(icnsURL.path)")
