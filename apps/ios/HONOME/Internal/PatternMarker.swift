import SwiftUI

extension View {
  /// Leaves the mark of the pattern shown (PatternMark) once the window has drawn it, in the
  /// development build opened by `-route`, for the screenshot tool to wait for. The app of every
  /// day leaves none.
  /// - Returns: The view.
  func marksPatternShown(when ready: Bool = true) -> some View {
    #if INTERNAL
      modifier(PatternMarker(ready: ready))
    #else
      self
    #endif
  }
}

#if INTERNAL
  import HONOMEInternal
  import os

  /// Writes the mark of the pattern shown after the window's first frame.
  struct PatternMarker: ViewModifier {
    let ready: Bool

    func body(content: Content) -> some View {
      content.task(id: ready) {
        guard ready, let path = LaunchOptions.routePath else { return }
        // Give the first layout and any native presentation a turn before handing off to the
        // screenshot tool. It also verifies several stable frames after the mark.
        do {
          try await Task.sleep(for: .milliseconds(250))
          try PatternMark.write(path: path, in: AppFiles.folder)
        } catch is CancellationError {
          return
        } catch {
          Logger.diagnostics.error("could not write the mark of the pattern shown: \(error)")
        }
      }
    }
  }
#endif
