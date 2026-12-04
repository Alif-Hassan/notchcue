import AppKit
import CoreImage

// NotchCue app icon, 1024px, macOS Tahoe grid (824px squircle body).
// A graphite glass tile; the notch at the top edge; three lines of script lit from
// behind by the same blue-to-peach glow the cue uses while you read; fine grain.

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                          space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: stops.map { $0.0 } as CFArray, locations: stops.map { $0.1 })!
}

/// Continuous-corner squircle (superellipse, n = 5) like Apple's icon shape.
func squircle(_ r: CGRect, n: CGFloat = 5) -> CGPath {
    let p = CGMutablePath()
    let a = r.width / 2, b = r.height / 2, cx = r.midX, cy = r.midY
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c >= 0 ? 1 : -1) * pow(abs(c), 2 / n)
        let y = cy + b * (s >= 0 ? 1 : -1) * pow(abs(s), 2 / n)
        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
    }
    p.closeSubpath()
    return p
}

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let tile = squircle(body)

// 1. Drop shadow under the tile
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: rgb(0x000000, 0.34))
ctx.addPath(tile); ctx.setFillColor(rgb(0x151a22)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tile); ctx.clip()

// 2. Graphite glass base, slightly blue at the top
ctx.drawLinearGradient(gradient([(rgb(0x2C3546), 0), (rgb(0x161B24), 0.55), (rgb(0x0B0E13), 1)]),
                       start: CGPoint(x: 512, y: body.maxY), end: CGPoint(x: 512, y: body.minY), options: [])

// 3. The reading glow: a blurred blue-to-peach band under the notch
let glowRect = CGRect(x: 236, y: 380, width: 552, height: 380)
if let glowCtx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                           space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
    glowCtx.addPath(CGPath(roundedRect: glowRect, cornerWidth: 120, cornerHeight: 120, transform: nil))
    glowCtx.clip()
    glowCtx.drawLinearGradient(gradient([(rgb(0x7DB6FF), 0), (rgb(0xA9D8F2), 0.5), (rgb(0xFFC7A6), 1)]),
                               start: CGPoint(x: glowRect.minX, y: 0), end: CGPoint(x: glowRect.maxX, y: 0), options: [])
    if let img = glowCtx.makeImage() {
        let ci = CIImage(cgImage: img).clampedToExtent()
            .applyingGaussianBlur(sigma: 62)
            .cropped(to: CGRect(x: 0, y: 0, width: S, height: S))
        if let blurred = CIContext().createCGImage(ci, from: ci.extent) {
            ctx.saveGState()
            ctx.setAlpha(0.62)
            ctx.draw(blurred, in: CGRect(x: 0, y: 0, width: S, height: S))
            ctx.restoreGState()
        }
    }
}

// 3b. Glass sheen over the upper half
ctx.drawLinearGradient(gradient([(rgb(0xFFFFFF, 0.13), 0), (rgb(0xFFFFFF, 0.0), 1)]),
                       start: CGPoint(x: 512, y: body.maxY), end: CGPoint(x: 512, y: body.midY + 40), options: [])

// 4. The notch, flush with the top edge, with concave shoulders
let top = body.maxY
let nw: CGFloat = 340, nh: CGFloat = 124, r: CGFloat = 52, sh: CGFloat = 26
let nx = 512 - nw / 2
let notch = CGMutablePath()
notch.move(to: CGPoint(x: nx - sh, y: top + 4))
notch.addLine(to: CGPoint(x: nx + nw + sh, y: top + 4))
notch.addLine(to: CGPoint(x: nx + nw + sh, y: top))
notch.addQuadCurve(to: CGPoint(x: nx + nw, y: top - sh), control: CGPoint(x: nx + nw, y: top))
notch.addLine(to: CGPoint(x: nx + nw, y: top - nh + r))
notch.addQuadCurve(to: CGPoint(x: nx + nw - r, y: top - nh), control: CGPoint(x: nx + nw, y: top - nh))
notch.addLine(to: CGPoint(x: nx + r, y: top - nh))
notch.addQuadCurve(to: CGPoint(x: nx, y: top - nh + r), control: CGPoint(x: nx, y: top - nh))
notch.addLine(to: CGPoint(x: nx, y: top - sh))
notch.addQuadCurve(to: CGPoint(x: nx - sh, y: top), control: CGPoint(x: nx, y: top))
notch.closeSubpath()
ctx.addPath(notch); ctx.setFillColor(rgb(0x000000)); ctx.fillPath()

// rim light along the notch's lower edge, in the glow gradient
ctx.saveGState()
let rim = CGMutablePath()
rim.move(to: CGPoint(x: nx + 6, y: top - nh + r))
rim.addQuadCurve(to: CGPoint(x: nx + r, y: top - nh + 3), control: CGPoint(x: nx + 6, y: top - nh + 3))
rim.addLine(to: CGPoint(x: nx + nw - r, y: top - nh + 3))
rim.addQuadCurve(to: CGPoint(x: nx + nw - 6, y: top - nh + r), control: CGPoint(x: nx + nw - 6, y: top - nh + 3))
ctx.addPath(rim); ctx.setLineWidth(3); ctx.replacePathWithStrokedPath(); ctx.clip()
ctx.drawLinearGradient(gradient([(rgb(0x9CC8FF, 0.75), 0), (rgb(0xFFD2B5, 0.75), 1)]),
                       start: CGPoint(x: nx, y: 0), end: CGPoint(x: nx + nw, y: 0), options: [])
ctx.restoreGState()

// camera lens
let lens = CGRect(x: 512 - 16, y: top - 56, width: 32, height: 32)
ctx.saveGState()
ctx.addEllipse(in: lens); ctx.clip()
ctx.drawRadialGradient(gradient([(rgb(0x2A4058), 0), (rgb(0x05070A), 1)]),
                       startCenter: CGPoint(x: lens.midX - 5, y: lens.midY + 5), startRadius: 0,
                       endCenter: CGPoint(x: lens.midX, y: lens.midY), endRadius: 16, options: [])
ctx.restoreGState()

// 5. Three lines of script; the reading line is brightest, the others fade like the cue's mask
let lines: [(w: CGFloat, y: CGFloat, a: CGFloat)] = [(470, 612, 0.5), (580, 520, 0.97), (400, 428, 0.32)]
for l in lines {
    let rect = CGRect(x: 512 - l.w / 2, y: l.y, width: l.w, height: 50)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 25, cornerHeight: 25, transform: nil))
    ctx.setFillColor(rgb(0xFFFFFF, l.a)); ctx.fillPath()
}

// 7. Fine grain
if let noise = CIFilter(name: "CIRandomGenerator")?.outputImage?
    .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.1])
    .cropped(to: CGRect(x: 0, y: 0, width: S, height: S)),
   let grain = CIContext().createCGImage(noise, from: noise.extent) {
    ctx.saveGState()
    ctx.setBlendMode(.overlay)
    ctx.setAlpha(0.06)
    ctx.draw(grain, in: CGRect(x: 0, y: 0, width: S, height: S))
    ctx.restoreGState()
}
ctx.restoreGState()

// 8. Edge: bright at the top where light catches the glass, fading down
ctx.saveGState()
ctx.addPath(squircle(body.insetBy(dx: 1.5, dy: 1.5)))
ctx.setLineWidth(3); ctx.replacePathWithStrokedPath(); ctx.clip()
ctx.drawLinearGradient(gradient([(rgb(0xFFFFFF, 0.28), 0), (rgb(0xFFFFFF, 0.05), 0.5), (rgb(0xFFFFFF, 0.1), 1)]),
                       start: CGPoint(x: 512, y: body.maxY), end: CGPoint(x: 512, y: body.minY), options: [])
ctx.restoreGState()

guard let image = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: image)
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: out))
