import XCTest

@MainActor
final class DaysMonthTests: XCTestCase {
  func testHorizontalDragMovesPrintsWithoutHoldingMonth() {
    let app = open("month-on-photo")
    let thumb = app.otherElements["days.monthThumb"]
    XCTAssertTrue(thumb.waitForExistence(timeout: 5))
    let y = thumb.frame.midY
    let before = printPositions(in: app, near: y)
    XCTAssertFalse(before.isEmpty)
    let line = thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    line.press(
      forDuration: 0, thenDragTo: line.withOffset(CGVector(dx: -150, dy: 0)),
      withVelocity: .slow, thenHoldForDuration: 0)
    XCTAssertFalse(app.otherElements["days.monthScale"].exists)
    XCTAssertFalse(app.scrollViews["days.review.scroll"].exists)
    XCTAssertNotEqual(printPositions(in: app, near: y), before)
  }

  func testFastVerticalDragGoesToList() {
    let app = open("month-on-photo")
    let thumb = app.otherElements["days.monthThumb"]
    XCTAssertTrue(thumb.waitForExistence(timeout: 5))
    let day = app.staticTexts.matching(identifier: "days.date").firstMatch
    let before = day.label
    let line = thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
    line.press(
      forDuration: 0, thenDragTo: line.withOffset(CGVector(dx: 0, dy: -160)),
      withVelocity: .fast, thenHoldForDuration: 0)
    XCTAssertFalse(app.otherElements["days.monthScale"].exists)
    XCTAssertFalse(app.scrollViews["days.review.scroll"].exists)
    XCTAssertNotEqual(day.label, before)
  }

  func testVerticalSlowDragSelectsAnotherMonth() {
    let app = open("month-shown")
    let thumb = app.otherElements["days.monthThumb"]
    XCTAssertTrue(thumb.waitForExistence(timeout: 5))
    let month = app.staticTexts["days.month"]
    let previous = month.label
    let line = thumb.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
    line.press(
      forDuration: 0.15, thenDragTo: line.withOffset(CGVector(dx: 0, dy: 128)),
      withVelocity: .slow, thenHoldForDuration: 0)
    XCTAssertNotEqual(month.label, previous)
    XCTAssertTrue(app.collectionViews["days.list"].exists)
  }

  func testTapUnderThumbOpensThePhoto() {
    let app = open("month-on-photo")
    let thumb = app.otherElements["days.monthThumb"]
    XCTAssertTrue(thumb.waitForExistence(timeout: 5))
    let photo = app.buttons.matching(identifier: "days.photo").allElementsBoundByIndex.first {
      $0.frame.intersects(thumb.frame) && $0.isHittable
    }
    guard let photo else { return XCTFail("The sample must place the thumb over a photo") }
    let point = photo.frame.intersection(thumb.frame)
    let coordinate = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: point.midX, dy: point.midY))
    coordinate.tap()
    XCTAssertTrue(app.otherElements["days.review"].waitForExistence(timeout: 5))
  }

  func testTapOnPrintAfterAFastFlickOpensOneReview() {
    let app = open("month-on-photo")
    let list = app.collectionViews["days.list"]
    XCTAssertTrue(list.waitForExistence(timeout: 5))
    let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.40))
    start.press(
      forDuration: 0, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -90)),
      withVelocity: .fast, thenHoldForDuration: 0)
    let target = list.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.40))
    target.tap()
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 5))
    XCTAssertEqual(app.scrollViews.matching(identifier: "days.review.scroll").count, 1)
  }

  private func printPositions(in app: XCUIApplication, near y: CGFloat) -> [Int] {
    app.buttons.matching(identifier: "days.photo").allElementsBoundByIndex.compactMap { button in
      let frame = button.frame
      return button.isHittable && frame.minY <= y && frame.maxY >= y ? Int(frame.minX) : nil
    }
  }

  private func open(_ name: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/\(name)"]
    app.launch()
    return app
  }
}
