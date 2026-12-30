import XCTest

@MainActor
final class DaysSheetTests: XCTestCase {
  func testSheetTitleOpensReviewAndNameOpensNameField() {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/meal-sheet"]
    app.launch()
    let name = app.buttons.matching(identifier: "record.dish.openName").firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 30))
    name.tap()
    let input = app.textViews["record.dish.nameInput"]
    XCTAssertTrue(input.waitForExistence(timeout: 30))
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 30))
    app.buttons["record.dish.cancel"].tap()
    XCTAssertTrue(name.waitForExistence(timeout: 30))
    app.buttons["record.meal.title"].tap()
    XCTAssertTrue(
      app.buttons.matching(identifier: "days.review.photo").firstMatch.waitForExistence(timeout: 30)
    )
  }

  /// A name that is there already is edited from the menu alone.
  func testWrittenNameDoesNotOpenTheCard() {
    for route in ["/days/meal-sheet", "/days/detail"] {
      let app = XCUIApplication()
      app.launchArguments = ["-route", route]
      app.launch()
      let sheet = route.hasSuffix("sheet")
      let names = app.staticTexts.matching(
        identifier: sheet ? "record.dish.name" : "days.review.name")
      XCTAssertTrue(names.firstMatch.waitForExistence(timeout: 30), route)
      if !sheet { app.scrollViews["days.review.scroll"].swipeUp(velocity: .slow) }
      guard let name = names.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
        XCTFail("No visible name: \(route)")
        continue
      }
      name.tap()
      XCTAssertFalse(
        app.textViews["record.dish.nameInput"].waitForExistence(timeout: 3), route)
    }
  }

  func testReviewUsesTheTabThatOpenedTheSheet() {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/list"]
    app.launch()
    let library = HONOMEApp.tabNames[1]
    XCTAssertTrue(app.waitForTab(library))
    app.tabButton(library).tap()
    let strip = app.buttons["record.meal.open"]
    XCTAssertTrue(strip.waitForExistence(timeout: 30))
    strip.tap()
    let title = app.buttons["record.meal.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 30))
    title.tap()
    XCTAssertTrue(app.scrollViews["days.review.scroll"].waitForExistence(timeout: 30))
    XCTAssertTrue(app.tabButton(library).isSelected)
  }

  func testSettingsEntryExistsOnEachTab() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn", "-uiTestFreshWindow"]
    app.launch()
    continueAfterFailure = false
    var place: CGRect?
    for tab in HONOMEApp.tabNames {
      XCTAssertTrue(app.waitForTab(tab))
      app.tabButton(tab).tap()
      let settings = app.buttons["settings.open"]
      XCTAssertTrue(settings.waitForExistence(timeout: 30))
      // The button must not jump when the tab changes.
      let expected = place ?? settings.frame
      place = expected
      XCTAssertTrue(
        waitFor(timeout: 10) {
          abs(settings.frame.midX - expected.midX) < 1
            && abs(settings.frame.midY - expected.midY) < 1
        }, "\(tab): \(settings.frame), not \(expected)")
      settings.tap()
      XCTAssertTrue(app.buttons["settings.account"].waitForExistence(timeout: 30))
      let back =
        TestDevice.isDuo ? app.buttons["settings.back"] : app.navigationBars.buttons.firstMatch
      back.tap()
      XCTAssertTrue(settings.waitForExistence(timeout: 30))
    }
  }
}
