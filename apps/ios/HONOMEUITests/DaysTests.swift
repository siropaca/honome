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

  func testDuoOuterReviewMenuOpensToTheLeftOfTheRail() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    try Hinge.setAngle(Hinge.closed)
    defer { try? Hinge.setAngle(Hinge.open) }
    let app = open("detail-menu")
    let more = app.buttons["days.review.mealMore"]
    let back = app.buttons["days.review.back"]
    let remove = app.buttons["record.removeMeal.open"]
    XCTAssertTrue(more.waitForExistence(timeout: 20))
    XCTAssertTrue(back.waitForExistence(timeout: 20))
    XCTAssertTrue(remove.waitForExistence(timeout: 20))
    XCTAssertEqual(more.frame.midX, back.frame.midX, accuracy: 1)
    XCTAssertEqual(more.frame.size, back.frame.size)
    XCTAssertGreaterThan(more.frame.minY, back.frame.maxY)
    XCTAssertLessThan(remove.frame.maxX, more.frame.minX)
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

  /// The band's own buttons stand on the line of the tabs under them, and the pages beside it use
  /// the whole width and start below the corner of the screen.
  func testDuoOuterPagesFitBesideTheBand() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    try Hinge.setAngle(Hinge.closed)
    defer { try? Hinge.setAngle(Hinge.open) }
    continueAfterFailure = false
    var app = open("list")
    let meal = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(meal.waitForExistence(timeout: 30))
    // The list can come before the band has its tabs.
    XCTAssertTrue(app.waitForTab(HONOMEApp.tabNames[0]))
    let line = app.tabButton(HONOMEApp.tabNames[0]).frame.midX
    XCTAssertEqual(app.buttons["settings.open"].frame.midX, line, accuracy: 1)
    meal.tap()
    let date = app.staticTexts["days.review.date"]
    XCTAssertTrue(date.waitForExistence(timeout: 30))
    XCTAssertGreaterThanOrEqual(date.frame.minY, 24)
    XCTAssertEqual(app.buttons["days.review.back"].frame.midX, line, accuracy: 1)
    app.terminate()

    app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn", "-uiTestFreshWindow"]
    app.launch()
    let width = app.windows.firstMatch.frame.width
    let logo = app.images["page.logo"].firstMatch
    XCTAssertTrue(logo.waitForExistence(timeout: 30))
    // In 日々 the logo is reported as its whole row, so the height is what can be compared.
    let height = logo.frame.midY
    for tab in HONOMEApp.tabNames.prefix(2) {
      XCTAssertTrue(app.waitForTab(tab))
      app.tabButton(tab).tap()
      XCTAssertTrue(
        waitFor { logo.exists && abs(logo.frame.midY - height) < 1 }, "\(tab): \(logo.frame)")
      app.buttons["settings.open"].tap()
      let signOut = app.buttons["settings.signOut"]
      XCTAssertTrue(signOut.waitForExistence(timeout: 30))
      let back = app.buttons["settings.back"]
      XCTAssertEqual(back.frame.midX, line, accuracy: 1, tab)
      // The band takes 84 points and each side of the page a margin of 20.
      XCTAssertTrue(
        waitFor { abs(signOut.frame.maxX - (width - 104)) < 1 && signOut.frame.minX == 20 },
        "\(tab): \(signOut.frame)")
      app.buttons["settings.sources"].tap()
      XCTAssertTrue(signOut.waitForNonExistence(timeout: 30))
      back.tap()
      XCTAssertTrue(signOut.waitForExistence(timeout: 30))
      // The swipe back works without the bar too.
      let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.7))
        .withOffset(CGVector(dx: 2, dy: 0))
      edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 330, dy: 0)))
      XCTAssertTrue(back.waitForNonExistence(timeout: 30), tab)
    }
    app.terminate()

    // The meal page of the other tabs has the same button and the same swipe.
    app = open("list")
    let library = HONOMEApp.tabNames[1]
    XCTAssertTrue(app.waitForTab(library))
    app.tabButton(library).tap()
    app.buttons["record.meal.open"].tap()
    let title = app.buttons["record.meal.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 30))
    // The sheet is still rising. Its title is pressed once it stands still.
    var last = CGRect.null
    XCTAssertTrue(
      waitFor {
        defer { last = title.frame }
        return title.frame == last
      })
    title.tap()
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    XCTAssertEqual(app.buttons["days.review.back"].frame.midX, line, accuracy: 1)
    let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.7))
      .withOffset(CGVector(dx: 2, dy: 0))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 330, dy: 0)))
    XCTAssertTrue(review.waitForNonExistence(timeout: 30))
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
