// Renders the MacFreeUp app icon (1024×1024 PNG) following the macOS icon grid:
// an 824 pt rounded-square body centred on the canvas with a soft drop shadow.
//   swift scripts/make-icon.swift Resources/AppIcon-1024.png
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let cg = NSGraphicsContext.current!.cgContext

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!

// Body
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
cg.addPath(bodyPath)
cg.setFillColor(rgb(0x3F6FF0))
cg.fillPath()
cg.restoreGState()

cg.saveGState()
cg.addPath(bodyPath)
cg.clip()
let bg = CGGradient(colorsSpace: space, colors: [rgb(0x4C95FF), rgb(0x3B5BEA), rgb(0x5A2BD0)] as CFArray,
                    locations: [0, 0.5, 1])!
cg.drawLinearGradient(bg, start: CGPoint(x: 180, y: 924), end: CGPoint(x: 844, y: 100), options: [])
// Soft light from the top
let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)] as CFArray,
                      locations: [0, 1])!
cg.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 960), startRadius: 0,
                      endCenter: CGPoint(x: 512, y: 960), endRadius: 620, options: [])
cg.restoreGState()

// Hairline highlight around the edge
cg.saveGState()
cg.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183, transform: nil))
cg.setStrokeColor(rgb(0xFFFFFF, 0.22))
cg.setLineWidth(4)
cg.strokePath()
cg.restoreGState()

// Disk-usage ring
let center = CGPoint(x: 512, y: 500)
let radius: CGFloat = 250
let ringWidth: CGFloat = 68
func deg(_ d: CGFloat) -> CGFloat { d * .pi / 180 }
func arc(from a: CGFloat, to b: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.addArc(center: center, radius: radius, startAngle: deg(a), endAngle: deg(b), clockwise: true)
    return p
}

cg.setLineCap(.round)
cg.setLineWidth(ringWidth)

// Track
cg.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
cg.setStrokeColor(rgb(0xFFFFFF, 0.14))
cg.strokePath()

// Used space: white, from 12 o'clock clockwise
cg.addPath(arc(from: 90, to: -130))
cg.setStrokeColor(rgb(0xFFFFFF, 0.95))
cg.strokePath()

// Freed space: mint gradient with a glow
cg.saveGState()
cg.setShadow(offset: .zero, blur: 36, color: rgb(0x4DF5C8, 0.9))
cg.addPath(arc(from: -160, to: -240))
cg.setStrokeColor(rgb(0x52F2C6))
cg.strokePath()
cg.restoreGState()
cg.saveGState()
cg.addPath(arc(from: -160, to: -240))
cg.replacePathWithStrokedPath()
cg.clip()
let mint = CGGradient(colorsSpace: space, colors: [rgb(0x7CFFD9), rgb(0x2BD4E6)] as CFArray, locations: [0, 1])!
cg.drawLinearGradient(mint, start: CGPoint(x: 260, y: 360), end: CGPoint(x: 330, y: 700), options: [])
cg.restoreGState()

// Up arrow
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: rgb(0x1A1060, 0.45))
cg.beginTransparencyLayer(auxiliaryInfo: nil)  // one shadow for fill + rounded stroke
let arrow = CGMutablePath()
let tipY: CGFloat = 648, headBase: CGFloat = 518, headHalf: CGFloat = 112
let shaftHalf: CGFloat = 38, shaftBottom: CGFloat = 352
arrow.move(to: CGPoint(x: 512, y: tipY))
arrow.addLine(to: CGPoint(x: 512 + headHalf, y: headBase))
arrow.addLine(to: CGPoint(x: 512 + shaftHalf, y: headBase))
arrow.addLine(to: CGPoint(x: 512 + shaftHalf, y: shaftBottom + shaftHalf))
arrow.addArc(center: CGPoint(x: 512, y: shaftBottom + shaftHalf), radius: shaftHalf,
             startAngle: 0, endAngle: .pi, clockwise: true)
arrow.addLine(to: CGPoint(x: 512 - shaftHalf, y: headBase))
arrow.addLine(to: CGPoint(x: 512 - headHalf, y: headBase))
arrow.closeSubpath()
cg.addPath(arrow)
cg.setFillColor(rgb(0xFFFFFF))
cg.setStrokeColor(rgb(0xFFFFFF))
cg.setLineJoin(.round)
cg.setLineWidth(22)
cg.drawPath(using: .fillStroke)
cg.endTransparencyLayer()
cg.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
