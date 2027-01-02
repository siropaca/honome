import Foundation
import GRDB

enum RecordDraftTable: String, CaseIterable {
  case capture = "drafts"
  case itemEdit = "edit_drafts"
  case mealMemo = "meal_memo_drafts"
  case write = "write_drafts"
  case pick = "pick_drafts"

  var activeRowsSQL: String {
    """
    FROM \(rawValue) d WHERE d.account_id = :owner AND \(activeConditionSQL)
    """
  }

  private var activeConditionSQL: String {
    switch self {
    case .capture:
      """
      d.status IN ('editing', 'recovered', 'damaged')
      AND NOT EXISTS (SELECT 1 FROM items i WHERE i.account_id = d.account_id AND i.item_id = d.item_id)
      AND NOT EXISTS (SELECT 1 FROM removed_items r WHERE r.account_id = d.account_id AND r.item_id = d.item_id)
      """
    case .itemEdit, .mealMemo, .write, .pick:
      "d.payload IS NOT NULL"
    }
  }

  func hasActiveRows(_ db: Database, owner: String) throws -> Bool {
    try Bool.fetchOne(
      db, sql: "SELECT EXISTS (SELECT 1 \(activeRowsSQL))", arguments: ["owner": owner])
      == true
  }
}

let recordDraftTables = RecordDraftTable.allCases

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
  /// Orders saved input even when writes share a millisecond or leave only a revision.
  func nextDraftUpdate(_ db: Database, atMs: Int64) throws -> Int64 {
    let updates = recordDraftTables.filter { $0 != .capture }.map { table in
      "SELECT max(updated_at) AS updated_at FROM \(table.rawValue) WHERE account_id = :owner"
    }.joined(separator: " UNION ALL ")
    let latest = try Int64.fetchOne(
      db, sql: "SELECT max(updated_at) FROM (\(updates))", arguments: ["owner": owner])
    return try latest.map { max(try nextDraftCounter($0), atMs) } ?? atMs
  }
}
