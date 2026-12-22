import Foundation
import HONOMEDesign
import UIKit

/// Measurements from the surrounding title and footer, in the media view's coordinates.
/// The parent gives the view the film page's bounds in book layout.
struct WelcomeFilmLayout: Equatable {
  var titleTop: CGFloat
  var wordmarkTop: CGFloat
  var titleBottom: CGFloat
  var recordTop: CGFloat
  var recordBottom: CGFloat
  var buttonsTop: CGFloat
  var fold: ClosedRange<CGFloat>? = nil
  var book = false

  static func estimated(in size: CGSize, safeArea: UIEdgeInsets) -> Self {
    let short = size.height <= 700
    let top = safeArea.top + 8
    let wordmark = top + (short ? 33 : 48)
    let buttons = size.height - (short ? 206 : 228)
    let recordBottom = buttons - (short ? 26 : 32)
    let tagline = (short ? 17.0 + 8 : 22.0 + 11) + Tokens.Typography.caption.lineHeight
    let record = Tokens.Typography.footnote.lineHeight + (short ? 1 + 19 : 2 + 22)
    return Self(
      titleTop: top, wordmarkTop: wordmark, titleBottom: wordmark + tagline,
      recordTop: recordBottom - record, recordBottom: recordBottom, buttonsTop: buttons)
  }

  func placement(for card: Int, in size: CGSize) -> (rect: CGRect, top: CGFloat, bottom: CGFloat) {
    let index = min(card, WelcomeFilm.moments.count - 1)
    let focus = WelcomeFilmMedia.focus[index]
    let short = !book && size.height <= 700
    let aspect = CGFloat(WelcomeFilmMedia.width) / CGFloat(WelcomeFilmMedia.height)
    let height = size.width / aspect
    if book {
      let width = max(size.width, size.height * aspect)
      let coverHeight = width / aspect
      let x = min(0, max(size.width - width, size.width / 2 - focus.x * width))
      let y = min(0, max(size.height - coverHeight, size.height / 2 - focus.y * coverHeight))
      return (CGRect(x: x, y: y, width: width, height: coverHeight), 0, 0)
    }
    let y: CGFloat
    if let fold {
      let base = titleBottom - 25
      let options = (0...200).flatMap { [base - CGFloat($0), base + CGFloat($0)] }
      y =
        options.first { top in
          WelcomeFilmMedia.focus.allSatisfy { point in
            let position = top + point.y * height
            return (position <= fold.lowerBound - 40 || position >= fold.upperBound + 40)
              && position <= recordTop - 40
          }
        } ?? base
    } else {
      let lift: [CGFloat] = short ? [33, 19, 49] : [25, 25, 45]
      var top = titleBottom - lift[index]
      let reach: [CGFloat?] = [0.552, nil, 0.607]
      if let reach = reach[index] {
        let clearTop = recordTop - 14 - reach * height
        if clearTop >= titleTop { top = min(top, clearTop) }
      }
      y = min(top, wordmarkTop)
    }
    return (
      CGRect(x: 0, y: y, width: size.width, height: height),
      y > wordmarkTop + 0.5 ? (short ? 70 : 110) : 0,
      y + height < size.height - 0.5 ? (short ? 30 : 40) : 0
    )
  }

  func shadows(in height: CGFloat) -> (title: [(CGFloat, CGFloat)], foot: [(CGFloat, CGFloat)]) {
    let fade: CGFloat = height <= 700 ? 160 : 230
    let title: [(CGFloat, CGFloat)] =
      book
      ? []
      : [
        (0, 1), (wordmarkTop, 1), (wordmarkTop + fade, 0),
      ]
    let record: [(CGFloat, CGFloat)] = [
      (0, 0), (recordTop - 0.145 * height, 0), (recordTop - 0.04 * height, 0.3),
      (recordBottom, 0.5),
    ]
    let foot: [(CGFloat, CGFloat)] =
      book
      ? [(height, 0.62)]
      : [
        (buttonsTop, 0.66), (buttonsTop + (height - buttonsTop) * 0.57, 0.8), (height, 0.88),
      ]
    return (title, record + foot)
  }
}
