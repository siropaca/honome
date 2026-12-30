import XCTest

@MainActor
final class DaysMonthTests: XCTestCase {
  func testHorizontalDragMovesPrintsWithoutHoldingMonth() {
    let app = open("month-on-photo")
    let thumb = app.otherElements["days.monthThumb"]
    XCTAssertTrue(thumb.waitForExistence(timeout: 30))
    guard let photo = photo(under: thumb, in: app) else {
      return XCTFail("The sample must place the thumb over a photo")
    }
    let shared = photo.frame.intersection(thumb.frame)
    let y = shared.midY
    let before = printPositions(in: app, near: y)
    XCTAssertFalse(before.isEmpty)
    let line = point(shared.midX, y, in: app)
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
    XCTAssertTrue(thumb.waitForExistence(timeout: 30))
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
    XCTAssertTrue(thumb.waitForExistence(timeout: 30))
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
    XCTAssertTrue(thumb.waitForExistence(timeout: 30))
    guard let photo = photo(under: thumb, in: app) else {
      return XCTFail("The sample must place the thumb over a photo")
    }
    let shared = photo.frame.intersection(thumb.frame)
    point(shared.midX, shared.midY, in: app).tap()
    XCTAssertTrue(app.otherElements["days.review"].waitForExistence(timeout: 30))
  }

  func testTapOnPrintAfterAFastFlickOpensOneReview() {
    let app = open("month-on-photo")
    let list = app.collectionViews["days.list"]
    XCTAssertTrue(list.waitForExistence(timeout: 30))
    let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.40))
    start.press(
      forDuration: 0, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -90)),
      withVelocity: .fast, thenHoldForDuration: 0)
    // Where the photos stand after the flick depends on the device's screen. The paper under the
    // clock and the pinned date covers the top of the list.
    let photo = app.buttons.matching(identifier: "days.photo").allElementsBoundByIndex.first {
      $0.isHittable && $0.frame.minY > 120 && list.frame.contains($0.frame)
    }
    guard let photo else { return XCTFail("No whole photo after the flick") }
    point(photo.frame.midX, photo.frame.midY, in: app).tap()
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    XCTAssertEqual(app.scrollViews.matching(identifier: "days.review.scroll").count, 1)
  }

  /// The photo that the month's thumb partly covers. How far it covers it differs by device.
  private func photo(under thumb: XCUIElement, in app: XCUIApplication) -> XCUIElement? {
    app.buttons.matching(identifier: "days.photo").allElementsBoundByIndex.first {
      $0.frame.intersects(thumb.frame) && $0.isHittable
    }
  }

  private func point(_ x: CGFloat, _ y: CGFloat, in app: XCUIApplication) -> XCUICoordinate {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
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
