#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output/AppIcon.icns>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderSparkleIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset = size * 0.08
    let bgRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = bgRect.width * 0.225

    // 1. Clean Google Material Dark Surface Squircle (#131419)
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1.0),
        CGColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1.0)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: bgRect.minX, y: bgRect.maxY),
        end: CGPoint(x: bgRect.maxX, y: bgRect.minY),
        options: []
    )

    let cx = size / 2
    let cy = size / 2

    // 2. Subtle Google Blue ambient glow behind star
    let auraColors = [
        CGColor(red: 0.259, green: 0.522, blue: 0.957, alpha: 0.28),
        CGColor(red: 0.259, green: 0.522, blue: 0.957, alpha: 0.0)
    ] as CFArray
    let auraGrad = CGGradient(colorsSpace: colorSpace, colors: auraColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        auraGrad,
        startCenter: CGPoint(x: cx, y: cy),
        startRadius: size * 0.02,
        endCenter: CGPoint(x: cx, y: cy),
        endRadius: size * 0.42,
        options: []
    )

    // 3. Official Google Gemini 4-Point Cubic-Bezier Star Path
    func makeOfficialGeminiStar(center: CGPoint, radius: CGFloat, handleRatio: CGFloat = 0.43) -> CGPath {
        let p = CGMutablePath()
        let h = radius * handleRatio
        p.move(to: CGPoint(x: center.x, y: center.y + radius))
        p.addCurve(
            to: CGPoint(x: center.x + radius, y: center.y),
            control1: CGPoint(x: center.x, y: center.y + h),
            control2: CGPoint(x: center.x + h, y: center.y)
        )
        p.addCurve(
            to: CGPoint(x: center.x, y: center.y - radius),
            control1: CGPoint(x: center.x + h, y: center.y),
            control2: CGPoint(x: center.x, y: center.y - h)
        )
        p.addCurve(
            to: CGPoint(x: center.x - radius, y: center.y),
            control1: CGPoint(x: center.x, y: center.y - h),
            control2: CGPoint(x: center.x - h, y: center.y)
        )
        p.addCurve(
            to: CGPoint(x: center.x, y: center.y + radius),
            control1: CGPoint(x: center.x - h, y: center.y),
            control2: CGPoint(x: center.x, y: center.y + h)
        )
        p.closeSubpath()
        return p
    }

    let rawStar = makeOfficialGeminiStar(center: CGPoint(x: cx, y: cy), radius: size * 0.30, handleRatio: 0.50)
    // Softly round the 4 tips using a stroked-path union (matches Google's soft-tipped Gemini logo)
    let roundedTipOutline = rawStar.copy(
        strokingWithWidth: max(1.0, size * 0.055),
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 10
    )
    let star = CGMutablePath()
    star.addPath(rawStar)
    star.addPath(roundedTipOutline)
    ctx.saveGState()
    ctx.addPath(star)
    ctx.clip()

    // Base Google Blue fill (#4285F4)
    ctx.setFillColor(CGColor(red: 0.259, green: 0.522, blue: 0.957, alpha: 1.0))
    ctx.fill(bgRect)

    // Radial Google 4-color quadrants blended smoothly inside the star (authentic Google Gemini look!)
    let quadrants: [(CGPoint, CGColor)] = [
        (CGPoint(x: cx - size * 0.26, y: cy + size * 0.04), CGColor(red: 0.918, green: 0.263, blue: 0.208, alpha: 0.96)), // Google Red (left)
        (CGPoint(x: cx - size * 0.14, y: cy - size * 0.26), CGColor(red: 0.984, green: 0.737, blue: 0.020, alpha: 0.96)), // Google Yellow (bottom-left)
        (CGPoint(x: cx + size * 0.18, y: cy - size * 0.24), CGColor(red: 0.204, green: 0.659, blue: 0.325, alpha: 0.95)), // Google Green (bottom-right)
        (CGPoint(x: cx + size * 0.14, y: cy + size * 0.22), CGColor(red: 0.259, green: 0.522, blue: 0.957, alpha: 0.95))  // Google Blue (top-right)
    ]

    for (pt, color) in quadrants {
        let clear = color.copy(alpha: 0.0)!
        let grad = CGGradient(colorsSpace: colorSpace, colors: [color, clear] as CFArray, locations: [0.0, 1.0])!
        ctx.drawRadialGradient(
            grad,
            startCenter: pt,
            startRadius: size * 0.02,
            endCenter: pt,
            endRadius: size * 0.36,
            options: []
        )
    }

    ctx.restoreGState()
    ctx.restoreGState()

    // Crisp subtle glass border on the squircle
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1.0, size * 0.010))
    ctx.strokePath()

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

let icnsEntries: [(String, Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var pngCache: [Int: Data] = [:]
var body = Data()
for (fourCC, px) in icnsEntries {
    let png = pngCache[px] ?? {
        let rendered = renderSparkleIcon(px: px)
        pngCache[px] = rendered
        return rendered
    }()
    body.append(contentsOf: fourCC.utf8)
    var chunkLen = UInt32(8 + png.count).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
withUnsafeBytes(of: &totalLen) { icns.append(contentsOf: $0) }
icns.append(body)
try icns.write(to: outputURL)
