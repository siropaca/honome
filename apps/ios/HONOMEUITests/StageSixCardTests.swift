import XCTest

@MainActor
final class StageSixCardTests: XCTestCase {
  override func setUp() { continueAfterFailure = false }

  func testMixedPhotoRatiosKeepTheTopOfTheReviewPhotoInPlace() {
    let app = open("detail-photos-many", arguments: ["-record-test-mixed-photo-ratios"])
    let second = app.buttons["record.photoThumb.1"]
    XCTAssertTrue(second.waitForExistence(timeout: 8))
    XCTAssertTrue(second.isHittable)
    let photo = app.buttons["days.review.photo"].firstMatch
    XCTAssertTrue(photo.exists)
    let before = photo.frame
    XCTAssertGreaterThan(before.width, 0)
    XCTAssertEqual(before.height, before.width * 3 / 4, accuracy: 1)

    second.tap()
    let portrait = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in
        abs(photo.frame.height - before.width * 4 / 3) <= 1
      }, object: photo)
    XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 5), .completed)
    XCTAssertEqual(photo.frame.minY, before.minY, accuracy: 1)
    XCTAssertEqual(photo.frame.width, before.width, accuracy: 1)
  }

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

  private func open(_ scene: String, arguments: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route-stage", "6", "-route", "/days/\(scene)"] + arguments
    app.launch()
    return app
  }
}
