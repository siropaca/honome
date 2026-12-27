import Foundation

struct RegionPoint: Hashable, Comparable {
  let x: Int
  let y: Int

  /// Provides a stable canonical direction for a pair of reciprocal edges.
  static func < (lhs: Self, rhs: Self) -> Bool { (lhs.x, lhs.y) < (rhs.x, rhs.y) }
}

struct RegionBounds: Sendable {
  let west: Int
  let south: Int
  let east: Int
  let north: Int

  /// Tests inclusive bounds so a tangent circle is never missed.
  func intersects(_ other: Self) -> Bool {
    west <= other.east && east >= other.west && south <= other.north && north >= other.south
  }

  /// Rejects a segment before the more expensive distance calculation.
  func touches(_ a: RegionPoint, _ b: RegionPoint) -> Bool {
    min(a.x, b.x) <= east && max(a.x, b.x) >= west && min(a.y, b.y) <= north
      && max(a.y, b.y) >= south
  }
}

struct RegionCircle {
  let x: Double
  let y: Double
  let bounds: RegionBounds
  private let metresX: Double
  private let metresY = 0.1105
  private let radiusSquared: Double

  /// Expands the reported radius by four metres and conservatively projects it locally.
  init?(latitude: Double, longitude: Double, accuracy: Double) {
    guard (20...47).contains(latitude), (120...156).contains(longitude),
      accuracy.isFinite, accuracy >= 0
    else { return nil }
    let radius = max(10, accuracy) + 4
    let latitudeDelta = radius / (metresY * 1e6)
    let north = latitude + latitudeDelta
    let south = latitude - latitudeDelta
    guard north <= 47, south >= 20 else { return nil }
    metresX = 0.111 * cos(north * .pi / 180)
    let longitudeDelta = radius / (metresX * 1e6)
    let east = longitude + longitudeDelta
    let west = longitude - longitudeDelta
    guard east <= 156, west >= 120 else { return nil }
    x = longitude * 1e6
    y = latitude * 1e6
    radiusSquared = radius * radius
    bounds = RegionBounds(
      west: Int(floor(west * 1e6)), south: Int(floor(south * 1e6)),
      east: Int(ceil(east * 1e6)), north: Int(ceil(north * 1e6)))
  }

  /// Returns the metre distance squared from the centre to a finite edge.
  func distanceSquared(_ a: RegionPoint, _ b: RegionPoint) -> Double {
    let px = (x - Double(a.x)) * metresX
    let py = (y - Double(a.y)) * metresY
    let dx = Double(b.x - a.x) * metresX
    let dy = Double(b.y - a.y) * metresY
    let length = dx * dx + dy * dy
    let t = length == 0 ? 0 : min(1, max(0, (px * dx + py * dy) / length))
    let vx = px - t * dx
    let vy = py - t * dy
    return vx * vx + vy * vy
  }

  /// Tests contact with the accuracy circle, including tangency.
  func reaches(distanceSquared: Double) -> Bool { distanceSquared <= radiusSquared }
}

struct RegionArea {
  let municipality: String
  let cityName: String
  let code: String
  let original: String
  let label: String
  let base: String
  let group: String
  let originalCity: String

  /// Identifies equal precise names carried by separate polygons with the same source code.
  func sameTown(as other: Self) -> Bool {
    code == other.code && label == other.label && original == other.original
  }

  /// Identifies adjacent subdivisions only after the source town suffix has been resolved.
  func sameGroup(as other: Self) -> Bool {
    municipality == other.municipality && !group.isEmpty && group == other.group
      && base == other.base
  }

  /// Uses both the municipality's current identifier and name.
  func sameMunicipality(as other: Self) -> Bool {
    municipality == other.municipality && cityName == other.cityName
  }
}

private struct RegionEdge: Hashable {
  let start: RegionPoint
  let end: RegionPoint
}

private struct EdgeSides {
  var forward: RegionArea?
  var reverse: RegionArea?
}

/// Accumulates reciprocal edge evidence across municipalities and prefectural blocks.
struct RegionEvaluation {
  let circle: RegionCircle
  private var edges: [RegionEdge: EdgeSides] = [:]
  private var interior: RegionArea?
  private var boundary: RegionArea?
  private var touchesUnusable = false
  private(set) var blocked = false

  /// Starts with an empty set of candidate areas and edges.
  init(circle: RegionCircle) { self.circle = circle }

  /// Evaluates ring parity and records the two directions of each nearby boundary.
  mutating func visit(
    _ a: RegionPoint, _ b: RegionPoint, area: RegionArea, invalid: Bool,
    inside: inout Bool, onEdge: inout Bool
  ) {
    let ay = Double(a.y)
    let by = Double(b.y)
    if (ay > circle.y) != (by > circle.y),
      circle.x < Double(a.x) + (circle.y - ay) * Double(b.x - a.x) / (by - ay)
    {
      inside.toggle()
    }
    guard circle.bounds.touches(a, b) else { return }
    let distance = circle.distanceSquared(a, b)
    guard circle.reaches(distanceSquared: distance) else { return }
    if invalid {
      touchesUnusable = true
      return
    }
    if a == b {
      blocked = true
      return
    }
    if distance < 1e-12 { onEdge = true }
    let forward = a < b
    let key = forward ? RegionEdge(start: a, end: b) : RegionEdge(start: b, end: a)
    if forward {
      if edges[key]?.forward != nil { blocked = true }
      edges[key, default: EdgeSides()].forward = area
    } else {
      if edges[key]?.reverse != nil { blocked = true }
      edges[key, default: EdgeSides()].reverse = area
    }
  }

  /// Keeps a unique centre, preferring the source code in lexical order on an exact shared seam.
  mutating func visitCenter(_ area: RegionArea, inside: Bool, onEdge: Bool, invalid: Bool) {
    guard inside || onEdge else { return }
    if invalid {
      blocked = true
    } else if onEdge {
      if let old = boundary, old.code <= area.code { return }
      boundary = area
    } else {
      if interior != nil { blocked = true }
      interior = area
    }
  }

  /// Returns the finest name shared by the circle within the centre's municipality.
  ///
  /// No coarser name spans two municipalities, so a precise measurement takes the side holding
  /// its centre, as it does beside water, the coast and shapes that cannot be named.
  /// Otherwise anyone living or eating beside one would never get a name.
  /// A coarse measurement still has to fit inside one municipality.
  func match(year: Int, version: String, isPrecise: Bool) -> RegionMatch? {
    guard !blocked, let center = interior ?? boundary, interior == nil || boundary == nil,
      isPrecise || !touchesUnusable
    else { return nil }
    var exact = isPrecise && !center.label.isEmpty
    var grouped = isPrecise && !center.base.isEmpty && !center.group.isEmpty
    for sides in edges.values {
      let nearby = [sides.forward, sides.reverse].compactMap(\.self)
        .filter(center.sameMunicipality(as:))
      guard isPrecise || nearby.count == 2 else { return nil }
      exact = exact && nearby.allSatisfy(center.sameTown(as:))
      grouped = grouped && nearby.allSatisfy(center.sameGroup(as:))
    }
    let level: RegionMatch.Level
    let code: String
    let original: String
    let label: String
    if exact {
      (level, code, original, label) = (.town, center.code, center.original, center.label)
    } else if grouped {
      (level, code, original, label) = (.groupedTown, center.group, center.original, center.base)
    } else {
      (level, code, original, label) = (
        .municipality, center.municipality, center.originalCity, center.cityName
      )
    }
    return RegionMatch(
      datasetYear: year, areaCode: code, level: level, originalName: original, label: label,
      dictionaryVersion: version, municipalityCode: center.municipality,
      groupedLabel: level == .municipality ? "" : center.base)
  }
}
