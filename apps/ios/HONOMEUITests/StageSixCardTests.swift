import XCTest

@MainActor
final class StageSixCardTests: XCTestCase {
  override func setUp() { continueAfterFailure = false }

  func testSecondPhotoAndOverflowOpenInDetail() {
    let app = open("detail-photos-many")
    let second = app.buttons["record.photoThumb.1"]
    XCTAssertTrue(second.waitForExistence(timeout: 8))
    second.tap()
    XCTAssertTrue(app.buttons["record.photoThumb.selected.1"].exists)
    let more = app.buttons["record.photoThumb.more"]
    XCTAssertTrue(more.exists)
    more.tap()
    let close = app.buttons["record.viewer.close"]
    XCTAssertTrue(close.waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["record.viewer.photoThumb.selected.3"].exists)
    app.buttons["record.viewer.photoThumb.2"].tap()
    XCTAssertTrue(app.buttons["record.viewer.photoThumb.selected.2"].exists)
    close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.buttons["record.photoThumb.selected.2"].exists)

    let review = app.scrollViews["days.review.scroll"]
    let start = review.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.36))
    start.press(
      forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 300, dy: 50)),
      withVelocity: 400, thenHoldForDuration: 0)
    XCTAssertTrue(review.waitForNonExistence(timeout: 8))
    XCTAssertFalse(close.exists)
  }

  func testEditCardHidesThumbnailsWhileWriting() {
    let app = open("dish-edit-photos")
    let second = app.buttons["record.dish.photoThumb.1"]
    XCTAssertTrue(second.waitForExistence(timeout: 8))
    let done = app.buttons["record.dish.done"]
    XCTAssertTrue(done.isHittable)
    second.tap()
    XCTAssertTrue(app.buttons["record.dish.photoThumb.selected.1"].exists)
    let name = app.textViews["record.dish.nameInput"]
    name.tap()
    XCTAssertTrue(app.buttons["record.dish.photoThumb.selected.1"].waitForNonExistence(timeout: 5))
    done.tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 5))
  }

  func testMealMemoCheckSavesAChange() {
    let app = open("memo-edit")
    let done = app.buttons["record.dish.done"]
    XCTAssertTrue(done.waitForExistence(timeout: 8))
    XCTAssertEqual(done.frame.width, 44, accuracy: 1)
    let input = app.textViews["days.memo.input"]
    XCTAssertTrue(input.exists)
    input.typeText("memo fixture")  // check-literals: allow test input
    done.tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 8))
    let memo = app.staticTexts["days.review.mealMemo"]
    XCTAssertTrue(memo.exists)
    XCTAssertTrue(memo.label.contains("memo fixture"))
  }

  private func open(_ scene: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route-stage", "6", "-route", "/days/\(scene)"]
    app.launch()
    return app
  }
}
