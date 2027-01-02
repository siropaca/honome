import CoreGraphics
import Foundation
import HONOMEAPI
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import HONOMEStore

@Suite(.serialized)
struct PickedPhotoImageTests {
  @Test(arguments: [UTType.heic, .jpeg, .png, .gif, .webP])
  func keepsOrConvertsTheBytesReceivedFromThePicker(_ type: UTType) async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let inputBytes: Data
    if type == .webP {
      // A 1-by-1 lossless still.
      inputBytes = try #require(Data(base64Encoded: "UklGRhYAAABXRUJQVlA4TAkAAAAvAAAAAIiI/gcA"))
    } else {
      inputBytes = try fixture.encoded(type)
    }
    let input = try fixture.file("received", bytes: inputBytes)
    let loader = fixture.loader()
    let id = UUID()

    let photo = try await loader.enqueue(id: id, from: fixture.source(input, expires: true)).value
    let original = try Data(contentsOf: fixture.files.original(id))
    let thumb = try #require(RecordImageFile(loader.thumbnailURL(for: id)))
    #expect(!FileManager.default.fileExists(atPath: input.path))
    #expect(photo.original.matches(original))
    #expect(thumb.type == .jpeg)
    #expect(photo.metadata.at == nil)
    #expect(photo.metadata.wallTime == nil)
    #expect(photo.metadata.position == nil)
    #expect(RecordImageFile(original)?.isReadable(.selectedPhoto) == true)
    if type == .gif || type == .webP {
      #expect(photo.original.mediaType == "image/heic" || photo.original.mediaType == "image/jpeg")
      #expect(photo.conversionSource?.sha256 == OriginalPhoto.digest(inputBytes))
      #expect(photo.conversionSource?.type == type.preferredMIMEType)
    } else {
      #expect(photo.conversionSource == nil)
      #expect(original == inputBytes)
      #expect(photo.original.mediaType == type.preferredMIMEType)
    }
    await loader.close()
  }

  @Test func acceptsAnItemProviderWithoutDependingOnThePickerView() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let bytes = try fixture.encoded(.png)
    let input = try fixture.file("provider.png", bytes: bytes)
    let provider = NSItemProvider()
    provider.registerFileRepresentation(
      forTypeIdentifier: UTType.png.identifier, fileOptions: [], visibility: .all
    ) { completion in
      completion(input, false, nil)
      return nil
    }
    let id = UUID()
    let loader = fixture.loader()
    let photo = try await loader.enqueue(id: id, from: .init(provider)).value
    #expect(photo.original.matches(bytes))
    await loader.close()
  }

  @Test func convertsAnUncompressedBayerRaw() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let bytes = fixture.bayerDNG()
    let input = try fixture.file("raw.dng", bytes: bytes)
    let raw = try #require(RecordImageFile(input))
    #expect(raw.type.conforms(to: .rawImage))
    let loader = fixture.loader()
    let photo = try await loader.enqueue(id: UUID(), from: fixture.source(input)).value
    #expect(photo.original.mediaType == "image/heic" || photo.original.mediaType == "image/jpeg")
    #expect(photo.conversionSource?.sha256 == OriginalPhoto.digest(bytes))
    #expect(photo.conversionSource?.type == (raw.type.preferredMIMEType ?? raw.type.identifier))
    #expect(RecordImageFile(fixture.files.original(photo.id))?.isReadable(.selectedPhoto) == true)
    await loader.close()
  }

  @Test func publishesThePrimaryImageAndBoundsAPanoramicThumbnail() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let bytes = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(bytes, UTType.heic.identifier as CFString, 2, nil))
    CGImageDestinationAddImage(destination, try fixture.image(width: 64, height: 96), nil)
    CGImageDestinationAddImage(
      destination, try fixture.image(width: 2500, height: 200),
      [kCGImagePropertyPrimaryImage: true] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    let input = try fixture.file("heif", bytes: bytes as Data)
    let id = UUID()
    let loader = fixture.loader()

    let photo = try await loader.enqueue(id: id, from: fixture.source(input)).value
    #expect(photo.original.pixelWidth == 2500)
    #expect(photo.original.pixelHeight == 200)
    #expect(try Data(contentsOf: fixture.files.original(id)) == bytes as Data)
    let thumb = try #require(RecordImageFile(fixture.files.thumbnail(id)))
    #expect(thumb.pixelWidth == 2048)
    #expect(thumb.pixelHeight == 164 || thumb.pixelHeight == 163)
    await loader.close()
  }

  @Test func boundsAnOversizeConversionAndPreservesItsEmbeddedObservations() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let bytes = try fixture.encoded(
      .jpeg, width: 4200, height: 900,
      tags: [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyExifDictionary: [
          kCGImagePropertyExifDateTimeOriginal: "2026:03:14 12:34:56",
          kCGImagePropertyExifOffsetTimeOriginal: "-05:30",
          kCGImagePropertyExifSubsecTimeOriginal: "123456",
        ],
        kCGImagePropertyGPSDictionary: [
          kCGImagePropertyGPSLatitude: 12.25,
          kCGImagePropertyGPSLatitudeRef: "S",
          kCGImagePropertyGPSLongitude: 134.5,
          kCGImagePropertyGPSLongitudeRef: "W",
          kCGImagePropertyGPSHPositioningError: 7.5,
          kCGImagePropertyGPSDateStamp: "2026:03:14",
          kCGImagePropertyGPSTimeStamp: "18:04:51",
        ],
      ])
    let input = try fixture.file("oversize", bytes: bytes)
    let handle = try FileHandle(forWritingTo: input)
    try handle.truncate(atOffset: UInt64(RecordLimits.photoBytes + 1))
    try handle.close()
    let expectedDigest = OriginalPhoto.digest(try Data(contentsOf: input, options: .mappedIfSafe))
    let id = UUID()
    let loader = fixture.loader()
    let photo = try await loader.enqueue(id: id, from: fixture.source(input)).value
    let file = try #require(RecordImageFile(fixture.files.original(id)))
    #expect(photo.conversionSource?.sha256 == expectedDigest)
    #expect(photo.conversionSource?.type == "image/jpeg")
    #expect(photo.original.byteCount <= RecordLimits.photoBytes)
    #expect(photo.original.pixelHeight == 4096)
    #expect(photo.original.pixelWidth < 900)
    #expect(photo.original.orientation == 1)
    #expect(file.isReadable(.selectedPhoto))
    #expect(photo.original.matches(try Data(contentsOf: fixture.files.original(id))))
    let thumbnail = try #require(RecordImageFile(fixture.files.thumbnail(id)))
    #expect(thumbnail.metadata.position == nil)
    #expect(thumbnail.metadata.wallTime == nil)
    for metadata in [photo.metadata, file.metadata] {
      #expect(metadata.wallTime == "2026-03-14T12:34:56.123")
      #expect(metadata.offsetMinutes == -330)
      #expect(
        metadata.at
          == ISO8601DateFormatter().date(from: "2026-03-14T18:04:56Z")?.addingTimeInterval(0.123456)
      )
      #expect(metadata.position?.latitude == -12.25)
      #expect(metadata.position?.longitude == -134.5)
      #expect(metadata.position?.accuracyM == 7.5)
      #expect(
        metadata.position?.measuredAt == ISO8601DateFormatter().date(from: "2026-03-14T18:04:51Z"))
    }
    await loader.close()
  }

  @Test func embeddedLocalTimeDoesNotAcquireTheFileModificationTimeOrAnOffset() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let bytes = try fixture.encoded(
      .jpeg,
      tags: [
        kCGImagePropertyExifDictionary: [
          kCGImagePropertyExifDateTimeOriginal: "2026:03:14 12:34:56"
        ]
      ])
    let input = try fixture.file("local-time", bytes: bytes)
    let loader = fixture.loader()
    let result = try await loader.enqueue(id: UUID(), from: fixture.source(input)).value
    #expect(result.metadata.wallTime == "2026-03-14T12:34:56")
    #expect(result.metadata.at == nil)
    #expect(result.metadata.offsetMinutes == nil)
    await loader.close()
  }
}

struct PickedPhotoFixture {
  let root: URL
  let files: PickedPhotoFiles

  init() throws {
    let scratch =
      ProcessInfo.processInfo.environment["HONOME_PICKED_TEST_TMP"]
      .map { URL(filePath: $0, directoryHint: .isDirectory) }
      ?? FileManager.default.temporaryDirectory
    root = scratch.appending(
      path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    files = .init(root: root, owner: UUID())
  }

  func discard() { try? FileManager.default.removeItem(at: root) }

  func loader(
    clock: PickedPhotoClock = .init(),
    copy: @escaping PickedPhotoFiles.Copy = PickedPhotoFiles.copyBytes
  ) -> PickedPhotoLoader {
    .init(files: files, clock: clock, copy: copy)
  }

  func source(_ file: URL, expires: Bool = false) -> PickedPhotoSource {
    .init { complete in
      complete(.success(file))
      if expires { try? FileManager.default.removeItem(at: file) }
      return Progress(totalUnitCount: 1)
    }
  }

  func file(_ name: String, bytes: Data) throws -> URL {
    let file = root.appending(path: name)
    try bytes.write(to: file)
    return file
  }

  func encoded(
    _ type: UTType, width: Int = 128, height: Int = 96, tags: [CFString: Any] = [:]
  ) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(
      destination, try image(width: width, height: height), tags as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
  }

  func image(width: Int, height: Int) throws -> CGImage {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(context.makeImage())
  }

  func bayerDNG() -> Data {
    // A single TIFF directory with an uncompressed 16-bit Bayer strip.
    let side = 256
    let pixelCount = side * side
    let identity = (0..<9).flatMap { index -> [UInt32] in
      [index.isMultiple(of: 4) ? 1 : 0, 1]
    }
    var fields: [(tag: Int, type: UInt16, count: Int, bytes: Data)] = []
    for (tag, value) in [
      (254, 0), (256, side), (257, side), (273, 0), (278, side), (279, pixelCount * 2),
      (50717, 4095),
    ] {
      fields.append((tag, 4, 1, littleEndian([UInt32(value)])))
    }
    for (tag, value) in [
      (258, 16), (259, 1), (262, 32803), (274, 1), (277, 1), (284, 1), (50714, 0), (50778, 21),
    ] {
      fields.append((tag, 3, 1, littleEndian([UInt16(value)])))
    }
    for (tag, value) in [(271, "Test"), (272, "Bayer Sensor"), (50708, "Test Bayer Sensor")] {
      var ascii = Data(value.utf8)
      ascii.append(0)
      fields.append((tag, 2, ascii.count, ascii))
    }
    fields += [
      (33421, 3, 2, littleEndian([UInt16(2), 2])),
      (33422, 1, 4, Data([0, 1, 1, 2])),
      (50706, 1, 4, Data([1, 4, 0, 0])),
      (50707, 1, 4, Data([1, 1, 0, 0])),
      (50721, 10, 9, littleEndian(identity)),
      (50728, 5, 3, littleEndian([UInt32](repeating: 1, count: 6))),
    ]
    var directory = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])
    directory.append(littleEndian([UInt16(fields.count)]))
    let valuesOffset = directory.count + fields.count * 12 + 4
    var values = Data()
    var stripPointer = 0
    for field in fields.sorted(by: { $0.tag < $1.tag }) {
      directory.append(littleEndian([UInt16(field.tag), field.type]))
      directory.append(littleEndian([UInt32(field.count)]))
      if field.tag == 273 { stripPointer = directory.count }
      if field.bytes.count <= 4 {
        directory.append(field.bytes)
        directory.append(Data(repeating: 0, count: 4 - field.bytes.count))
      } else {
        directory.append(littleEndian([UInt32(valuesOffset + values.count)]))
        values.append(field.bytes)
        if !values.count.isMultiple(of: 2) { values.append(0) }
      }
    }
    directory.append(Data(repeating: 0, count: 4))
    directory.replaceSubrange(
      stripPointer..<(stripPointer + 4), with: littleEndian([UInt32(valuesOffset + values.count)]))
    directory.append(values)
    directory.append(littleEndian([UInt16](repeating: 2048, count: pixelCount)))
    return directory
  }

  private func littleEndian<T: FixedWidthInteger>(_ values: [T]) -> Data {
    let bytes = values.map(\.littleEndian)
    return bytes.withUnsafeBytes { Data($0) }
  }
}
