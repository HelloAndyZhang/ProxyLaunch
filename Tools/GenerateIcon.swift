import AppKit

let sizes = [16, 32, 128, 256, 512]
for s in sizes {
  for scale in [1, 2] {
    let n = s * scale
    let bmp = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bmp)!
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let bg = NSBezierPath(
      roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848), xRadius: 196, yRadius: 196)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -19)
    shadow.shadowBlurRadius = CGFloat(n) * 0.032
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    shadow.set()
    NSColor.black.setFill()
    bg.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [
      NSColor(srgbRed: 0.035, green: 0.13, blue: 0.33, alpha: 1),
      NSColor(srgbRed: 0.065, green: 0.35, blue: 0.76, alpha: 1),
      NSColor(srgbRed: 0.07, green: 0.68, blue: 0.83, alpha: 1),
    ])!.draw(in: bg, angle: 55)
    NSColor.white.withAlphaComponent(0.23).setStroke()
    bg.lineWidth = 5
    bg.stroke()
    let mint = NSColor(srgbRed: 0.45, green: 1, blue: 0.88, alpha: 1)
    func stroke(_ path: NSBezierPath, _ color: NSColor, _ width: CGFloat) {
      path.lineJoinStyle = .round
      path.lineCapStyle = .round
      path.lineWidth = width
      color.setStroke()
      path.stroke()
    }
    let fork = NSBezierPath()
    fork.move(to: .init(x: 272, y: 347))
    fork.line(to: .init(x: 362, y: 347))
    fork.curve(
      to: .init(x: 662, y: 677), controlPoint1: .init(x: 542, y: 347),
      controlPoint2: .init(x: 489, y: 677))
    fork.line(to: .init(x: 733, y: 677))
    stroke(fork, mint, 70)
    let arrow = NSBezierPath()
    arrow.move(to: .init(x: 663, y: 783))
    arrow.line(to: .init(x: 768, y: 677))
    arrow.line(to: .init(x: 663, y: 571))
    stroke(arrow, mint, 70)
    let slash = NSBezierPath()
    slash.move(to: .init(x: 248, y: 667))
    slash.line(to: .init(x: 335, y: 667))
    slash.curve(
      to: .init(x: 437, y: 621), controlPoint1: .init(x: 378, y: 667),
      controlPoint2: .init(x: 415, y: 646))
    slash.move(to: .init(x: 586, y: 403))
    slash.curve(
      to: .init(x: 696, y: 347), controlPoint1: .init(x: 615, y: 365),
      controlPoint2: .init(x: 648, y: 347))
    slash.line(to: .init(x: 740, y: 347))
    stroke(slash, .white, 68)
    for (x, y, color) in [(258, 347, mint), (753, 347, NSColor.white)] {
      color.setFill()
      NSBezierPath(ovalIn: NSRect(x: x - 60, y: y - 60, width: 120, height: 120)).fill()
    }
    ctx.flushGraphics()
    let suffix = scale == 2 ? "@2x" : ""
    try bmp.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(
        "icon_\(s)x\(s)\(suffix).png"))
  }
}
