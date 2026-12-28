import XCTest

@MainActor
final class DaysSheetTests: XCTestCase {
  func testSheetTitleOpensReviewAndNameOpensNameField() {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/meal-sheet"]
    app.launch()
    let name = app.buttons.matching(identifier: "record.dish.openName").firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 6))
    name.tap()
    let input = app.textViews["record.dish.nameInput"]
    XCTAssertTrue(input.waitForExistence(timeout: 6))
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    app.buttons["record.dish.cancel"].tap()
    XCTAssertTrue(name.waitForExistence(timeout: 6))
    app.buttons["record.meal.title"].tap()
    XCTAssertTrue(
      app.buttons.matching(identifier: "days.review.photo").firstMatch.waitForExistence(timeout: 6))
  }

  func testReviewUsesTheTabThatOpenedTheSheet() {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/list"]
    app.launch()
    let library = HONOMEApp.tabNames[1]
    XCTAssertTrue(app.waitForTab(library, timeout: 6))
    app.tabButton(library).tap()
    let strip = app.buttons["record.meal.open"]
    XCTAssertTrue(strip.waitForExistence(timeout: 6))
    strip.tap()
    let title = app.buttons["record.meal.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 6))
    title.tap()
    XCTAssertTrue(app.scrollViews["days.review.scroll"].waitForExistence(timeout: 6))
    XCTAssertTrue(app.tabButton(library).isSelected)
  }

  func testSettingsEntryExistsOnEachTab() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn", "-uiTestFreshWindow"]
    app.launch()
    continueAfterFailure = false
    for tab in HONOMEApp.tabNames {
      XCTAssertTrue(app.waitForTab(tab, timeout: 8))
      app.tabButton(tab).tap()
      let settings = app.buttons["settings.open"]
      XCTAssertTrue(settings.waitForExistence(timeout: 6))
      settings.tap()
      XCTAssertTrue(app.buttons["settings.account"].waitForExistence(timeout: 6))
      app.navigationBars.buttons.firstMatch.tap()
      XCTAssertTrue(settings.waitForExistence(timeout: 6))
    }
  }
}
