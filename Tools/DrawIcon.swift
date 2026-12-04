import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
    CGColor(red: red, green: green, blue: blue, alpha: 1)
}

for size in [16, 32, 64, 128, 256, 512, 1024] {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.scaleBy(x: Double(size) / 1024, y: Double(size) / 1024)
    let tile = CGPath(
        roundedRect: CGRect(x: 42, y: 42, width: 940, height: 940),
        cornerWidth: 220, cornerHeight: 220, transform: nil
    )

    context.addPath(tile)
    context.clip()
    let background = CGGradient(
        colorsSpace: space, colors: [color(0.095, 0.11, 0.25), color(0.30, 0.23, 0.54)] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        background, start: CGPoint(x: 140, y: 90), end: CGPoint(x: 927, y: 965),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    context.saveGState()
    context.translateBy(x: 512, y: 502)
    context.rotate(by: CGFloat.pi / 12)
    let bounds = CGRect(x: -334, y: -171, width: 668, height: 342)
    let capsule = CGPath(roundedRect: bounds, cornerWidth: 171, cornerHeight: 171, transform: nil)
    context.setShadow(offset: CGSize(width: 0, height: -30), blur: 55, color: CGColor(gray: 0, alpha: 0.40))
    context.setFillColor(color(0.78, 0.72, 0.99))
    context.addPath(capsule)
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.addPath(capsule)
    context.clip()
    context.setFillColor(color(0.53, 0.42, 0.87))
    context.fill(CGRect(x: 25, y: -171, width: 309, height: 342))

    // 左側に閉じたまぶたを描く。
    context.setStrokeColor(color(0.21, 0.14, 0.38))
    context.setLineCap(.round)
    context.setLineWidth(27)
    context.move(to: CGPoint(x: -242, y: 25))
    context.addQuadCurve(to: CGPoint(x: -34, y: 25), control: CGPoint(x: -138, y: -80))
    context.strokePath()
    context.setLineWidth(19)
    context.move(to: CGPoint(x: -138, y: -28))
    context.addLine(to: CGPoint(x: -138, y: -61))
    context.strokePath()
    context.restoreGState()

    let file = folder.appending(path: "icon-\(size).png")
    let imageFile = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(imageFile, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(imageFile) else { exit(1) }
}
