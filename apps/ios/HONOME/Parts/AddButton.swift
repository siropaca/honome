import HONOMEDesign
import SwiftUI

/// Reports where the recording entry sits in the OS accessory.
struct StripAddCenter: PreferenceKey {
  static let defaultValue: CGPoint? = nil

  /// Keeps the center reported by the accessory actually on screen.
  static func reduce(value: inout CGPoint?, nextValue: () -> CGPoint?) {
    if let next = nextValue() { value = next }
  }
}

/// The gold ＋, where every record starts (docs/ux/recording.md). It opens the ways to record
/// from 段 2; until then it does nothing when pressed, and gives no touch feedback either, since
/// nothing moves. The button shows its name in the large content
/// viewer at the largest text sizes, since its size does not grow with the text.
/// It is drawn as a gold circle with a
/// thin light line just inside its edge, casting a shadow of ink.
struct AddButton: View {
  /// How much shorter the plus is than the strip.
  static let inset = Tokens.StripAdd.heightInset

  /// The height the OS gives the strip the ＋ sits in.
  let stripHeight: CGFloat
  var shoot: (() -> Void)?

  @Environment(\.self) private var environment

  private var size: CGFloat { max(stripHeight - Self.inset, 0) }

  /// The ink of the light paper, in either appearance: the shadow is the dark a sheet casts,
  /// which the spec mock keeps the same on dark paper (whose ink is light).
  private var shadowInk: Color {
    var light = environment
    light.colorScheme = .light
    return Color(Color.ink.resolve(in: light)).opacity(Tokens.SurfaceShadow.StripAdd.opacity)
  }

  var body: some View {
    Group {
      if let shoot {
        Menu {
          Button(action: shoot) { HonomeIconName.camera.nativeLabel(.recordShoot) }
            .menuSymbolMatchesWords()
            .accessibilityIdentifier("record.shoot")
        } label: {
          control
        }
        .buttonStyle(.plain)
      } else {
        Button {
        } label: {
          control
        }
        .buttonStyle(StillButtonStyle())
      }
    }
    .background {
      GeometryReader { geometry in
        let frame = geometry.frame(in: .global)
        Color.clear.preference(
          key: StripAddCenter.self,
          value: CGPoint(
            x: frame.midX, y: frame.minY - Tokens.Space.space1))
      }
    }
    .accessibilityIdentifier("record.add")
    .accessibilityShowsLargeContentViewer {
      HonomeIcon(.plus, size: .button)
      Text(.stripAdd)
    }
  }

  /// The same circle is used for the live menu and the account-stage fixture.
  private var control: some View {
    plus
      .frame(width: size, height: size)
      .background {
        Circle().fill(.gold).shadow(
          color: shadowInk, radius: Tokens.SurfaceShadow.StripAdd.radius,
          y: Tokens.SurfaceShadow.StripAdd.y)
      }
      .overlay {
        Circle().strokeBorder(
          .white.opacity(Tokens.StripAdd.edgeOpacity), lineWidth: Tokens.StripAdd.edgeWidth)
      }
      .contentShape(.circle.inset(by: -max(Tokens.Touch.touchLeast - size, 0) / 2))
  }

  /// The point size of the plus, drawing it as wide as the spec mock's.
  private var plusPointSize: CGFloat {
    // The artwork and SF Symbol span different fractions of their nominal point size.
    ((size * Tokens.StripAdd.symbolRatio).rounded() * Tokens.StripAdd.artworkSpan
      / Tokens.StripAdd.systemSpan).rounded()
  }

  /// The plus, in the Light weight of the symbols outside the tab bar (docs/design/tokens.md
  /// "アイコン (記号)").
  private var plus: some View {
    HonomeIcon(.plus, size: .points(plusPointSize))
      .foregroundStyle(.onGold)
  }
}

/// A button that does not change when pressed: for a button that does nothing yet.
private struct StillButtonStyle: ButtonStyle {
  /// Draws the same face during and after a press.
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
  }
}
