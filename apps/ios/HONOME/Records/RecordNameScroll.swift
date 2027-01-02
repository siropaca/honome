import HONOMEDesign
import SwiftUI

/// How far a page of names is scrolled, and where the name being written in it stands. Pages side by
/// side each have their own, so that writing on one leaves the other where it is.
struct RecordNameScroll {
  /// The space of the page, in which its names tell where they stand.
  let space: String
  var position = ScrollPosition()
  /// The height the page is seen in.
  fileprivate(set) var viewport: CGFloat = 0
  fileprivate(set) var offset: CGFloat = 0
  var writingFoot: CGFloat?

  init(space: String) { self.space = space }

  /// Scrolls until the name being written is seen with its example. The page then stays where it is
  /// scrolled to.
  fileprivate mutating func revealWriting() {
    guard let writingFoot, viewport > 0 else { return }
    let hidden = writingFoot - (viewport - Tokens.Grabber.levelHeight)
    if hidden > 0 { position.scrollTo(y: offset + hidden) }
  }
}

extension View {
  /// Keeps the name being written in this scroll view in sight. `covered` is how much of its foot
  /// lies under something else.
  func keepsNameInSight(
    _ scroll: Binding<RecordNameScroll>, writing: UUID?, covered: CGFloat = 0
  ) -> some View {
    coordinateSpace(.named(scroll.wrappedValue.space))
      .scrollPosition(scroll.position)
      .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) {
        scroll.wrappedValue.offset = $1
      }
      .onGeometryChange(for: CGFloat.self, of: { $0.size.height - covered }) {
        scroll.wrappedValue.viewport = $0
        scroll.wrappedValue.revealWriting()
      }
      .onChange(of: writing) { scroll.wrappedValue.writingFoot = nil }
      .onChange(of: scroll.wrappedValue.writingFoot == nil) {
        scroll.wrappedValue.revealWriting()
      }
  }
}
