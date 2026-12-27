#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let fm = FileManager.default
let scriptDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let resourcesDir = scriptDir.appendingPathComponent("Resources", isDirectory: true)
try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

func renderMasterIcon(size: CGFloat) -> NSImage {
    let img = NSImage(size: NSSize(width: size, height: size))
    img.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        fatalError("No CGContext available")
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let s = size / 1024.0

    // macOS Big Sur / Sequoia / Tahoe standard squircle inset (100pt on 1024 canvas -> 824x824)
    let tileRect = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let tileRadius = 186 * s
    let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: tileRadius, yRadius: tileRadius)

    // Subtle drop shadow under squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18 * s),
        blur: 36 * s,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.36).cgColor
    )
    NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.15, alpha: 1.0).setFill()
    tilePath.fill()
    ctx.restoreGState()

    // Clip to squircle tile and draw deep slate gradient
    ctx.saveGState()
    tilePath.addClip()
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.14, alpha: 1.0).cgColor, // bottom
        NSColor(calibratedRed: 0.10, green: 0.16, blue: 0.25, alpha: 1.0).cgColor, // top
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: 512 * s, y: 100 * s),
            end: CGPoint(x: 512 * s, y: 924 * s),
            options: []
        )
    }

    // Crisp inner rim highlight
    NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
    tilePath.lineWidth = 5 * s
    tilePath.stroke()

    // Document sheet (center-left balanced to pair with Quick Look badge)
    let docX = 248 * s
    let docY = 214 * s
    let docW = 472 * s
    let docH = 596 * s
    let fold = 104 * s
    let docRadius = 40 * s

    let docPath = CGMutablePath()
    docPath.move(to: CGPoint(x: docX + docRadius, y: docY))
    docPath.addLine(to: CGPoint(x: docX + docW - docRadius, y: docY))
    docPath.addArc(tangent1End: CGPoint(x: docX + docW, y: docY), tangent2End: CGPoint(x: docX + docW, y: docY + docRadius), radius: docRadius)
    docPath.addLine(to: CGPoint(x: docX + docW, y: docY + docH - fold))
    docPath.addLine(to: CGPoint(x: docX + docW - fold, y: docY + docH))
    docPath.addLine(to: CGPoint(x: docX + docRadius, y: docY + docH))
    docPath.addArc(tangent1End: CGPoint(x: docX, y: docY + docH), tangent2End: CGPoint(x: docX, y: docY + docH - docRadius), radius: docRadius)
    docPath.addLine(to: CGPoint(x: docX, y: docY + docRadius))
    docPath.addArc(tangent1End: CGPoint(x: docX, y: docY), tangent2End: CGPoint(x: docX + docRadius, y: docY), radius: docRadius)
    docPath.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -20 * s),
        blur: 42 * s,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.48).cgColor
    )
    ctx.addPath(docPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.97, green: 0.98, blue: 0.99, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Document page folded corner
    let foldPath = CGMutablePath()
    foldPath.move(to: CGPoint(x: docX + docW - fold, y: docY + docH))
    foldPath.addLine(to: CGPoint(x: docX + docW, y: docY + docH - fold))
    foldPath.addLine(to: CGPoint(x: docX + docW - fold + 22 * s, y: docY + docH - fold))
    foldPath.addArc(
        tangent1End: CGPoint(x: docX + docW - fold, y: docY + docH - fold),
        tangent2End: CGPoint(x: docX + docW - fold, y: docY + docH - fold + 22 * s),
        radius: 22 * s
    )
    foldPath.closeSubpath()
    ctx.addPath(foldPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.81, green: 0.85, blue: 0.91, alpha: 1.0).cgColor)
    ctx.fillPath()

    // Markdown '#' heading glyph + strong H1 bar on document
    let oceanBlue = NSColor(calibratedRed: 0.04, green: 0.42, blue: 0.84, alpha: 1.0)
    let darkInk = NSColor(calibratedRed: 0.09, green: 0.13, blue: 0.20, alpha: 1.0)
    let bodyInk = NSColor(calibratedRed: 0.42, green: 0.48, blue: 0.57, alpha: 1.0)

    let hashAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 118 * s, weight: .heavy),
        .foregroundColor: oceanBlue,
    ]
    let hashStr = NSAttributedString(string: "#", attributes: hashAttrs)
    hashStr.draw(at: NSPoint(x: docX + 46 * s, y: docY + docH - 188 * s))

    func fillPill(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        let p = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.setFill()
        p.fill()
    }

    // H1 heading bar next to '#'
    fillPill(
        CGRect(x: docX + 136 * s, y: docY + docH - 148 * s, width: 214 * s, height: 36 * s),
        radius: 14 * s,
        color: darkInk
    )
    // Subtle H1 divider rule
    fillPill(
        CGRect(x: docX + 52 * s, y: docY + docH - 208 * s, width: 368 * s, height: 6 * s),
        radius: 3 * s,
        color: NSColor(calibratedRed: 0.84, green: 0.88, blue: 0.92, alpha: 1.0)
    )

    // Formatted callout block (> [!NOTE])
    fillPill(
        CGRect(x: docX + 52 * s, y: docY + docH - 322 * s, width: 368 * s, height: 84 * s),
        radius: 16 * s,
        color: NSColor(calibratedRed: 0.91, green: 0.95, blue: 1.0, alpha: 1.0)
    )
    fillPill(
        CGRect(x: docX + 52 * s, y: docY + docH - 322 * s, width: 14 * s, height: 84 * s),
        radius: 7 * s,
        color: oceanBlue
    )
    fillPill(
        CGRect(x: docX + 86 * s, y: docY + docH - 274 * s, width: 160 * s, height: 18 * s),
        radius: 9 * s,
        color: oceanBlue
    )
    fillPill(
        CGRect(x: docX + 86 * s, y: docY + docH - 304 * s, width: 286 * s, height: 16 * s),
        radius: 8 * s,
        color: bodyInk.withAlphaComponent(0.65)
    )

    // Body text lines & highlight pill
    fillPill(
        CGRect(x: docX + 52 * s, y: docY + 210 * s, width: 132 * s, height: 22 * s),
        radius: 11 * s,
        color: NSColor(calibratedRed: 0.98, green: 0.82, blue: 0.24, alpha: 1.0)
    )
    fillPill(
        CGRect(x: docX + 198 * s, y: docY + 210 * s, width: 186 * s, height: 22 * s),
        radius: 11 * s,
        color: bodyInk.withAlphaComponent(0.55)
    )
    fillPill(
        CGRect(x: docX + 52 * s, y: docY + 162 * s, width: 268 * s, height: 22 * s),
        radius: 11 * s,
        color: bodyInk.withAlphaComponent(0.45)
    )
    // Monospace code block chip at bottom-left of page
    fillPill(
        CGRect(x: docX + 52 * s, y: docY + 62 * s, width: 230 * s, height: 68 * s),
        radius: 16 * s,
        color: NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.24, alpha: 1.0)
    )
    fillPill(
        CGRect(x: docX + 76 * s, y: docY + 87 * s, width: 72 * s, height: 18 * s),
        radius: 9 * s,
        color: NSColor(calibratedRed: 0.35, green: 0.74, blue: 0.98, alpha: 1.0)
    )
    fillPill(
        CGRect(x: docX + 162 * s, y: docY + 87 * s, width: 92 * s, height: 18 * s),
        radius: 9 * s,
        color: NSColor(calibratedRed: 0.52, green: 0.90, blue: 0.65, alpha: 1.0)
    )

    // Quick Look Eye Badge (bottom-right overlapping corner of document)
    let badgeCenter = CGPoint(x: 696 * s, y: 274 * s)
    let badgeR = 132 * s
    let badgeRect = CGRect(
        x: badgeCenter.x - badgeR,
        y: badgeCenter.y - badgeR,
        width: badgeR * 2,
        height: badgeR * 2
    )
    let badgePath = NSBezierPath(ovalIn: badgeRect)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14 * s),
        blur: 30 * s,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.48).cgColor
    )
    NSColor(calibratedRed: 0.02, green: 0.44, blue: 0.82, alpha: 1.0).setFill()
    badgePath.fill()
    ctx.restoreGState()

    ctx.saveGState()
    badgePath.addClip()
    let badgeColors = [
        NSColor(calibratedRed: 0.01, green: 0.35, blue: 0.71, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.07, green: 0.56, blue: 0.93, alpha: 1.0).cgColor,
    ] as CFArray
    if let bGrad = CGGradient(colorsSpace: colorSpace, colors: badgeColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bGrad,
            start: CGPoint(x: badgeCenter.x, y: badgeRect.minY),
            end: CGPoint(x: badgeCenter.x, y: badgeRect.maxY),
            options: []
        )
    }
    ctx.restoreGState()

    NSColor(calibratedWhite: 1.0, alpha: 0.92).setStroke()
    badgePath.lineWidth = 10 * s
    badgePath.stroke()

    // Crisp Quick Look Eye symbol inside badge
    let eyeW = 148 * s
    let eyeH = 86 * s
    let eyeLeft = CGPoint(x: badgeCenter.x - eyeW / 2, y: badgeCenter.y)
    let eyeRight = CGPoint(x: badgeCenter.x + eyeW / 2, y: badgeCenter.y)

    let eyePath = CGMutablePath()
    eyePath.move(to: eyeLeft)
    eyePath.addQuadCurve(
        to: eyeRight,
        control: CGPoint(x: badgeCenter.x, y: badgeCenter.y + eyeH * 0.76)
    )
    eyePath.addQuadCurve(
        to: eyeLeft,
        control: CGPoint(x: badgeCenter.x, y: badgeCenter.y - eyeH * 0.76)
    )
    eyePath.closeSubpath()

    ctx.addPath(eyePath)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()

    let irisRect = CGRect(
        x: badgeCenter.x - 30 * s,
        y: badgeCenter.y - 30 * s,
        width: 60 * s,
        height: 60 * s
    )
    NSColor(calibratedRed: 0.04, green: 0.22, blue: 0.44, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: irisRect).fill()

    let pupilGlint = CGRect(
        x: badgeCenter.x + 6 * s,
        y: badgeCenter.y + 6 * s,
        width: 15 * s,
        height: 15 * s
    )
    NSColor.white.setFill()
    NSBezierPath(ovalIn: pupilGlint).fill()

    ctx.restoreGState()
    img.unlockFocus()
    return img
}

func writePNG(image: NSImage, pixelSize: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to allocate NSBitmapImageRep")
    }
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(
        in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
        from: .zero,
        operation: .copy,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    try png.write(to: url)
}

let master = renderMasterIcon(size: 1024)
let tmpDir = fm.temporaryDirectory.appendingPathComponent("marklook-icon-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
let iconsetDir = tmpDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    let img = px <= 64 ? renderMasterIcon(size: CGFloat(px)) : master
    let outURL = iconsetDir.appendingPathComponent(name)
    try writePNG(image: img, pixelSize: px, to: outURL)
}

for pqPath in ["/opt/homebrew/bin/pngquant", "/usr/local/bin/pngquant"] {
    if fm.isExecutableFile(atPath: pqPath) {
        for (name, _) in specs {
            let pngPath = iconsetDir.appendingPathComponent(name).path
            let pq = Process()
            pq.executableURL = URL(fileURLWithPath: pqPath)
            pq.arguments = ["--quality=84-98", "--speed", "1", "--force", "--ext", ".png", pngPath]
            try? pq.run()
            pq.waitUntilExit()
        }
        break
    }
}

if CommandLine.arguments.contains("--preview") {
    let preview1024 = resourcesDir.appendingPathComponent("AppIcon-preview-1024.png")
    let preview64 = resourcesDir.appendingPathComponent("AppIcon-preview-64.png")
    try writePNG(image: master, pixelSize: 1024, to: preview1024)
    try writePNG(image: renderMasterIcon(size: 64), pixelSize: 64, to: preview64)
}

let icnsOut = resourcesDir.appendingPathComponent("AppIcon.icns")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsOut.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(proc.terminationStatus)")
}
print("Generated \(icnsOut.path)")
