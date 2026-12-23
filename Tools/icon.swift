import CoreGraphics
import Foundation
import ImageIO

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ n: Int, _ a: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: rgb,
    components: [CGFloat(n >> 16) / 255, CGFloat(n >> 8 & 255) / 255, CGFloat(n & 255) / 255, a])!
}
for size in [16, 32, 64, 128, 256, 512, 1024] {
  let c = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let k = CGFloat(size) / 1024
  c.translateBy(x: 0, y: CGFloat(size))
  c.scaleBy(x: k, y: -k)
  func draw(
    _ path: CGPath, _ colors: [Int], _ top: CGFloat, _ bottom: CGFloat, _ edge: CGFloat,
    _ shadow: CGFloat
  ) {
    c.saveGState()
    c.setShadow(
      offset: CGSize(width: 0, height: -shadow * k), blur: shadow * k * 1.6,
      color: color(0x00103e, 0.48))
    c.addPath(path)
    c.setFillColor(color(colors[0]))
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(path)
    c.clip()
    let g = CGGradient(
      colorsSpace: rgb, colors: colors.map { color($0) } as CFArray, locations: nil)!
    c.drawLinearGradient(
      g, start: CGPoint(x: 477, y: top), end: CGPoint(x: 547, y: bottom),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.addPath(path)
    c.setStrokeColor(color(0xffffff, 0.54))
    c.setLineWidth(edge)
    c.strokePath()
    c.restoreGState()
  }
  let bg = CGPath(
    roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 192,
    cornerHeight: 192, transform: nil)
  draw(bg, [0x52ddff, 0x147aff, 0x2433c5, 0x151262], 100, 924, 9, 17)
  func layer(_ y: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 246, y: y - 33))
    p.addLine(to: CGPoint(x: 471, y: y - 139))
    p.addQuadCurve(to: CGPoint(x: 553, y: y - 139), control: CGPoint(x: 512, y: y - 158))
    p.addLine(to: CGPoint(x: 778, y: y - 33))
    p.addQuadCurve(to: CGPoint(x: 778, y: y + 33), control: CGPoint(x: 843, y: y))
    p.addLine(to: CGPoint(x: 553, y: y + 139))
    p.addQuadCurve(to: CGPoint(x: 471, y: y + 139), control: CGPoint(x: 512, y: y + 158))
    p.addLine(to: CGPoint(x: 246, y: y + 33))
    p.addQuadCurve(to: CGPoint(x: 246, y: y - 33), control: CGPoint(x: 181, y: y))
    p.closeSubpath()
    return p
  }
  draw(layer(674), [0x3342ce, 0xa0a1ff], 555, 832, 9, 19)
  draw(layer(579), [0x005bea, 0x32eaff], 428, 728, 9, 18)
  draw(layer(484), [0x0349bc, 0x46baff], 336, 632, 9, 15)
  let arrow = CGMutablePath()
  arrow.move(to: CGPoint(x: 470, y: 254))
  arrow.addCurve(
    to: CGPoint(x: 554, y: 254), control1: CGPoint(x: 470, y: 198),
    control2: CGPoint(x: 554, y: 198))
  arrow.addLine(to: CGPoint(x: 554, y: 411))
  arrow.addLine(to: CGPoint(x: 609, y: 356))
  arrow.addCurve(
    to: CGPoint(x: 669, y: 416), control1: CGPoint(x: 649, y: 316),
    control2: CGPoint(x: 709, y: 376))
  arrow.addLine(to: CGPoint(x: 542, y: 543))
  arrow.addQuadCurve(to: CGPoint(x: 482, y: 543), control: CGPoint(x: 512, y: 573))
  arrow.addLine(to: CGPoint(x: 355, y: 416))
  arrow.addCurve(
    to: CGPoint(x: 415, y: 356), control1: CGPoint(x: 315, y: 376),
    control2: CGPoint(x: 375, y: 316))
  arrow.addLine(to: CGPoint(x: 470, y: 411))
  arrow.closeSubpath()
  draw(arrow, [0xffffff, 0xe0faff], 210, 556, 6, 13)
  for factor in [1, 2] where [16, 32, 128, 256, 512].contains(size / factor) {
    let name =
      "Runtime.iconset/icon_\(size/factor)x\(size/factor)" + (factor == 2 ? "@2x" : "") + ".png"
    let d = CGImageDestinationCreateWithURL(
      URL(fileURLWithPath: name) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil)
    CGImageDestinationFinalize(d)
  }
}
