import SwiftUI

/// A row of a native menu. The system gives the symbol the color of its words, also in red, as long
/// as no view above sets a tint: a tint reaches the symbols of the menus and the words of the alerts
/// inside it. The app's accent color is gold without one.
struct MenuRow: View {
  let title: LocalizedStringResource
  let icon: HonomeIconName
  let id: String
  var role: ButtonRole?
  let action: () -> Void

  var body: some View {
    Button(role: role, action: action) {
      Label(title: title, icon: icon)
    }
    .accessibilityIdentifier(id)
  }

  struct Label: View {
    let title: LocalizedStringResource
    let icon: HonomeIconName

    var body: some View {
      SwiftUI.Label {
        Text(title)
      } icon: {
        symbol
      }
    }

    /// Uses the native sizing and coloring for menu rows and submenu labels.
    private var symbol: Image {
      switch icon.artwork {
      case .template(_, let system): Image(systemName: system)
      case .customSymbol(let name): Image(name)
      case .systemSymbol(let name): Image(systemName: name)
      }
    }
  }
}
