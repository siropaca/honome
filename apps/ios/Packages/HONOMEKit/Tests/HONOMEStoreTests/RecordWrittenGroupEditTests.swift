import Foundation
import GRDB
import HONOMEAPI
import HONOMEDomain
import Testing

@testable import HONOMEStore

@Suite struct RecordWrittenGroupEditTests: RecordReviewFixture {
  let workspace = ReviewWorkspace()
  private let unnamed = "Unnamed"  // check-literals: allow test input
  private let groupName = "Set meal"  // check-literals: allow test input
  private let groupMemo = "Shared memo"  // check-literals: allow test input

  enum Composition: CaseIterable {
    case photos, writtenFirst, photoFirst, written

    var methods: [ArrangementMethod] {
      switch self {
      case .photos: [.camera, .camera]
      case .writtenFirst: [.written, .camera]
      case .photoFirst: [.camera, .written]
      case .written: [.written, .written]
      }
    }
  }

  @Test(arguments: Composition.allCases)
  func removingOneOfTwoWhileEditingLeavesNoGroupToSeparate(_ composition: Composition) async throws
  {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: composition.methods)
    let anchor = ids[0]
    let group = try await pair(storage, meal: meal)
    let shown = try await review(storage, meal: meal)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(anchor))
    draft.name = groupName
    draft.memo = groupMemo
    draft.setFeelingAnswer(.love, answeredAt: fixtureTime + 2_100)

    try await deliver(storage, [wire(removal(ids[1]))])
    #expect(try await save(storage, draft) == .saved)
    let edit = try #require(try await queuedEdits(storage).last)
    #expect(edit.itemId == anchor.recordKey)
    #expect(edit.pairOp == (composition == .writtenFirst ? nil : group.pairOp?.recordKey))
    #expect(
      try await storage.commitArrangement(
        from: .init(shown), action: .apart(itemID: anchor), atMs: fixtureTime + 4_000)
        == .chooseAgain(.groupsChanged))
    let survivor = try #require(try await review(storage, meal: meal).items.first)
    #expect(survivor.isGrouped == false)
    #expect(survivor.name == (composition == .written ? ownName(0) : groupName))
    #expect(survivor.feeling == .love)
    #expect(survivor.memo == groupMemo)
  }

  @Test(arguments: Composition.allCases, [false, true])
  func editsStayOnTheirDestinationWhenSeparated(_ composition: Composition, apartFirst: Bool)
    async throws
  {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: composition.methods)
    let first = ids[0]
    let destination = composition == .writtenFirst ? ids[1] : first
    let group = try await pair(storage, meal: meal)
    let start = try await storage.itemEditContext(first)
    #expect(start.itemID == first)
    #expect(start.editItemID == destination)

    var draft = RecordEditDraftPayload(start: start)
    draft.name = groupName
    draft.memo = groupMemo
    draft.setFeelingAnswer(.love, answeredAt: fixtureTime + 2_000)
    let revision = try await storage.writeItemEditDraft(
      draft, expectedRevision: 0, updatedAt: fixtureTime + 2_000)
    if destination != first {
      #expect(try await storage.itemEditDraft(destination) == nil)
    }
    if apartFirst { try await separate(storage, meal: meal, item: first) }
    #expect(try await save(storage, draft, revision: revision) == .saved)
    #expect(try await storage.itemEditDraft(first) == nil)
    #expect(try await storage.itemEditDraftRevision(first) == revision + 1)

    let edit = try #require(try await queuedEdits(storage).last)
    #expect(edit.itemId == destination.recordKey)
    #expect(edit.pairOp == group.pairOp?.recordKey)
    if !apartFirst {
      let shown = try await review(storage, meal: meal)
      #expect(shown.items.first?.name == groupName)
      #expect(shown.items.first?.memo == groupMemo)
      #expect(shown.items.first?.feeling == .love)
      try await separate(storage, meal: meal, item: first)
    }
    let separated = try await review(storage, meal: meal)
    for (index, method) in composition.methods.enumerated() {
      let item = try #require(separated.items.first { $0.id == ids[index] })
      #expect(
        item.name
          == (method == .written ? ownName(index) : item.id == destination ? groupName : nil))
      #expect(item.feeling == (item.id == destination ? .love : nil))
      #expect(item.memo == (item.id == destination ? groupMemo : nil))
    }
    let other = try #require(ids.first { $0 != destination })
    _ = try await storage.removeItem(other, request: req(fixtureTime + 5_000, sheet: meal))
    let remaining = try await review(storage, meal: meal)
    #expect(remaining.items.map(\.id) == [destination])
    #expect(remaining.items.first?.feeling == .love)
  }

  @Test(arguments: [1, 2], [false, true])
  func openCardFindsASurvivingWriter(writtenCount: Int, legacyDraft: Bool) async throws {
    let storage = try openStorage()
    let (meal, ids) = try await seed(
      storage, methods: Array(repeating: .written, count: writtenCount) + [.camera])
    let anchor = ids[0]
    let photo = try #require(ids.last)
    let group = try await pair(storage, meal: meal)
    let start = try await storage.itemEditContext(anchor)
    // Starting without a destination matches the shape stored by older versions.
    let opening =
      legacyDraft
      ? RecordItemEditContext(
        itemID: start.itemID, mealID: start.mealID, fields: start.fields, pairOp: start.pairOp,
        originalEditTimes: start.originalEditTimes)
      : start
    var draft = RecordEditDraftPayload(start: opening)
    draft.name = " "
    draft.memo = groupMemo
    draft.setFeelingAnswer(.notForMe, answeredAt: fixtureTime + 2_100)
    let revision = try await storage.writeItemEditDraft(
      draft, expectedRevision: 0, updatedAt: fixtureTime + 2_200)

    let hiddenAt = fixtureTime + 8_000
    let hiddenEdit = try editBody(
      item: anchor, time: hiddenAt, name: ownName(0), feeling: .like, pair: nil)
    try await deliver(storage, [wire(hiddenEdit), wire(removal(photo))])
    let afterRemoval = try await review(storage, meal: meal)
    #expect(afterRemoval.items.first?.name == ownName(0))

    let reopened = try #require(try await storage.itemEditDraft(anchor))
    #expect(reopened.payload.start.editItemID == (legacyDraft ? nil : photo))
    #expect(reopened.revision == revision)
    await #expect(throws: RecordEditError.invalidText) {
      try await save(storage, reopened.payload, revision: revision)
    }
    #expect(try await storage.itemEditDraft(anchor) == reopened)
    #expect(try await queuedEdits(storage).isEmpty)

    draft = reopened.payload
    draft.name = groupName
    #expect(try await save(storage, draft, revision: revision) == .saved)
    let edit = try #require(try await queuedEdits(storage).last)
    #expect(edit.itemId == anchor.recordKey)
    #expect(edit.pairOp == (writtenCount == 1 ? nil : group.pairOp?.recordKey))
    #expect(recordMilliseconds(edit.changedAt) == hiddenAt + 1)
    let written = try await review(storage, meal: meal)
    #expect(written.items.first?.name == groupName)
    #expect(written.items.first?.memo == groupMemo)
    #expect(written.items.first?.feeling == .notForMe)
    if writtenCount == 2 {
      try await separate(storage, meal: meal, item: anchor)
      let separated = try await review(storage, meal: meal)
      #expect(separated.items.map(\.name) == [ownName(0), ownName(1)])
      #expect(separated.items.map(\.feeling) == [.notForMe, nil])
    }
  }

  @Test func underPhotoFeelingCanReplaceAnAnswerAfterTheWriterIsRemoved() async throws {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: [.written, .camera, .camera])
    let group = try await pair(storage, meal: meal)
    let round = try await storage.beginUnderPhotoFeeling(itemID: ids[0])
    try await storage.saveUnderPhotoFeelingAnswer(
      .like, in: round, atMs: fixtureTime + 2_100, offsetMinutes: 540)
    let firstEdit = try #require(try await queuedEdits(storage).last)
    #expect(firstEdit.itemId == ids[1].recordKey)
    #expect(firstEdit.pairOp == group.pairOp?.recordKey)
    try await deliver(storage, [wire(removal(ids[1]))])
    try await storage.saveUnderPhotoFeelingAnswer(
      .love, in: round, atMs: fixtureTime + 2_200, offsetMinutes: 540)
    await storage.finishUnderPhotoFeeling(round)
    let edits = try await queuedEdits(storage)
    #expect(edits.map(\.itemId) == [ids[2].recordKey])
    #expect(edits.first?.pairOp == group.pairOp?.recordKey)
    try await separate(storage, meal: meal, item: ids[0])
    let separated = try await review(storage, meal: meal)
    #expect(separated.items.map(\.feeling) == [nil, .love])
  }

  enum CardField: CaseIterable { case name, memo, feeling }

  @Test(arguments: CardField.allCases)
  func finishingAnOpenCardCarriesItsOtherFieldsToTheSurvivingItem(_ field: CardField)
    async throws
  {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: [.written, .camera])
    let written = ids[0]
    let photo = ids[1]
    var photoDraft = RecordEditDraftPayload(start: try await storage.itemEditContext(photo))
    photoDraft.name = groupName
    photoDraft.memo = groupMemo
    photoDraft.setFeelingAnswer(.like, answeredAt: fixtureTime + 1_000)
    #expect(try await save(storage, photoDraft, atMs: fixtureTime + 1_000) == .saved)
    let group = try await pair(storage, meal: meal, selectedName: photo)
    let start = try await storage.itemEditContext(group.id)
    #expect(start.editItemID == photo)
    #expect(start.fields.name.value == groupName)
    #expect(start.fields.memo.value == groupMemo)
    #expect(start.fields.feeling.answer == .like)

    var draft = RecordEditDraftPayload(start: start)
    switch field {
    case .name: draft.name = "New name"
    case .memo: draft.memo = "New memo"
    case .feeling: draft.setFeelingAnswer(.love, answeredAt: fixtureTime + 2_100)
    }
    try await deliver(storage, [wire(removal(photo))])
    #expect(try await save(storage, draft) == .saved)

    let item = try #require(try await review(storage, meal: meal).items.first)
    #expect(item.id == written)
    #expect(item.name == draft.name)
    #expect(item.memo == draft.memo)
    #expect(item.feelingAnswer == draft.feelingAnswer)
    #expect(item.feelingAnsweredAt == draft.feelingAnsweredAt)
    let edit = try #require(try await queuedEdits(storage).last)
    #expect(edit.itemId == written.recordKey && edit.pairOp == nil)
    #expect(edit.name?.value == draft.name)
    #expect(edit.memo?.value == draft.memo)
    #expect(edit.feeling?.value?.rawValue == draft.feelingAnswer?.rawValue)
  }

  @Test(arguments: Composition.allCases)
  func removalReportsOriginalsAndPhotos(_ composition: Composition) async throws {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: composition.methods)
    let unpaired = try #require(try await storage.removalConfirmation(for: .item(ids[0])))
    #expect(unpaired.memberCount == 1)
    #expect(unpaired.isWrittenOnly == (composition.methods[0] == .written))
    _ = try await pair(storage, meal: meal)
    for target in [RecordRemovalTarget.item(ids[0]), .meal(meal)] {
      let shown = try #require(try await storage.removalConfirmation(for: target))
      let photoCount = composition.methods.filter { $0 == .camera }.count
      #expect(shown.items.count == 1)
      #expect(shown.items.first?.memberCount == 2)
      #expect(shown.memberCount == 2)
      #expect(shown.photoCount == photoCount)
      #expect(shown.writtenWithoutPhotoCount == 2 - photoCount)
      #expect(shown.isWrittenOnly == (photoCount == 0))
      #expect(shown.canRemove)
    }
    let target: RecordRemovalTarget = composition == .written ? .meal(meal) : .item(ids[0])
    let confirmation = try #require(try await storage.removalConfirmation(for: target))
    #expect(try await storage.locationJobs(atMs: fixtureTime + 3_000).count == ids.count)
    let result = try await storage.remove(
      confirmation, request: req(fixtureTime + 4_000, sheet: meal))
    guard case .removed(let removal) = result else {
      Issue.record("Expected removal")
      return
    }
    #expect(removal.closedMeal)
    #expect(removal.retiredPhotos.count == confirmation.photoCount)
    #expect(try await storage.mealSnapshot(id: meal) == nil)
    let pending = try await storage.read { db, owner in
      try Int.fetchOne(
        db, sql: "SELECT count(*) FROM pending_fixes WHERE account_id = ?", arguments: [owner])
    }
    #expect(pending == 0)
    let remainingCreates = try await storage.read { db, owner in
      try Int.fetchOne(
        db,
        sql: "SELECT count(*) FROM outbox WHERE account_id = ? AND kind IN ('save', 'write')",
        arguments: [owner])
    }
    #expect(remainingCreates == 0)
  }

  @Test func removingWrittenItemErasesItsRetainedName() async throws {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: [.written, .camera])
    let item = ids[0]
    try await storage.write { db, owner in
      let write = try #require(
        try Row.fetchOne(
          db, sql: "SELECT op, body FROM outbox WHERE account_id = ? AND kind = 'write'",
          arguments: [owner]))
      let raw: Data = write["body"]
      let digest = OriginalPhoto.digest(raw)
      let op: String = write["op"]
      try db.execute(
        sql: """
          INSERT INTO inbox (account_id, seq, op, kind, raw, digest, applied, reason)
          VALUES (?, 1, ?, 'write', ?, ?, 0, 'unknown_kind')
          """, arguments: [owner, op, raw, digest])
      try db.execute(
        sql: "INSERT INTO retained_changes VALUES (?, ?, 'write', ?, ?, 'unknown_kind')",
        arguments: [owner, op, raw, digest])
    }
    let context = try #require(
      try await storage.removalContext(item, request: req(fixtureTime + 4_000)))
    let result = try await storage.removeItem(
      item, request: req(fixtureTime + 4_000), expected: context)
    #expect(!result.closedMeal)
    #expect(result.retiredPhotos.isEmpty)
    #expect(try await review(storage, meal: meal).items.map(\.id) == [ids[1]])
    try await storage.read { db, owner in
      let inbox = try #require(
        try Row.fetchOne(
          db,
          sql: "SELECT raw, applied, reason, suppressed_item_id FROM inbox WHERE account_id = ?",
          arguments: [owner]))
      #expect((inbox["raw"] as Data?) == nil)
      #expect((inbox["applied"] as Bool))
      #expect((inbox["reason"] as String?) == nil)
      #expect((inbox["suppressed_item_id"] as String?) == item.recordKey)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM retained_changes") == 0)
    }
  }

  @Test func changedHiddenNameRequiresAnotherConfirmation() async throws {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: [.camera, .written])
    let group = try await pair(storage, meal: meal)
    var draft = RecordEditDraftPayload(start: try await storage.itemEditContext(ids[0]))
    draft.name = groupName
    _ = try await save(storage, draft)
    let shown = try await review(storage, meal: meal)
    let remove = try #require(try await storage.removalConfirmation(for: .item(ids[0])))
    try await deliver(
      storage, [wire(editBody(item: ids[1], time: fixtureTime + 3_500, name: "Changed"))])
    let latest = try await review(storage, meal: meal)
    #expect(latest.items.first?.name == groupName)
    #expect(latest.items.first?.pairOp == group.pairOp)
    #expect(
      try await storage.commitArrangement(
        from: .init(shown), action: .apart(itemID: ids[0]), atMs: fixtureTime + 4_000)
        == .chooseAgain(.namesChanged))
    guard
      case .confirmationChanged = try await storage.remove(
        remove, request: req(fixtureTime + 4_000))
    else {
      Issue.record("Expected a refreshed confirmation")
      return
    }
    try await separate(storage, meal: meal, item: ids[0])
  }

  enum DeliveryOrder: CaseIterable { case editsFirst, arrangementFirst, removalFirst }

  @Test(arguments: DeliveryOrder.allCases)
  func legacyEditsAndRemovalConverge(_ order: DeliveryOrder) async throws {
    let storage = try openStorage()
    let (meal, ids) = try await seed(storage, methods: [.written, .camera, .written])
    let keys = ids.map(\.recordKey)
    let pair = try PairArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 2_000),
      from: meal.recordKey, itemId: keys[0], items: keys, nameOp: nil, feelingOp: nil)
    let apart = try ApartArrangeRecordBody(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(fixtureTime + 4_000),
      from: meal.recordKey, itemId: keys[0], items: keys)
    let clearPhoto = try wire(
      editBody(item: ids[1], time: fixtureTime + 3_000, name: nil, pair: pair.op))
    let clearWritten = try wire(
      editBody(item: ids[0], time: fixtureTime + 3_100, name: nil, feeling: .like))
    let latestName = "Renamed dish"  // check-literals: allow test input
    let renameWritten = try wire(
      editBody(item: ids[0], time: fixtureTime + 2_900, name: latestName))
    let pairWire = try wire(pair, kind: "arrange", op: pair.op)
    let apartWire = try wire(apart, kind: "arrange", op: apart.op)
    let remove = try wire(removal(ids[1]))
    let sequence =
      switch order {
      case .editsFirst: [clearWritten, clearPhoto, renameWritten, pairWire, remove, apartWire]
      case .arrangementFirst:
        [pairWire, clearPhoto, apartWire, renameWritten, clearWritten, remove]
      case .removalFirst: [remove, apartWire, clearPhoto, pairWire, clearWritten, renameWritten]
      }
    try await deliver(storage, sequence) {
      let current = try await review(storage, meal: meal)
      #expect(current.items.allSatisfy { !$0.isWrittenWithoutPhoto || $0.name?.isEmpty == false })
    }
    let final = try await review(storage, meal: meal)
    #expect(final.items.map(\.id) == [ids[0], ids[2]])
    #expect(final.items.map(\.name) == [latestName, ownName(2)])
    #expect(final.items.map(\.feeling) == [.like, nil])
  }

  private func ownName(_ index: Int) -> String { "Written \(index)" }

  private func seed(_ storage: RecordStorage, methods: [ArrangementMethod]) async throws
    -> (meal: UUID, ids: [UUID])
  {
    let installation = try #require(
      try await storage.read { db, _ in
        try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1")
          .flatMap(UUID.init(uuidString:))
      })
    var meal: UUID?
    var ids: [UUID] = []
    for (index, method) in methods.enumerated() {
      let at = fixtureTime + Int64(index)
      let capture = try CaptureContext(
        itemID: rid(at), photoID: rid(at), atMs: at, offsetMinutes: 540, timeZone: nil,
        position: nil, appVersion: "1", build: 478, installID: installation)
      let saved = try await take(storage, capture, .init(mode: index == 0 ? .new : .join))
      meal = saved.mealID
      ids.append(capture.itemID)
      if method == .written {
        // The local written-save transaction is implemented separately from the edit and removal paths.
        let name = ownName(index)
        try await storage.write { db, owner in
          try db.execute(
            sql: """
              UPDATE items SET method = 'written' WHERE account_id = :owner AND item_id = :item;
              DELETE FROM item_photos WHERE account_id = :owner AND item_id = :item;
              INSERT INTO item_edits (account_id, item_id, op, field, value, changed_at)
                SELECT account_id, item_id, save_id, 'name', :name, at FROM items
                WHERE account_id = :owner AND item_id = :item;
              UPDATE outbox SET kind = 'write', body = CAST(json_object(
                'item', json_object('itemId', :item), 'name', json_object('value', :name)) AS BLOB)
              WHERE account_id = :owner AND op = (
                SELECT save_id FROM items WHERE account_id = :owner AND item_id = :item);
              """, arguments: ["owner": owner, "item": capture.itemID.recordKey, "name": name])
        }
      }
    }
    return (try #require(meal), ids)
  }

  private func review(_ storage: RecordStorage, meal: UUID) async throws -> RecordMealReview {
    try #require(try await storage.mealSnapshot(id: meal))
  }

  private func pair(_ storage: RecordStorage, meal: UUID, selectedName: UUID? = nil)
    async throws -> RecordItemView
  {
    let source = RecordArrangementMeal(try await review(storage, meal: meal))
    let ids = Set(source.items.map(\.id))
    let name = selectedName ?? source.nameChoices(selected: ids).first?.itemID
    let result = try await storage.commitArrangement(
      from: source, action: .pair(selected: ids, selectedName: name), atMs: fixtureTime + 2_000)
    guard case .saved = result else { throw RecordStoreError.notFound }
    return try #require(try await review(storage, meal: meal).items.first)
  }

  private func separate(_ storage: RecordStorage, meal: UUID, item: UUID) async throws {
    let result = try await storage.commitArrangement(
      from: .init(try await review(storage, meal: meal)), action: .apart(itemID: item),
      atMs: fixtureTime + 4_000)
    guard case .saved = result else { throw RecordStoreError.notFound }
  }

  private func save(
    _ storage: RecordStorage, _ draft: RecordEditDraftPayload, revision: Int64 = 0,
    atMs: Int64 = fixtureTime + 3_000
  ) async throws -> RecordEditCompletion {
    try await storage.completeItemEdit(
      draft, expectedRevision: revision, unnamedLabel: unnamed,
      atMs: atMs, offsetMinutes: 540)
  }

  private func queuedEdits(_ storage: RecordStorage) async throws -> [EditRecordBody] {
    try await storage.read { db, owner in
      try Data.fetchAll(
        db,
        sql:
          "SELECT body FROM outbox WHERE account_id = ? AND kind = 'edit' ORDER BY enqueued_at, op",
        arguments: [owner]
      ).map { try APICodec.decoder().decode(EditRecordBody.self, from: $0) }
    }
  }

  private func editBody(
    item: UUID, time: Int64, name: String?, feeling: EditRecordBodyFeelingValue? = nil,
    pair: String? = nil
  ) throws -> EditRecordBody {
    try .init(
      owner: ticket.accountId, op: rid().recordKey, changedAt: recordDate(time),
      itemId: item.recordKey, pairOp: pair, installId: install.recordKey, build: 1129,
      offsetMin: 540,
      name: .init(value: name),
      feeling: feeling.map { .init(value: $0, answeredAt: recordDate(time), surface: "card") })
  }

  private func removal(_ item: UUID) throws -> RemoveRecordBody {
    let at = recordDate(fixtureTime + 3_200)
    return try .init(
      owner: ticket.accountId, op: rid().recordKey, changedAt: at, itemId: item.recordKey,
      removedAt: at, photoId: nil)
  }

  private struct Wire {
    let op: String
    let kind: String
    let bytes: Data
  }

  private func wire(_ body: some Encodable, kind: String, op: String) throws -> Wire {
    try .init(op: op, kind: kind, bytes: APICodec.encoder().encode(body))
  }

  private func wire(_ body: EditRecordBody) throws -> Wire {
    try wire(body, kind: body.kind, op: body.op)
  }

  private func wire(_ body: RemoveRecordBody) throws -> Wire {
    try wire(body, kind: body.kind, op: body.op)
  }

  private func deliver(
    _ storage: RecordStorage, _ messages: [Wire],
    afterEach: () async throws -> Void = {}
  ) async throws {
    let epoch = UUID().recordKey
    try await storage.acceptSyncHead(
      .init(
        owner: ticket.accountId, epoch: epoch, high: messages.count, needPhotoIds: [], more: false))
    for (index, message) in messages.enumerated() {
      let seq = index + 1
      let entry = RecordSyncPerformanceTests.entry(seq, message.op, message.kind, message.bytes)
      try await storage.receiveSyncPage(
        .init(
          owner: ticket.accountId, epoch: epoch, high: messages.count, entries: [entry], more: false
        ),
        through: seq)
      try await afterEach()
    }
  }
}
