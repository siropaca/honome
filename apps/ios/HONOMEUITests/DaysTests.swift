import XCTest

@MainActor
final class DaysTests: XCTestCase {
  func testListShowsDatesAndPhotoRows() {
    let app = open("list")
    XCTAssertTrue(app.collectionViews["days.list"].waitForExistence(timeout: 30))
    XCTAssertTrue(app.staticTexts.matching(identifier: "days.date").firstMatch.exists)
    XCTAssertTrue(app.buttons.matching(identifier: "days.photo").firstMatch.exists)
  }

  func testEmptyAndInitialReceiptAreDistinct() {
    let app = open("empty")
    XCTAssertTrue(app.otherElements["days.startHere"].waitForExistence(timeout: 30))
    XCTAssertFalse(app.staticTexts["days.loading"].exists)
    app.terminate()
    let loading = open("loading-records")
    XCTAssertTrue(loading.staticTexts["days.loading"].waitForExistence(timeout: 30))
    XCTAssertFalse(loading.otherElements["days.startHere"].exists)
  }

  func testListAndReviewExtendUnderTheTabBar() {
    for (route, isList) in [("list", true), ("detail-pinned", false)] {
      let app = open(route)
      let scroll =
        isList
        ? app.collectionViews["days.list"]
        : app.scrollViews["days.review.scroll"]
      XCTAssertTrue(scroll.waitForExistence(timeout: 30))
      XCTAssertEqual(scroll.frame.maxY, app.windows.firstMatch.frame.maxY, accuracy: 2, route)
      app.terminate()
    }
  }

  func testReviewLabelsOnlyTheSelectedWaitingPhoto() {
    let app = open("detail-loading")
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    let caption = review.staticTexts.matching(identifier: "days.review.photoLoading")
    XCTAssertTrue(caption.firstMatch.waitForExistence(timeout: 30))
    XCTAssertEqual(caption.count, 1)
  }

  func testPreviousMealAccessoryIncludesItsDate() {
    let app = open("last-year")
    let strip = app.buttons["record.meal.open"]
    XCTAssertTrue(strip.waitForExistence(timeout: 30))
    XCTAssertTrue(strip.label.contains("12月23日"))
  }

  func testDuoOuterUsesThePageWidthAndHidesSettingsInReview() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    try Hinge.setAngle(Hinge.closed)
    defer { try? Hinge.setAngle(Hinge.open) }
    let app = open("list")
    let gear = app.buttons["settings.open"]
    XCTAssertTrue(gear.waitForExistence(timeout: 30))
    let photo = app.buttons.matching(identifier: "days.photo").firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 30))
    XCTAssertEqual(photo.frame.width, 91.33, accuracy: 2)
    photo.tap()
    XCTAssertTrue(app.scrollViews["days.review.scroll"].waitForExistence(timeout: 30))
    XCTAssertTrue(gear.waitForNonExistence(timeout: 30))

    try Hinge.setAngle(Hinge.open)
    XCTAssertTrue(
      waitFor { app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height })
    // The list is beside the review now, and its settings button with it.
    let back = app.buttons["days.review.back"]
    XCTAssertTrue(back.waitForExistence(timeout: 30))
    XCTAssertTrue(gear.waitForExistence(timeout: 30))
    XCTAssertTrue(waitFor { back.isHittable && gear.isHittable })
    XCTAssertGreaterThan(back.frame.minY, gear.frame.maxY)
    XCTAssertTrue(app.scrollViews["days.review.scroll"].exists)
    let nextMeal = app.buttons.matching(identifier: "days.meal").element(boundBy: 1)
    XCTAssertTrue(nextMeal.waitForExistence(timeout: 30))
    XCTAssertLessThanOrEqual(photo.frame.maxY, nextMeal.frame.minY)

    try Hinge.setAngle(Hinge.closed)
    XCTAssertTrue(
      waitFor { app.windows.firstMatch.frame.height > app.windows.firstMatch.frame.width })
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    XCTAssertTrue(gear.waitForNonExistence(timeout: 30))
    let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.45))
      .withOffset(CGVector(dx: 8, dy: 0))
    edge.press(
      forDuration: 0,
      thenDragTo: review.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45)))
    XCTAssertTrue(review.waitForNonExistence(timeout: 30))
    XCTAssertTrue(gear.waitForExistence(timeout: 30))
    app.terminate()
  }

  func testDuoKeepsSettingsWhileTheUprightListScrolls() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    try Hinge.setAngle(Hinge.open)
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.orientation = .portrait
    }
    let app = open("list")
    let window = app.windows.firstMatch
    XCTAssertTrue(waitFor { window.frame.height > window.frame.width })
    let gear = app.buttons["settings.open"]
    XCTAssertTrue(gear.waitForExistence(timeout: 30))
    let place = gear.frame
    let meal = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(meal.waitForExistence(timeout: 30))
    let first = meal.frame
    app.collectionViews["days.list"].swipeUp()
    XCTAssertTrue(waitFor { !meal.exists || meal.frame.minY < first.minY - 100 })
    XCTAssertTrue(gear.isHittable)
    XCTAssertEqual(gear.frame, place)
  }

  private func open(_ state: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/\(state)"]
    app.launch()
    return app
  }
}
