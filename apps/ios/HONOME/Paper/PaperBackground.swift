import HONOMEDesign
import SwiftUI

extension EnvironmentValues {
  /// Whether the paper shows its grain. The development build's `-route …?grain=0` turns it off,
  /// to judge the paper with and without it (docs/design/README.md "実機で一緒に見るもの").
  @Entry var showsPaperGrain = true
}

/// The paper under every page: its color, and the grain (紙の肌理) laid over it with the overlay
/// blend, which lightens and darkens the paper by turns and leaves its color as the token says on
/// average. The tile is computed from the same values as the spec mock's (packages/design grain.ts).
struct PaperBackground: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.showsPaperGrain) private var showsGrain

  var body: some View {
    Color.paper
      .overlay {
        if showsGrain {
          // Decorative: as a picture of its own it lies over the whole page for the UI tests.
          Image(decorative: "paperGrain")  // check-literals: allow Decorative texture asset name
            .resizable(resizingMode: .tile)
            .blendMode(.overlay)
            .opacity(
              colorScheme == .dark
                ? Tokens.PaperGrain.opacityDark : Tokens.PaperGrain.opacityLight)
        }
      }
      .ignoresSafeArea()
  }
}

#Preview("The paper") {
  PaperBackground()
}

#Preview("The paper without its grain") {
  PaperBackground()
    .environment(\.showsPaperGrain, false)
}
