import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct FilmError: LocalizedError {
  let errorDescription: String?

  init(_ message: String) {
    errorDescription = message
  }
}

final class FilmSource {
  private let reader: AVAssetReader
  private let output: AVAssetReaderTrackOutput
  private let transform: CGAffineTransform
  private let start: CMTime
  private let duration: Double
  private var current: CMSampleBuffer?
  private var next: CMSampleBuffer?

  init(_ url: URL) async throws {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw FilmError("No video track in \(url.lastPathComponent)")
    }
    transform = try await track.load(.preferredTransform)
    let range = try await track.load(.timeRange)
    start = range.start
    duration = range.duration.seconds
    reader = try AVAssetReader(asset: asset)
    output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? FilmError("Cannot read \(url)") }
    next = output.copyNextSampleBuffer()
  }

  func image(at time: Double) throws -> CIImage {
    guard time >= 0, time < duration else {
      throw FilmError("Source video must include \(time) s (duration: \(duration) s)")
    }
    let target = start + CMTime(seconds: time, preferredTimescale: 600_000)
    while let sample = next, sample.presentationTimeStamp <= target {
      current = sample
      next = output.copyNextSampleBuffer()
    }
    if reader.status == .failed, let error = reader.error { throw error }
    guard let buffer = (current ?? next)?.imageBuffer else {
      throw FilmError("Missing source frame at \(time) s")
    }
    // A browser shows the values of an SDR film as sRGB, whatever transfer the file names.
    return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: FilmRaster.sRGB])
      .transformed(by: transform)
  }
}

struct FilmRaster {
  let size: CGSize
  static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  let colorSpace = Self.sRGB
  /// Works on sRGB values as they are, as the CSS filters of the mock do (`FilmGrade`).
  let context: CIContext

  init(size: CGSize) {
    self.size = size
    context = CIContext(options: [.workingColorSpace: colorSpace])
  }

  var bounds: CGRect { CGRect(origin: .zero, size: size) }

  func crop(_ image: CIImage, focus: CGPoint) -> CIImage {
    let source = image.extent
    let scale = max(size.width / source.width, size.height / source.height)
    let width = size.width / scale
    let height = size.height / scale
    let rect = CGRect(
      x: source.minX + focus.x * (source.width - width),
      y: source.minY + (1 - focus.y) * (source.height - height),
      width: width, height: height)
    return image.cropped(to: rect)
      .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
      .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
  }

  func writeStill(_ image: CIImage, to url: URL) throws {
    guard
      let picture = context.createCGImage(
        image, from: bounds, format: .RGBA8, colorSpace: colorSpace),
      let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.heic.identifier as CFString, 1, nil)
    else { throw FilmError("Cannot create HEIC") }
    CGImageDestinationAddImage(
      destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw FilmError("Cannot write HEIC") }
  }
}

final class FilmWriter {
  private let writer: AVAssetWriter
  private let input: AVAssetWriterInput
  let adaptor: AVAssetWriterInputPixelBufferAdaptor?

  init(url: URL, codec: AVVideoCodecType, raster: FilmRaster, fps: Int32) throws {
    writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: codec,
        AVVideoWidthKey: Int(raster.size.width),
        AVVideoHeightKey: Int(raster.size.height),
        // Named, so that a player gives back the values that were graded.
        AVVideoColorPropertiesKey: [
          AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
          AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
          AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: 3_000_000,
          AVVideoExpectedSourceFrameRateKey: fps,
          AVVideoAllowFrameReorderingKey: false,
        ],
      ])
    input.mediaTimeScale = fps
    adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(raster.size.width),
        kCVPixelBufferHeightKey as String: Int(raster.size.height),
      ])
  }

  init(url: URL, format: CMFormatDescription) throws {
    writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
    input.mediaTimeScale = WelcomeFilmMedia.fps
    adaptor = nil
  }

  func start() throws {
    writer.shouldOptimizeForNetworkUse = true
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? FilmError("Cannot start writing") }
    writer.startSession(atSourceTime: .zero)
  }

  func append(_ image: CIImage, at time: CMTime, raster: FilmRaster) async throws {
    try await waitForInput()
    guard let adaptor, let pool = adaptor.pixelBufferPool else {
      throw FilmError("Missing encoder pixel buffer pool")
    }
    var buffer: CVPixelBuffer?
    let result = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    guard result == kCVReturnSuccess, let buffer else {
      throw FilmError("Cannot allocate frame: \(result)")
    }
    raster.context.render(image, to: buffer, bounds: raster.bounds, colorSpace: raster.colorSpace)
    CVBufferSetAttachment(
      buffer, kCVImageBufferCGColorSpaceKey, raster.colorSpace, .shouldPropagate)
    guard adaptor.append(buffer, withPresentationTime: time) else {
      throw writer.error ?? FilmError("Cannot encode frame")
    }
  }

  func append(_ sample: CMSampleBuffer, offset: CMTime) async throws {
    try await waitForInput()
    let timing = CMSampleTimingInfo(
      duration: CMTime(value: 1, timescale: WelcomeFilmMedia.fps),
      presentationTimeStamp: sample.presentationTimeStamp + offset,
      decodeTimeStamp: sample.decodeTimeStamp.isValid ? sample.decodeTimeStamp + offset : .invalid)
    let shifted = try CMSampleBuffer(copying: sample, withNewTiming: [timing])
    guard input.append(shifted) else { throw writer.error ?? FilmError("Cannot mux frame") }
  }

  private func waitForInput() async throws {
    while !input.isReadyForMoreMediaData {
      guard writer.status == .writing else { throw writer.error ?? FilmError("Writer stopped") }
      try await Task.sleep(for: .milliseconds(2))
    }
  }

  func finish(at time: CMTime) async throws {
    writer.endSession(atSourceTime: time)
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw writer.error ?? FilmError("Cannot finish movie")
    }
  }
}
