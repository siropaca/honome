import XCTest

@MainActor
final class DaysReviewTests: XCTestCase {
  func testMealMemoOpensFromReviewAndReturnsAfterDiscard() {
    let app = open("detail")
    let memo = app.buttons["days.review.mealMemo"]
    guard memo.waitForExistence(timeout: 6) else { return XCTFail("Meal memo entry is missing") }
    memo.tap()
    let input = app.textViews["days.memo.input"]
    XCTAssertTrue(input.waitForExistence(timeout: 6))
    input.tap()
    input.typeText("memo fixture")
    app.buttons["record.dish.cancel"].tap()
    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 5))
    alert.buttons[String(localized: .dishDiscardYes)].tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 6))
    XCTAssertTrue(memo.exists)
  }

  func testPlaceOpensFirstItemAndBackKeepsTheList() {
    let app = open("list")
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 6))
    place.tap()
    let photo = app.buttons.matching(identifier: "days.review.photo").firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 5))
    let scroll = app.scrollViews["days.review.scroll"]
    let edge = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.45))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 256, dy: 0)))
    XCTAssertTrue(place.waitForExistence(timeout: 5))
  }

  func testReturningFromReviewKeepsScrolledMealPosition() {
    let app = open("list")
    let list = app.collectionViews["days.list"]
    XCTAssertTrue(list.waitForExistence(timeout: 7))
    list.swipeUp(velocity: .slow)
    let meal = app.buttons.matching(identifier: "days.meal").allElementsBoundByIndex.first {
      $0.isHittable && $0.frame.minY > list.frame.minY + 100
    }
    guard let meal else { return XCTFail("No visible meal") }
    let original = meal.frame
    meal.tap()
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 6))
    let edge = review.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.45))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 300, dy: 0)))
    XCTAssertTrue(meal.waitForExistence(timeout: 5))
    XCTAssertEqual(meal.frame.minY, original.minY, accuracy: 2)
  }

  func testOpeningAtLaterPhotoShowsPinnedPlace() {
    let app = open("detail-from-photo")
    XCTAssertTrue(app.buttons["days.review.pinned"].waitForExistence(timeout: 6))
    let photo = app.buttons.matching(identifier: "days.review.photo").allElementsBoundByIndex
      .first { $0.isHittable }
    XCTAssertNotNil(photo)
    photo?.tap()
    XCTAssertTrue(app.buttons["record.viewer.close"].waitForExistence(timeout: 5))
  }

  func testTappingDaysAgainReturnsFromReview() {
    let app = open("detail")
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 6))
    let tab = HONOMEApp.tabNames[0]
    XCTAssertTrue(app.waitForTab(tab, timeout: 6))
    app.tabButton(tab).tap()
    XCTAssertTrue(app.collectionViews["days.list"].waitForExistence(timeout: 6))
    XCTAssertFalse(review.isHittable)
  }

  private func open(_ state: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/\(state)"]
    app.launch()
    return app
  }
}
