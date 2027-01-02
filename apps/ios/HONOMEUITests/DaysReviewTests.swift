import XCTest

@MainActor
final class DaysReviewTests: XCTestCase {
  func testMealMemoOpensFromReviewAndReturnsAfterDiscard() {
    let app = open("detail-split-new-menu", arguments: ["-route-stage", "6"])
    let memo = app.buttons["days.review.mealMemo"]
    guard memo.waitForExistence(timeout: 30) else { return XCTFail("Meal memo entry is missing") }
    let original = memo.frame
    // The rest of the line does nothing: only the words open the memo.
    memo.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
      .withOffset(CGVector(dx: 60, dy: 0)).tap()
    XCTAssertFalse(app.textViews["days.memo.input"].waitForExistence(timeout: 2))
    memo.tap()
    let input = app.textViews["days.memo.input"]
    XCTAssertTrue(input.waitForExistence(timeout: 30))
    input.tap()
    input.typeText("memo fixture")
    app.buttons["record.dish.cancel"].tap()
    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 30))
    alert.buttons[String(localized: .dishDiscardYes)].firstMatch.tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 30))
    XCTAssertTrue(memo.exists)
    // The heading stays where it was when the screen over it closes.
    XCTAssertTrue(waitFor(timeout: 10) { abs(memo.frame.minY - original.minY) < 1 })
  }

  /// The end of the page is where a page that shrinks behind the keyboard would lose its place.
  func testLastDishStaysAfterItsCardCloses() {
    continueAfterFailure = false
    let app = open("detail")
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    let menus = app.descendants(matching: .any).matching(identifier: "days.review.more")
    guard let menu = menus.allElementsBoundByIndex.last else { return XCTFail("No dish") }
    var end = menu.frame.minY + 1
    while menu.frame.minY < end - 0.5 {
      end = menu.frame.minY
      review.swipeUp(velocity: .fast)
      Thread.sleep(forTimeInterval: 1)
    }
    let settled = menu.frame
    menu.tap()
    app.buttons["record.dish.edit"].firstMatch.tap()
    let input = app.textViews["record.dish.nameInput"]
    XCTAssertTrue(input.waitForExistence(timeout: 30))
    input.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 30))
    app.buttons["record.dish.cancel"].tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 30))
    Thread.sleep(forTimeInterval: 1)
    XCTAssertEqual(menu.frame.minY, settled.minY, accuracy: 1)
  }

  func testPlaceOpensFirstItemAndBackKeepsTheList() {
    let app = open("list")
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 30))
    place.tap()
    let photo = app.buttons.matching(identifier: "days.review.photo").firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 30))
    let scroll = app.scrollViews["days.review.scroll"]
    let edge = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.45))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 330, dy: 0)))
    XCTAssertTrue(place.waitForExistence(timeout: 30))
  }

  func testReturningFromReviewKeepsScrolledMealPosition() {
    let app = open("list")
    let list = app.collectionViews["days.list"]
    XCTAssertTrue(list.waitForExistence(timeout: 30))
    list.swipeUp(velocity: .slow)
    let meal = app.buttons.matching(identifier: "days.meal").allElementsBoundByIndex.first {
      $0.isHittable && $0.frame.minY > list.frame.minY + 100
    }
    guard let meal else { return XCTFail("No visible meal") }
    let original = meal.frame
    meal.tap()
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    let edge = review.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.45))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 300, dy: 0)))
    XCTAssertTrue(meal.waitForExistence(timeout: 30))
    XCTAssertEqual(meal.frame.minY, original.minY, accuracy: 2)
  }

  func testOpeningAtLaterPhotoShowsPinnedPlace() {
    let app = open("detail-from-photo")
    XCTAssertTrue(app.buttons["days.review.pinned"].waitForExistence(timeout: 30))
    var photo: XCUIElement?
    XCTAssertTrue(
      waitFor(timeout: 30) {
        photo = app.buttons.matching(identifier: "days.review.photo").allElementsBoundByIndex
          .first { $0.isHittable }
        return photo != nil
      })
    photo?.tap()
    XCTAssertTrue(app.buttons["record.viewer.close"].waitForExistence(timeout: 30))
  }

  /// The back button keeps its size at every text size. The place stands level with it, on the
  /// middle of the page, and never under it.
  func testPinnedPlaceStandsBesideTheBackButtonAtEveryTextSize() throws {
    try XCTSkipIf(TestDevice.isDuo, "the band of the iPhone Duo holds its back button")
    for size in ["XS", "S", "L", "XXXL"] {
      let app = open(
        "detail-pinned",
        arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size])
      let pinned = app.buttons["days.review.pinned"]
      XCTAssertTrue(pinned.waitForExistence(timeout: 30))
      let back = app.navigationBars.buttons.firstMatch
      XCTAssertTrue(back.waitForExistence(timeout: 30))
      XCTAssertTrue(
        waitFor(timeout: 10) {
          abs(pinned.frame.midY - back.frame.midY) < 2
            && pinned.frame.height >= back.frame.height - 1
            && pinned.frame.minX >= back.frame.maxX + 8
            && abs(pinned.frame.midX - app.frame.midX) < 1
        }, "\(size): the place is at \(pinned.frame), the button at \(back.frame)")
    }
  }

  /// The list knows neither the memo nor the shapes of the photos. The page must have read them
  /// before it opens, so that the tapped photo is never laid out in two places.
  func testRecordedPhotosDoNotMoveWhileThePageOpens() throws {
    try XCTSkipIf(TestDevice.isDuo, "the open Duo shows the page beside the list")
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "-record-test", UUID().uuidString, "-record-test-view-identity", "-record-test-long-meal",
      "-uiTestFreshWindow",
    ]
    app.launch()
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 30))
    let review = app.scrollViews["days.review.scroll"]
    for (index, x) in [70.0, 174].enumerated() {
      let photo = CGVector(dx: x - place.frame.minX, dy: place.frame.height + 40)
      place.coordinate(withNormalizedOffset: .zero).withOffset(photo).tap()
      XCTAssertTrue(review.waitForExistence(timeout: 30))
      Thread.sleep(forTimeInterval: 1)
      XCTAssertEqual(review.value as? String, "steady", "photo \(index + 1)")
      XCTAssertEqual(app.buttons["days.review.pinned"].isHittable, index > 0)
      app.navigationBars.buttons.firstMatch.tap()
      XCTAssertTrue(waitFor(timeout: 10) { !review.exists && place.isHittable })
    }
  }

  /// A swipe back that is given up leaves the page as it was, its back button included.
  func testBackButtonStaysAfterGivingUpTheSwipeBack() throws {
    try XCTSkipIf(TestDevice.isDuo, "the open Duo shows the page beside the list")
    continueAfterFailure = false
    let app = open("list")
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 30))
    let list = place.frame
    let review = app.scrollViews["days.review.scroll"]
    let back = app.navigationBars.buttons.firstMatch
    let origin = app.coordinate(withNormalizedOffset: .zero)
    for start in [2.0, 60] {
      place.tap()
      XCTAssertTrue(review.waitForExistence(timeout: 30))
      XCTAssertTrue(waitFor(timeout: 10) { back.exists && back.isHittable })
      let settled = back.frame
      let from = origin.withOffset(CGVector(dx: start, dy: 450))
      from.press(
        forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 90, dy: 0)),
        withVelocity: 200, thenHoldForDuration: 0.6)
      Thread.sleep(forTimeInterval: 1)
      XCTAssertTrue(review.exists, "the page closed from \(start)")
      XCTAssertTrue(back.exists && back.isHittable, "no back button from \(start)")
      XCTAssertEqual(back.frame, settled)
      back.tap()
      XCTAssertTrue(waitFor(timeout: 10) { !review.exists && place.isHittable })
      XCTAssertEqual(place.frame.minY, list.minY, accuracy: 1)
    }
  }

  func testPhotoReturnsAfterCompletedAndCancelledSwipeBack() throws {
    try XCTSkipIf(TestDevice.isDuo, "the open Duo shows the page beside the list")
    continueAfterFailure = false
    let app = open("list")
    let photo = app.buttons.matching(identifier: "days.photo").firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 30))
    let review = app.scrollViews["days.review.scroll"]
    let back = app.navigationBars.buttons.firstMatch
    let original = photo.screenshot().pngRepresentation
    photo.tap()
    XCTAssertTrue(review.waitForExistence(timeout: 10))
    let origin = app.coordinate(withNormalizedOffset: .zero)
    let from = origin.withOffset(CGVector(dx: 2, dy: 450))
    from.press(
      forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 90, dy: 0)),
      withVelocity: 200, thenHoldForDuration: 0.6)
    XCTAssertTrue(review.exists && back.isHittable)
    Thread.sleep(forTimeInterval: 1)
    back.tap()
    XCTAssertTrue(review.waitForNonExistence(timeout: 10))
    XCTAssertEqual(photo.screenshot().pngRepresentation, original)

    photo.tap()
    XCTAssertTrue(review.waitForExistence(timeout: 10))
    from.press(
      forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 330, dy: 0)),
      withVelocity: 400, thenHoldForDuration: 0.6)
    XCTAssertFalse(review.exists)
    XCTAssertTrue(photo.isHittable)
    XCTAssertEqual(photo.screenshot().pngRepresentation, original)
    Thread.sleep(forTimeInterval: 1)
    XCTAssertEqual(photo.screenshot().pngRepresentation, original)
  }

  /// The photos take a tap, and leave every drag to the page. The swipe back may start anywhere,
  /// and need not be level, whether the page grew out of a photo or not.
  func testSwipeBackStartsOnThePhotoAndNeedNotBeLevel() throws {
    try XCTSkipIf(TestDevice.isDuo, "the open Duo shows the page beside the list")
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "-record-test", UUID().uuidString, "-record-test-view-identity", "-record-test-long-meal",
      "-uiTestFreshWindow",
    ]
    app.launch()
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 30))
    let review = app.scrollViews["days.review.scroll"]
    let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 420))
    for grown in [true, false] {
      for rise in [0.0, 100, -100] {
        if grown {
          let photo = CGVector(dx: 70 - place.frame.minX, dy: place.frame.height + 40)
          place.coordinate(withNormalizedOffset: .zero).withOffset(photo).tap()
        } else {
          place.tap()
        }
        XCTAssertTrue(review.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 1)
        func swipe() -> Bool {
          start.press(
            forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 300, dy: rise)),
            withVelocity: 400, thenHoldForDuration: 0)
          return waitFor(timeout: 4) { !review.exists && place.isHittable }
        }
        // UIKit now and then takes the same synthesized drag for one given up, on any page.
        XCTAssertTrue(swipe() || swipe(), "\(grown) \(rise)")
        XCTAssertFalse(app.buttons["record.viewer.close"].exists)
      }
    }
  }

  /// The words of the feeling take the tap, not the whole line.
  func testOnlyTheWordsOfMemoAndFeelingTakeTheTap() {
    let app = open("detail")
    let feeling = app.buttons.matching(identifier: "record.dish.feeling").firstMatch
    let review = app.scrollViews["days.review.scroll"]
    review.swipeUp(velocity: .slow)
    XCTAssertTrue(waitFor(timeout: 10) { feeling.exists && feeling.isHittable })
    XCTAssertLessThan(feeling.frame.maxX, review.frame.midX)
    let start = app.coordinate(withNormalizedOffset: .zero)
    start.withOffset(CGVector(dx: feeling.frame.maxX + 40, dy: feeling.frame.minY + 12)).tap()
    let stamp = app.buttons["record.feeling.love"]
    XCTAssertFalse(stamp.waitForExistence(timeout: 2))
    XCTAssertFalse(app.buttons["record.viewer.close"].exists)
    feeling.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
    XCTAssertTrue(stamp.waitForExistence(timeout: 10))
  }

  func testTappingDaysAgainReturnsFromReview() {
    let app = open("detail")
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 30))
    let tab = HONOMEApp.tabNames[0]
    XCTAssertTrue(app.waitForTab(tab))
    app.tabButton(tab).tap()
    XCTAssertTrue(app.collectionViews["days.list"].waitForExistence(timeout: 30))
    XCTAssertFalse(review.isHittable)
  }

  private func open(_ state: String, arguments: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/\(state)"] + arguments
    app.launch()
    return app
  }
}
