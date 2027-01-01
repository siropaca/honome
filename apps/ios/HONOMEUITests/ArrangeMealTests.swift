import XCTest

@MainActor
final class ArrangeMealTests: XCTestCase {
  func testOpeningShowsTheSelectedPhotoAboveThePanel() throws {
    try XCTSkipIf(TestDevice.isDuo, "The grid uses a different column count on the inner display.")
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/arrange-many", "-route-stage", "6"]
    app.launch()
    let action = app.buttons["arrange.action.split"]
    XCTAssertTrue(action.waitForExistence(timeout: 30))
    let photo = app.buttons["arrange.photo.6"]
    XCTAssertTrue(
      waitFor(timeout: 12) {
        photo.isHittable && abs(photo.frame.minX - 20) < 2
          && photo.frame.maxY < action.frame.minY
      }, "Photo \(photo.frame), panel action \(action.frame)")
  }

  func testEveryActionAsksBeforeItIsDone() {
    continueAfterFailure = false
    let actions = [
      "/days/arrange-two": [
        "arrange.action.split", "arrange.action.before", "arrange.action.after",
        "arrange.action.pair",
      ],
      "/days/arrange-apart": ["arrange.action.apart"],
    ]
    for (route, ids) in actions {
      let app = XCUIApplication()
      app.launchArguments = ["-route", route, "-route-stage", "6"]
      app.launch()
      for id in ids {
        let action = app.buttons[id].firstMatch
        XCTAssertTrue(waitFor(timeout: 30) { action.exists && action.isHittable }, id)
        action.tap()
        let no = app.buttons["arrange.confirm.no"].firstMatch
        XCTAssertTrue(no.waitForExistence(timeout: 8), id)
        XCTAssertEqual(app.alerts.count, 1, id)
        no.tap()
        XCTAssertTrue(no.waitForNonExistence(timeout: 8), id)
        XCTAssertTrue(app.buttons["arrange.close"].exists, id)
      }
    }
  }

  /// Choosing between two places is the answer itself, so nothing else asks.
  func testMergingMealsOfTwoPlacesAsksOnlyForThePlace() {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/arrange", "-route-stage", "6"]
    app.launch()
    let action = app.buttons["arrange.merge.before"].firstMatch
    XCTAssertTrue(waitFor(timeout: 30) { action.exists && action.isHittable })
    action.tap()
    let places = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "arrange.place."))
    XCTAssertTrue(waitFor(timeout: 8) { places.count == 2 })
    XCTAssertEqual(app.alerts.count, 0)
  }
}
