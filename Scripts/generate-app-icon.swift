import Foundation
import AppKit
import CoreGraphics
import ImageIO

// Use the approved AI-and-dialogue artwork, not a second drawn symbol.
// The artwork is kept outside the app target, so only the compiled icon ships.
let size = 1024
let source = URL(fileURLWithPath: "Design/AppIcon.png")
guard let decoder = CGImageSourceCreateWithURL(source as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(decoder, 0, nil),
      image.width == size, image.height == size,
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                              bytesPerRow: size * 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { fatalError("Unable to load approved app icon") }

let rect = CGRect(x: 0, y: 0, width: size, height: size)
context.setFillColor(CGColor(gray: 0, alpha: 1))
context.fill(rect)
context.interpolationQuality = .high
context.draw(image, in: rect)
guard let output = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: output).representation(using: .png, properties: [:])
else { fatalError("Unable to encode app icon") }
let folder = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try png.write(to: folder.appendingPathComponent("AppIcon.png"), options: .atomic)
