#!/usr/bin/env swift
// Renders the TouchBar Control app icon (1024x1024 PNG) and builds Resources/AppIcon.icns.
// Usage: swift Scripts/make_icon.swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255
    let g = CGFloat((hex >> 8) & 0xFF) / 255
    let b = CGFloat(hex & 0xFF) / 255
    return CGColor(colorSpace: colorSpace, components: [r, g, b, alpha])!
}

guard let ctx = CGContext(data: nil,
                          width: size,
                          height: size,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Could not create bitmap context")
}

let canvas = CGFloat(size)

// MARK: Background tile (inset like a standard macOS icon, with rounded corners)
let tileRect = CGRect(x: 100, y: 100, width: canvas - 200, height: canvas - 200)
let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 36, color: color(0x000000, alpha: 0.38))
ctx.addPath(tilePath)
ctx.setFillColor(color(0x14171D))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()

// Deep charcoal gradient
let bgGradient = CGGradient(colorsSpace: colorSpace,
                            colors: [color(0x262B35), color(0x0F1116)] as CFArray,
                            locations: [0, 1])!
ctx.drawLinearGradient(bgGradient,
                       start: CGPoint(x: 260, y: canvas - 160),
                       end: CGPoint(x: 760, y: 150),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

// Warm glow rising from the Touch Bar strip
let glowGradient = CGGradient(colorsSpace: colorSpace,
                              colors: [color(0xFF8A1F, alpha: 0.42),
                                       color(0xFF8A1F, alpha: 0.10),
                                       color(0xFF8A1F, alpha: 0.0)] as CFArray,
                              locations: [0, 0.5, 1])!
ctx.drawRadialGradient(glowGradient,
                       startCenter: CGPoint(x: 512, y: 330),
                       startRadius: 20,
                       endCenter: CGPoint(x: 512, y: 330),
                       endRadius: 430,
                       options: [])

// Subtle inner highlight along the top edge
ctx.setStrokeColor(color(0xFFFFFF, alpha: 0.09))
ctx.setLineWidth(3)
ctx.addPath(tilePath)
ctx.strokePath()

// MARK: Sun
let sunCenter = CGPoint(x: 512, y: 610)

func drawSunShape() {
    // Rays
    let rayCount = 8
    for i in 0..<rayCount {
        let angle = CGFloat(i) * (.pi / 4)
        let direction = CGPoint(x: cos(angle), y: sin(angle))
        let inner: CGFloat = 142
        let outer: CGFloat = 212
        let halfWidth: CGFloat = 24
        // Capsule along one ray, built as a thick line with round caps.
        let start = CGPoint(x: sunCenter.x + direction.x * inner, y: sunCenter.y + direction.y * inner)
        let end = CGPoint(x: sunCenter.x + direction.x * outer, y: sunCenter.y + direction.y * outer)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(halfWidth * 2)
        ctx.setStrokeColor(color(0xFFE2A8))
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Core disc
    ctx.setFillColor(color(0xFFF0CC))
    ctx.fillEllipse(in: CGRect(x: sunCenter.x - 96, y: sunCenter.y - 96, width: 192, height: 192))
}

ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 54, color: color(0xFF9A2E, alpha: 0.55))
drawSunShape()
ctx.restoreGState()

// MARK: Touch Bar strip with brightness slider
let barRect = CGRect(x: 214, y: 246, width: 596, height: 128)
let barRadius: CGFloat = 64
let barPath = CGPath(roundedRect: barRect, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 26, color: color(0x000000, alpha: 0.55))
ctx.addPath(barPath)
ctx.setFillColor(color(0x2A2F3A))
ctx.fillPath()
ctx.restoreGState()

// Slider fill (~74%)
let fillRect = CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width * 0.74, height: barRect.height)
ctx.saveGState()
ctx.addPath(barPath)
ctx.clip()
ctx.setShadow(offset: .zero, blur: 30, color: color(0xFF7A1A, alpha: 0.75))
let fillGradient = CGGradient(colorsSpace: colorSpace,
                              colors: [color(0xFFD15A), color(0xFF7A1A)] as CFArray,
                              locations: [0, 1])!
ctx.drawLinearGradient(fillGradient,
                       start: CGPoint(x: fillRect.minX, y: fillRect.midY),
                       end: CGPoint(x: fillRect.maxX, y: fillRect.midY),
                       options: [])
ctx.restoreGState()

// Knob
let knobCenter = CGPoint(x: fillRect.maxX, y: barRect.midY)
let knobRadius: CGFloat = 46
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 16, color: color(0x000000, alpha: 0.45))
ctx.setFillColor(color(0xFFF7EA))
ctx.fillEllipse(in: CGRect(x: knobCenter.x - knobRadius, y: knobCenter.y - knobRadius, width: knobRadius * 2, height: knobRadius * 2))
ctx.restoreGState()

// Inner ring on knob
ctx.setStrokeColor(color(0xFFB24D, alpha: 0.9))
ctx.setLineWidth(10)
ctx.strokeEllipse(in: CGRect(x: knobCenter.x - knobRadius + 12, y: knobCenter.y - knobRadius + 12, width: (knobRadius - 12) * 2, height: (knobRadius - 12) * 2))

// Track outline
ctx.addPath(barPath)
ctx.setStrokeColor(color(0xFFFFFF, alpha: 0.10))
ctx.setLineWidth(3)
ctx.strokePath()

ctx.restoreGState() // end tile clip

// MARK: Write PNG
guard let image = ctx.makeImage() else { fatalError("Could not render icon") }

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let pngURL = root.appendingPathComponent("build/AppIcon-1024.png")
try FileManager.default.createDirectory(at: pngURL.deletingLastPathComponent(), withIntermediateDirectories: true)

guard let destination = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Could not create PNG destination")
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not write PNG") }
print("Wrote \(pngURL.path)")
