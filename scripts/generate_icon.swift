#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let size: CGFloat = 1024

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// macOS Big Sur / Sonoma icon squircle bounds (with standard ~10% padding)
let inset: CGFloat = 96
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = rect.width * 0.225

func roundedRectPath(_ r: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// 1. Soft outer shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
ctx.addPath(roundedRectPath(rect, radius: cornerRadius))
ctx.setFillColor(CGColor(red: 0.08, green: 0.14, blue: 0.28, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// 2. Clip to squircle & draw deep atmospheric gradient background
ctx.saveGState()
ctx.addPath(roundedRectPath(rect, radius: cornerRadius))
ctx.clip()

let bgColors = [
    CGColor(red: 0.05, green: 0.08, blue: 0.16, alpha: 1.0),
    CGColor(red: 0.10, green: 0.20, blue: 0.42, alpha: 1.0),
    CGColor(red: 0.16, green: 0.34, blue: 0.66, alpha: 1.0)
] as CFArray
if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: size / 2, y: rect.minY),
        end: CGPoint(x: size / 2, y: rect.maxY),
        options: []
    )
}

// Radial cool cyan glow in center-bottom
let glowColors = [
    CGColor(red: 0.36, green: 0.72, blue: 1.0, alpha: 0.42),
    CGColor(red: 0.36, green: 0.72, blue: 1.0, alpha: 0.0)
] as CFArray
if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        radial,
        startCenter: CGPoint(x: size / 2, y: size * 0.46),
        startRadius: 0,
        endCenter: CGPoint(x: size / 2, y: size * 0.46),
        endRadius: 360,
        options: [.drawsBeforeStartLocation]
    )
}

// 3. Draw flowing airflow curves below the AC unit
let acWidth: CGFloat = 560
let acHeight: CGFloat = 176
let acX = (size - acWidth) / 2
let acY: CGFloat = 536

let streamCount = 5
let ventSpan: CGFloat = 380
let bottomSpan: CGFloat = 560
for i in 0..<streamCount {
    let f = CGFloat(i) / CGFloat(streamCount - 1)
    let x0 = (size - ventSpan) / 2 + f * ventSpan
    let x1 = (size - bottomSpan) / 2 + f * bottomSpan
    let y0 = acY + 12
    let y1: CGFloat = 230

    let path = CGMutablePath()
    path.move(to: CGPoint(x: x0, y: y0))
    path.addCurve(
        to: CGPoint(x: x1, y: y1),
        control1: CGPoint(x: x0 + (x1 - x0) * 0.15, y: y0 - 110),
        control2: CGPoint(x: x1 - (x1 - x0) * 0.10, y: y1 + 95)
    )

    // Outer glow stroke
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 0.48, green: 0.82, blue: 1.0, alpha: 0.35))
    ctx.setLineWidth(28)
    ctx.setLineCap(.round)
    ctx.strokePath()

    // Crisp inner stream stroke
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 0.80, green: 0.94, blue: 1.0, alpha: 0.88))
    ctx.setLineWidth(11)
    ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

// 4. Draw sleek white AC indoor unit
let acRect = CGRect(x: acX, y: acY, width: acWidth, height: acHeight)
let acPath = roundedRectPath(acRect, radius: 52)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: CGColor(red: 0, green: 0.05, blue: 0.15, alpha: 0.5))
ctx.addPath(acPath)
ctx.setFillColor(CGColor(red: 0.97, green: 0.98, blue: 1.0, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// Subtle 3D gradient on AC body
ctx.saveGState()
ctx.addPath(acPath)
ctx.clip()
let acBodyColors = [
    CGColor(red: 0.84, green: 0.88, blue: 0.95, alpha: 1.0),
    CGColor(red: 0.98, green: 0.99, blue: 1.0, alpha: 1.0)
] as CFArray
if let acGrad = CGGradient(colorsSpace: colorSpace, colors: acBodyColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        acGrad,
        start: CGPoint(x: size / 2, y: acRect.minY),
        end: CGPoint(x: size / 2, y: acRect.maxY),
        options: []
    )
}
ctx.restoreGState()

// Dark vent slot at bottom of AC
let ventRect = CGRect(x: acX + 44, y: acY + 26, width: acWidth - 88, height: 28)
ctx.addPath(roundedRectPath(ventRect, radius: 14))
ctx.setFillColor(CGColor(red: 0.22, green: 0.28, blue: 0.40, alpha: 0.85))
ctx.fillPath()

// Glowing blue status LED dot on upper-right of AC unit
let ledCenter = CGPoint(x: acRect.maxX - 66, y: acRect.maxY - 52)
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 18, color: CGColor(red: 0.25, green: 0.65, blue: 1.0, alpha: 1.0))
ctx.setFillColor(CGColor(red: 0.26, green: 0.64, blue: 1.0, alpha: 1.0))
ctx.fillEllipse(in: CGRect(x: ledCenter.x - 13, y: ledCenter.y - 13, width: 26, height: 26))
ctx.restoreGState()

// Subtle inner rim highlight on squircle
ctx.addPath(roundedRectPath(rect.insetBy(dx: 2, dy: 2), radius: cornerRadius - 2))
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
ctx.setLineWidth(4)
ctx.strokePath()

ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make image\n", stderr)
    exit(1)
}
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon PNG: \(outputPath)")
