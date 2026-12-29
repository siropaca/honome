import XCTest

@MainActor
final class DaysReviewTests: XCTestCase {
  func testMealMemoOpensFromReviewAndReturnsAfterDiscard() {
    let app = open("detail")
    let memo = app.buttons["days.review.mealMemo"]
    guard memo.waitForExistence(timeout: 30) else { return XCTFail("Meal memo entry is missing") }
    let original = memo.frame
    memo.tap()
    let input = app.textViews["days.memo.input"]
    XCTAssertTrue(input.waitForExistence(timeout: 30))
    input.tap()
    input.typeText("memo fixture")
    app.buttons["record.dish.cancel"].tap()
    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 30))
    alert.buttons[String(localized: .dishDiscardYes)].tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 30))
    XCTAssertTrue(memo.exists)
    // The heading stays where it was when the screen over it closes.
    XCTAssertTrue(waitFor(timeout: 10) { abs(memo.frame.minY - original.minY) < 1 })
  }

  func testPlaceOpensFirstItemAndBackKeepsTheList() {
    let app = open("list")
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 30))
    place.tap()
    let photo = app.buttons.matching(identifier: "days.review.photo").firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 30))
    let scroll = app.scrollViews["days.review.scroll"]
    let edge = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.45))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 256, dy: 0)))
    XCTAssertTrue(place.waitForExistence(timeout: 30))
  }

  func testReturningFromReviewKeepsScrolledMealPosition() {
    let app = open("list")
    let list = app.collectionViews["days.list"]
    XCTAssertTrue(list.waitForExistence(timeout: 30))
    list.swipeUp(velocity: .slow)
    let meal = app.buttons.matching(identifier: "days.meal").allElementsBoundByIndex.first {
      $0.isHittable && $0.frame.minY > list.frame.minY + 100
    }
    guard let meal else { return XCTFail("No visible meal") }
    let original = meal.frame
    meal.tap()
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    let edge = review.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.45))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 300, dy: 0)))
    XCTAssertTrue(meal.waitForExistence(timeout: 30))
    XCTAssertEqual(meal.frame.minY, original.minY, accuracy: 2)
  }

  func testOpeningAtLaterPhotoShowsPinnedPlace() {
    let app = open("detail-from-photo")
    XCTAssertTrue(app.buttons["days.review.pinned"].waitForExistence(timeout: 30))
    var photo: XCUIElement?
    XCTAssertTrue(
      waitFor(timeout: 30) {
        photo = app.buttons.matching(identifier: "days.review.photo").allElementsBoundByIndex
          .first { $0.isHittable }
        return photo != nil
      })
    photo?.tap()
    XCTAssertTrue(app.buttons["record.viewer.close"].waitForExistence(timeout: 30))
  }

  func testTappingDaysAgainReturnsFromReview() {
    let app = open("detail")
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    let tab = HONOMEApp.tabNames[0]
    XCTAssertTrue(app.waitForTab(tab))
    app.tabButton(tab).tap()
    XCTAssertTrue(app.collectionViews["days.list"].waitForExistence(timeout: 30))
    XCTAssertFalse(review.isHittable)
  }

  private func open(_ state: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/\(state)"]
    app.launch()
    return app
  }
}
