import XCTest

@MainActor
final class ArrangeMealTests: XCTestCase {
  func testOpeningShowsTheSelectedPhotoAboveThePanel() throws {
    try XCTSkipIf(TestDevice.isDuo, "The grid uses a different column count on the inner display.")
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/arrange-many", "-route-stage", "6"]
    app.launch()
    let fold = app.buttons["arrange.fold"]
    XCTAssertTrue(fold.waitForExistence(timeout: 30))
    let photo = app.buttons["arrange.photo.6"]
    XCTAssertTrue(
      waitFor(timeout: 12) {
        photo.isHittable && abs(photo.frame.minX - 20) < 2
          && photo.frame.maxY < fold.frame.minY
      }, "Photo \(photo.frame), panel control \(fold.frame)")
  }

  func testFoldedPanelOpensAtTheRequestedPhoto() throws {
    try XCTSkipIf(TestDevice.isDuo, "The Duo lying open uses the right page for the panel.")
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/arrange-folded", "-route-stage", "6"]
    app.launch()
    let unfold = app.buttons["arrange.unfold"]
    let close = app.buttons["arrange.close"]
    XCTAssertTrue(unfold.waitForExistence(timeout: 30))
    let photo = app.buttons["arrange.photo.6"]
    XCTAssertTrue(
      waitFor(timeout: 12) {
        photo.isHittable && abs(photo.frame.minX - 20) < 2
          && abs(photo.frame.minY - close.frame.maxY - 20) < 8
      }, "Photo \(photo.frame), close control \(close.frame)")
  }
}
