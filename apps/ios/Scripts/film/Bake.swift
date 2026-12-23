import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum Bake {
  static func main() async {
    do {
      let arguments = Array(CommandLine.arguments.dropFirst())
      if arguments.count == 2, arguments[0] == "--self-test" {
        try await FilmFixture.run(in: URL(fileURLWithPath: arguments[1], isDirectory: true))
      } else {
        guard (3...4).contains(arguments.count) else {
          throw FilmError(
            "usage: film:ios -- <toast video> <tea video> <soup video> [<empty table image>]")
        }
        let inputs = arguments.map { URL(fileURLWithPath: $0) }
        try await run(
          videos: Array(inputs.prefix(3)), table: inputs.dropFirst(3).first,
          output: iosRoot.appending(path: "Film")
        )
      }
    } catch {
      FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
      exit(1)
    }
  }

  static let iosRoot = URL(
    fileURLWithPath: ProcessInfo.processInfo.environment["HONOME_FILM_IOS_ROOT"] ?? "apps/ios",
    isDirectory: true)

  private static let raster = FilmRaster(
    size: CGSize(width: WelcomeFilmMedia.width, height: WelcomeFilmMedia.height))

  /// Without a table image, the table is the last film before its bowl is set down.
  static func run(videos: [URL], table: URL?, output: URL) async throws {
    let files = FileManager.default
    let stage = try files.url(
      for: .itemReplacementDirectory, in: .userDomainMask,
      appropriateFor: output.deletingLastPathComponent(), create: true)
    defer { try? files.removeItem(at: stage) }
    var parts: [URL] = []
    for segment in WelcomeFilmMedia.segments {
      let clip = stage.appending(path: "part-\(segment.card).mp4")
      try await encode(segment, source: videos[segment.card], clip: clip, folder: stage)
      parts.append(clip)
    }
    let last = WelcomeFilm.moments.count - 1
    let picture = try await tablePicture(table, film: videos[last])
    try raster.writeStill(prepared(picture, card: last), to: stillURL(stage, WelcomeFilm.tableCard))
    try await join(parts, to: movieURL(stage))
    for part in parts { try files.removeItem(at: part) }
    try await verifyMovie(movieURL(stage))
    for card in 0...WelcomeFilm.tableCard {
      try verifyStill(stillURL(stage, card))
    }
    try verifyStill(startURL(stage))
    if files.fileExists(atPath: output.path) {
      _ = try files.replaceItemAt(output, withItemAt: stage)
    } else {
      try files.moveItem(at: stage, to: output)
    }
    print("Wrote and verified \(output.lastPathComponent)/")
  }

  private static func tablePicture(_ image: URL?, film: URL) async throws -> CIImage {
    guard let image else {
      return try await FilmSource(film).image(at: WelcomeFilm.quietTable.at)
    }
    guard let picture = CIImage(contentsOf: image, options: [.applyOrientationProperty: true])
    else { throw FilmError("Cannot read table image: \(image.lastPathComponent)") }
    return picture
  }

  private static func encode(
    _ segment: WelcomeFilmMedia.Segment, source: URL, clip: URL, folder: URL
  ) async throws {
    let video = try await FilmSource(source)
    let writer = try FilmWriter(url: clip, codec: .hevc, raster: raster, fps: WelcomeFilmMedia.fps)
    let moment = WelcomeFilm.moments[segment.card].moment
    var stillWritten = false
    try writer.start()
    for frame in 0..<segment.frames {
      let time = segment.source(at: frame)
      if !stillWritten, time >= moment {
        let still = try video.image(at: moment)
        try raster.writeStill(
          prepared(still, card: segment.card), to: stillURL(folder, segment.card))
        stillWritten = true
      }
      let image = prepared(try video.image(at: time), card: segment.card)
      if segment.firstFrame + frame == 0 { try raster.writeStill(image, to: startURL(folder)) }
      try await writer.append(image, at: pts(frame), raster: raster)
    }
    guard stillWritten else { throw FilmError("Record moment is outside its segment") }
    try await writer.finish(at: pts(segment.frames))
  }

  private static func prepared(_ image: CIImage, card: Int) -> CIImage {
    FilmGrade.apply(raster.crop(image, focus: WelcomeFilmMedia.focus[card]), card: card)
  }

  private static func pts(_ frame: Int) -> CMTime {
    CMTime(value: Int64(frame), timescale: WelcomeFilmMedia.fps)
  }

  static func movieURL(_ folder: URL) -> URL {
    folder.appending(path: WelcomeFilmMedia.movie + ".mp4")
  }

  static func startURL(_ folder: URL) -> URL {
    folder.appending(path: WelcomeFilmMedia.start + ".heic")
  }

  static func stillURL(_ folder: URL, _ card: Int) -> URL {
    folder.appending(path: WelcomeFilmMedia.still(card) + ".heic")
  }

  /// Concatenate compressed samples. Opening an encoder per segment guarantees an independent head.
  private static func join(_ parts: [URL], to url: URL) async throws {
    let first = AVURLAsset(url: parts[0])
    guard let track = try await first.loadTracks(withMediaType: .video).first,
      let format = try await track.load(.formatDescriptions).first
    else { throw FilmError("Cannot read encoded format") }
    let writer = try FilmWriter(url: url, format: format)
    try writer.start()
    var end = 0
    for (segment, part) in zip(WelcomeFilmMedia.segments, parts) {
      let asset = AVURLAsset(url: part)
      guard let track = try await asset.loadTracks(withMediaType: .video).first,
        let partFormat = try await track.load(.formatDescriptions).first,
        CMFormatDescriptionEqual(format, otherFormatDescription: partFormat)
      else { throw FilmError("Incompatible encoded segments") }
      let reader = try AVAssetReader(asset: asset)
      let compressed = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
      reader.add(compressed)
      guard reader.startReading() else { throw reader.error ?? FilmError("Cannot open segment") }
      while let sample = compressed.copyNextSampleBuffer() {
        guard sample.numSamples > 0 else { continue }
        try await writer.append(sample, offset: pts(segment.firstFrame))
      }
      guard reader.status == .completed else {
        throw reader.error ?? FilmError("Cannot read segment")
      }
      end = segment.firstFrame + segment.frames
    }
    try await writer.finish(at: pts(end))
  }

  static func verifyMovie(_ url: URL) async throws {
    let movie = AVURLAsset(url: url)
    let tracks = try await movie.load(.tracks)
    guard tracks.count == 1, let video = tracks.first, video.mediaType == .video,
      let format = try await video.load(.formatDescriptions).first,
      CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC
    else { throw FilmError("Movie must have just one HEVC video track") }
    let metadata = try await movie.load(.metadata) + video.load(.metadata)
    guard metadata.isEmpty else {
      throw FilmError("Unexpected metadata in movie: \(metadata.map(\.identifier))")
    }
    let reader = try AVAssetReader(asset: movie)
    let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? FilmError("Cannot verify movie") }
    let segments = WelcomeFilmMedia.segments
    let heads = Set(segments.map(\.firstFrame))
    var frame = 0
    while let sample = output.copyNextSampleBuffer() {
      guard sample.numSamples > 0 else { continue }
      guard sample.presentationTimeStamp == pts(frame), sample.duration == pts(1) else {
        throw FilmError(
          "Unexpected timestamp on movie frame \(frame): \(sample.presentationTimeStamp.seconds)"
        )
      }
      if heads.contains(frame) {
        let attachments =
          CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
          as? [[CFString: Any]]
        guard attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true else {
          throw FilmError("Movie frame \(frame) is not a keyframe")
        }
      }
      frame += 1
    }
    guard reader.status == .completed, frame == segments.reduce(0, { $0 + $1.frames }),
      try await movie.load(.duration) == pts(frame)
    else {
      throw reader.error ?? FilmError("Movie ended before all frames were verified")
    }
  }

  static func verifyStill(_ url: URL) throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetType(source) == UTType.heic.identifier as CFString,
      CGImageSourceGetCount(source) == 1,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
    else { throw FilmError("Cannot read written HEIC: \(url.lastPathComponent)") }
    // ImageIO synthesizes these technical fields, even when it writes a fresh CGImage.
    let allowed = Set(
      [
        kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyDepth,
        kCGImagePropertyColorModel, kCGImagePropertyProfileName, kCGImagePropertyHasAlpha,
        kCGImagePropertyOrientation, kCGImagePropertyTIFFDictionary,
      ].map { $0 as String } + ["Headroom", "PrimaryImage"])
    let tiffFields: Set<String> = ["Orientation", "TileWidth", "TileLength"]
    let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
    let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
    let tags = metadata.flatMap { CGImageMetadataCopyTags($0) } as? [CGImageMetadataTag] ?? []
    let extraTags = tags.filter { tag in
      CGImageMetadataTagCopyNamespace(tag) as String? != "http://ns.adobe.com/tiff/1.0/"
        || !tiffFields.contains(CGImageMetadataTagCopyName(tag) as String? ?? "")
    }
    let unexpected = Set(properties.keys).subtracting(allowed)
      .union(Set(tiff.keys).subtracting(tiffFields))
    guard unexpected.isEmpty, extraTags.isEmpty else {
      throw FilmError("Unexpected metadata in \(url.lastPathComponent): \(unexpected.sorted())")
    }
  }
}
