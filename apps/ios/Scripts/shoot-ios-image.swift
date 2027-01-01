// Turns the simulator's screenshots into a shot of a stage: the size of the spec mock's shot
// (twice its points), as a JPEG of the same quality. Used by shoot-ios.ts, which compiles it
// with swiftc; Apple's own frameworks only.
//
//   shoot-ios-image <out.jpg> <width> <height> <in.png> [<in.png> ...]
//
// One input fills the picture. Several inputs are laid one under another, each in an equal band,
// scaled to the width and cut at the bottom (the home screen in light and dark for app-icon).

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The JPEG quality of the spec mock's shots (shoot.mjs saves them at 82).
let quality = 0.82

/// Stops with a message.
/// - Parameter message: What went wrong.
/// - Returns: Never.
func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("shoot-ios-image: \(message)\n".utf8))
  exit(1)
}

/// Reads a picture.
/// - Parameter path: The file.
/// - Returns: The picture.
func load(_ path: String) -> CGImage {
  // XCTest stores the book screen of the Duo unturned, with its turn in the metadata.
  let options: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: 10_000,
  ]
  guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
    let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  else { fail("cannot read \(path)") }
  return image
}

let arguments = CommandLine.arguments
guard arguments.count >= 5, let width = Int(arguments[2]), let height = Int(arguments[3]) else {
  fail("usage: shoot-ios-image <out.jpg> <width> <height> <in.png> [<in.png> ...]")
}
let inputs = arguments[4...].map(load)
guard let space = CGColorSpace(name: CGColorSpace.sRGB),
  let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
else { fail("cannot make a picture of \(width)×\(height)") }
context.interpolationQuality = .high
let band = CGFloat(height) / CGFloat(inputs.count)
for (index, image) in inputs.enumerated() {
  let scale = CGFloat(width) / CGFloat(image.width)
  let drawn = CGFloat(image.height) * scale
  if inputs.count == 1, abs(drawn - CGFloat(height)) > 2 {
    fail("the screenshot (\(image.width)×\(image.height)) is not the shape of \(width)×\(height)")
  }
  // Core Graphics counts from the bottom: the band's top is at height − index × band.
  let top = CGFloat(height) - CGFloat(index) * band
  context.saveGState()
  context.clip(to: CGRect(x: 0, y: top - band, width: CGFloat(width), height: band))
  context.draw(image, in: CGRect(x: 0, y: top - drawn, width: CGFloat(width), height: drawn))
  context.restoreGState()
}
guard let picture = context.makeImage(),
  let destination = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: arguments[1]) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
else { fail("cannot write \(arguments[1])") }
CGImageDestinationAddImage(
  destination, picture, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
guard CGImageDestinationFinalize(destination) else { fail("cannot write \(arguments[1])") }
