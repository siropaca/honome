import Foundation
import HONOMEAPI
import HONOMEDomain

extension RecordStore {
  static let itemCreationKinds: Set<String> = [
    PhotoRecord.Kind.save.rawValue, PhotoRecord.Kind.pick.rawValue, "write",
  ]
  static let itemCreationKindsSQL = itemCreationKinds.sorted().map { "'\($0)'" }.joined(
    separator: ", ")
}

/// Known record bodies, ready for relational validation in the receiving transaction.
enum SyncRecordBody {
  enum ReadError: Error { case unknownKind, invalid }

  private static let knownKinds = RecordStore.itemCreationKinds.union([
    PhotoRecord.Kind.attach.rawValue, "edit", "mealMemo", "arrange", "place", "locate", "roll",
    "remove",
    "voidRemove",
  ])

  case save(SaveRecordBody)
  case pick(PickRecordBody)
  case attach(AttachRecordBody)
  case write(WriteRecordBody, name: String)
  case edit(EditRecordBody)
  case mealMemo(MealMemoRecordBody)
  case arrange(ArrangementOperation, raw: Data)
  case place(PlaceRecordBody)
  case locate(LocateRecordBody)
  case roll(RollRecordBody)
  case remove(RemoveRecordBody)
  case voidRemove(VoidRemoveRecordBody)

  /// Verifies the body binding and keeps unknown fields in the separately stored original.
  init(kind: String, op: String, body: Data, owner: String) throws {
    guard Self.knownKinds.contains(kind) else { throw ReadError.unknownKind }
    guard body.count <= RecordLimits.operationBytes, let bytes = String(data: body, encoding: .utf8)
    else { throw ReadError.invalid }
    var shape = SyncJSONShape(bytes)
    guard try shape.isValid() else { throw ReadError.invalid }
    let decoder = APICodec.decoder()
    let header = try decoder.decode(Header.self, from: body)
    guard header.owner == owner, header.op == op, header.kind == kind,
      Self.instant(header.changedAt), syncID(op)
    else { throw ReadError.invalid }
    switch kind {
    case PhotoRecord.Kind.save.rawValue:
      let value = try decoder.decode(SaveRecordBody.self, from: body)
      try Self.validate(value)
      self = .save(value)
    case PhotoRecord.Kind.pick.rawValue:
      let value = try decoder.decode(PickRecordBody.self, from: body)
      try Self.validate(value)
      self = .pick(value)
    case PhotoRecord.Kind.attach.rawValue:
      let value = try decoder.decode(AttachRecordBody.self, from: body)
      _ = try Self.validateSelectedPhoto(PhotoRecord(value), source: value.source)
      let location = value.photoLocation
      try Self.validateSelectedLocation(
        fixed: location.state == .fixed, hasPosition: location.position != nil,
        hasRegion: location.region != nil)
      guard location.resolvedAt.map(Self.safeDate) != false else { throw ReadError.invalid }
      if let p = location.position {
        try Self.validatePosition(
          p.lat, p.lon, p.accuracyM, device: false, measuredAt: p.measuredAt)
      }
      if let r = location.region {
        try Self.validateRegion(
          r.datasetYear, r.areaCode, r.originalName, r.label, r.dictionaryVersion)
      }
      self = .attach(value)
    case "write":
      guard let name = try decoder.decode(WriteNameShape.self, from: body).name?.value else {
        throw ReadError.unknownKind
      }
      try Self.validateName(name)
      let value = try decoder.decode(WriteRecordBody.self, from: body)
      let chosen = value.membership.basis == .chosen
      guard chosen == (value.location == nil), value.item.clockSource != .meal || chosen else {
        throw ReadError.invalid
      }
      try Self.validateCreation(
        op: value.op, save: value.saveId, pair: value.pairedPlaceId, item: value.item,
        member: value.membership, location: try value.location.map { try recordWireCopy($0) })
      try Self.validateShownPlace(
        member: value.membership,
        shown: try value.shownDecision.map { try recordWireCopy($0) },
        shop: try value.shownShop.map { try recordWireCopy($0) })
      self = .write(value, name: name)
    case "edit":
      let value = try decoder.decode(EditRecordBody.self, from: body)
      guard syncID(value.itemId), syncID(value.installId, version: 4),
        value.pairOp.map({ syncID($0) }) != false,
        (1...syncMaxNumber).contains(value.build), (-840...840).contains(value.offsetMin),
        value.name != nil || value.memo != nil || value.feeling != nil,
        let raw = try? decoder.decode(EditTimes.self, from: body),
        raw.feeling.map({ Self.instant($0.answeredAt) }) != false,
        value.feeling.map({
          !$0.surface.isEmpty && !$0.surface.utf8.contains(0)
            && Self.safeDate($0.answeredAt)
        }) != false
      else { throw ReadError.invalid }
      if let name = value.name?.value { try Self.validateName(name) }
      if let memo = value.memo?.value {
        guard let normalized = try normalizeItemMemo(memo),
          memo.utf8.elementsEqual(normalized.utf8)
        else { throw ReadError.invalid }
      }
      self = .edit(value)
    case "mealMemo":
      let value = try decoder.decode(MealMemoRecordBody.self, from: body)
      guard syncID(value.mealId), syncID(value.installId, version: 4),
        (1...syncMaxNumber).contains(value.build), (-840...840).contains(value.offsetMin),
        Self.safeDate(value.changedAt)
      else { throw ReadError.invalid }
      if let memo = value.memo.value {
        guard let normalized = try normalizeMealMemo(memo),
          memo.utf8.elementsEqual(normalized.utf8)
        else { throw ReadError.invalid }
      }
      self = .mealMemo(value)
    case "arrange":
      let value = try decoder.decode(ArrangeRecordBody.self, from: body)
      self = .arrange(try value.validateArrangement(), raw: body)
    case "place":
      let value = try decoder.decode(PlaceRecordBody.self, from: body)
      guard value.op == value.decision.decisionId, value.saveId == value.decision.saveId else {
        throw ReadError.invalid
      }
      try Self.validate(value.decision, shop: value.shop)
      guard try decoder.decode(DecisionShape.self, from: body).decision.seqAbsent else {
        throw ReadError.invalid
      }
      self = .place(value)
    case "locate":
      let value = try decoder.decode(LocateRecordBody.self, from: body)
      guard value.location.itemId == value.itemId, value.location.op == op,
        value.location.saveId == value.saveId, value.location.state != .pending,
        [value.itemId, value.saveId].allSatisfy({ syncID($0) }),
        value.pairedPlaceId.map({ syncID($0) }) != false
      else { throw ReadError.invalid }
      try Self.validate(recordWireCopy(value.location, as: SaveRecordBodyLocation.self))
      self = .locate(value)
    case "roll":
      let value = try decoder.decode(RollRecordBody.self, from: body)
      guard syncID(value.photoId), syncID(value.saveId), syncID(value.installId, version: 4),
        (value.state == .written) == (value.localId != nil),
        value.localId?.isEmpty != true, value.cloudId == nil, Self.safeDate(value.finishedAt)
      else { throw ReadError.invalid }
      self = .roll(value)
    case "remove":
      let value = try decoder.decode(RemoveRecordBody.self, from: body)
      guard syncID(value.itemId), value.photoId.map({ syncID($0) }) != false,
        value.leadId.map({ syncID($0) }) != false,
        Self.safeDate(value.removedAt)
      else {
        throw ReadError.invalid
      }
      self = .remove(value)
    default:
      let value = try decoder.decode(VoidRemoveRecordBody.self, from: body)
      guard syncID(value.itemId) else { throw ReadError.invalid }
      self = .voidRemove(value)
    }
  }

  private struct WriteNameShape: Decodable {
    struct Name: Decodable { let value: String? }
    let name: Name?
  }

  private static func validateName(_ name: String) throws {
    guard let normalized = try normalizeItemName(name, unnamedLabel: recordUnnamedLabel),
      name.utf8.elementsEqual(normalized.utf8)
    else { throw ReadError.invalid }
  }

  private struct EditTimes: Decodable {
    struct Feeling: Decodable { let answeredAt: String }
    let feeling: Feeling?
  }

  private struct Header: Decodable {
    let owner: String
    let op: String
    let kind: String
    let changedAt: String
  }

  private struct DecisionShape: Decodable {
    let decision: Decision
    struct Decision: Decodable {
      let seqAbsent: Bool
      private enum CodingKeys: CodingKey { case seq }

      /// Rejects even a null sequence embedded in a decision body.
      init(from decoder: any Decoder) throws {
        seqAbsent = try !decoder.container(keyedBy: CodingKeys.self).contains(.seq)
      }
    }
  }

  /// Requires the UTC millisecond representation used on the record wire.
  private static func instant(_ value: String) -> Bool {
    value.range(
      of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$"#,
      options: .regularExpression) != nil && !value.hasPrefix("0000")
  }

  /// Restricts parsed timestamps to the API's four-digit years before conversion to milliseconds.
  static func safeDate(_ date: Date) -> Bool {
    (-62_135_596_800..<253_402_300_800).contains(date.timeIntervalSince1970)
  }

  /// Makes all save components name the same item, photo, meal and operation.
  private static func validate(_ value: SaveRecordBody) throws {
    let record = PhotoRecord(value)
    try validate(record)
    guard value.link.itemId == record.itemID, value.link.photoId == record.photo.photoId,
      (0...syncMaxNumber).contains(value.link.ordinal)
    else { throw ReadError.invalid }
    try validateCreation(
      op: value.op, save: value.saveId, pair: value.pairedPlaceId, item: value.item,
      member: value.membership, location: value.location)
    try validateShownPlace(
      member: value.membership,
      shown: try value.shownDecision.map { try recordWireCopy($0) },
      shop: try value.shownShop.map { try recordWireCopy($0) })
  }

  private static func validate(_ record: PhotoRecord) throws {
    let photo = record.photo
    guard record.saveID == record.op, syncID(record.itemID),
      syncID(record.installID, version: 4), syncID(photo.photoId),
      photo.capturedAt.map(safeDate) != false,
      syncDigest(photo.sha256), (1...RecordLimits.photoBytes).contains(photo.byteCount),
      (1...syncMaxNumber).contains(photo.pixelW), (1...syncMaxNumber).contains(photo.pixelH),
      (1...8).contains(photo.orientation),
      photo.offsetMin.map({ (-840...840).contains($0) }) != false
    else { throw ReadError.invalid }
  }

  private static func validateSelectedLocation(
    fixed: Bool, hasPosition: Bool, hasRegion: Bool
  ) throws {
    guard fixed ? hasPosition : !hasPosition && !hasRegion else { throw ReadError.invalid }
  }

  /// Checks photo metadata independently of the time and location of its owning item.
  private static func validateSelectedPhoto(
    _ record: PhotoRecord, source: some SelectedPhotoSource
  ) throws -> Int64? {
    try validate(record)
    guard source.localId?.isEmpty != true, source.originalType?.isEmpty != true,
      source.originalSha256.map(syncDigest) != false,
      (source.originalSha256 == nil) == (source.originalType == nil)
    else { throw ReadError.invalid }
    let photo = record.photo
    let wall = try wallMilliseconds(photo.wallTime)
    if photo.clockSource.rawValue == "unknown" {
      guard photo.capturedAt == nil, photo.offsetMin == nil, wall == nil
      else { throw ReadError.invalid }
    } else {
      guard let wall else { throw ReadError.invalid }
      let instant = photo.offsetMin.map { wall - Int64($0) * 60_000 }
      guard photo.capturedAt.map(recordMilliseconds) == instant else { throw ReadError.invalid }
    }
    return wall
  }

  private static func validate(_ value: PickRecordBody) throws {
    let record = PhotoRecord(value)
    let wall = try validateSelectedPhoto(record, source: value.source)
    try validateSelectedLocation(
      fixed: value.location.state == .fixed, hasPosition: value.location.position != nil,
      hasRegion: value.location.region != nil)
    if let name = value.name?.value { try validateName(name) }
    let item = value.item
    let photo = value.photo
    switch item.clockSource {
    case .opened:
      guard item.offsetMin != nil, item.wallTime == nil else { throw ReadError.invalid }
    case .meal:
      guard value.membership.basis == .chosen, !value.membership.countsAsLatest
      else { throw ReadError.invalid }
    case .exif:
      guard photo.clockSource == .exif, item.offsetMin == photo.offsetMin,
        try wallMilliseconds(item.wallTime) == wall,
        photo.at.map({ recordMilliseconds($0) == recordMilliseconds(item.at) }) != false
      else { throw ReadError.invalid }
    }
    try validateCreation(
      op: record.op, save: record.saveID, pair: value.pairedPlaceId, item: item,
      member: value.membership, location: recordWireCopy(value.location))
  }

  /// Compares local clock values on a UTC scale without assigning a time zone to the photo.
  private static func wallMilliseconds(_ value: String?) throws -> Int64? {
    guard let value else { return nil }
    let timestamp = (value.count == 19 ? value + ".000" : value) + "Z"
    guard instant(timestamp),
      let parsed = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(timestamp),
      safeDate(parsed)
    else { throw ReadError.invalid }
    return recordMilliseconds(parsed)
  }

  private static func validateCreation(
    op: String, save: String, pair: String?, item: some RecordSavedItemFields,
    member: some RecordSavedMembershipFields, location: SaveRecordBodyLocation?
  ) throws {
    guard syncID(item.itemId), syncID(member.mealId),
      [pair, member.shownDecisionId].compactMap({ $0 }).allSatisfy({ syncID($0) }),
      syncID(item.installId, version: 4), (1...syncMaxNumber).contains(item.build),
      !item.appVersion.isEmpty, [item.at, item.savedAt, member.decidedAt].allSatisfy(safeDate),
      [save, item.saveId, member.saveId, member.op].allSatisfy({ $0 == op }),
      member.itemId == item.itemId, (1...syncMaxNumber).contains(member.rule),
      item.offsetMin.map({ (-840...840).contains($0) }) != false
    else { throw ReadError.invalid }
    if let location {
      guard location.itemId == item.itemId, location.op == op, location.saveId == op else {
        throw ReadError.invalid
      }
      try validate(location)
    }
  }

  private static func validateShownPlace(
    member: some RecordSavedMembershipFields,
    shown: PlaceRecordBodyDecision?, shop: PlaceRecordBodyShop?
  ) throws {
    if let shown {
      guard shown.mealId == member.mealId, shown.decisionId == member.shownDecisionId else {
        throw ReadError.invalid
      }
      try validate(shown, shop: shop)
    } else if shop != nil || (member.choice.rawValue == "kept" && member.shownDecisionId != nil) {
      throw ReadError.invalid
    }
  }

  /// Checks decision payloads independently of which revision currently wins.
  private static func validate(_ decision: PlaceRecordBodyDecision, shop: PlaceRecordBodyShop?)
    throws
  {
    guard [decision.decisionId, decision.mealId].allSatisfy({ syncID($0) }),
      [decision.saveId, decision.shopId, decision.previousId].compactMap({ $0 }).allSatisfy({
        syncID($0)
      }),
      decision.shopId == shop?.shopId, (decision.kind == .shop) == (shop != nil),
      (decision.kind == .region) == (decision.region != nil), decision.depth <= syncMaxNumber,
      safeDate(decision.selectedAt),
      decision.origin == .auto
        ? decision.kind == .region && decision.depth == 0 && decision.previousId == nil
        : (decision.previousId == nil ? decision.depth == 1 : decision.depth >= 1)
    else { throw ReadError.invalid }
    if let r = decision.region {
      try validateRegion(r.datasetYear, r.areaCode, r.originalName, r.label, r.dictionaryVersion)
    }
    if let shop {
      guard syncID(shop.createdOp), shop.saveId.map({ syncID($0) }) != false,
        safeDate(shop.createdAt),
        shopName(shop.name) == shop.name
      else { throw ReadError.invalid }
      if let p = shop.position {
        try validatePosition(
          p.lat, p.lon, p.accuracyM, device: p.source == .device, measuredAt: p.measuredAt)
      }
    }
  }

  /// Checks fixed-location presence and the bounds shared by capture and late measurements.
  private static func validate(_ location: SaveRecordBodyLocation) throws {
    guard location.state != .fixed || location.position != nil,
      location.resolvedAt.map(safeDate) != false
    else { throw ReadError.invalid }
    if let p = location.position {
      try validatePosition(
        p.lat, p.lon, p.accuracyM, device: p.source == .device, measuredAt: p.measuredAt)
    }
    if let r = location.region {
      try validateRegion(r.datasetYear, r.areaCode, r.originalName, r.label, r.dictionaryVersion)
    }
  }

  /// Checks that a location can be stored without inventing missing values.
  private static func validatePosition(
    _ lat: Double, _ lon: Double, _ accuracy: Double?, device: Bool, measuredAt: Date?
  ) throws {
    guard (-90...90).contains(lat), (-180...180).contains(lon),
      accuracy.map({ $0.isFinite && $0 >= 0 }) != false, !device || measuredAt != nil,
      measuredAt.map(safeDate) != false
    else { throw ReadError.invalid }
  }

  /// Verifies a region identity and the stored label.
  private static func validateRegion(
    _ year: Int, _ code: String, _ name: String, _ label: String, _ version: String
  ) throws {
    guard (1...9999).contains(year), !code.isEmpty,
      code.utf8.allSatisfy({ (48...57).contains($0) }),
      !name.isEmpty, !label.isEmpty, !version.isEmpty
    else { throw ReadError.invalid }
  }

  var saveID: String? {
    switch self {
    case .save, .pick, .attach: photoRecord?.saveID
    case .write(let value, _): value.saveId
    case .place(let value): value.saveId
    case .locate(let value): value.saveId
    case .roll(let value): value.saveId
    case .edit, .mealMemo, .arrange, .remove, .voidRemove: nil
    }
  }

  var directItem: String? {
    switch self {
    case .save, .pick, .attach: photoRecord?.itemID
    case .write(let value, _): value.item.itemId
    case .edit(let value): value.itemId
    case .locate(let value): value.itemId
    case .remove(let value): value.itemId
    case .voidRemove(let value): value.itemId
    case .place, .roll, .mealMemo, .arrange: nil
    }
  }

  var pairedPlaceID: String? {
    switch self {
    case .save(let value): value.pairedPlaceId
    case .pick(let value): value.pairedPlaceId
    case .write(let value, _): value.pairedPlaceId
    case .locate(let value): value.pairedPlaceId
    default: nil
    }
  }

  var creationMealID: String? {
    switch self {
    case .save(let value): value.membership.mealId
    case .pick(let value): value.membership.mealId
    case .write(let value, _): value.membership.mealId
    default: nil
    }
  }

  var photoRecord: PhotoRecord? {
    switch self {
    case .save(let value): PhotoRecord(value)
    case .pick(let value): PhotoRecord(value)
    case .attach(let value): PhotoRecord(value)
    default: nil
    }
  }
}

/// Checks JSON object keys before Codable can silently coalesce duplicates.
private struct SyncJSONShape {
  let bytes: [UInt8]
  var index = 0
  let decoder = JSONDecoder()

  /// Holds the UTF-8 bytes for one bounded operation body.
  init(_ text: String) { bytes = Array(text.utf8) }

  /// Validates the shapes and strings a decoder would otherwise skip as unknown fields.
  mutating func isValid() throws -> Bool {
    try value(depth: 0)
    skipWhitespace()
    return index == bytes.count
  }

  /// Advances past whitespace permitted by JSON.
  private mutating func skipWhitespace() {
    while index < bytes.count, [9, 10, 13, 32].contains(bytes[index]) { index += 1 }
  }

  /// Matches one structural byte after optional whitespace.
  private mutating func consume(_ byte: UInt8) -> Bool {
    skipWhitespace()
    guard index < bytes.count, bytes[index] == byte else { return false }
    index += 1
    return true
  }

  /// Traverses a value without interpreting its scalar representation.
  private mutating func value(depth: Int) throws {
    guard depth <= 128 else { throw SyncRecordBody.ReadError.invalid }
    if consume(123) {
      var keys: Set<Data> = []
      if consume(125) { return }
      repeat {
        let key = try string()
        guard keys.insert(Data(key.utf8)).inserted, consume(58) else {
          throw SyncRecordBody.ReadError.invalid
        }
        try value(depth: depth + 1)
      } while consume(44)
      guard consume(125) else { throw SyncRecordBody.ReadError.invalid }
    } else if consume(91) {
      if consume(93) { return }
      repeat { try value(depth: depth + 1) } while consume(44)
      guard consume(93) else { throw SyncRecordBody.ReadError.invalid }
    } else if index < bytes.count, bytes[index] == 34 {
      _ = try string()
    } else {
      let start = index
      while index < bytes.count, ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) {
        index += 1
      }
      let token = Data(bytes[start..<index])
      guard !token.isEmpty,
        (try? JSONSerialization.jsonObject(with: token, options: .fragmentsAllowed)) != nil
      else { throw SyncRecordBody.ReadError.invalid }
    }
  }

  /// Decodes a complete string and rejects embedded NUL and invalid UTF-16 escape pairs.
  private mutating func string() throws -> String {
    guard consume(34) else { throw SyncRecordBody.ReadError.invalid }
    let start = index - 1
    while index < bytes.count {
      let byte = bytes[index]
      index += 1
      if byte == 92 { index += 1 }
      if byte == 34 {
        let result = try decoder.decode(String.self, from: Data(bytes[start..<index]))
        guard !result.utf8.contains(0) else { throw SyncRecordBody.ReadError.invalid }
        return result
      }
    }
    throw SyncRecordBody.ReadError.invalid
  }
}

// The edit contract reserves this display label.
let recordUnnamedLabel = "名前なし"  // check-literals: allow Reserved wire value
