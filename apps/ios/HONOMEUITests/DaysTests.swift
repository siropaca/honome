import XCTest

@MainActor
final class DaysTests: XCTestCase {
  func testListShowsDatesAndPhotoRows() {
    let app = open("list")
    XCTAssertTrue(app.collectionViews["days.list"].waitForExistence(timeout: 7))
    XCTAssertTrue(app.staticTexts.matching(identifier: "days.date").firstMatch.exists)
    XCTAssertTrue(app.buttons.matching(identifier: "days.photo").firstMatch.exists)
  }

  func testEmptyAndInitialReceiptAreDistinct() {
    let app = open("empty")
    XCTAssertTrue(app.otherElements["days.startHere"].waitForExistence(timeout: 7))
    XCTAssertFalse(app.staticTexts["days.loading"].exists)
    app.terminate()
    let loading = open("loading-records")
    XCTAssertTrue(loading.staticTexts["days.loading"].waitForExistence(timeout: 7))
    XCTAssertFalse(loading.otherElements["days.startHere"].exists)
  }

  private func open(_ state: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/\(state)"]
    app.launch()
    return app
  }
}
