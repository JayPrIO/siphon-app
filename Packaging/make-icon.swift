// Draws the app icon. Run: swift Packaging/make-icon.swift <output.iconset>
import AppKit

func draw(_ size: CGFloat) -> NSBitmapImageRep {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = graphics
    let context = graphics.cgContext
    context.scaleBy(x: size / 1024, y: size / 1024)
    let space = CGColorSpaceCreateDeviceRGB()
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }

    // Tile
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0, 0, 0, 0.3))
    context.addPath(tile); context.setFillColor(color(0.05, 0.3, 0.36)); context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(tile); context.clip()
    context.drawLinearGradient(CGGradient(colorsSpace: space, colors: [color(0.13, 0.62, 0.66), color(0.04, 0.27, 0.36)] as CFArray, locations: [0, 1])!,
                               start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    context.restoreGState()

    // The siphon: a tube that lifts liquid over an edge and lets it drain.
    let tube = CGMutablePath()
    tube.move(to: CGPoint(x: 372, y: 400))
    tube.addLine(to: CGPoint(x: 372, y: 600))
    tube.addArc(center: CGPoint(x: 512, y: 600), radius: 140, startAngle: .pi, endAngle: 0, clockwise: true)
    tube.addLine(to: CGPoint(x: 652, y: 420))
    context.addPath(tube)
    context.setLineWidth(92); context.setLineCap(.round); context.setLineJoin(.round)
    context.setStrokeColor(color(1, 1, 1)); context.strokePath()

    // The drop
    let drop = CGMutablePath()
    drop.move(to: CGPoint(x: 652, y: 356))
    drop.addCurve(to: CGPoint(x: 652, y: 206), control1: CGPoint(x: 720, y: 268), control2: CGPoint(x: 722, y: 206))
    drop.addCurve(to: CGPoint(x: 652, y: 356), control1: CGPoint(x: 582, y: 206), control2: CGPoint(x: 584, y: 268))
    context.addPath(drop); context.setFillColor(color(1, 0.72, 0.25)); context.fillPath()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try draw(CGFloat(points * scale)).representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
    }
}
