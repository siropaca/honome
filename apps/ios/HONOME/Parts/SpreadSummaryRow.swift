import HONOMEDesign
import SwiftUI

/// A dish on the left page of the open Duo, whose name is written on the right page. The ribbon
/// hangs at the one open there.
struct SpreadSummaryRow<Picture: View>: View {
  static var pictureSide: CGFloat { Tokens.PhotoOverlay.slipSummarySide }

  let name: String?
  var opened = true
  /// From the edge of the row to the fold.
  let bindingInset: CGFloat
  let open: () -> Void
  @ViewBuilder let picture: Picture

  var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Space.space3) {
      Button(action: open) {
        HStack(spacing: Tokens.Space.space3) {
          picture
          RecordStripName(
            text: Text(verbatim: name ?? String(localized: .dishUnnamed)), muted: name == nil)
          Spacer(minLength: 0)
        }
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      PaperRule()
    }
    .overlay {
      if opened { SelectionRibbon.rowMarker(bindingInset: bindingInset) }
    }
  }
}
