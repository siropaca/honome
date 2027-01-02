import HONOMEStore
import SwiftUI

/// Owns one place panel's lifetime and catalog. Each flow applies its selection to its own draft.
@MainActor @Observable
final class RecordPlaceSelection {
  struct Search: Equatable {
    fileprivate let opening: UUID
    let locating: Bool
  }

  private var opening: UUID?
  private(set) var restoresShopFocus = false
  private(set) var catalog: RecordShopCatalog?

  var isOpen: Bool { opening != nil }

  func open(restoringShopFocus: Bool = false) {
    guard !isOpen else { return }
    opening = UUID()
    restoresShopFocus = restoringShopFocus
  }

  func dismiss() {
    opening = nil
    restoresShopFocus = false
    catalog = nil
  }

  func search(locating: Bool) -> Search? {
    opening.map { .init(opening: $0, locating: locating) }
  }

  func loadCatalog(_ request: Search, from storage: RecordStorage, for search: RecordShopSearch)
    async
  {
    guard opening == request.opening, !Task.isCancelled else { return }
    let result = try? await storage.previousShopCatalog(search: search)
    guard opening == request.opening, !Task.isCancelled else { return }
    catalog = result
  }

  func receive(_ choice: RecordPlacePanel.Selection, apply: (RecordPlacePanel.Selection) -> Void) {
    guard isOpen else { return }
    apply(choice)
    dismiss()
  }
}

extension View {
  func recordPlaceSelection(
    _ state: RecordPlacePanel.State?, freezesMotion: Bool,
    close: @escaping () -> Void, select: @escaping (RecordPlacePanel.Selection) -> Void,
    openSettings: @escaping () -> Void,
    focusChanged: @escaping (Bool) -> Void = { _ in }
  ) -> some View {
    allowsHitTesting(state == nil)
      .overlay {
        if let state {
          RecordPlacePanel(
            state: state, freezesCaret: freezesMotion, close: close, select: select,
            openSettings: openSettings, focusChanged: focusChanged)
        }
      }
  }
}
