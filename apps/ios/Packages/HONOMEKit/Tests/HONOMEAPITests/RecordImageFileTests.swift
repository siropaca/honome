import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import HONOMEAPI

struct RecordImageFileTests {
  @Test(arguments: [UTType.heic, .jpeg, .png, .gif, .webP])
  func readsStillAndAppliesTheSpecifiedValidation(_ type: UTType) throws {
    let bytes = type == .webP ? Self.singlePixelWebP() : try Self.encoded(type)
    let file = try #require(RecordImageFile(bytes))
    let size = type == .webP ? (1, 1) : (128, 96)
    #expect(file.type == type)
    #expect(file.primaryIndex == 0)
    #expect(file.pixelWidth == size.0 && file.pixelHeight == size.1)
    #expect(file.orientation == 1)
    #expect(file.isReadable(.selectedPhoto))
    #expect(file.isReadable(.camera) == (type == .heic || type == .jpeg))
    #expect(file.needsConversion(byteCount: bytes.count) == (type == .gif || type == .webP))
    #expect(file.needsConversion(byteCount: 100_000_001))
    if file.needsConversion(byteCount: bytes.count) {
      let conversion = try #require(file.converted())
      let converted = try #require(RecordImageFile(conversion.bytes))
      #expect(converted.type == .heic || converted.type == .jpeg)
      #expect(converted.isReadable(.selectedPhoto))
    }
  }

  @Test func usesPrimaryHEIFImageWhenItIsSecond() throws {
    let bytes = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(bytes, UTType.heic.identifier as CFString, 2, nil))
    CGImageDestinationAddImage(destination, try Self.image(width: 64, height: 96), nil)
    CGImageDestinationAddImage(
      destination, try Self.image(width: 128, height: 64),
      [kCGImagePropertyPrimaryImage: true] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))

    let file = try #require(RecordImageFile(bytes as Data))
    #expect(file.primaryIndex == 1)
    #expect(file.pixelWidth == 128 && file.pixelHeight == 64)
    let thumbnail = try #require(file.thumbnail(.longEdge(96)))
    #expect(thumbnail.width == 96 && thumbnail.height == 48)
    #expect(file.isReadable(.selectedPhoto))
    #expect(!file.isReadable(.camera))
    #expect(!file.needsConversion(byteCount: bytes.length))
  }

  @Test(arguments: [1, 6, 8])
  func cropKeepsCameraThumbnailDimensionsAndAppliesOrientation(_ orientation: Int) throws {
    let bytes = try Self.encoded(
      .jpeg, width: 1200, height: 900, properties: [kCGImagePropertyOrientation: orientation])
    let file = try #require(RecordImageFile(bytes))
    let fit = try #require(file.thumbnail(.longEdge(512)))
    let crop = try #require(file.thumbnail(.shortEdge(384, maxLongEdge: 1024)))
    #expect(file.orientation == orientation)
    #expect(file.pixelWidth == 1200 && file.pixelHeight == 900)
    #expect(crop.width == fit.width && crop.height == fit.height)
    #expect(fit.width == (orientation == 1 ? 512 : 384))
    #expect(fit.height == (orientation == 1 ? 384 : 512))
  }

  @Test(arguments: [true, false])
  func cropUsesTheShortEdgeWithinTheLongEdgeCap(_ portrait: Bool) throws {
    let file = try #require(
      RecordImageFile(
        Self.encoded(.png, width: portrait ? 240 : 2400, height: portrait ? 2400 : 240)))
    let crop = try #require(file.thumbnail(.shortEdge(120, maxLongEdge: 900)))
    #expect(max(crop.width, crop.height) == 900)
    #expect(min(crop.width, crop.height) == 90)
    let cropWithinCap = try #require(file.thumbnail(.shortEdge(80, maxLongEdge: 900)))
    #expect(max(cropWithinCap.width, cropWithinCap.height) == 800)
    #expect(min(cropWithinCap.width, cropWithinCap.height) == 80)
    let preview = try #require(file.thumbnail(.longEdge(RecordImageFile.previewLongEdge)))
    #expect(max(preview.width, preview.height) == 512)
  }

  @Test func readsObservationsAndWritesThemWhenConverting() throws {
    let fields: [CFString: Any] = [
      kCGImagePropertyOrientation: 6,
      kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifDateTimeOriginal: "2026:03:14 12:34:56",
        kCGImagePropertyExifOffsetTimeOriginal: "-05:30",
        kCGImagePropertyExifSubsecTimeOriginal: "123456",
      ] as [CFString: Any],
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 12.25,
        kCGImagePropertyGPSLatitudeRef: "S",
        kCGImagePropertyGPSLongitude: 134.5,
        kCGImagePropertyGPSLongitudeRef: "W",
        kCGImagePropertyGPSHPositioningError: 7.5,
        kCGImagePropertyGPSDateStamp: "2026:03:14",
        kCGImagePropertyGPSTimeStamp: "18:04:51",
      ] as [CFString: Any],
    ]
    let source = try #require(RecordImageFile(Self.encoded(.jpeg, properties: fields)))
    let conversion = try #require(source.converted())
    let converted = try #require(RecordImageFile(conversion.bytes))
    #expect(conversion.mediaType == converted.originalMediaType)
    #expect(converted.orientation == 1)
    #expect(converted.pixelWidth == 96 && converted.pixelHeight == 128)
    let utc = ISO8601DateFormatter()
    let expectedSecond = try #require(utc.date(from: "2026-03-14T18:04:56Z"))
    let expectedMeasurement = try #require(utc.date(from: "2026-03-14T18:04:51Z"))
    for metadata in [source.metadata, converted.metadata] {
      #expect(metadata.wallTime == "2026-03-14T12:34:56.123")
      #expect(metadata.wallTimeWithoutFraction == "2026-03-14T12:34:56")
      #expect(metadata.offsetMinutes == -330)
      #expect(metadata.atWholeSecond == expectedSecond)
      let instant = try #require(metadata.at)
      #expect(abs(instant.timeIntervalSince(expectedSecond) - 0.123456) < 0.00001)
      let position = try #require(metadata.position)
      #expect(position.latitude == -12.25 && position.longitude == -134.5)
      #expect(position.accuracyM == 7.5)
      #expect(position.measuredAt == expectedMeasurement)
    }
  }

  @Test func readsFractionalGPSSecondsWhenImageIOSuppliesThem() throws {
    let metadata = RecordImageMetadata(properties: [
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 0.0,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 0.0,
        kCGImagePropertyGPSLongitudeRef: "E",
        kCGImagePropertyGPSDateStamp: "2026:03:14",
        kCGImagePropertyGPSTimeStamp: "18:04:51.75",
      ] as [CFString: Any]
    ])
    let utc = ISO8601DateFormatter()
    let expected = try #require(utc.date(from: "2026-03-14T18:04:51Z"))
    #expect(metadata.position?.measuredAt == expected.addingTimeInterval(0.75))
  }

  @Test func conversionLeavesUnobservedValuesMissing() throws {
    let source = try #require(
      RecordImageFile(
        Self.encoded(
          .jpeg,
          properties: [
            kCGImagePropertyExifDictionary: [
              kCGImagePropertyExifDateTimeOriginal: "2026:03:14 12:34:56"
            ]
          ])))
    let conversion = try #require(source.converted())
    let converted = try #require(RecordImageFile(conversion.bytes))
    #expect(converted.metadata.wallTime == "2026-03-14T12:34:56")
    #expect(converted.metadata.at == nil)
    #expect(converted.metadata.offsetMinutes == nil)
    #expect(converted.metadata.position == nil)
    #expect(source.converted(maxBytes: 1) == nil)
  }

  private static func encoded(
    _ type: UTType, width: Int = 128, height: Int = 96, properties: [CFString: Any] = [:]
  ) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(
      destination, try image(width: width, height: height), properties as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
  }

  private static func image(width: Int, height: Int) throws -> CGImage {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(context.makeImage())
  }

  private static func singlePixelWebP() -> Data {
    // VP8L dimensions 1×1 with no transforms or cache, and one symbol per Huffman tree.
    var payload: [UInt8] = [0x2f, 0, 0, 0, 0]
    var bits = [0, 0, 0]
    for symbol in [0, 0, 0, 255, 0] {
      let wide = symbol > 1
      bits.append(contentsOf: [1, 0, wide ? 1 : 0])
      for bit in 0..<(wide ? 8 : 1) {
        bits.append((symbol >> bit) & 1)
      }
    }
    for (index, bit) in bits.enumerated() {
      if index.isMultiple(of: 8) { payload.append(0) }
      payload[5 + index / 8] |= UInt8(bit) << (index % 8)
    }
    let padding = payload.count % 2
    var bytes = Data("RIFF".utf8)
    bytes.append(contentsOf: [UInt8(12 + payload.count + padding), 0, 0, 0])
    bytes.append(contentsOf: "WEBPVP8L".utf8)
    bytes.append(contentsOf: [UInt8(payload.count), 0, 0, 0])
    bytes.append(contentsOf: payload)
    if padding > 0 { bytes.append(0) }
    return bytes
  }
}
