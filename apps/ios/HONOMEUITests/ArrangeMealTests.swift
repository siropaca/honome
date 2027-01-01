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
}
