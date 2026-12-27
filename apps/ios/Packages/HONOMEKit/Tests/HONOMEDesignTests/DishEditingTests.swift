import Foundation
import Testing

@testable import HONOMEDesign

struct DishEditingTests {
  @Test func pressesAreMeasuredFromTouchDown() {
    var round = FeelingRound<String>(initial: nil, openedAt: .zero)
    let early = round.choose("first", beganAt: .milliseconds(299), endedAt: .milliseconds(410))
    #expect(!early)
    let boundary = round.choose("first", beganAt: .milliseconds(300), endedAt: .milliseconds(410))
    #expect(!boundary)
    let accepted = round.choose("first", beganAt: .milliseconds(301), endedAt: .milliseconds(410))
    #expect(accepted)
    #expect(round.visible == "first")
    let write = round.beginWrite()
    #expect(write?.value == "first")
    round.finishWrite(write?.id, succeeded: true)
    #expect(round.shouldClose(at: .milliseconds(669)) == false)
    #expect(round.shouldClose(at: .milliseconds(670)))
  }

  @Test func lateSaveAndReplacementKeepTheRoundOpen() {
    var round = FeelingRound(initial: "before", openedAt: .zero)
    let accepted = round.choose("first", beganAt: .milliseconds(301), endedAt: .milliseconds(310))
    #expect(accepted)
    let first = round.beginWrite()
    let replaced = round.choose("second", beganAt: .milliseconds(400), endedAt: .milliseconds(410))
    #expect(replaced)
    #expect(round.shouldClose(at: .seconds(3)) == false)
    round.finishWrite(first?.id, succeeded: true)
    let second = round.beginWrite()
    #expect(second?.value == "second")
    #expect(round.shouldClose(at: .seconds(3)) == false)
    round.finishWrite(second?.id, succeeded: true)
    #expect(round.shouldClose(at: .seconds(3)))
  }

  @Test func failureRestoresLastSavedValueAndStaysOpen() {
    var round = FeelingRound(initial: "before", openedAt: .zero)
    _ = round.choose("first", beganAt: .milliseconds(301), endedAt: .milliseconds(310))
    let first = round.beginWrite()
    round.finishWrite(first?.id, succeeded: true)
    _ = round.choose(nil, beganAt: .milliseconds(400), endedAt: .milliseconds(410))
    let second = round.beginWrite()
    _ = round.choose("queued", beganAt: .milliseconds(430), endedAt: .milliseconds(440))
    round.finishWrite(second?.id, succeeded: false)
    #expect(round.failed)
    #expect(round.visible == "first")
    let queued = round.beginWrite()
    #expect(queued == nil)
    #expect(round.shouldClose(at: .seconds(5)) == false)
    _ = round.choose(nil, beganAt: .seconds(5), endedAt: .seconds(5))
    let retry = round.beginWrite()
    round.finishWrite(retry?.id, succeeded: true)
    #expect(round.visible == nil)
    #expect(round.shouldClose(at: .seconds(6)))
  }

  @Test func leavingForAnotherDishOrBackgroundDrainsOnlyTheOldRound() {
    var old = FeelingRound(initial: "before", openedAt: .zero)
    _ = old.choose("first", beganAt: .milliseconds(301), endedAt: .milliseconds(310))
    let write = old.beginWrite()
    old.leave()
    #expect(old.shouldClose(at: .seconds(3)) == false)
    let extra = old.choose("extra", beganAt: .seconds(2), endedAt: .seconds(2))
    #expect(!extra)
    var next = FeelingRound(initial: "another", openedAt: .seconds(2))
    next.finishWrite(write?.id, succeeded: true)
    #expect(next.visible == "another")
    #expect(next.shouldClose(at: .seconds(3)) == false)
    old.finishWrite(write?.id, succeeded: true)
    #expect(old.shouldClose(at: .milliseconds(311)))
    next.leave()
    #expect(next.shouldClose(at: .seconds(2)))
  }

  @Test func nameReturnMovesToMemoWithoutReplacingSelection() {
    let edit = DishTextEdit.nameChange(
      name: "abc", memo: "note", ranges: [NSRange(location: 1, length: 1)],
      replacement: "\n", isReturn: true
    )
    #expect(edit == .focusMemo(utf16Offset: 4))
  }

  @Test func multilinePasteKeepsEmptyLinesAndReplacesOnlySelectedRanges() {
    let edit = DishTextEdit.nameChange(
      name: "A🍴BCDEF", memo: "existing",
      ranges: [NSRange(location: 5, length: 2), NSRange(location: 1, length: 2)],
      replacement: "dish\r\n\r\nnote\r", isReturn: false
    )
    #expect(edit == .split(name: "AdishBCF", memo: "\nnote\n\nexisting", utf16Offset: 6))
  }

  @Test func ordinaryTextUsesUIKitAndEmptyMemoBackspaceReturnsToName() {
    #expect(
      DishTextEdit.nameChange(
        name: "abc", memo: "", ranges: [NSRange(location: 0, length: 2)],
        replacement: "x", isReturn: false
      ) == .system)
    #expect(DishTextEdit.memoBackspace(memo: "", name: "🍴") == 2)
    #expect(DishTextEdit.memoBackspace(memo: " ", name: "🍴") == nil)
  }
}
