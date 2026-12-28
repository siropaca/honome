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

  @Test func aLaterMealCannotBecomeTheCandidateDuringTheSameForegroundEntry() {
    let meal = UUID()
    let other = UUID()
    var scope = RecordBandQuestionScope()
    scope.capture(previousMealID: nil)
    scope.capture(previousMealID: meal)
    #expect(!scope.permits(mealID: meal, uncovered: true, notice: false))
    scope = .init()
    scope.capture(previousMealID: meal)
    #expect(scope.permits(mealID: meal, uncovered: true, notice: false))
    #expect(!scope.permits(mealID: meal, uncovered: false, notice: false))
    #expect(!scope.permits(mealID: meal, uncovered: true, notice: true))
    scope.bandChanged(to: other)
    scope.bandChanged(to: meal)
    #expect(!scope.permits(mealID: meal, uncovered: true, notice: false))
  }

  @Test func onlyASingleMatchingItemCanBeReservedFromAQuestion() {
    let item = UUID()
    let other = UUID()
    #expect(RecordBandQuestionScope.itemToOpen(recommended: item, items: [item]) == item)
    #expect(RecordBandQuestionScope.itemToOpen(recommended: item, items: [other]) == nil)
    #expect(RecordBandQuestionScope.itemToOpen(recommended: item, items: [item, other]) == nil)
    #expect(RecordBandQuestionScope.itemToOpen(recommended: nil, items: [item]) == nil)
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
