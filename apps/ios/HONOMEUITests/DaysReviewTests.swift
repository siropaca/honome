import XCTest

@MainActor
final class DaysReviewTests: XCTestCase {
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
