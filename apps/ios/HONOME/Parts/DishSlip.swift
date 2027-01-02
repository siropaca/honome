import HONOMEDesign
import SwiftUI

/// The name of a dish recorded without a photo, on either a square or the full review width.
struct DishSlip: View {
  /// These dishes always have a name, so nil means it is not read yet and the slip stays blank.
  let name: String?
  let width: CGFloat
  var fullWidth = false
  var symbol: CustomSymbol = .noGroupMark
  @Environment(\.dynamicTypeSize) private var textSize

  private var words: String {
    guard let name else { return "" }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? String(localized: .dishUnnamed) : trimmed
  }

  var body: some View {
    if fullWidth {
      Text(verbatim: bandWords)
        .textStyle(Tokens.Typography.title)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Tokens.Layout.screenMargin)
        .padding(.vertical, Tokens.Space.space8)
        .frame(width: width)
        .frame(minHeight: Tokens.PhotoOverlay.slipBandMinimumHeight)
        .foregroundStyle(.ink)
        .background(.surface)
    } else {
      let tiny = width <= Tokens.PhotoOverlay.slipSymbolSide
      let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto)
      shape.fill(tiny ? Color.paper : .surface)
        .overlay {
          if tiny {
            HonomeIcon(symbol: symbol, size: .points(width * Tokens.PhotoOverlay.slipSymbolShare))
              .foregroundStyle(.ink.opacity(Tokens.PhotoOverlay.slipSymbolOpacity))
          } else {
            squareName
          }
        }
        .overlay {
          shape.strokeBorder(tiny ? .inkPlaceholder : .rule, lineWidth: Tokens.Line.hairline)
        }
        .frame(width: width, height: width)
    }
  }

  private var bandWords: String {
    let token = Tokens.Typography.title
    let points = token.size * token.scale(at: textSize)
    let limit = max(1, width - 2 * Tokens.Layout.screenMargin) / points
    let lines =
      Self.lines(words, limit: limit, phrasesOnly: true)
      ?? Self.lines(words, limit: limit, phrasesOnly: false)
    return lines?.joined(separator: "\n") ?? words
  }

  private var squareName: some View {
    let token = Tokens.Typography.name
    let insetX = (width * Tokens.PhotoOverlay.slipHorizontalInsetShare).rounded()
    let insetY = max(
      Tokens.Space.space2, (width * Tokens.PhotoOverlay.slipVerticalInsetShare).rounded())
    let available = width - 2 * insetX
    let height = width - 2 * insetY
    let largest = min(
      Tokens.Typography.titleLarge.size, height / Tokens.PhotoOverlay.slipNameLeading,
      (width * Tokens.PhotoOverlay.slipNameShare).rounded() * token.scale(at: textSize))
    let smallest = max(
      Tokens.PhotoOverlay.slipNameMinimum,
      min(width * Tokens.PhotoOverlay.slipMinimumShare, largest * 0.75))
    let maximum = width < Tokens.PhotoOverlay.slipFourLinesSide ? 3 : 4
    let fitted = fit(
      largest: largest, smallest: smallest, width: available, height: height, lines: maximum)
    return Text(verbatim: fitted.words)
      .font(token.font.font(size: fitted.size))
      .lineHeight(.exact(points: fitted.size * Tokens.PhotoOverlay.slipNameLeading))
      .lineLimit(maximum)
      .multilineTextAlignment(.center)
      .foregroundStyle(.ink)
      .padding(.horizontal, insetX)
      .padding(.vertical, insetY)
  }

  /// Prefers phrase breaks at a smaller size before cutting a word or adding an ellipsis.
  private func fit(
    largest: CGFloat, smallest: CGFloat, width: CGFloat, height: CGFloat, lines: Int
  ) -> (words: String, size: CGFloat) {
    /// Limits line count to the space available at a candidate size.
    func room(at size: CGFloat) -> Int {
      max(1, min(lines, Int(height / (size * Tokens.PhotoOverlay.slipNameLeading))))
    }
    for phrasesOnly in [true, false] {
      for size in stride(from: largest, through: smallest, by: -0.5) {
        if let fitted = Self.lines(words, limit: width / size, phrasesOnly: phrasesOnly),
          fitted.count <= room(at: size)
        {
          return (fitted.joined(separator: "\n"), size)
        }
      }
    }
    let limit = width / smallest
    let all = Self.lines(words, limit: limit, phrasesOnly: false) ?? [words]
    var kept = Array(all.prefix(room(at: smallest)))
    if kept.count < all.count, var last = kept.popLast() {
      while !last.isEmpty, Self.emWidth(last + "…") > limit { last.removeLast() }
      kept.append(last + "…")
    }
    return (kept.joined(separator: "\n"), smallest)
  }

  // Matches the Japanese break priorities in packages/design/src/linebreak.ts.
  private static let noStart = Set(
    "ー、。，．・：；？！）」』】〕〉》ゝゞヽヾ々〻‐–—).,!?:;%"  // check-literals: allow forbidden line heads
      + "ぁぃぅぇぉっゃゅょゎゕゖァィゥェォッャュョヮヵヶ"  // check-literals: allow forbidden small kana
      + "ㇰㇱㇲㇳㇴㇵㇶㇷㇸㇹㇺㇻㇼㇽㇾㇿ")  // check-literals: allow forbidden small katakana
  private static let noEnd = Set(
    "（「『【〔〈《([")  // check-literals: allow forbidden line ends
  // The Japanese interpunct is a preferred break point.
  private static let interpunct: UInt32 = 0x30FB

  private enum Script { case hiragana, katakana, kanji, latin, other }

  /// Grades a break without separating particles or okurigana in the first pass.
  private static func score(after left: Character, before right: Character, phrasesOnly: Bool)
    -> Int
  {
    guard !noEnd.contains(left), !noStart.contains(right) else { return 0 }
    if left.isWhitespace || right.isWhitespace || left.unicodeScalars.first?.value == interpunct {
      return 4
    }
    let a = script(left)
    let b = script(right)
    if a == .latin, b == .latin { return 0 }
    if a == b || (b == .hiragana && (a == .kanji || a == .katakana)) {
      return phrasesOnly ? 0 : 1
    }
    return a == .hiragana ? 3 : 2
  }

  /// Identifies script boundaries that can stand in for spaces in a Japanese name.
  private static func script(_ character: Character) -> Script {
    switch character.unicodeScalars.first?.value ?? 0 {
    case 0x3040...0x309F: .hiragana
    case 0x30A0...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: .katakana
    case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x3005, 0x3006: .kanji
    case 48...57, 65...90, 97...122, 0x00C0...0x024F: .latin
    default: .other
    }
  }

  /// Estimates a line's width in em using the mock's proportions.
  private static func emWidth(_ text: some StringProtocol) -> CGFloat {
    text.reduce(0) { width, character in
      if character.isWhitespace { return width + 0.3 }
      let scalar = character.unicodeScalars.first?.value ?? 0
      return width + (scalar < 0x0250 ? 0.56 : 1)
    }
  }

  /// Keeps the line count while trying narrower measures to balance their lengths.
  private static func lines(_ text: String, limit: CGFloat, phrasesOnly: Bool) -> [String]? {
    let chars = Array(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    guard var best = pack(chars, limit: limit, phrasesOnly: phrasesOnly) else { return nil }
    guard best.count > 1 else { return best }
    let count = best.count
    for width in stride(from: limit - 0.5, through: limit / 2, by: -0.5) {
      guard let candidate = pack(chars, limit: width, phrasesOnly: phrasesOnly),
        candidate.count == count
      else { break }
      best = candidate
    }
    return best
  }

  /// Picks a permitted break near the end of each line, with a fallback for an oversized word.
  private static func pack(_ chars: [Character], limit: CGFloat, phrasesOnly: Bool) -> [String]? {
    var result: [String] = []
    var start = chars.startIndex
    while start < chars.endIndex {
      var end = start
      var width: CGFloat = 0
      var bestScore: CGFloat = 0
      var bestEnd = start
      while end < chars.endIndex, width <= limit {
        width += emWidth(String(chars[end]))
        end += 1
        if width <= limit {
          if end == chars.endIndex {
            bestEnd = end
            break
          }
          let kind = score(after: chars[end - 1], before: chars[end], phrasesOnly: phrasesOnly)
          let rank = CGFloat(kind) + width / limit
          if kind > 0, rank >= bestScore {
            bestScore = rank
            bestEnd = end
          }
        }
      }
      if bestEnd == start {
        guard !phrasesOnly else { return nil }
        bestEnd = max(start + 1, end - 1)
        while bestEnd < chars.endIndex, noStart.contains(chars[bestEnd]) { bestEnd += 1 }
      }
      result.append(String(chars[start..<bestEnd]).trimmingCharacters(in: .whitespaces))
      start = bestEnd
      while start < chars.endIndex, chars[start].isWhitespace { start += 1 }
    }
    return result
  }
}
