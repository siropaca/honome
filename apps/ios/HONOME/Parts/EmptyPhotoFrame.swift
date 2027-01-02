import HONOMEDesign
import SwiftUI

/// Holds the place where a print or a written name will appear, with what can be done about it when
/// the place is large.
struct EmptyPhotoFrame<Actions: View>: View {
  typealias Mark = EmptyPhotoFrameMark

  var width = Tokens.EmptyPhotoFrame.side
  /// The same as the width unless given.
  var height: CGFloat?
  var mark = Mark.photo
  @ViewBuilder let actions: Actions

  var body: some View {
    ViewThatFits(in: .vertical) {
      VStack(spacing: Tokens.Space.space4) {
        symbol
        actions
      }
      actions
    }
    .frame(width: width, height: height ?? width)
    .background {
      Corners().stroke(
        .inkPlaceholder,
        style: StrokeStyle(
          lineWidth: Tokens.EmptyPhotoFrame.cornerWidth, lineCap: .round, lineJoin: .round))
    }
  }

  @ViewBuilder private var symbol: some View {
    switch mark {
    case .photo:
      let side = (min(width, Tokens.EmptyPhotoFrame.side) * Tokens.EmptyPhotoFrame.symbolShare)
        .rounded()
      Image(.logoSymbol)
        .resizable()
        .renderingMode(.template)
        .scaledToFit()
        .frame(width: side, height: side)
        .foregroundStyle(.rule)
    case .loading(let frozen): Spinner(staticFixture: frozen)
    case .failed: HonomeIcon(.photoOff, size: .row).foregroundStyle(.inkSecondary)
    }
  }
}

extension EmptyPhotoFrame where Actions == EmptyView {
  init(width: CGFloat = Tokens.EmptyPhotoFrame.side, mark: Mark = .photo) {
    self.init(width: width, mark: mark) { EmptyView() }
  }
}

enum EmptyPhotoFrameMark {
  case photo
  /// The photo for it is coming. Frozen for the patterns.
  case loading(frozen: Bool)
  case failed
}

private nonisolated struct Corners: Shape {
  func path(in rect: CGRect) -> Path {
    let bounds = rect.insetBy(
      dx: Tokens.EmptyPhotoFrame.cornerInset, dy: Tokens.EmptyPhotoFrame.cornerInset)
    guard bounds.width > 0, bounds.height > 0 else { return Path() }
    let arm = (min(rect.width, rect.height) * Tokens.EmptyPhotoFrame.cornerShare).rounded()
    return Path { path in
      for x in [bounds.minX, bounds.maxX] {
        for y in [bounds.minY, bounds.maxY] {
          let dx = x == bounds.minX ? arm : -arm
          let dy = y == bounds.minY ? arm : -arm
          path.move(to: CGPoint(x: x + dx, y: y))
          path.addLine(to: CGPoint(x: x, y: y))
          path.addLine(to: CGPoint(x: x, y: y + dy))
        }
      }
    }
  }
}
