import Foundation
import AppKit
import CoreGraphics

let size = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: size * 4, space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ value: CGFloat) -> CGColor { CGColor(gray: value, alpha: 1) }
context.setFillColor(color(0.10))
context.fill(CGRect(x: 0, y: 0, width: size, height: size))
context.setStrokeColor(color(0.95))
context.setLineWidth(42)
context.setLineJoin(.round)
context.setLineCap(.round)
// Conversation outline, with a small tail; export arrow points downward.
let bubble = CGMutablePath()
bubble.move(to: CGPoint(x: 270, y: 778))
bubble.addLine(to: CGPoint(x: 714, y: 778))
bubble.addQuadCurve(to: CGPoint(x: 778, y: 714), control: CGPoint(x: 778, y: 778))
bubble.addLine(to: CGPoint(x: 778, y: 525))
bubble.addQuadCurve(to: CGPoint(x: 714, y: 461), control: CGPoint(x: 778, y: 461))
bubble.addLine(to: CGPoint(x: 390, y: 461))
bubble.addLine(to: CGPoint(x: 260, y: 374))
bubble.addLine(to: CGPoint(x: 278, y: 461))
bubble.addQuadCurve(to: CGPoint(x: 224, y: 525), control: CGPoint(x: 224, y: 461))
bubble.addLine(to: CGPoint(x: 224, y: 714))
bubble.addQuadCurve(to: CGPoint(x: 270, y: 778), control: CGPoint(x: 224, y: 778))
bubble.closeSubpath()
context.addPath(bubble); context.strokePath()
context.move(to: CGPoint(x: 350, y: 669)); context.addLine(to: CGPoint(x: 653, y: 669)); context.strokePath()
context.move(to: CGPoint(x: 350, y: 575)); context.addLine(to: CGPoint(x: 560, y: 575)); context.strokePath()
context.setLineWidth(48)
context.move(to: CGPoint(x: 600, y: 420)); context.addLine(to: CGPoint(x: 600, y: 245)); context.strokePath()
context.move(to: CGPoint(x: 512, y: 327)); context.addLine(to: CGPoint(x: 600, y: 239)); context.addLine(to: CGPoint(x: 688, y: 327)); context.strokePath()
let image = context.makeImage()!
let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
let folder = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try png.write(to: folder.appendingPathComponent("AppIcon.png"))
