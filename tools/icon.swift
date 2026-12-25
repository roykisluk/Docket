import AppKit
// Docket's icon (run: swift tools/icon.swift app/Docket/Assets.xcassets/AppIcon.appiconset/icon.png): a day sheet on
// deep green, hour lines, three time blocks, the first one ticked.
let S = 1024.0
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)   // top-left origin
func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a) }
func round(_ r: CGRect, _ k: Double) { ctx.addPath(CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)) }
// background: deep green, lighter at the top
let grad = CGGradient(colorsSpace: nil, colors: [c(34, 98, 86), c(18, 58, 52)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: S), options: [])
// the day sheet, with a soft shadow
let sheet = CGRect(x: 192, y: 160, width: 640, height: 704)
ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 40, color: c(0, 0, 0, 0.35))
ctx.setFillColor(c(250, 247, 240)); round(sheet, 40); ctx.fillPath()
ctx.restoreGState()
// hour lines with their ticks in the gutter
for i in 0..<6 {
  let y = 236 + Double(i) * 112
  ctx.setFillColor(c(196, 200, 206)); ctx.fill(CGRect(x: 250, y: y - 4, width: 44, height: 8))
  ctx.setFillColor(c(222, 224, 228)); ctx.fill(CGRect(x: 318, y: y - 2, width: 460, height: 4))
}
// three blocks
let blocks: [(Double, Double, CGColor)] = [(248, 200, c(52, 152, 98)), (472, 200, c(58, 110, 210)), (696, 120, c(178, 74, 196))]
for (y, h, col) in blocks { ctx.setFillColor(col); round(CGRect(x: 330, y: y, width: 448, height: h - 24), 22); ctx.fillPath() }
// the first block is done: a white tick
ctx.setStrokeColor(c(255, 255, 255)); ctx.setLineWidth(30); ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: 494, y: 340)); ctx.addLine(to: CGPoint(x: 540, y: 386)); ctx.addLine(to: CGPoint(x: 622, y: 300)); ctx.strokePath()
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
