#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make-icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outDir = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS app icon squircle inset
    let inset = s * 0.09
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Soft outer shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.04, color: CGColor(red: 0, green: 0.08, blue: 0.16, alpha: 0.45))
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.06, green: 0.17, blue: 0.30, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Background water-to-aero gradient
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.04, green: 0.12, blue: 0.24, alpha: 1),
        CGColor(red: 0.07, green: 0.31, blue: 0.52, alpha: 1),
        CGColor(red: 0.13, green: 0.67, blue: 0.88, alpha: 1),
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.minY),
            end: CGPoint(x: rect.maxX, y: rect.maxY),
            options: []
        )
    }

    // Subtle radial specular glow at top-left
    let glowColors = [
        CGColor(red: 0.72, green: 0.96, blue: 1.0, alpha: 0.42),
        CGColor(red: 0.18, green: 0.78, blue: 0.95, alpha: 0.0),
    ] as CFArray
    if let rad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        let center = CGPoint(x: rect.minX + rect.width * 0.32, y: rect.maxY - rect.height * 0.22)
        ctx.drawRadialGradient(rad, startCenter: center, startRadius: 0, endCenter: center, endRadius: rect.width * 0.65, options: [])
    }

    // Translucent Aero glass window frame inside icon
    let winRect = CGRect(
        x: rect.minX + rect.width * 0.15,
        y: rect.minY + rect.height * 0.20,
        width: rect.width * 0.70,
        height: rect.height * 0.56
    )
    let winPath = CGPath(roundedRect: winRect, cornerWidth: s * 0.045, cornerHeight: s * 0.045, transform: nil)
    ctx.addPath(winPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.fillPath()
    ctx.addPath(winPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.50))
    ctx.setLineWidth(max(1, s * 0.014))
    ctx.strokePath()

    // Water droplet silhouette (mizu = 水) centered over glass card
    let drop = CGMutablePath()
    let cx = s * 0.50
    let topY = s * 0.73
    let botY = s * 0.27
    let halfW = s * 0.175
    drop.move(to: CGPoint(x: cx, y: topY))
    drop.addCurve(
        to: CGPoint(x: cx + halfW, y: botY + halfW * 0.92),
        control1: CGPoint(x: cx + halfW * 0.32, y: topY - s * 0.14),
        control2: CGPoint(x: cx + halfW, y: botY + halfW * 1.75)
    )
    drop.addArc(
        center: CGPoint(x: cx, y: botY + halfW * 0.92),
        radius: halfW,
        startAngle: 0,
        endAngle: .pi,
        clockwise: true
    )
    drop.addCurve(
        to: CGPoint(x: cx, y: topY),
        control1: CGPoint(x: cx - halfW, y: botY + halfW * 1.75),
        control2: CGPoint(x: cx - halfW * 0.32, y: topY - s * 0.14)
    )
    drop.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.03, color: CGColor(red: 0, green: 0.12, blue: 0.25, alpha: 0.45))
    ctx.addPath(drop)
    ctx.clip()
    let dropColors = [
        CGColor(red: 0.58, green: 0.94, blue: 1.0, alpha: 0.96),
        CGColor(red: 0.92, green: 0.99, blue: 1.0, alpha: 0.98),
    ] as CFArray
    if let dGrad = CGGradient(colorsSpace: colorSpace, colors: dropColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            dGrad,
            start: CGPoint(x: cx, y: botY),
            end: CGPoint(x: cx, y: topY),
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp rim highlight on outer squircle
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.32))
    ctx.setLineWidth(max(1, s * 0.016))
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])
}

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

for (filename, px) in specs {
    guard let data = renderIcon(size: px) else {
        fputs("Failed rendering \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
}
print("Generated \(specs.count) iconset PNGs in \(outDir)")
