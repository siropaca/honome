import SwiftUI

/// The recording choices and their order are shared by every entry menu.
struct RecordWayRows: View {
  enum Origin {
    case strip
    case currentMeal
    case earlierMeal
  }

  struct Entry: Identifiable {
    let id: String
    let title: LocalizedStringResource
    let icon: HonomeIconName
    let action: () -> Void
  }

  let origin: Origin
  var shoot: (() -> Void)?
  var write: (() -> Void)?

  var entries: [Entry] {
    var rows: [Entry] = []
    if let write {
      rows.append(.init(id: "record.write", title: .recordNoPhoto, icon: .edit, action: write))
    }
    if origin != .earlierMeal, let shoot {
      rows.append(.init(id: "record.shoot", title: .recordShoot, icon: .camera, action: shoot))
    }
    return rows
  }

  var body: some View {
    ForEach(entries) { row in
      MenuRow(title: row.title, icon: row.icon, id: row.id, action: row.action)
    }
  }
}
