import SwiftUI

/// A row of a native menu. The tabs' gold tint reaches the symbols in a menu, so the row gives its
/// symbol the color of its words.
struct MenuRow: View {
  let title: LocalizedStringResource
  let icon: HonomeIconName
  let id: String
  var role: ButtonRole?
  let action: () -> Void

  var body: some View {
    Button(role: role, action: action) {
      Label {
        Text(title)
      } icon: {
        symbol
      }
    }
    // Without a tint the system gives a destructive symbol the red of its words.
    .tint(role == .destructive ? nil : Color(uiColor: .label))
    .accessibilityIdentifier(id)
  }

  /// The symbol without a size of ours, so that the menu lays it out by its own rules.
  private var symbol: Image {
    switch icon.artwork {
    case .template(_, let system): Image(systemName: system)
    case .customSymbol(let name): Image(name)
    case .systemSymbol(let name): Image(systemName: name)
    }
  }
}
