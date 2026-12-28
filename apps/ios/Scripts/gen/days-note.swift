import CoreGraphics
import CoreText
import Foundation

// The input font stays outside the app. The output contains only the two lines of copy.
let fontURL = URL(fileURLWithPath: CommandLine.arguments[1])
guard let provider = CGDataProvider(url: fontURL as CFURL),
  let font = CGFont(provider), font.postScriptName as String? == "KleeOne-Regular"
else { fatalError("Pass the Klee One Regular font") }
let copy = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
let lines = copy.split(separator: "\n")
precondition(lines.count == 2)
let size: CGFloat = 16
let leading: CGFloat = 25
let ctFont = CTFontCreateWithGraphicsFont(font, size, nil, nil)
let shaped = lines.map { line in
  CTLineCreateWithAttributedString(
    NSAttributedString(
      string: String(line),
      attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]))
}
let width = ceil(shaped.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0) + 2
let height = 2 * leading

func number(_ value: CGFloat) -> String {
  String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
}

var outline = ""
for (index, line) in shaped.enumerated() {
  let runs = CTLineGetGlyphRuns(line) as! [CTRun]
  for run in runs {
    let count = CTRunGetGlyphCount(run)
    var glyphs = [CGGlyph](repeating: 0, count: count)
    var positions = [CGPoint](repeating: .zero, count: count)
    CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
    CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
    for (glyph, position) in zip(glyphs, positions) {
      guard glyph != 0, let shape = CTFontCreatePathForGlyph(ctFont, glyph, nil) else {
        fatalError("The note contains a character outside Klee One")
      }
      shape.applyWithBlock { pointer in
        let part = pointer.pointee
        func point(_ point: CGPoint) -> String {
          let x = 1 + position.x + point.x
          let y = CGFloat(index) * leading + 19 - position.y - point.y
          return "\(number(x)) \(number(y))"
        }
        switch part.type {
        case .moveToPoint: outline += "M\(point(part.points[0]))"
        case .addLineToPoint: outline += "L\(point(part.points[0]))"
        case .addQuadCurveToPoint:
          outline += "Q\(point(part.points[0])) \(point(part.points[1]))"
        case .addCurveToPoint:
          outline += "C\(point(part.points[0])) \(point(part.points[1])) \(point(part.points[2]))"
        case .closeSubpath: outline += "Z"
        @unknown default: fatalError("Unsupported path command")
        }
      }
    }
  }
}

print("""
<svg xmlns="http://www.w3.org/2000/svg" width="\(number(width))" height="\(number(height))" viewBox="0 0 \(number(width)) \(number(height))">
  <desc>\(copy.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))</desc>
  <path d="\(outline)" />
</svg>
""")
