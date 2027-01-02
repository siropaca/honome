import Foundation
import GRDB

struct StoredRecordDraft<Payload: Codable>: Codable {
  let version: Int
  let payload: Payload

  init(payload: Payload) {
    version = 1
    self.payload = payload
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    version = try container.decode(Int.self, forKey: .version)
    guard version == 1 else { throw RecordEditError.unreadableDraft }
    payload = try container.decode(Payload.self, forKey: .payload)
  }

  static func readPayload(_ row: Row) throws -> Payload {
    guard let bytes: Data = row["payload"],
      let stored = try? JSONDecoder().decode(Self.self, from: bytes)
    else { throw RecordEditError.unreadableDraft }
    return stored.payload
  }
}

func checkedDraftRevision(_ row: Row?, expected: Int64) throws -> Int64 {
  let current: Int64 = row?["revision"] ?? 0
  guard current == expected else { throw RecordEditError.staleDraftRevision }
  return current
}

func nextDraftCounter(_ value: Int64) throws -> Int64 {
  let (next, overflow) = value.addingReportingOverflow(1)
  guard !overflow else { throw RecordEditError.invalidEdit }
  return next
}

extension RecordStore {
  /// Orders input across all three editors, even when writes share a millisecond.
  func nextDraftUpdate(_ db: Database, atMs: Int64) throws -> Int64 {
    let latest = try Int64.fetchOne(
      db,
      sql: """
        SELECT max(updated_at) FROM (
          SELECT max(updated_at) AS updated_at FROM edit_drafts WHERE account_id = :owner
          UNION ALL SELECT max(updated_at) FROM meal_memo_drafts WHERE account_id = :owner
          UNION ALL SELECT max(updated_at) FROM write_drafts WHERE account_id = :owner
        )
        """, arguments: ["owner": owner])
    return try latest.map { max(try nextDraftCounter($0), atMs) } ?? atMs
  }
}
