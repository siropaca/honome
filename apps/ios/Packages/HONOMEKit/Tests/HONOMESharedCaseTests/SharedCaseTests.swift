import CoreGraphics
import Foundation
import HONOMEAPI
import Testing

@testable import HONOMEDesign
@testable import HONOMEDomain

private struct DateLabelInput: Decodable {
  let day: DayKey
  let today: DayKey
}

/// Converts the day classification to the expected words in the shared examples.
private func dateLabelText(_ label: DayLabel) -> String {
  switch label {
  case .today: "今日"
  case .yesterday: "昨日"
  case .date(let date): date
  }
}

private func readPhotoOffsets(_ input: JSONValue) throws -> JSONValue {
  struct Input: Decodable {
    let photos: [PhotoOffsetInput]
    let records: [PhotoOffsetReference]
    let nowMs: Int64
  }
  let value = try input.read(Input.self)
  let result = inferPhotoOffsets(photos: value.photos, records: value.records, nowMs: value.nowMs)
  #expect(
    inferPhotoOffsets(photos: value.photos.reversed(), records: value.records, nowMs: value.nowMs)
      == result)
  #expect(
    inferPhotoOffsets(photos: value.photos, records: value.records.reversed(), nowMs: value.nowMs)
      == result)
  return try .write(result)
}

private struct MealCaseItem: Decodable {
  let id: String
  let mealId: String
  let leadId: String?
  let atMs: Int64
  let offsetMinutes: Int?
  let wallTime: String?
  let position: RecordPosition?
  let savedAtMs: Int64?
  let originalSha256: String?
  let removed: Bool
  let countsAsLatest: Bool?
  let clockSource: String?
  let basis: String?

  var projected: MealItem {
    .init(
      id: id, mealId: mealId,
      capture: .init(
        atMs: atMs, offsetMinutes: offsetMinutes, position: position, wallTime: wallTime),
      savedAtMs: savedAtMs ?? atMs, originalSha256: originalSha256, removed: removed,
      countsAsLatest: countsAsLatest ?? (clockSource != "meal"),
      leadId: leadId, basis: basis)
  }
}

private struct MealCaseInput: Decodable {
  let capture: RecordCapture
  let items: [MealCaseItem]
  let band: Bool?
  let mergedMealIds: Set<String>?
}

private func readMealCandidate(_ input: JSONValue) throws -> JSONValue {
  let value = try input.read(MealCaseInput.self)
  let items = value.items.map(\.projected)
  let result = mealCandidate(
    capture: value.capture, items: items, band: value.band ?? false,
    mergedMealIDs: value.mergedMealIds ?? [])
  #expect(
    mealCandidate(
      capture: value.capture, items: items.reversed(), band: value.band ?? false,
      mergedMealIDs: value.mergedMealIds ?? []) == result)
  return try .write(result)
}

private func forEachPermutation<Element>(
  _ values: [Element], visit: ([Element]) -> Void
) {
  if values.isEmpty {
    visit([])
    return
  }
  for index in values.indices {
    var rest = values
    let first = rest.remove(at: index)
    forEachPermutation(rest) { visit([first] + $0) }
  }
}

private func readAssignPickedPhotos(_ input: JSONValue) throws -> JSONValue {
  struct Input: Decodable {
    struct Photo: Decodable {
      let id: String
      let originalSha256: String
      let position: RecordPosition?
      let clock: PickedPhotoClock
      let isInJapan: Bool?
      let selectedTimeZone: String?
    }
    let items: [MealCaseItem]
    let photos: [Photo]
    let fixed: PickedMealConstraints?
    let now: PickedClock
    let opened: PickedClock?
  }
  let value = try input.read(Input.self)
  let records = value.items.map(\.projected)
  let offset = try #require(value.now.offsetMinutes)

  func assign(_ selection: [Input.Photo], records: [MealItem]) -> [PickedMealAssignment] {
    let estimates = inferPhotoOffsets(
      photos: selection.map {
        .init(
          id: $0.id, wallTime: $0.clock.wallTime, offsetMinutes: $0.clock.offsetMinutes,
          isInJapan: $0.isInJapan ?? false, selectedTimeZone: $0.selectedTimeZone ?? "Etc/UTC")
      },
      records: records.map {
        .init(atMs: $0.atMs, offsetMinutes: $0.capture.offsetMinutes, wallTime: $0.capture.wallTime)
      }, nowMs: value.now.atMs)
    let prepared = selection.map { photo in
      let times = pickedPhotoTimes(
        photo: photo.clock, opened: value.opened ?? value.now, nowMs: value.now.atMs,
        currentOffsetMinutes: offset, inferredOffsetMinutes: estimates[photo.id]?.offsetMinutes)
      return PickedMealPhoto(
        id: photo.id, originalSha256: photo.originalSha256,
        capture: .init(
          atMs: times.comparisonAtMs, offsetMinutes: times.item.offsetMinutes,
          position: photo.position, wallTime: times.item.wallTime))
    }
    return assignPickedPhotos(items: records, photos: prepared, fixed: value.fixed ?? .init())
  }

  let result = assign(value.photos, records: records)
  let reversed = Array(records.reversed())
  forEachPermutation(value.photos) { selection in
    #expect(assign(selection, records: records) == result)
    #expect(assign(selection, records: reversed) == result)
  }
  return try .write(result)
}

private func readPickedPhotoTimes(_ input: JSONValue) throws -> JSONValue {
  struct Input: Decodable {
    let photo: PickedPhotoClock
    let opened: PickedClock
    let nowMs: Int64
    let currentOffsetMinutes: Int
    let inferredOffsetMinutes: Int?
    let addition: PickedAdditionWindow?
  }
  let value = try input.read(Input.self)
  let times = pickedPhotoTimes(
    photo: value.photo, opened: value.opened, nowMs: value.nowMs,
    currentOffsetMinutes: value.currentOffsetMinutes,
    inferredOffsetMinutes: value.inferredOffsetMinutes,
    addition: value.addition)

  func clock(atMs: Int64?, offsetMinutes: Int?, wallTime: String?, source: String) -> JSONValue {
    .object([
      "atMs": atMs.map { .number(Double($0)) } ?? .null,
      "offsetMinutes": offsetMinutes.map { .number(Double($0)) } ?? .null,
      "wallTime": wallTime.map(JSONValue.string) ?? .null,
      "clockSource": .string(source),
    ])
  }

  return .object([
    "photo": clock(
      atMs: times.photo.atMs, offsetMinutes: times.photo.offsetMinutes,
      wallTime: times.photo.wallTime, source: times.photoSource.rawValue),
    "item": clock(
      atMs: times.item.atMs, offsetMinutes: times.item.offsetMinutes,
      wallTime: times.item.wallTime, source: times.itemSource.rawValue),
    "comparisonAtMs": .number(Double(times.comparisonAtMs)),
    "takenAtMs": times.takenAtMs.map { .number(Double($0)) } ?? .null,
    "countsAsLatest": .bool(times.countsAsLatest),
  ])
}

private func readOrderPickedMealItems(_ input: JSONValue) throws -> JSONValue {
  struct Input: Decodable {
    struct Existing: Decodable {
      let id: UUID
      let atMs: Int64
    }
    let existing: [Existing]
    let added: [AddedPickedItemOrder]
    let nowMs: Int64
  }
  let value = try input.read(Input.self)
  let ordered = orderPickedMealItems(
    existing: value.existing.map { ($0.id.uuidString.lowercased(), $0.atMs) }, added: value.added)
  let byID = Dictionary(uniqueKeysWithValues: value.added.map { ($0.id, $0) })
  var generated = value.existing.map {
    (itemId: $0.id, atMs: $0.atMs, label: $0.id.uuidString.lowercased())
  }
  for label in ordered {
    guard let item = byID[label] else { continue }
    let timestamp = addedItemIdTimestamp(
      nowMs: value.nowMs, atMs: item.atMs, items: generated.map { ($0.itemId, $0.atMs) })
    var bytes = Array(repeating: UInt8(0), count: 10)
    bytes[9] = UInt8(generated.count)
    let itemID = try uuidV7(timestampMs: timestamp, randomBytes: bytes)
    generated.append((itemID, item.atMs, label))
  }
  let display = orderPickedMealItems(
    existing: generated.map { ($0.itemId.uuidString.lowercased(), $0.atMs) }, added: [])
  let labels = Dictionary(
    uniqueKeysWithValues: generated.map { ($0.itemId.uuidString.lowercased(), $0.label) })
  #expect(display.map { labels[$0] } == ordered.map(Optional.some))
  return try .write(ordered)
}

private func readLatestMealItem(_ input: JSONValue) throws -> JSONValue {
  let value = try input.read(MealCaseInput.self)
  let items = value.items.map(\.projected)
  let anchors = items.map(\.anchor)
  let id = latestMealItem(anchors)?.id
  #expect(latestMealItem(anchors.reversed())?.id == id)
  return try .write([
    "itemId": id,
    "bandMealId": mealCandidate(capture: value.capture, items: items, band: true),
    "cameraMealId": mealCandidate(capture: value.capture, items: items),
  ])
}

private func readFirstRecordedItem(_ input: JSONValue) throws -> JSONValue {
  let items = try input.read([RecordedItemOrder].self)
  let id = firstRecordedItem(items, order: { $0 })?.id
  #expect(firstRecordedItem(items.reversed(), order: { $0 })?.id == id)
  return try .write(id)
}

/// How each function reads a case's input and answers it, for the rules of every package
/// (packages/domain, packages/design).
private let readers: [String: @Sendable (JSONValue) throws -> JSONValue] = [
  "assignPickedPhotos": readAssignPickedPhotos,
  "pickedPhotoTimes": readPickedPhotoTimes,
  "orderPickedMealItems": readOrderPickedMealItems,
  "resolveRecordArrangements": readRecordArrangements,
  "pairNameChoices": readPairNameChoices,
  "adjacentRecordMeals": readAdjacentRecordMeals,
  "inferPhotoOffsets": readPhotoOffsets,
  "displayedMemo": { input in
    struct Input: Decodable { let text: String? }
    return displayedMemo(try input.read(Input.self).text).map(JSONValue.string) ?? .null
  },
  "finalizeMemo": { input in
    struct Input: Decodable {
      let text: String
      let previous: String?
      let `repeat`: Int?
      let prefix: String?
      let suffix: String?
    }
    let value = try input.read(Input.self)
    let text =
      (value.prefix ?? "") + String(repeating: value.text, count: value.repeat ?? 1)
      + (value.suffix ?? "")
    switch finalizeMemo(text, previous: value.previous) {
    case .unchanged: return .object(["kind": .string("unchanged")])
    case .tooLong: return .object(["kind": .string("tooLong")])
    case .invalidText: return .object(["kind": .string("invalidText")])
    case .changed(let memo):
      return .object([
        "kind": .string("changed"),
        value.repeat == nil ? "value" : "bytes":
          value.repeat == nil
          ? memo.map(JSONValue.string) ?? .null
          : .number(Double(memo?.utf8.count ?? 0)),
      ])
    }
  },
  "mealMemos": { input in
    struct Input: Decodable {
      let text: String?
      let edits: [MealMemoEdit]?
    }
    let value = try input.read(Input.self)
    if let edits = value.edits { return try .write(resolveMealMemo(edits)?.op) }
    let normalized = try normalizeMealMemo(value.text ?? "")
    return .object([
      "value": normalized.map(JSONValue.string) ?? .null,
      "excerpt": mealMemoExcerpt(normalized).map(JSONValue.string) ?? .null,
    ])
  },
  "normalizeItemName": { input in
    struct Input: Decodable {
      let text: String
      let unnamedLabel: String
    }
    let value = try input.read(Input.self)
    return try .write(normalizeItemName(value.text, unnamedLabel: value.unnamedLabel))
  },
  "resolveItemEdits": { input in
    let result = try resolveItemEdits(input.read([ItemEdit].self))
    return .object([
      "name": .object([
        "value": result.name.value.map(JSONValue.string) ?? .null,
        "changedAt": result.name.changedAt.map { .number(Double($0)) } ?? .null,
      ]),
      "memo": .object([
        "value": result.memo.value.map(JSONValue.string) ?? .null,
        "changedAt": result.memo.changedAt.map { .number(Double($0)) } ?? .null,
      ]),
      "feeling": .object([
        "value": result.feeling.answer.map { .string($0.rawValue) } ?? .null,
        "changedAt": result.feeling.changedAt.map { .number(Double($0)) } ?? .null,
        "answeredAt": result.feeling.answeredAt.map { .number(Double($0)) } ?? .null,
      ]),
    ])
  },
  "feelingQuestion": { input in
    try .write(feelingQuestion(input.read(FeelingQuestionInput.self)))
  },
  "mergeMealQuestion": { input in
    struct Input: Decodable {
      let left: MealQuestionState?
      let right: MealQuestionState?
    }
    let value = try input.read(Input.self)
    let merged = mergeMealQuestion(value.left, value.right)
    #expect(mergeMealQuestion(value.right, value.left) == merged)
    return try .write(merged)
  },
  "nextItemEditChangedAt": { input in
    struct Input: Decodable {
      let nowMs: Int64
      let observedChangedAt: [Int64?]
    }
    let value = try input.read(Input.self)
    return try .write(
      nextItemEditChangedAt(nowMs: value.nowMs, observedChangedAt: value.observedChangedAt))
  },
  "showsUnsent": { input in
    struct Input: Decodable {
      let firstPendingAtMs: Int64?
      let nowMs: Int64
      let online: Bool
    }
    let value = try input.read(Input.self)
    return .bool(
      showsUnsent(
        firstPendingAtMs: value.firstPendingAtMs, nowMs: value.nowMs, online: value.online))
  },
  "offeredShops": { input in
    struct Input: Decodable {
      let shops: [RecordShop]
      let position: RecordPosition?
      let query: String
    }
    let value = try input.read(Input.self)
    let result = offeredShops(shops: value.shops, position: value.position, query: value.query)
    return .object([
      "ids": .array(result.ids.map(JSONValue.string)),
      "exactId": result.exactId.map(JSONValue.string) ?? .null,
    ])
  },
  "dayHeading": { input in
    let value = try input.read(DateLabelInput.self)
    return .string(dateLabelText(dayHeading(value.day, today: value.today)))
  },
  "shortDay": { input in
    let value = try input.read(DateLabelInput.self)
    return .string(dateLabelText(shortDay(value.day, today: value.today)))
  },
  "daysBetween": { input in
    let value = try input.read(DateLabelInput.self)
    return try .write(daysBetween(value.day, value.today))
  },
  "clockTime": { input in
    struct Input: Decodable {
      let hour: Int
      let minute: Int
    }
    let value = try input.read(Input.self)
    return .string(clockTime(hour: value.hour, minute: value.minute))
  },
  "dayNote": { input in
    let value = try input.read(DateLabelInput.self)
    return .string(dayNote(value.day, today: value.today))
  },
  "dayOf": { input in
    struct Input: Decodable {
      let atMs: Int64
      let offsetMinutes: Int?
    }
    let value = try input.read(Input.self)
    return try .write(dayOf(atMs: value.atMs, offsetMinutes: value.offsetMinutes))
  },
  "isRecordable": { input in
    struct Input: Decodable {
      let photoCount: Int
      let name: String?
    }
    let value = try input.read(Input.self)
    return .bool(isRecordable(photoCount: value.photoCount, name: value.name))
  },
  "addedItemIdTimestamp": { input in
    struct Input: Decodable {
      struct Item: Decodable {
        let itemId: UUID
        let atMs: Int64
      }
      let nowMs: Int64
      let atMs: Int64
      let items: [Item]
    }
    let value = try input.read(Input.self)
    let items = value.items.map { (itemId: $0.itemId, atMs: $0.atMs) }
    return try .write(addedItemIdTimestamp(nowMs: value.nowMs, atMs: value.atMs, items: items))
  },
  "firstRecordedItem": readFirstRecordedItem,
  "latestMealItem": readLatestMealItem,
  "mealCandidate": readMealCandidate,
  "mealCandidateRule4": readMealCandidate,
  "winningPlace": { input in
    struct Input: Decodable {
      let mealId: String
      let decisions: [RecordPlaceDecision]
    }
    let value = try input.read(Input.self)
    return try .write(winningPlace(mealID: value.mealId, decisions: value.decisions))
  },
  "shopName": { input in
    try .write(shopName(input.read(String.self)))
  },
  "unsentItems": { input in
    struct Input: Decodable {
      let operations: [PendingRecordOperation]
      let reuploadItemIds: [String]
      let visibleItemIds: [String]?
    }
    let value = try input.read(Input.self)
    return try .write(
      unsentItems(
        operations: value.operations, reuploadItemIDs: value.reuploadItemIds,
        visibleItemIDs: value.visibleItemIds))
  },
  "recordDayClock": { input in
    struct Input: Decodable {
      let atMs: Int64?
      let offsetMinutes: Int?
      let wallTime: String?
    }
    let value = try input.read(Input.self)
    return try .write(
      recordDayClock(atMs: value.atMs, offsetMinutes: value.offsetMinutes, wallTime: value.wallTime)
    )
  },
  "recordDayMealOrder": { input in
    struct Input: Decodable {
      let id: String
      let atMs: Int64
      let offsetMinutes: Int?
      let isCurrent: Bool
    }
    let meals = try input.read([Input].self).map { value in
      RecordDayMealOrder(
        id: value.id, atMs: value.atMs,
        clock: recordDayClock(atMs: value.atMs, offsetMinutes: value.offsetMinutes),
        isCurrent: value.isCurrent)
    }
    return try .write(meals.sorted(by: recordDayMealPrecedes).map(\.id))
  },
  "minuteOfDay": { input in
    .number(Double(minuteOfDay(hour: try input.int("hour"), minute: try input.int("minute"))))
  },
  "scaledSpace": { input in
    let ratio = try input.number("body") / input.number("defaultBody")
    return .number(
      Double(Tokens.Space.scaled(CGFloat(try input.number("space")), bodyRatio: CGFloat(ratio))))
  },
  "noticeEmail": { input in
    .string(noticeEmail(try input.read(String.self)))
  },
  "uuidV7": { input in
    struct Input: Decodable {
      let timestampMs: Int64
      let randomBytes: [UInt8]
    }
    let value = try input.read(Input.self)
    return .string(
      try uuidV7(timestampMs: value.timestampMs, randomBytes: value.randomBytes).uuidString
        .lowercased())
  },
  "effectiveConsent": { input in
    struct Input: Decodable {
      let purpose: ConsentPurpose
      let events: [ConsentEvent]
    }
    let value = try input.read(Input.self)
    return try .write(effectiveConsent(purpose: value.purpose, events: value.events))
  },
  "launchDecision": { input in
    struct Input: Decodable {
      struct Database: Decodable {
        enum State: String, Decodable { case missing, unreadable, ready }
        let state: State
        let account: SessionTicket?
        let status: BuildStatus?
      }
      let protectedDataAvailable: Bool
      let build: Int
      let database: Database
      let session: SessionTicket?
    }
    let value = try input.read(Input.self)
    let db: LaunchDatabase =
      switch value.database.state {
      case .missing: .missing
      case .unreadable: .unreadable
      case .ready: .ready(account: value.database.account, status: value.database.status)
      }
    return try .write(
      launchDecision(
        protectedDataAvailable: value.protectedDataAvailable, build: value.build,
        database: db, session: value.session))
  },
  "signInOutcome": { input in
    struct Input: Decodable {
      let stage: SignInStage
      let event: Event
      struct Event: Decodable {
        enum Kind: String, Decodable { case preflight, google, network, http, retry }
        let kind: Kind
        let connected: Bool?
        let result: GoogleResult?
        let error: String?
        let status: Int?
        let code: String?
        let idTokenRemainingMs: Double?
        let attemptRemainingMs: Double?
        let hasChosenAccount: Bool?
      }
    }
    let value = try input.read(Input.self)
    let event = value.event
    let rule: SignInEvent =
      switch event.kind {
      case .preflight: .preflight(connected: event.connected)
      case .google: .google(try #require(event.result))
      case .network: .network(connected: event.connected, error: try #require(event.error))
      case .http: .http(status: try #require(event.status), code: event.code)
      case .retry:
        .retry(
          idTokenRemainingMs: event.idTokenRemainingMs,
          attemptRemainingMs: event.attemptRemainingMs,
          hasChosenAccount: try #require(event.hasChosenAccount))
      }
    return .string(signInOutcome(stage: value.stage, event: rule).rawValue)
  },
  "diagnosticOwner": { input in
    struct Input: Decodable {
      struct Period: Decodable {
        let accountId: String
        let startedAt: Date
        let endedAt: Date?
      }
      struct Occurrence: Decodable {
        let occurredAt: Date?
        let startedAt: Date
        let endedAt: Date
      }
      let periods: [Period]
      let occurrence: Occurrence
    }
    let value = try input.read(Input.self)
    let periods = value.periods.map {
      SignInPeriod(accountId: $0.accountId, startedAt: $0.startedAt, endedAt: $0.endedAt)
    }
    let occurred = value.occurrence
    return diagnosticOwner(
      periods: periods,
      occurrence: .init(
        occurredAt: occurred.occurredAt, startedAt: occurred.startedAt, endedAt: occurred.endedAt)
    ).map(JSONValue.string) ?? .null
  },
  "welcomeFrame": { input in
    struct Input: Decodable {
      let tMs: Double
      let pauseMs: Double?
      let resumeFromMs: Double?
    }
    let value = try input.read(Input.self)
    return try .write(
      welcomeFrame(
        value.tMs / 1000, pausedAt: value.pauseMs.map { $0 / 1000 } ?? .infinity,
        pin: value.resumeFromMs.map { WelcomePin(resumingFrom: $0 / 1000) }))
  },

]

@Suite("Shared cases")
struct SharedCaseTests {
  @Test("the case files can be read")
  func readable() throws {
    let files = try SharedCases.load()
    #expect(!files.isEmpty, "there are shared cases to run")
  }

  @Test(
    "each file has a reader, is named after its function and keeps the shape",
    arguments: SharedCases.files)
  func fileShape(file: CaseFile) {
    #expect(
      readers[file.function] != nil,
      "no reader for \(file.function) (\(file.path))")
    #expect(file.path.hasSuffix("/\(file.function).json"), "named after another function")
    #expect(!file.usesIn, "a key is named \"in\"")
    let names = file.cases.map(\.name)
    #expect(Set(names).count == names.count, "two cases share a name")
  }

  @Test("the rule answers as the case expects", arguments: SharedCases.files.flatMap(\.cases))
  func answers(sharedCase: SharedCase) throws {
    let read = try #require(readers[sharedCase.function])
    let actual = try read(sharedCase.input)
    #expect(
      actual.matches(
        sharedCase.expected, tolerance: sharedCase.function == "welcomeFrame" ? 1e-9 : 0))
  }
}

extension JSONValue {
  func read<T: Decodable>(_ type: T.Type) throws -> T {
    try APICodec.decoder().decode(type, from: JSONEncoder().encode(self))
  }

  static func write<T: Encodable>(_ value: T) throws -> Self {
    try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(value))
  }

  fileprivate func matches(_ expected: Self, tolerance: Double) -> Bool {
    switch (self, expected) {
    case (.number(let left), .number(let right)): abs(left - right) <= tolerance
    case (.array(let left), .array(let right)):
      left.count == right.count
        && zip(left, right).allSatisfy { $0.matches($1, tolerance: tolerance) }
    case (.object(let left), .object(let right)):
      left.keys == right.keys
        && left.allSatisfy { key, value in
          right[key].map { value.matches($0, tolerance: tolerance) } == true
        }
    default: self == expected
    }
  }
}
