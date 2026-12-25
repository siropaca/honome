import Foundation

#if canImport(UIKit)
  import SwiftUI
#endif

/// Keeps a localized measure together when shaping or wrapping a Japanese sentence.
public enum JapaneseCounter {
  /// Inserts an invisible join at a Japanese counter boundary, preserving the localized spelling.
  public static func join(_ number: Int, counter: String) -> String {
    let first = counter.unicodeScalars.first?.value ?? 0
    let joined = (0x3040...0x30ff).contains(first) || (0x3400...0x9fff).contains(first)
    return String(number) + (joined ? "\u{2060}" : "") + counter
  }
}

#if canImport(UIKit)
  extension JapaneseCounter {
    /// Removes optical spacing at marked boundaries without tightening the Japanese letters.
    public static func display(_ words: String, pointSize: CGFloat) -> Text {
      var text = AttributedString(words)
      var previous = text.startIndex
      for index in text.characters.indices {
        if text.characters[index] == "\u{2060}", previous != index {
          text[previous..<index].kern = -pointSize / 16
        }
        previous = index
      }
      return Text(text)
    }
  }
#endif
