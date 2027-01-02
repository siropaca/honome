import UIKit

/// Keeps the live editors for one presentation, including a page behind its photo viewer.
@MainActor
final class RecordNameFields {
  enum Surface: Hashable { case write, pickPage, pickViewer }

  struct Key: Hashable {
    let surface: Surface
    let dishID: UUID

    init(_ surface: Surface, _ dishID: UUID) {
      self.surface = surface
      self.dishID = dishID
    }
  }

  private struct Entry {
    weak var field: UITextView?
    let commit: () -> Void
  }

  private var entries: [Key: Entry] = [:]

  func register(_ field: UITextView, for key: Key, commit: @escaping () -> Void) {
    entries[key] = Entry(field: field, commit: commit)
  }

  func unregister(_ field: UITextView, for key: Key) {
    if entries[key]?.field === field { entries[key] = nil }
  }

  func commit(_ key: Key) {
    guard let entry = entries[key], entry.field != nil else { return }
    entry.commit()
  }

  func commitActive(on surface: Surface, focusedDish: UUID? = nil) {
    let key = activeKey(on: surface) ?? focusedDish.map { Key(surface, $0) }
    if let key { commit(key) }
  }

  func activeField(on surface: Surface) -> UITextView? {
    activeKey(on: surface).flatMap { entries[$0]?.field }
  }

  private func activeKey(on surface: Surface) -> Key? {
    entries.first { $0.key.surface == surface && $0.value.field?.isFirstResponder == true }?.key
  }
}
