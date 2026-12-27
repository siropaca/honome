import SwiftUI

/// The launch screen as the system shows it while the app starts (Info.plist `UILaunchScreen`):
/// the horizontal lockup of the logo, still, in the middle of the paper across and down. The
/// system centres the image in the whole screen, not in the safe area, and shows it at its own
/// size, which gen-ios writes so that the wordmark is as tall as the logo at the top left of the
/// first page (layout.ts `wordmarkHeight`). The image carries the gold of the light and dark
/// papers, with and without Increase Contrast, as the launch screen cannot tint it.
///
/// The development build shows the same for `-route /launch`, so that the launch screen can be
/// taken as a pattern. Like the system's launch screen, it reads nothing out.
struct LaunchScreen: View {
  var body: some View {
    ZStack {
      Color.paper
      Image(.logoLockup)
    }
    .ignoresSafeArea()
  }
}

#Preview("The launch screen") {
  LaunchScreen()
}
