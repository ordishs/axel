import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let navy = NSColor(srgbRed: 0.07, green: 0.10, blue: 0.22, alpha: 1)
let indigo = NSColor(srgbRed: 0.20, green: 0.24, blue: 0.52, alpha: 1)
let amber = NSColor(srgbRed: 0.98, green: 0.72, blue: 0.26, alpha: 1)
let paper = NSColor(srgbRed: 0.96, green: 0.95, blue: 0.92, alpha: 1)

func draw(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!

    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
    let shadow = NSShadow()

    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 22
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    navy.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(starting: indigo, ending: navy)?.draw(in: tile, angle: -90)

    let body = CGRect(x: tile.midX - 232, y: tile.midY - 300, width: 464, height: 384)
    let shackle = NSBezierPath()

    shackle.move(to: CGPoint(x: body.minX + 93, y: body.maxY - 20))
    shackle.line(to: CGPoint(x: body.minX + 93, y: body.maxY + 98))
    shackle.appendArc(withCenter: CGPoint(x: body.midX, y: body.maxY + 98), radius: 139, startAngle: 180, endAngle: 0, clockwise: true)
    shackle.line(to: CGPoint(x: body.maxX - 93, y: body.maxY - 20))
    shackle.lineWidth = 64
    shackle.lineCapStyle = .round
    amber.setStroke()
    shackle.stroke()
    paper.setFill()
    NSBezierPath(roundedRect: body, xRadius: 78, yRadius: 78).fill()

    let base = NSFont.systemFont(ofSize: 340, weight: .heavy)
    let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: 340) ?? base
    let letter = NSAttributedString(string: "A", attributes: [.font: font, .foregroundColor: navy])
    let bounds = letter.size()

    letter.draw(at: CGPoint(x: body.midX - bounds.width / 2, y: body.midY - bounds.height / 2 + 4))
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"

    try draw(pixels: points * scale).write(to: output.appendingPathComponent(name))
}
