import Foundation
import Testing

@testable import HONOMEShell

struct RecordBandQuestionTests {
  @Test func onlyBackgroundStartsAnotherForegroundEntry() throws {
    var time = RecordBandForeground()
    time.setActive(atMs: 10, offsetMinutes: 540)
    let first = try #require(time.entry)
    time.setActive(atMs: 20, offsetMinutes: 540)
    #expect(time.entry == first)
    time.setBackground()
    #expect(time.entry == nil)
    time.setActive(atMs: 30, offsetMinutes: 0)
    #expect(time.entry?.id == first.id + 1)
    #expect(time.entry?.atMs == 30)
    #expect(time.entry?.offsetMinutes == 0)
  }

  @Test func aLaterMealCannotBecomeTheCandidateDuringTheSameForegroundEntry() throws {
    let meal = UUID()
    let other = UUID()
    var time = RecordBandForeground()
    time.setActive(atMs: 10, offsetMinutes: 0)
    let entry = try #require(time.entry)
    var scope = RecordBandQuestionScope()
    scope.capture(previousMealID: nil)
    scope.capture(previousMealID: meal)
    #expect(!scope.permits(mealID: meal, uncovered: true, notice: false))
    scope = .init()
    scope.capture(previousMealID: meal)
    #expect(scope.permits(mealID: meal, uncovered: true, notice: false))
    #expect(!scope.permits(mealID: meal, uncovered: false, notice: false))
    #expect(!scope.permits(mealID: meal, uncovered: true, notice: true))
    scope.bandChanged(to: other, readStartedAt: entry.beganAt, in: entry)
    scope.bandChanged(to: meal, readStartedAt: entry.beganAt, in: entry)
    #expect(!scope.permits(mealID: meal, uncovered: true, notice: false))
  }

  @Test(arguments: [true, false])
  func returningAfterTheMealEndsKeepsTheCandidateWithTheOldBandStillInMemory(
    questionReadFirst: Bool
  ) throws {
    let meal = UUID()
    var time = RecordBandForeground()
    time.setActive(atMs: 10, offsetMinutes: 0)
    var scope = RecordBandQuestionScope()
    let first = try #require(time.entry)
    time.setBackground()
    time.setActive(atMs: 11_000_000, offsetMinutes: 0)
    let resumed = try #require(time.entry)
    scope.capture(previousMealID: meal)
    // Compare against whichever band read has completed when the question captures its candidate.
    scope.bandChanged(
      to: questionReadFirst ? nil : meal,
      readStartedAt: questionReadFirst ? first.beganAt : resumed.beganAt, in: resumed)
    if questionReadFirst {
      scope.bandChanged(to: meal, readStartedAt: resumed.beganAt, in: resumed)
    }
    #expect(scope.permits(mealID: meal, uncovered: true, notice: false))
  }

  @Test func onlyASingleMatchingItemCanBeReservedFromAQuestion() {
    let item = UUID()
    let other = UUID()
    #expect(RecordBandQuestionScope.itemToOpen(recommended: item, items: [item]) == item)
    #expect(RecordBandQuestionScope.itemToOpen(recommended: item, items: [other]) == nil)
    #expect(RecordBandQuestionScope.itemToOpen(recommended: item, items: [item, other]) == nil)
    #expect(RecordBandQuestionScope.itemToOpen(recommended: nil, items: [item]) == nil)
  }

  @Test(arguments: [true, false])
  func removingEitherAccessoryPlacementKeepsTheSharedObservation(removeNewestFirst: Bool) {
    let inline = UUID()
    let expanded = UUID()
    var surfaces = RecordBandQuestionSurfaces<String>()
    let mounted = surfaces.update("previous", for: inline)
    #expect(mounted)
    let duplicated = surfaces.update("previous", for: expanded)
    #expect(!duplicated)
    let removedOne = surfaces.update(nil, for: removeNewestFirst ? expanded : inline)
    #expect(!removedOne)
    #expect(surfaces.current == "previous")
    let removedLast = surfaces.update(nil, for: removeNewestFirst ? inline : expanded)
    #expect(removedLast)
    #expect(surfaces.current == nil)
  }

  @Test func manualInteractionCancelsAutomaticOpeningEvenAfterTheSheetReturns() {
    var pending = RecordBandAutoOpening()
    #expect(pending.permits(sceneActive: true, photoExpanded: false, cardPresented: false))
    #expect(!pending.permits(sceneActive: true, photoExpanded: true, cardPresented: false))
    #expect(!pending.permits(sceneActive: true, photoExpanded: false, cardPresented: true))
    pending.consume()
    #expect(!pending.permits(sceneActive: true, photoExpanded: false, cardPresented: false))
  }

  @Test func longQuestionPlaceYieldsBeforeTimeAndTheLastPrint() {
    #expect(
      RecordStripPrintBudget.count(
        available: 3, room: 215, widestLine: 70, protectedCaption: 55, keepsNewest: true) == 3)
    #expect(
      RecordStripPrintBudget.count(
        available: 3, room: 215, widestLine: 300, protectedCaption: 128, keepsNewest: true) == 1)
    #expect(
      RecordStripPrintBudget.count(
        available: 3, room: 150, widestLine: 300, protectedCaption: 128, keepsNewest: true) == 1)
    #expect(
      RecordStripPrintBudget.count(
        available: 3, room: 150, widestLine: 300, protectedCaption: 128, keepsNewest: false) == 0)
  }
}
