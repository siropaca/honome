import Foundation
import GRDB
import HONOMEAPI

/// Authorization scoped to adding assets.
public enum RecordRollAuthorization: Sendable { case allowed, notDetermined, denied, restricted }

/// Reasons the caller may request an addition.
public enum RecordRollIntent: Sendable { case automatic, download }

/// The outcome the screen can present for its current request.
public enum RecordRollOutcome: Equatable, Sendable {
  case pending
  case permissionNeeded
  case denied
  case written(localID: String)
  case failed(uncertain: Bool)
  case unavailable
}

/// Photos committed the resource but did not identify the newly created asset.
public enum RecordPhotoLibraryError: Error, Equatable { case missingIdentifier }

/// An immutable handoff to Photos. The data remains valid even if the record is removed.
public struct RecordRollPhoto: Sendable {
  public let bytes: Data
  public let capturedAt: Date?
  public let position: CapturePosition?
  public let timeZone: TimeZone?

  /// Supplies raw original bytes and the metadata known immediately before submission.
  public init(bytes: Data, capturedAt: Date?, position: CapturePosition?, timeZone: TimeZone?) {
    self.bytes = bytes
    self.capturedAt = capturedAt
    self.position = position
    self.timeZone = timeZone
  }
}

/// The only OS operations needed to write to the camera roll.
public protocol RecordPhotoLibrary: Sendable {
  /// Reads current add-only authorization without prompting.
  func authorization() async -> RecordRollAuthorization

  /// Requests add-only permission when the caller explicitly decides to ask.
  func requestAuthorization() async -> RecordRollAuthorization

  /// Adds one immutable photo and synchronously provides its placeholder before completion.
  func add(_ photo: RecordRollPhoto, placeholder: @escaping @Sendable (String) -> Void) async throws
    -> String
}

/// Joins additions per photo and never holds record storage across an OS await.
public actor RecordCameraRoll {
  private let storage: RecordStorage
  private let installID: UUID
  private let library: any RecordPhotoLibrary
  private let nowMs: @Sendable () -> Int64
  private let didDownload: @Sendable () -> Void
  private var files: [UUID: Task<RecordRollOutcome, Error>] = [:]
  private var permission: Task<RecordRollAuthorization, Never>?

  /// Creates the account-scoped coordinator with explicit installation identity and Photos dependency.
  public init(
    storage: RecordStorage, installID: UUID, library: any RecordPhotoLibrary,
    didDownload: @escaping @Sendable () -> Void = {},
    nowMs: @escaping @Sendable () -> Int64 = {
      Int64((Date.now.timeIntervalSince1970 * 1000).rounded())
    }
  ) {
    self.storage = storage
    self.installID = installID
    self.library = library
    self.nowMs = nowMs
    self.didDownload = didDownload
  }

  /// Creates a coordinator for the current local installation.
  public static func current(
    storage: RecordStorage, library: any RecordPhotoLibrary,
    didDownload: @escaping @Sendable () -> Void = {}
  ) async throws -> RecordCameraRoll {
    let localID = try await storage.read { db, _ in
      try String.fetchOne(db, sql: "SELECT install_id FROM install WHERE id = 1")
    }
    guard let install = localID.flatMap(UUID.init(uuidString:)) else {
      throw RecordStoreError.unavailable
    }
    return .init(storage: storage, installID: install, library: library, didDownload: didDownload)
  }

  /// Asks only on this explicit call and joins other requests for the same authorization.
  public func requestPermission() async -> RecordRollAuthorization {
    if let permission { return await permission.value }
    let task = Task { await library.requestAuthorization() }
    permission = task
    let value = await task.value
    permission = nil
    return value
  }

  /// Adds a preview download or a persisted automatic job without requesting permission.
  public func add(photoID: UUID, intent: RecordRollIntent) async throws -> RecordRollOutcome {
    try await add(photoID: photoID, intent: intent, restarting: false)
  }

  /// Finishes interrupted submissions as uncertain and continues jobs that never reached Photos.
  public func resume() async throws -> [UUID: RecordRollOutcome] {
    let jobs = try await storage.resumeRoll(
      install: installID.recordKey,
      excluding: Set(files.keys.map(\.recordKey)), atMs: nowMs())
    var results: [UUID: RecordRollOutcome] = [:]
    for job in jobs {
      results[job.id] = try await add(photoID: job.id, intent: job.intent, restarting: true)
    }
    return results
  }

  /// Single-flight worker shared by preview download, automatic add and restart.
  private func add(photoID: UUID, intent: RecordRollIntent, restarting: Bool) async throws
    -> RecordRollOutcome
  {
    if let task = files[photoID] { return try await task.value }
    let task = Task {
      let photo = photoID.recordKey
      let install = installID.recordKey
      let outcome = try await storage.prepareRoll(
        photo: photo, install: install, intent: intent,
        restarting: restarting)
      guard outcome == .pending else { return outcome }
      switch await library.authorization() {
      case .notDetermined: return .permissionNeeded
      case .denied, .restricted:
        return try await storage.completeRoll(
          photo: photo, install: install, state: .denied,
          localID: nil, uncertain: false, atMs: nowMs(), submitted: false)
      case .allowed: break
      }
      let request: SubmittedRoll
      do {
        guard let submitted = try await storage.submitRoll(photo: photo, install: install) else {
          return .unavailable
        }
        request = submitted
      } catch RecordStoreError.invalidOriginal {
        return try await storage.completeRoll(
          photo: photo, install: install, state: .failed,
          localID: nil, uncertain: false, atMs: nowMs(), submitted: false)
      } catch let file as CocoaError
        where [.fileReadNoSuchFile, .fileReadCorruptFile, .fileNoSuchFile].contains(file.code)
      {
        return try await storage.completeRoll(
          photo: photo, install: install, state: .failed,
          localID: nil, uncertain: false, atMs: nowMs(), submitted: false)
      }
      let result: String?
      let uncertain: Bool
      do {
        let id = try await library.add(request.photo, placeholder: request.placeholder)
        result = id.isEmpty ? nil : id
        uncertain = id.isEmpty
      } catch RecordPhotoLibraryError.missingIdentifier {
        result = nil
        uncertain = true
      } catch {
        result = nil
        uncertain = false
      }
      let completed = try await storage.completeRoll(
        photo: photo, install: install,
        state: result == nil ? .failed : .written, localID: result,
        uncertain: uncertain, atMs: nowMs(), submitted: true)
      if intent == .download, case .written = completed { didDownload() }
      return completed
    }
    files[photoID] = task
    defer { files.removeValue(forKey: photoID) }
    return try await task.value
  }
}

struct SubmittedRoll: Sendable {
  let photo: RecordRollPhoto
  let placeholder: @Sendable (String) -> Void
}

extension RecordStorage {
  /// Registers a preview download or reads the existing automatic job.
  func prepareRoll(photo: String, install: String, intent: RecordRollIntent, restarting: Bool)
    throws
    -> RecordRollOutcome
  {
    try access { store in
      try store.write { db, _ in
        try store.prepareRoll(
          db, photo: photo, install: install, intent: intent, restarting: restarting)
      }
    }
  }

  /// Reads a photo and commits submission under the same authenticated storage entry.
  func submitRoll(photo: String, install: String) throws -> SubmittedRoll? {
    try access { try $0.submitRoll(photo: photo, install: install) }
  }

  /// Saves completion and any outbound result only if the job still exists.
  func completeRoll(
    photo: String, install: String, state: RollRecordBodyState, localID: String?, uncertain: Bool,
    atMs: Int64, submitted: Bool
  ) throws -> RecordRollOutcome {
    try access { store in
      try store.write { db, _ in
        try store.completeRoll(
          db, photo: photo, install: install, state: state, localID: localID,
          uncertain: uncertain, atMs: atMs, submitted: submitted)
      }
    }
  }

  /// Recovers only this installation's live pending jobs.
  func resumeRoll(install: String, excluding: Set<String>, atMs: Int64) throws
    -> [(id: UUID, intent: RecordRollIntent)]
  {
    try access { store in
      try store.write { db, owner in
        var pending: [(UUID, RecordRollIntent)] = []
        for row in try Row.fetchAll(
          db,
          sql: """
            SELECT photo_id, submitted, intent FROM roll_jobs WHERE account_id = ? AND install_id = ?
            AND state = 'pending' ORDER BY photo_id
            """, arguments: [owner, install])
        {
          let key: String = row["photo_id"]
          guard !excluding.contains(key), let id = UUID(uuidString: key) else { continue }
          if row["submitted"] as Bool {
            _ = try store.completeRoll(
              db, photo: key, install: install, state: .failed, localID: nil,
              uncertain: true, atMs: atMs, submitted: true)
          } else {
            pending.append((id, row["intent"] as String == "download" ? .download : .automatic))
          }
        }
        return pending
      }
    }
  }
}

extension RecordStore {
  /// Reads or creates a job. Automatic work is created only by a local save.
  func prepareRoll(
    _ db: Database, photo: String, install: String, intent: RecordRollIntent, restarting: Bool
  ) throws -> RecordRollOutcome {
    let draft = try rollDraft(db, photo: photo)
    let saved = try rollItem(db, photo: photo)
    guard draft != nil || saved != nil else { return .unavailable }
    if let source = try Row.fetchOne(
      db,
      sql: """
        SELECT \(Self.cameraRollAssetID(photo: "selected", install: ":install")) AS asset
        FROM photo_sources selected
        WHERE selected.account_id = :owner AND selected.photo_id = :photo
        """, arguments: ["owner": owner, "photo": photo, "install": install])
    {
      return (source["asset"] as String?).map { .written(localID: $0) } ?? .unavailable
    }
    let existing = try rollJob(db, photo: photo, install: install)
    if let existing {
      let state: String = existing["state"]
      if state == "written", let localID: String = existing["local_id"] {
        return .written(localID: localID)
      }
      if state == "pending" { return existing["submitted"] as Bool ? .unavailable : .pending }
      let uncertain: Bool = existing["uncertain"]
      if intent == .download, !restarting, draft != nil {
        try db.execute(
          sql: """
            UPDATE roll_jobs SET intent = 'download', state = 'pending', submitted = 0, uncertain = 0,
              local_id = NULL, finished_at = NULL WHERE account_id = ? AND photo_id = ? AND install_id = ?
            """, arguments: [owner, photo, install])
        return .pending
      }
      return state == "denied" ? .denied : .failed(uncertain: uncertain)
    }
    guard intent == .download, draft != nil else { return .unavailable }
    try db.execute(
      sql: """
        INSERT INTO roll_jobs (account_id, photo_id, install_id, intent, state, submitted, uncertain)
        VALUES (?, ?, ?, 'download', 'pending', 0, 0)
        """, arguments: [owner, photo, install])
    return .pending
  }

  /// Captures the original and actual location, then marks the job immediately before Photos.
  func submitRoll(photo: String, install: String) throws -> SubmittedRoll? {
    let input = try read { db, _ -> (CaptureContext, CapturePosition?, Date?)? in
      guard let job = try rollJob(db, photo: photo, install: install),
        job["state"] as String == "pending", !(job["submitted"] as Bool)
      else { return nil }
      if let draft = try rollDraft(db, photo: photo) {
        return try (
          draft.capture.context, draftPosition(db, draft: draft),
          recordDate(draft.capture.context.atMs)
        )
      }
      guard let item = try rollItem(db, photo: photo), let id = UUID(uuidString: item["item_id"]),
        let photoID = UUID(uuidString: photo)
      else { return nil }
      let items = try recordItems(db, meal: item["meal_id"])
      return (
        .init(
          itemID: id, photoID: photoID, atMs: item["at"], offsetMinutes: item["offset_min"],
          timeZone: item["zone"], position: nil, appVersion: nil, build: nil, installID: nil),
        items.first { $0.id == id }?.position,
        try photoCapturedAt(db, photo: photo)
      )
    }
    guard let (context, position, capturedAt) = input else { return nil }
    let bytes = try Data(contentsOf: checkedOriginalURL(for: context))
    let timeZone =
      context.timeZone.flatMap(TimeZone.init(identifier:))
      ?? context.offsetMinutes.flatMap { TimeZone(secondsFromGMT: $0 * 60) }
    let payload = RecordRollPhoto(
      bytes: bytes, capturedAt: capturedAt,
      position: position, timeZone: timeZone)
    let submitted = try write { db, _ in
      try db.execute(
        sql: """
          UPDATE roll_jobs SET submitted = 1 WHERE account_id = ? AND photo_id = ? AND install_id = ?
          AND state = 'pending' AND submitted = 0
          """, arguments: [owner, photo, install])
      return db.changesCount == 1
    }
    guard submitted else { return nil }
    return .init(
      photo: payload,
      placeholder: { id in
        try? write { db, _ in
          try db.execute(
            sql: """
              UPDATE roll_jobs SET local_id = ? WHERE account_id = ? AND photo_id = ? AND install_id = ?
              AND state = 'pending' AND submitted = 1
              """, arguments: [id, owner, photo, install])
        }
      })
  }

  /// Persists a result without re-creating removed work or publishing an uncertain placeholder.
  func completeRoll(
    _ db: Database, photo: String, install: String, state: RollRecordBodyState, localID: String?,
    uncertain: Bool, atMs: Int64, submitted: Bool
  ) throws -> RecordRollOutcome {
    guard let job = try rollJob(db, photo: photo, install: install),
      job["state"] as String == "pending", job["submitted"] as Bool == submitted
    else { return .unavailable }
    let live = try rollItem(db, photo: photo)
    let draft = try rollDraft(db, photo: photo)
    guard live != nil || draft != nil else { return .unavailable }
    let retainedID: String? = state == .written ? localID : (uncertain ? job["local_id"] : nil)
    try db.execute(
      sql: """
        UPDATE roll_jobs SET state = ?, uncertain = ?, local_id = ?, finished_at = ?
        WHERE account_id = ? AND photo_id = ? AND install_id = ?
        """, arguments: [state.rawValue, uncertain, retainedID, atMs, owner, photo, install])
    if let live {
      try enqueueRollResult(
        db, photo: photo, install: install, save: live["photo_save_id"],
        meal: live["meal_id"], state: state, localID: state == .written ? localID : nil, atMs: atMs)
    }
    switch state {
    case .written: return localID.map { .written(localID: $0) } ?? .failed(uncertain: false)
    case .denied: return .denied
    case .failed: return .failed(uncertain: uncertain)
    }
  }

  /// Accepts a confirmed asset ID only from this installation.
  static func cameraRollAssetID(photo: String, install: String) -> String {
    """
    coalesce(
      (SELECT j.local_id FROM roll_jobs j
        WHERE j.account_id = \(photo).account_id AND j.photo_id = \(photo).photo_id
          AND j.install_id = \(install) AND \(confirmedRollAsset(job: "j"))),
      (SELECT s.local_id FROM photo_sources s
        WHERE s.account_id = \(photo).account_id AND s.photo_id = \(photo).photo_id
          AND s.install_id = \(install)))
    """
  }

  static func confirmedRollAsset(job: String) -> String {
    "\(job).state = 'written' AND \(job).uncertain = 0 AND \(job).local_id <> ''"
  }

  /// Finds a job isolated to one installation.
  func rollJob(_ db: Database, photo: String, install: String) throws -> Row? {
    try Row.fetchOne(
      db,
      sql: """
        SELECT * FROM roll_jobs WHERE account_id = ? AND photo_id = ? AND install_id = ?
        """, arguments: [owner, photo, install])
  }

  /// Admits downloads only for a current, protected preview.
  private func rollDraft(_ db: Database, photo: String) throws -> RecordDraft? {
    try Row.fetchOne(
      db,
      sql: """
        SELECT metadata, revision FROM drafts WHERE account_id = ? AND photo_id = ? AND status = 'editing'
        """, arguments: [owner, photo]
    ).map(decodeDraft)
  }

  /// Returns a live item that still references the photograph.
  private func rollItem(_ db: Database, photo: String) throws -> Row? {
    try Row.fetchOne(
      db,
      sql: """
        SELECT i.*, m.meal_id, p.save_id AS photo_save_id
        FROM items i JOIN item_photos p USING (account_id, item_id)
        JOIN memberships m USING (account_id, item_id) WHERE i.account_id = ? AND p.photo_id = ?
        AND NOT EXISTS (SELECT 1 FROM removed_items r WHERE r.account_id = i.account_id AND r.item_id = i.item_id)
        ORDER BY i.at DESC, i.item_id DESC LIMIT 1
        """, arguments: [owner, photo])
  }

  /// Enqueues a result after save and attaches it to the live items sharing the photo.
  func enqueueRollResult(
    _ db: Database, photo: String, install: String, save: String, meal: String,
    state: RollRecordBodyState, localID: String?, atMs: Int64, enqueuedAtMs: Int64? = nil
  ) throws {
    let op = try UUID.recordID(atMs: enqueuedAtMs ?? atMs).recordKey
    let body = RollRecordBody(
      owner: owner, op: op, changedAt: recordDate(enqueuedAtMs ?? atMs),
      photoId: photo, saveId: save, installId: install, state: state, localId: localID,
      cloudId: nil, finishedAt: recordDate(atMs))
    try db.execute(
      sql: """
        INSERT INTO roll_results VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?)
        """, arguments: [owner, photo, install, op, save, state.rawValue, localID, atMs])
    let items = try String.fetchAll(
      db,
      sql: """
        SELECT item_id FROM item_photos WHERE account_id = ? AND photo_id = ?
        """, arguments: [owner, photo])
    try enqueue(
      db, body: body, op: op, kind: body.kind, save: save, meal: meal,
      atMs: enqueuedAtMs ?? atMs, items: items)
  }
}
