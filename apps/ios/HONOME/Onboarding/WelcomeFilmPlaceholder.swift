import SwiftUI

/// Replaced by the film team's view when the two changes are integrated.
struct WelcomeFilmView: View {
  let clock: WelcomeFilmClock

  var body: some View {
    Color.paper
      .environment(\.colorScheme, .dark)
      .accessibilityHidden(true)
      .onAppear { clock.filmAvailable = false }
  }
}
