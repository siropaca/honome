import Foundation

enum RegionFormatError: Error { case invalid }

/// A checked cursor over either a complete block or one bounded record.
struct RegionBytes {
  private let data: UnsafeRawBufferPointer
  private(set) var offset = 0

  /// Starts at the beginning of a borrowed buffer.
  init(_ data: UnsafeRawBufferPointer) { self.data = data }

  var remaining: Int { data.count - offset }

  /// Takes a checked slice and advances the cursor.
  mutating func bytes(count: Int) throws -> UnsafeRawBufferPointer {
    guard count >= 0, count <= remaining else { throw RegionFormatError.invalid }
    defer { offset += count }
    return UnsafeRawBufferPointer(rebasing: data[offset..<(offset + count)])
  }

  /// Reads a 32-bit little-endian word.
  mutating func fixed() throws -> Int {
    Int(try bytes(count: 4).loadUnaligned(as: UInt32.self).littleEndian)
  }

  /// Reads a single byte.
  mutating func byte() throws -> UInt8 { try bytes(count: 1)[0] }

  /// Reads an unsigned 32-bit base-128 integer, rejecting overflow and truncation.
  mutating func varint() throws -> Int {
    var output = 0
    for shift in stride(from: 0, through: 28, by: 7) {
      let next = try byte()
      if shift == 28 && next > 15 { throw RegionFormatError.invalid }
      output |= Int(next & 127) << shift
      if next < 128 { return output }
    }
    throw RegionFormatError.invalid
  }

  /// Reads a signed ZigZag delta as a machine integer.
  mutating func delta() throws -> Int {
    let value = try varint()
    return (value >> 1) ^ -(value & 1)
  }

  /// Reads a closed box in the dictionary's supported Japanese coordinate range.
  mutating func box() throws -> RegionBounds {
    let west = try fixed()
    let south = try fixed()
    let east = try fixed()
    let north = try fixed()
    guard (120_000_000...156_000_000).contains(west), (west...156_000_000).contains(east),
      (20_000_000...47_000_000).contains(south), (south...47_000_000).contains(north)
    else { throw RegionFormatError.invalid }
    return RegionBounds(west: west, south: south, east: east, north: north)
  }
}

/// Prefectural geometry stored behind a sorted 0.01-degree grid and a broad-shape list.
struct RegionBlock {
  private let wordOffsets: UnsafeRawBufferPointer
  private let words: UnsafeRawBufferPointer
  private let polygonOffsets: UnsafeRawBufferPointer
  private let cells: UnsafeRawBufferPointer
  private let lists: UnsafeRawBufferPointer
  private let polygons: UnsafeRawBufferPointer
  private let polygonCount: Int
  private let cellCount: Int
  private let wordCount: Int
  private let version: Int

  /// Reads the block's section sizes without expanding its geometry or string table.
  init(_ bytes: UnsafeRawBufferPointer, version: Int) throws {
    var reader = RegionBytes(bytes)
    let polygonCount = try reader.fixed()
    let cellCount = try reader.fixed()
    let wordCount = try reader.fixed()
    let listSize = try reader.fixed()
    guard polygonCount > 0, wordCount > 0, listSize > 0 else { throw RegionFormatError.invalid }
    self.polygonCount = polygonCount
    self.cellCount = cellCount
    self.wordCount = wordCount
    self.version = version
    wordOffsets = try reader.bytes(count: (wordCount + 1) * 4)
    words = try reader.bytes(count: Self.word(wordOffsets, at: wordCount))
    polygonOffsets = try reader.bytes(count: (polygonCount + 1) * 4)
    cells = try reader.bytes(count: cellCount * 8)
    lists = try reader.bytes(count: listSize)
    polygons = try reader.bytes(count: Self.word(polygonOffsets, at: polygonCount))
    guard reader.remaining == 0 else { throw RegionFormatError.invalid }
  }

  /// Visits only polygons that could touch the query circle.
  func evaluate(_ circle: RegionCircle, into evaluation: inout RegionEvaluation) throws {
    let bounds = circle.bounds
    let x = (bounds.west / 10_000)...(bounds.east / 10_000)
    let y = (bounds.south / 10_000)...(bounds.north / 10_000)
    if x.count * y.count > 1_024 {
      for id in 0..<polygonCount {
        try evaluatePolygon(id, circle: circle, into: &evaluation)
        if evaluation.blocked { return }
      }
      return
    }
    var ids: Set<Int> = []
    try readList(at: 0, into: &ids)
    for row in y {
      for column in x {
        if let offset = listOffset(for: row * 100_000 + column) {
          try readList(at: offset, into: &ids)
        }
      }
    }
    for id in ids {
      try evaluatePolygon(id, circle: circle, into: &evaluation)
      if evaluation.blocked { return }
    }
  }

  /// Binary searches the sorted cell directory.
  private func listOffset(for key: Int) -> Int? {
    var low = 0
    var high = cellCount
    while low < high {
      let mid = (low + high) / 2
      let found = Self.word(cells, at: mid * 2)
      if found == key { return Self.word(cells, at: mid * 2 + 1) }
      if found < key { low = mid + 1 } else { high = mid }
    }
    return nil
  }

  /// Reads a delta-coded list from the grid without following an unchecked offset.
  private func readList(at offset: Int, into ids: inout Set<Int>) throws {
    guard (0..<lists.count).contains(offset) else { throw RegionFormatError.invalid }
    var reader = RegionBytes(UnsafeRawBufferPointer(rebasing: lists[offset...]))
    let count = try reader.varint()
    guard count <= polygonCount, count <= reader.remaining else { throw RegionFormatError.invalid }
    var id = 0
    for index in 0..<count {
      let delta = try reader.varint()
      id += delta
      guard id < polygonCount, delta > 0 || index == 0 else { throw RegionFormatError.invalid }
      ids.insert(id)
    }
  }

  /// Reads a potentially intersecting polygon and checks the circle against its rings.
  private func evaluatePolygon(
    _ id: Int, circle: RegionCircle, into result: inout RegionEvaluation
  ) throws {
    var reader = RegionBytes(try record(polygons, offsets: polygonOffsets, id: id))
    let bounds = try reader.box()
    guard bounds.intersects(circle.bounds) else { return }
    let flags = try reader.byte()
    guard flags <= 1 else { throw RegionFormatError.invalid }
    let names = try (0..<9).map { _ in try string(id: reader.varint()) }
    let censusCity = version >= 3 ? try string(id: reader.varint()) : ""
    let area = RegionArea(
      municipality: names[0], cityName: names[1], code: names[2], original: names[3],
      label: names[4], base: names[5], group: names[6],
      originalCity: censusCity.isEmpty ? names[1] : censusCity)
    let invalid = flags != 0 || names[8] != "8101" || area.cityName.isEmpty
    let ringCount = try reader.varint()
    guard ringCount > 0, ringCount <= reader.remaining / 3 else { throw RegionFormatError.invalid }
    var inside = false
    var onEdge = false
    for _ in 0..<ringCount {
      let count = try reader.varint()
      guard count >= (flags == 0 ? 3 : 1), count <= reader.remaining / 2 else {
        throw RegionFormatError.invalid
      }
      let origin = RegionPoint(x: bounds.west, y: bounds.south)
      let first = try point(from: &reader, previous: origin, in: bounds)
      var previous = first
      for _ in 1..<count {
        let next = try point(from: &reader, previous: previous, in: bounds)
        result.visit(previous, next, area: area, invalid: invalid, inside: &inside, onEdge: &onEdge)
        if result.blocked { return }
        previous = next
      }
      result.visit(previous, first, area: area, invalid: invalid, inside: &inside, onEdge: &onEdge)
      if result.blocked { return }
    }
    guard reader.remaining == 0 else { throw RegionFormatError.invalid }
    result.visitCenter(area, inside: inside, onEdge: onEdge, invalid: invalid)
  }

  /// Decodes one vertex relative to its predecessor and checks its declared extent.
  private func point(
    from reader: inout RegionBytes, previous: RegionPoint, in bounds: RegionBounds
  ) throws -> RegionPoint {
    let point = try RegionPoint(x: previous.x + reader.delta(), y: previous.y + reader.delta())
    guard (bounds.west...bounds.east).contains(point.x),
      (bounds.south...bounds.north).contains(point.y)
    else { throw RegionFormatError.invalid }
    return point
  }

  /// Reads a valid UTF-8 string from the string table.
  private func string(id: Int) throws -> String {
    guard id < wordCount,
      let value = try String(bytes: record(words, offsets: wordOffsets, id: id), encoding: .utf8)
    else { throw RegionFormatError.invalid }
    return value
  }

  /// Takes a record delimited by adjacent offsets in a validated offset section.
  private func record(
    _ section: UnsafeRawBufferPointer, offsets: UnsafeRawBufferPointer, id: Int
  ) throws -> UnsafeRawBufferPointer {
    let start = Self.word(offsets, at: id)
    let end = Self.word(offsets, at: id + 1)
    guard start <= end, end <= section.count else { throw RegionFormatError.invalid }
    return UnsafeRawBufferPointer(rebasing: section[start..<end])
  }

  /// Indexes a fixed-width table whose length was validated when slicing the block.
  private static func word(_ table: UnsafeRawBufferPointer, at index: Int) -> Int {
    Int(table.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self).littleEndian)
  }
}
