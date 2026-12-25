import CoreGraphics
import Testing

@testable import HONOMEDesign

@Suite("Text scaling")
struct TextScalingTests {
  @Test("grows with its style under the token's cap")
  func tokenCap() {
    let rank = Tokens.Typography.rank
    #expect(rank.scale(styleRatio: 1) == 1)
    #expect(rank.scale(styleRatio: 1.1) == 1.1)
    #expect(rank.scale(styleRatio: 2) == rank.maxScale)
  }

  @Test("the place's cap holds the strip's words")
  func placeCap() {
    let body = Tokens.Typography.body
    let cap = Tokens.Typography.stripTextCap
    #expect(body.scale(styleRatio: 3, placeCap: cap) == cap)
    #expect(body.scale(styleRatio: 1.1, placeCap: cap) == 1.1)
  }

  @Test("shrinks with the smaller text sizes")
  func shrinks() {
    let smaller: CGFloat = 14.0 / 17.0
    #expect(Tokens.Typography.body.scale(styleRatio: smaller) == smaller)
  }
  @Test("uses the same Dynamic Type steps as the mock")
  func mockSteps() {
    let caption = Tokens.Typography.caption
    #expect(caption.scale(step: 1) * caption.size == 11)
    #expect(caption.scale(step: 2) * caption.size == 11)
    #expect(Tokens.Typography.footnote.scale(step: 1) * 13 == 12)
    #expect(Tokens.Typography.body.scale(step: 6) * 17 == 23)
  }

  @Test("keeps a number and its localized counter together")
  func compactCounter() {
    #expect(JapaneseCounter.join(23, counter: "\u{54C1}") == "23\u{2060}\u{54C1}")
    #expect(JapaneseCounter.join(23, counter: "items") == "23items")
  }
}
