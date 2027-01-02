import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Accesses the primary still image without decoding its full bitmap.
public struct RecordImageFile {
  public enum ThumbnailSize: Sendable {
    case longEdge(Int)
    case shortEdge(Int, maxLongEdge: Int)
  }

  package enum Validation {
    case camera
    case selectedPhoto
  }

  package enum PreviewValidation {
    case local
    case downloaded
  }

  package struct Conversion {
    package let bytes: Data
    package let mediaType: String
  }

  package static let previewLongEdge = 512
  private static let conversionLongEdgeLimit = 4096
  private static let thumbnailContext = CIContext(options: [.cacheIntermediates: false])
  private static let originalMediaTypes: [UTType: String] = [
    .heic: "image/heic", .jpeg: "image/jpeg", .png: "image/png",
  ]

  private let source: CGImageSource
  private let readBytes: () throws -> Data
  private let properties: [CFString: Any]

  package let type: UTType
  package let primaryIndex: Int
  package var pixelWidth: Int { properties[kCGImagePropertyPixelWidth] as? Int ?? 0 }
  package var pixelHeight: Int { properties[kCGImagePropertyPixelHeight] as? Int ?? 0 }
  package var orientation: Int { properties[kCGImagePropertyOrientation] as? Int ?? 1 }
  package var metadata: RecordImageMetadata { .init(properties: properties) }

  /// Opens a source for a managed file without loading its compressed bytes into memory.
  public init?(_ url: URL) {
    self.init(source: CGImageSourceCreateWithURL(url as CFURL, nil)) {
      try Data(contentsOf: url, options: .mappedIfSafe)
    }
  }

  /// Opens a source for bytes already received from the camera or network.
  public init?(_ bytes: Data) {
    self.init(source: CGImageSourceCreateWithData(bytes as CFData, nil)) { bytes }
  }

  private init?(source: CGImageSource?, readBytes: @escaping () throws -> Data) {
    guard let source, let identifier = CGImageSourceGetType(source) as String?,
      let type = UTType(identifier)
    else { return nil }
    let index = CGImageSourceGetPrimaryImageIndex(source)
    guard (0..<CGImageSourceGetCount(source)).contains(index) else { return nil }
    self.source = source
    self.readBytes = readBytes
    self.type = type
    primaryIndex = index
    properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
  }

  package var originalMediaType: String? { Self.originalMediaTypes[type] }

  package var cameraMediaType: String? {
    guard type == .heic || type == .jpeg, CGImageSourceGetStatus(source) == .statusComplete,
      CGImageSourceGetCount(source) == 1, pixelWidth > 0, pixelHeight > 0,
      (1...8).contains(orientation)
    else { return nil }
    return originalMediaType
  }

  package func needsConversion(byteCount: Int) -> Bool {
    originalMediaType == nil || byteCount > RecordLimits.photoBytes
  }

  /// Decodes the primary still with its orientation applied, within the requested bounds.
  public func thumbnail(_ size: ThumbnailSize) -> CGImage? {
    let limit = size.longEdge(width: pixelWidth, height: pixelHeight)
    guard limit > 0 else { return nil }
    let thumbnail = CGImageSourceCreateThumbnailAtIndex(
      source, primaryIndex,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: limit,
      ] as CFDictionary)
    let target = min(limit, max(pixelWidth, pixelHeight))
    let renderedEdge = thumbnail.map { max($0.width, $0.height) } ?? 0
    guard primaryIndex > 0, type == .heic || type == .heif,
      renderedEdge < target - 1,
      let corrected = heifThumbnail(limit: limit),
      max(corrected.width, corrected.height) > renderedEdge
    else { return thumbnail }
    return corrected
  }

  // Image I/O can size a later HEIF image's thumbnail against the first image's dimensions.
  private func heifThumbnail(limit: Int) -> CGImage? {
    let longEdge = max(pixelWidth, pixelHeight)
    let decodeLimit = Self.conversionLongEdgeLimit
    let factors = [1, 2, 4, 8].filter { longEdge <= decodeLimit * $0 }
    guard let factor = factors.last(where: { longEdge / $0 >= limit }) ?? factors.first,
      (1...8).contains(orientation),
      let image = CGImageSourceCreateImageAtIndex(
        source, primaryIndex,
        [
          kCGImageSourceSubsampleFactor: factor,
          kCGImageSourceShouldCache: false,
        ] as CFDictionary),
      max(image.width, image.height) <= decodeLimit
    else { return nil }

    let oriented = CIImage(cgImage: image).oriented(forExifOrientation: Int32(orientation))
    let extent = oriented.extent
    let scale = min(1, CGFloat(limit) / max(extent.width, extent.height))
    let translated = oriented.transformed(
      by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
    let resized = translated.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let bounds = CGRect(
      x: 0, y: 0, width: max(1, (extent.width * scale).rounded()),
      height: max(1, (extent.height * scale).rounded()))
    return Self.thumbnailContext.createCGImage(resized, from: bounds)
  }

  package func isReadable(_ rule: Validation) -> Bool {
    switch rule {
    case .camera: return isCompleteCameraImage()
    case .selectedPhoto: return thumbnail(.longEdge(Self.previewLongEdge)) != nil
    }
  }

  /// Keeps local retention and network validation compatible with existing previews.
  package func isPreview(_ rule: PreviewValidation) -> Bool {
    let limit = Self.previewLongEdge
    guard type == .jpeg, (1...limit).contains(pixelWidth), (1...limit).contains(pixelHeight),
      let image = fullImage(cacheImmediately: rule == .local)
    else { return false }
    switch rule {
    case .local:
      return (1...limit).contains(image.width) && (1...limit).contains(image.height)
    case .downloaded:
      return CGImageSourceGetStatusAtIndex(source, primaryIndex) == .statusComplete
        && image.width == pixelWidth && image.height == pixelHeight
    }
  }

  /// Encodes the oriented still and writes the observations explicitly after resizing.
  package func converted(maxBytes: Int = RecordLimits.photoBytes) -> Conversion? {
    guard maxBytes > 0, pixelWidth > 0, pixelHeight > 0 else { return nil }
    let tags = metadata.encodingProperties
    var limit = min(max(pixelWidth, pixelHeight), Self.conversionLongEdgeLimit)
    while limit > 0 {
      guard let image = autoreleasepool(invoking: { thumbnail(.longEdge(limit)) }) else {
        return nil
      }
      let attempt = Self.encodeOriginal(image, tags: tags, maxBytes: maxBytes)
      if let attempt { return attempt }
      limit /= 2
    }
    return nil
  }

  package static func previewJPEG(_ image: CGImage) -> Data? {
    encode(image, as: .jpeg, quality: 0.82, tags: [:])
  }

  private static func encodeOriginal(
    _ image: CGImage, tags: [CFString: Any], maxBytes: Int
  ) -> Conversion? {
    for type in [UTType.heic, .jpeg] {
      guard let mediaType = originalMediaTypes[type] else { continue }
      for quality in [0.9, 0.72, 0.5] {
        let bytes = autoreleasepool { encode(image, as: type, quality: quality, tags: tags) }
        guard let bytes else { break }
        if bytes.count <= maxBytes { return .init(bytes: bytes, mediaType: mediaType) }
      }
    }
    return nil
  }

  private static func encode(
    _ image: CGImage, as type: UTType, quality: Double, tags: [CFString: Any]
  ) -> Data? {
    let bytes = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil)
    else { return nil }
    var properties = tags
    properties[kCGImageDestinationLossyCompressionQuality] = quality
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    return CGImageDestinationFinalize(destination) ? bytes as Data : nil
  }

  private func fullImage(cacheImmediately: Bool) -> CGImage? {
    let options =
      cacheImmediately ? [kCGImageSourceShouldCacheImmediately: true] as CFDictionary : nil
    return CGImageSourceCreateImageAtIndex(source, primaryIndex, options)
  }

  private func isCompleteCameraImage() -> Bool {
    guard cameraMediaType != nil, let bytes = try? readBytes(), hasCompleteContainer(bytes),
      let image = fullImage(cacheImmediately: true),
      let surface = CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return false }
    surface.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    surface.flush()
    return CGImageSourceGetStatusAtIndex(source, primaryIndex) == .statusComplete
  }

  // Image I/O can render a partial camera image from a truncated container.
  private func hasCompleteContainer(_ bytes: Data) -> Bool {
    if type == .jpeg {
      // Some valid JPEGs include additional data after the primary image.
      return bytes.range(of: Data([0xFF, 0xD9]), options: .backwards) != nil
    }
    return bytes.withUnsafeBytes { buffer in
      var offset = 0
      while offset < buffer.count {
        let remaining = buffer.count - offset
        guard remaining >= 8 else { return false }
        let prefix = buffer[offset..<(offset + 4)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        switch prefix {
        case 0: return true  // This box extends to EOF.
        case 1:
          guard remaining >= 16 else { return false }
          let size = buffer[(offset + 8)..<(offset + 16)].reduce(UInt64(0)) {
            ($0 << 8) | UInt64($1)
          }
          guard (16...UInt64(remaining)).contains(size) else { return false }
          offset += Int(size)
        default:
          guard (8...UInt64(remaining)).contains(prefix) else { return false }
          offset += Int(prefix)
        }
      }
      return true
    }
  }
}

extension RecordImageFile.ThumbnailSize {
  package func longEdge(width: Int, height: Int) -> Int {
    switch self {
    case .longEdge(let limit):
      return limit
    case .shortEdge(let target, let limit):
      let short = min(width, height)
      let long = max(width, height)
      guard short > 0, target > 0, limit > 0 else { return 0 }
      let required = ceil(Double(target) * Double(long) / Double(short))
      return required >= Double(limit) ? limit : Int(required)
    }
  }
}
