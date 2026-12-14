// Draws the KVM Mouse Switch app icon (1024×1024 PNG) with Core Graphics.
// Usage: swift scripts/make-icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.dropFirst().first ?? "icon-1024.png"

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8,
                    bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// macOS icon grid: 824×824 body centred in the 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(bodyPath)
ctx.setFillColor(color(0x1F8A84))
ctx.fillPath()
ctx.restoreGState()

// Background gradient: teal at the top to deep navy at the bottom.
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
let background = CGGradient(colorsSpace: space,
                            colors: [color(0x3DDBB4), color(0x1C8FA8), color(0x1D3B78)] as CFArray,
                            locations: [0, 0.55, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: 360, y: 924), end: CGPoint(x: 664, y: 100),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
let glow = CGGradient(colorsSpace: space,
                      colors: [color(0xFFFFFF, 0.25), color(0xFFFFFF, 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 980), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])
ctx.restoreGState()

// Mouse body.
let mouse = CGRect(x: 392, y: 300, width: 240, height: 380)
let mousePath = CGPath(roundedRect: mouse, cornerWidth: 120, cornerHeight: 120, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.3))
ctx.addPath(mousePath)
ctx.setFillColor(color(0xFFFFFF))
ctx.fillPath()
ctx.restoreGState()

// Button split and scroll wheel.
ctx.setStrokeColor(color(0x1D3B78, 0.35))
ctx.setLineWidth(8)
ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: 512, y: 680))
ctx.addLine(to: CGPoint(x: 512, y: 560))
ctx.move(to: CGPoint(x: 400, y: 540))
ctx.addLine(to: CGPoint(x: 624, y: 540))
ctx.strokePath()
ctx.addPath(CGPath(roundedRect: CGRect(x: 496, y: 585, width: 32, height: 64), cornerWidth: 16, cornerHeight: 16, transform: nil))
ctx.setFillColor(color(0x1C8FA8))
ctx.fillPath()

// Arrows to both sides: the mouse moves between two computers.
func arrow(tipX: CGFloat, direction: CGFloat) {
    let y: CGFloat = 490
    ctx.setStrokeColor(color(0xFFFFFF, 0.95))
    ctx.setLineWidth(30)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: tipX - direction * 120, y: y))
    ctx.addLine(to: CGPoint(x: tipX, y: y))
    ctx.move(to: CGPoint(x: tipX - direction * 56, y: y + 56))
    ctx.addLine(to: CGPoint(x: tipX, y: y))
    ctx.addLine(to: CGPoint(x: tipX - direction * 56, y: y - 56))
    ctx.strokePath()
}
arrow(tipX: 210, direction: -1)
arrow(tipX: 814, direction: 1)

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
