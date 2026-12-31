// Draws June's orb as the app icon: swift make_icon.swift out.png
import AppKit
let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let g = NSGraphicsContext.current!.cgContext
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
g.addPath(CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)); g.clip()
g.setFillColor(CGColor(red: 0.07, green: 0.05, blue: 0.09, alpha: 1)); g.fill(tile)
func blob(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: (CGFloat, CGFloat, CGFloat), _ a: CGFloat = 1) {
    let col = { (al: CGFloat) in CGColor(red: c.0, green: c.1, blue: c.2, alpha: al) }
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [col(a), col(a * 0.85), col(0)] as CFArray,
                          locations: [0, 0.45, 1])!
    let p = CGPoint(x: x, y: y)
    g.drawRadialGradient(grad, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
}
let m = S / 2
blob(m - 110, m + 80, 310, (1, 0.62, 0.2))
blob(m + 120, m + 40, 310, (1, 0.3, 0.45))
blob(m - 10, m - 120, 310, (0.55, 0.35, 1))
blob(m, m, 130, (1, 1, 1), 0.9)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
