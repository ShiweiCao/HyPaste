import AppKit

let folder = URL(fileURLWithPath: ".build/QingTie.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = size * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let c = ctx.cgContext
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let background = NSBezierPath(
      roundedRect: NSRect(x: 98, y: 98, width: 828, height: 828), xRadius: 192, yRadius: 192)
    c.saveGState()
    c.setShadow(
      offset: CGSize(width: 0, height: -10), blur: 25,
      color: NSColor.black.withAlphaComponent(0.22).cgColor)
    NSColor.systemBlue.setFill()
    background.fill()
    c.restoreGState()
    let gradient = NSGradient(
      starting: NSColor(srgbRed: 0.44, green: 0.59, blue: 1, alpha: 1),
      ending: NSColor(srgbRed: 0.19, green: 0.24, blue: 0.84, alpha: 1))!
    gradient.draw(in: background, angle: -55)
    c.saveGState()
    c.translateBy(x: 426, y: 565)
    c.rotate(by: 0.24)
    NSColor.white.withAlphaComponent(0.58).setFill()
    NSBezierPath(
      roundedRect: NSRect(x: -177, y: -205, width: 354, height: 410), xRadius: 80, yRadius: 80
    ).fill()
    c.restoreGState()
    c.setShadow(
      offset: CGSize(width: 0, height: -15), blur: 26,
      color: NSColor.systemIndigo.withAlphaComponent(0.35).cgColor)
    NSColor.white.setFill()
    NSBezierPath(
      roundedRect: NSRect(x: 416, y: 250, width: 366, height: 432), xRadius: 87, yRadius: 87
    ).fill()
    c.setShadow(offset: .zero, blur: 0, color: nil)
    NSColor(srgbRed: 0.3, green: 0.38, blue: 0.94, alpha: 1).setFill()
    for (y, w) in [(513, 218), (408, 146)] {
      NSBezierPath(
        roundedRect: NSRect(x: 492, y: y, width: w, height: 44), xRadius: 22, yRadius: 22
      ).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 1 ? "" : "@2x"
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
  }
}
