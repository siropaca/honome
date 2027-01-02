import Foundation
import HONOMEStore
import Testing

struct PickedPhotoSelectionTests {
  @Test func freshSelectionAddsInOrderAndClosingEmptyDoesNothing() {
    #expect(reconcile([], current: []) == .unchanged)
    #expect(
      reconcile([result("a"), result("b")], current: [])
        == .changes([
          .add(resultIndex: 0, number: 1), .add(resultIndex: 1, number: 2),
        ]))
  }

  @Test func confirmingSameSelectionOrClosingLeavesEditsAndNumbers() {
    let a = photo("a", number: 1)
    let anonymous = photo(nil, number: 2)
    let b = photo("b", number: 3)
    let excluded = photo("c", number: 4, excluded: true)
    let current = [b, excluded, anonymous, a]
    #expect(PickedPhotoSelection.preselectedLibraryIDs(in: current) == ["a", "b"])
    #expect(
      reconcile([result("a", hasPayload: false), result("b", hasPayload: false)], current: current)
        == .unchanged)
  }

  @Test func removingEveryPreselectedPhotoRequestsClosingThePage() {
    let a = photo("a", number: 1)
    #expect(reconcile([], current: [a]) == .allRemoved)
    #expect(
      PickedPhotoSelection.reconcile([], current: [a], preselectedLibraryIDs: []) == .unchanged)
  }

  @Test func removingEveryPreselectedPhotoKeepsPhotosWithoutIDs() {
    let a = photo("a", number: 1)
    let anonymous = photo(nil, number: 2)
    #expect(
      reconcile([], current: [a, anonymous]) == .changes([.remove(copyID: a.copyID)]))
    #expect(reconcile([], current: [anonymous]) == .unchanged)
  }

  @Test func onlyPhotosPreselectedAtOpeningCanBeRemoved() {
    let a = photo("a", number: 1)
    let b = photo("b", number: 2)
    #expect(
      PickedPhotoSelection.reconcile([], current: [a, b], preselectedLibraryIDs: ["a"])
        == .changes([.remove(copyID: a.copyID)]))
  }

  @Test func reorderingChangesTheNumbersWithoutReloading() {
    let a = photo("a", number: 1)
    let b = photo("b", number: 2)
    #expect(
      reconcile([result("b", hasPayload: false), result("a", hasPayload: false)], current: [a, b])
        == .changes([
          .renumber(copyID: b.copyID, number: 1), .renumber(copyID: a.copyID, number: 2),
        ]))
  }

  @Test func addingAndRemovingUseTheSameReturnedOrder() {
    let a = photo("a", number: 1)
    let b = photo("b", number: 2)
    #expect(
      reconcile([result("b", hasPayload: false), result("c")], current: [a, b])
        == .changes([
          .remove(copyID: a.copyID), .renumber(copyID: b.copyID, number: 1),
          .add(resultIndex: 1, number: 2),
        ]))
  }

  @Test func aPreviouslyExcludedPhotoEntersAsANewPhoto() {
    let a = photo("a", number: 1, excluded: true)
    #expect(reconcile([result("a")], current: [a]) == .changes([.add(resultIndex: 0, number: 1)]))
  }

  @Test func aNewPayloadReplacesOnlyTheCopyWhenOrderIsUnchanged() {
    let a = photo("a", number: 3)
    #expect(
      reconcile([result("a")], current: [a])
        == .changes([
          .replace(copyID: a.copyID, resultIndex: 0)
        ]))
  }

  @Test func unidentifiedResultsAlwaysAddAndDoNotCauseRemovalOfAnExistingPhoto() {
    let a = photo("a", number: 1)
    let b = photo(nil, number: 2)
    let c = photo("c", number: 3)
    #expect(
      reconcile(
        [result("a", hasPayload: false), result(nil), result(nil, hasPayload: false)],
        current: [a, b, c])
        == .changes([
          .add(resultIndex: 1, number: 2), .add(resultIndex: 2, number: 3),
          .renumber(copyID: b.copyID, number: 4), .renumber(copyID: c.copyID, number: 5),
        ]))
  }

  @Test func duplicateKnownResultsKeepFirstPositionAndFirstAvailablePayload() {
    let a = photo("a", number: 1)
    #expect(
      reconcile(
        [result("a", hasPayload: false), result("b"), result("a"), result("a")],
        current: [a])
        == .changes([
          .replace(copyID: a.copyID, resultIndex: 2), .add(resultIndex: 1, number: 2),
        ]))
    #expect(
      reconcile([result("a"), result("a")], current: [])
        == .changes([.add(resultIndex: 0, number: 1)]))
  }

  @Test(arguments: ["a", "new"])
  func retryWithSameOrDifferentPhotoReplacesTheTargetOnly(_ libraryID: String) {
    let a = photo("a", number: 1)
    let b = photo("b", number: 2)
    #expect(
      PickedPhotoSelection.retry([result(libraryID)], replacing: a.copyID, current: [a, b])
        == .changes([.replace(copyID: a.copyID, resultIndex: 0)]))
  }

  @Test func retryWithAnExistingPhotoDoesNothing() {
    let a = photo("a", number: 1)
    let b = photo("b", number: 2)
    #expect(
      PickedPhotoSelection.retry([result("b")], replacing: a.copyID, current: [a, b])
        == .unchanged)
  }

  @Test func retryClosingWithoutAPayloadOrAfterRemovalDoesNothing() {
    let a = photo("a", number: 1)
    #expect(PickedPhotoSelection.retry([], replacing: a.copyID, current: [a]) == .unchanged)
    #expect(
      PickedPhotoSelection.retry(
        [result("a", hasPayload: false)], replacing: a.copyID, current: [a])
        == .unchanged)
    #expect(
      PickedPhotoSelection.retry([result("a")], replacing: a.copyID, current: []) == .unchanged)
  }

  @Test func retryWithoutAnIDAddsWithoutReplacingTheTarget() {
    let a = photo("a", number: 3)
    #expect(
      PickedPhotoSelection.retry([result(nil)], replacing: a.copyID, current: [a])
        == .changes([.add(resultIndex: 0, number: 4)]))
  }

  private func reconcile(
    _ results: [PickedPhotoSelection.Result], current: [RecordPickedPhoto]
  ) -> PickedPhotoSelection.Decision {
    PickedPhotoSelection.reconcile(
      results, current: current,
      preselectedLibraryIDs: PickedPhotoSelection.preselectedLibraryIDs(in: current))
  }

  private func photo(_ id: String?, number: Int, excluded: Bool = false) -> RecordPickedPhoto {
    .init(
      copyID: UUID(), libraryID: id, selectionNumber: number, selectedTimeZone: "UTC",
      name: "Edited", state: .unread, isExcluded: excluded)
  }

  private func result(_ id: String?, hasPayload: Bool = true) -> PickedPhotoSelection.Result {
    let source = PickedPhotoSource { _ in
      Issue.record("Selection must not request the photo.")
      return Progress()
    }
    return .init(libraryID: id, source: hasPayload ? source : nil)
  }
}
