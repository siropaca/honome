import SwiftUI

/// A round glass control whose action is handled by a SwiftUI button.
struct RoundGlassButton: View {
  let icon: HonomeIconName
  var ground: RoundGlassFace.Ground = .page
  var appearance: RoundGlassFace.Appearance = .normal
  var role: ButtonRole?
  let action: () -> Void

  var body: some View {
    Button(role: role, action: action) {
      RoundGlassFace(icon: icon, ground: ground, appearance: appearance)
    }
    .buttonStyle(.plain)
  }
}
