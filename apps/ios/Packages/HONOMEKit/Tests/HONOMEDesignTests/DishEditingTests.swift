import Foundation
import Testing

@testable import HONOMEDesign

struct DishEditingTests {
  @Test func aRepeatedAnswerClearsAfterTheDoublePressBoundaryAndStaysOpen() {
    var round = FeelingRound<String>(initial: nil, openedAt: .zero)
    let first = round.choose(
      "answer", beganAt: .milliseconds(310), endedAt: .milliseconds(320), answeredAt: 1)
    #expect(first)
    let chosen = round.beginWrite()
    round.finishWrite(chosen?.id, succeeded: true)

    let boundary = round.choose(
      "answer", beganAt: .milliseconds(820), endedAt: .milliseconds(830), answeredAt: 2)
    #expect(!boundary)
    #expect(round.visible == "answer")
    let repeated = round.choose(
      "answer", beganAt: .milliseconds(821), endedAt: .milliseconds(831), answeredAt: 3)
    #expect(repeated)
    let cleared = round.beginWrite()
    #expect(cleared?.id != nil)
    #expect(cleared?.value == nil)
    round.finishWrite(cleared?.id, succeeded: true)
    #expect(round.visible == nil)
    #expect(round.deadline == nil)
    #expect(!round.shouldClose(at: .seconds(2)))
  }

  @Test func pressesAreMeasuredFromTouchDown() {
    var round = FeelingRound<String>(initial: nil, openedAt: .zero)
    let early = round.choose(
      "first", beganAt: .milliseconds(299), endedAt: .milliseconds(410), answeredAt: 10)
    #expect(!early)
    let boundary = round.choose(
      "first", beganAt: .milliseconds(300), endedAt: .milliseconds(410), answeredAt: 10)
    #expect(!boundary)
    let accepted = round.choose(
      "first", beganAt: .milliseconds(301), endedAt: .milliseconds(410), answeredAt: 10)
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
    let accepted = round.choose(
      "first", beganAt: .milliseconds(301), endedAt: .milliseconds(310), answeredAt: 10)
    #expect(accepted)
    let first = round.beginWrite()
    let replaced = round.choose(
      "second", beganAt: .milliseconds(400), endedAt: .milliseconds(410), answeredAt: 20)
    #expect(replaced)
    #expect(round.shouldClose(at: .seconds(3)) == false)
    round.finishWrite(first?.id, succeeded: true)
    let second = round.beginWrite()
    #expect(second?.value == "second")
    #expect(first?.answeredAt == 10)
    #expect(second?.answeredAt == 20)
    #expect(round.shouldClose(at: .seconds(3)) == false)
    round.finishWrite(second?.id, succeeded: true)
    #expect(round.shouldClose(at: .seconds(3)))
  }

  @Test func failureRestoresLastSavedValueAndStaysOpen() {
    var round = FeelingRound(initial: "before", openedAt: .zero)
    _ = round.choose(
      "first", beganAt: .milliseconds(301), endedAt: .milliseconds(310), answeredAt: 10)
    let first = round.beginWrite()
    round.finishWrite(first?.id, succeeded: true)
    _ = round.choose(nil, beganAt: .milliseconds(400), endedAt: .milliseconds(410), answeredAt: 10)
    let second = round.beginWrite()
    _ = round.choose(
      "queued", beganAt: .milliseconds(430), endedAt: .milliseconds(440), answeredAt: 10)
    round.finishWrite(second?.id, succeeded: false)
    #expect(round.failed)
    #expect(round.visible == "first")
    let queued = round.beginWrite()
    #expect(queued == nil)
    #expect(round.shouldClose(at: .seconds(5)) == false)
    _ = round.choose(nil, beganAt: .seconds(5), endedAt: .seconds(5), answeredAt: 10)
    let retry = round.beginWrite()
    round.finishWrite(retry?.id, succeeded: true)
    #expect(round.visible == nil)
    #expect(!round.shouldClose(at: .seconds(6)))
  }

  @Test func leavingForAnotherDishOrBackgroundDrainsOnlyTheOldRound() {
    var old = FeelingRound(initial: "before", openedAt: .zero)
    _ = old.choose(
      "first", beganAt: .milliseconds(301), endedAt: .milliseconds(310), answeredAt: 10)
    let write = old.beginWrite()
    old.leave()
    #expect(old.shouldClose(at: .seconds(3)) == false)
    let extra = old.choose("extra", beganAt: .seconds(2), endedAt: .seconds(2), answeredAt: 10)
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

  @Test func trailingReturnInSingleLinePasteStaysInName() {
    let edit = DishTextEdit.nameChange(
      name: "before", memo: "keep this", ranges: [NSRange(location: 0, length: 6)],
      replacement: "dish\r\n", isReturn: false
    )
    #expect(edit == .replaceName("dish", utf16Offset: 4))
  }

  @MainActor @Test func undoAndRedoSkipTheIntermediateMultilineName() {
    @MainActor
    final class Fields {
      var name = "before"
      var memo = "existing"

      func apply(_ name: String, memo: String, undo: UndoManager) {
        let previous = (self.name, self.memo)
        undo.registerUndo(withTarget: self) { fields in
          MainActor.assumeIsolated {
            fields.apply(previous.0, memo: previous.1, undo: undo)
          }
        }
        self.name = name
        self.memo = memo
      }
    }

    let fields = Fields()
    let undo = UndoManager()
    undo.groupsByEvent = false
    undo.beginUndoGrouping()
    fields.apply("first\nsecond", memo: "existing", undo: undo)
    undo.endUndoGrouping()
    undo.beginUndoGrouping()
    fields.apply("first", memo: "second\nexisting", undo: undo)
    undo.endUndoGrouping()

    undo.undo()
    DishTextEdit.continueHistory(.undo, using: undo) { fields.name.contains("\n") }
    #expect(fields.name == "before")
    #expect(fields.memo == "existing")
    #expect(undo.canRedo)

    undo.redo()
    DishTextEdit.continueHistory(.redo, using: undo) { fields.name.contains("\n") }
    #expect(fields.name == "first")
    #expect(fields.memo == "second\nexisting")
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
