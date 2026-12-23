import AVFoundation
import CoreImage
import CoreText
import Foundation
import ImageIO

enum FilmFixture {
  private static let fps: Int32 = 30
  private static let raster = FilmRaster(size: CGSize(width: 360, height: 640))
  private static let names = ["Honey Toast", "Lemon Tea", "Mushroom Soup", "Empty Table"]

  /// The grounds of the fixtures, dark enough to show a grade worked out in linear light.
  private static let colors: [SIMD3<Double>] = [
    SIMD3(0.63, 0.33, 0.10), SIMD3(0.29, 0.45, 0.12), SIMD3(0.47, 0.22, 0.36),
    SIMD3(0.23, 0.20, 0.18),
  ]

  private struct Cases: Decodable {
    struct Case: Decodable {
      struct Input: Decodable {
        let tMs: Double
        let pauseMs: Double?
        let resumeFromMs: Double?
      }
      let name: String
      let input: Input
      let expected: WelcomeFrame
    }
    let cases: [Case]
  }

  static func run(in folder: URL) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let videos = try await fixtures(in: folder)
    let table = Bake.stillURL(folder, WelcomeFilm.tableCard)
    try writeTaggedTable(to: table)
    do {
      try Bake.verifyStill(table)
      throw FilmError("The metadata audit accepted a fixture carrying GPS and a camera model")
    } catch let error as FilmError where error.localizedDescription.hasPrefix("Unexpected metadata")
    {
      print("Verified that HEIC with GPS and a camera model is refused.")
    }
    let output = folder.appending(path: "Film")
    try await Bake.run(videos: videos, table: table, output: output)
    let fixtureURL = Bake.iosRoot.appending(path: "../../packages/design/cases/welcomeFrame.json")
    let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: fixtureURL)).cases
    let movie = AVURLAsset(url: Bake.movieURL(output))
    let generator = AVAssetImageGenerator(asset: movie)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    var verified = 0
    for example in cases {
      let pin = example.input.resumeFromMs.map { WelcomePin(resumingFrom: $0 / 1000) }
      let frame = welcomeFrame(
        example.input.tMs / 1000, pausedAt: (example.input.pauseMs ?? .infinity) / 1000, pin: pin)
      for segment in WelcomeFilmMedia.segments where example.expected.cards[segment.card].a > 0 {
        let card = segment.card
        let seconds = segment.movieTime(for: frame.cards[card].film)
        let sample = Int(floor(seconds * Double(WelcomeFilmMedia.fps) + 1e-6))
        let time = CMTime(value: Int64(sample), timescale: WelcomeFilmMedia.fps)
        let (image, actual) = try await generator.image(at: time)
        let sourceFrame = Int(
          floor(segment.source(at: sample - segment.firstFrame) * Double(fps) + 1e-6))
        let expectedFrame = Int(floor(example.expected.cards[card].film * Double(fps) + 1e-6))
        guard actual == time, abs(sourceFrame - expectedFrame) <= 1 else {
          throw FilmError("\(example.name): frame is outside one source frame of the shared case")
        }
        try check(image, card: card, frame: sourceFrame, name: example.name)
        verified += 1
      }
    }
    for card in 0...WelcomeFilm.tableCard {
      let frame =
        card == WelcomeFilm.tableCard ? 0 : Int(WelcomeFilm.moments[card].moment * Double(fps))
      try check(
        still(at: Bake.stillURL(output, card)), card: card, frame: frame, name: "record still")
    }
    let first = WelcomeFilmMedia.segments[0]
    try check(
      still(at: Bake.startURL(output)), card: first.card,
      frame: Int(floor(first.source(at: 0) * Double(fps) + 1e-6)), name: "start still")
    print("Verified \(verified) video frames across \(cases.count) shared cases, and five stills.")
  }

  private static func still(at url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let still = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw FilmError("Cannot open still") }
    return still
  }

  private static func writeTaggedTable(to url: URL) throws {
    let image = try draw(card: WelcomeFilm.tableCard, frame: 0)
    guard let picture = raster.context.createCGImage(image, from: raster.bounds),
      let destination = CGImageDestinationCreateWithURL(
        url as CFURL, "public.heic" as CFString, 1, nil)
    else { throw FilmError("Cannot create tagged HEIC fixture") }
    let metadata: [CFString: Any] = [
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 12.0, kCGImagePropertyGPSLatitudeRef: "N",
      ],
      kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Fixture camera"],
    ]
    CGImageDestinationAddImage(destination, picture, metadata as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      throw FilmError("Cannot write tagged HEIC fixture")
    }
  }

  private static func fixtures(in folder: URL) async throws -> [URL] {
    var videos: [URL] = []
    let colors = ["toast", "tea", "soup"]
    for (card, name) in colors.enumerated() {
      let url = folder.appending(path: name + ".mp4")
      if FileManager.default.fileExists(atPath: url.path) {
        throw FilmError("Use a new directory for the fixtures")
      }
      let writer = try FilmWriter(url: url, codec: .h264, raster: raster, fps: fps)
      try writer.start()
      let frames = card == 0 ? 9 * Int(fps) : 5 * Int(fps)
      for frame in 0..<frames {
        try await writer.append(
          draw(card: card, frame: frame), at: CMTime(value: Int64(frame), timescale: fps),
          raster: raster)
      }
      try await writer.finish(at: CMTime(value: Int64(frames), timescale: fps))
      videos.append(url)
    }
    return videos
  }

  private static func draw(card: Int, frame: Int) throws -> CIImage {
    guard
      let context = CGContext(
        data: nil, width: Int(raster.size.width), height: Int(raster.size.height),
        bitsPerComponent: 8, bytesPerRow: 0, space: raster.colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw FilmError("Cannot allocate fixture bitmap") }
    let color = colors[card]
    guard
      let background = CGColor(
        colorSpace: raster.colorSpace, components: [color.x, color.y, color.z, 1])
    else { throw FilmError("Cannot draw fixture background") }
    context.setFillColor(background)
    context.fill(raster.bounds)
    context.setFillColor(gray: 1, alpha: 1)
    let text = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: "\(names[card]) • \(frame)",
        attributes: [
          NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(
            "Helvetica-Bold" as CFString, 24, nil),
          NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
    context.textPosition = CGPoint(x: 34, y: 448)
    CTLineDraw(text, context)
    let code = card << 10 | frame
    for bit in 0..<12 {
      context.setFillColor(gray: code & (1 << bit) == 0 ? 0 : 1, alpha: 1)
      context.fill(CGRect(x: 60 + 20 * bit, y: 368, width: 20, height: 32))
    }
    guard let image = context.makeImage() else { throw FilmError("Cannot draw fixture") }
    return CIImage(cgImage: image)
  }

  private static func check(_ image: CGImage, card: Int, frame: Int, name: String) throws {
    let width = image.width
    let height = image.height
    guard
      let bitmap = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: raster.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let data = bitmap.data
    else { throw FilmError("Cannot read fixture bitmap") }
    bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let bytes = data.assumingMemoryBound(to: UInt8.self)
    let y = height * 256 / 640
    var code = 0
    for bit in 0..<12 {
      let x = width * (70 + 20 * bit) / 360
      if bytes[(y * width + x) * 4] > 128 { code |= 1 << bit }
    }
    guard code == card << 10 | frame else {
      throw FilmError(
        "\(name): expected \(names[card]) frame \(frame), read card \(code >> 10) frame \(code & 1023)"
      )
    }
    let ground = (height * 560 / 640 * width + width / 2) * 4
    let grade = min(card, WelcomeFilm.moments.count - 1)
    let expected = FilmGrade.apply(colors[card], card: grade)
    for channel in 0..<3 {
      let read = Double(bytes[ground + channel]) / 255
      guard abs(read - expected[channel]) <= 0.02 else {
        throw FilmError(
          "\(name): \(names[card]) channel \(channel) is \(read), the mock's grade gives \(expected[channel])"
        )
      }
    }
  }
}
