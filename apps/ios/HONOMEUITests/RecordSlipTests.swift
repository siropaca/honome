import XCTest

@MainActor
final class RecordSlipTests: XCTestCase {
  func testDaysSlipsFillTheirSlotsBeforeAndAfterHorizontalScroll() throws {
    if TestDevice.isDuo {
      XCUIDevice.shared.orientation = .portrait
      try Hinge.setAngle(Hinge.closed)
    }
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/days-list-slip", "-route-stage", "7"]
    app.launch()

    let tray = app.collectionViews.matching(identifier: "days.tray").element(boundBy: 1)
    XCTAssertTrue(tray.waitForExistence(timeout: 20))
    let prints = tray.buttons.matching(identifier: "days.photo")
    let reference = prints.element(boundBy: 1)
    let third = prints.element(boundBy: 2)
    XCTAssertTrue(third.waitForExistence(timeout: 8))
    let outerWidth = app.windows.firstMatch.frame.width
    let slotWidth = third.frame.width
    let expected = try slipEdgeTone(reference)
    XCTAssertLessThanOrEqual(try slipEdgeTone(third), expected + 6)

    let start = tray.coordinate(withNormalizedOffset: CGVector(dx: 0.77, dy: 0.5))
    let end = start.withOffset(CGVector(dx: -third.frame.width * 0.62, dy: 0))
    start.press(forDuration: 0, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    let visible = prints.allElementsBoundByIndex.filter { tray.frame.contains($0.frame) }
    let fourth = try XCTUnwrap(visible.max { $0.frame.minX < $1.frame.minX })
    XCTAssertLessThanOrEqual(try slipEdgeTone(fourth), expected + 6)

    if TestDevice.isDuo {
      try Hinge.setAngle(Hinge.open)
      let window = app.windows.firstMatch
      XCTAssertTrue(waitFor { window.frame.width > window.frame.height })
      XCTAssertTrue(waitFor { third.isHittable })
      XCTAssertLessThanOrEqual(try slipEdgeTone(third), try slipEdgeTone(reference) + 6)
      try Hinge.setAngle(Hinge.closed)
      XCTAssertTrue(waitFor { abs(window.frame.width - outerWidth) < 2 })
      XCTAssertTrue(waitFor { third.isHittable })
      // XCTest can keep the inactive inner display as the screenshot source after closing.
      XCTAssertEqual(third.frame.width, slotWidth, accuracy: 1)
    }
  }

  /// Reads the bottom rule, where an undersized slip leaves only the button's blank surface.
  private func slipEdgeTone(_ slip: XCUIElement) throws -> Int {
    let image = try XCTUnwrap(slip.screenshot().image.cgImage)
    let rows = 12
    let strip = try XCTUnwrap(
      image.cropping(
        to: CGRect(x: image.width / 4, y: image.height - rows, width: image.width / 2, height: rows)
      ))
    var pixels = [UInt8](repeating: 0, count: rows)
    try pixels.withUnsafeMutableBytes { buffer in
      let context = try XCTUnwrap(
        CGContext(
          data: buffer.baseAddress, width: 1, height: rows, bitsPerComponent: 8, bytesPerRow: 1,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
      context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: rows))
    }
    return Int(try XCTUnwrap(pixels.min()))
  }

  func testWrittenNamesInSheetAndReviewAndRequiredWhenEditing() {
    let app = launch()
    tap("record.meal.open", in: app)
    let sheetSlips = app.buttons.matching(identifier: "record.meal.slip")
    XCTAssertTrue(waitFor(timeout: 8) { sheetSlips.count == 2 })
    XCTAssertFalse(app.staticTexts["record.dish.name"].exists)
    XCTAssertFalse(app.buttons["record.dish.openName"].exists)

    tap("record.meal.title", in: app)
    let reviewSlips = app.buttons.matching(identifier: "days.review.slip")
    XCTAssertTrue(waitFor(timeout: 8) { reviewSlips.count == 2 })
    XCTAssertFalse(app.staticTexts["days.review.name"].exists)
    tap("days.review.more", in: app)
    tap("record.dish.edit", in: app)
    XCTAssertFalse(app.buttons["record.dish.zoom"].exists)

    let field = app.textViews["record.dish.nameInput"]
    XCTAssertTrue(field.waitForExistence(timeout: 8))
    let initial = fixtureName(in: field)
    field.tap()
    let delete = app.keyboards.firstMatch.keys["delete"]
    XCTAssertTrue(delete.waitForExistence(timeout: 8))
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).doubleTap()
    for _ in initial where (field.value as? String)?.isEmpty == false {
      delete.tap()
    }
    XCTAssertEqual(field.value as? String ?? "", "")
    let done = app.buttons["record.dish.done"]
    XCTAssertTrue(waitFor(timeout: 8) { done.exists && !done.isEnabled })
    field.typeText(" ")
    XCTAssertFalse(done.isEnabled)
    field.typeText(String(localized: .dishUnnamed))
    XCTAssertFalse(done.isEnabled)
    field.typeText("A")
    XCTAssertTrue(waitFor(timeout: 8) { done.isEnabled })
  }

  /// The list looked names up in the latest meal only, so an older meal lost them.
  func testAnEarlierMealKeepsItsNamesOnTheList() {
    let app = launch(extra: ["-record-test-slip-earlier"])
    let trays = app.collectionViews.matching(identifier: "days.tray")
    XCTAssertTrue(waitFor(timeout: 8) { trays.count == 2 })
    let slips = trays.element(boundBy: 1).buttons.matching(identifier: "days.photo")
    XCTAssertTrue(
      waitFor(timeout: 8) {
        slips.allElementsBoundByIndex.map { $0.value as? String } == ["Soup", "Tea"]
      })
    let screen = XCTAttachment(screenshot: app.screenshot())
    screen.lifetime = .keepAlways
    add(screen)
  }

  func testUnlinkedCameraItemStillShowsWaitingSurface() {
    let app = launch(extra: ["-record-test-slip-missing-link"])
    tap("record.meal.open", in: app)
    XCTAssertTrue(app.buttons["record.meal.slip"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["record.meal.photo"].exists)
    tap("record.meal.title", in: app)
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["days.review.waitingPhoto"].waitForExistence(timeout: 8))
  }

  func testWrittenDishAndMealRemovalCopy() {
    let app = launch()
    tap("days.meal", in: app)
    tap("days.review.more", in: app)
    tap("record.meal.remove", in: app)
    let alert = app.alerts.firstMatch
    XCTAssertTrue(
      alert.staticTexts[String(localized: .mealRemoveNoteNoPhoto)].waitForExistence(timeout: 8))
    tap("record.removeItem.cancel", in: app)

    tap("days.review.mealMore", in: app)
    tapMealMenuRow("record.removeMeal.open", in: app)
    XCTAssertTrue(app.buttons["record.removeMeal.confirm"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts[String(localized: .mealRemoveMealNote)].exists)
    XCTAssertFalse(app.staticTexts[String(localized: .mealRemoveMealInRoll)].exists)
  }

  func testWrittenGroupExplainsBothOriginalsAndOffersSeparation() {
    let app = launch(extra: ["-record-test-slip-grouped"])
    tap("days.meal", in: app)
    tap("days.review.more", in: app)
    tap("record.meal.remove", in: app)
    let alert = app.alerts.firstMatch
    let prefix =
      String(localized: .mealRemoveJoinedBefore) + "2"
      + String(localized: .mealRemoveJoinedAfter)
    let detail = alert.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
      .firstMatch
    XCTAssertTrue(detail.waitForExistence(timeout: 8))
    tap("record.removeItem.cancel", in: app)

    tap("days.review.mealMore", in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    tap("arrange.photo.0", in: app)
    let apart = app.buttons["arrange.action.apart"]
    XCTAssertTrue(apart.waitForExistence(timeout: 8))
    XCTAssertTrue(apart.label.contains("Soup"))
    XCTAssertTrue(apart.label.contains("Tea"))
  }

  private func launch(extra: [String] = []) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments =
      ["-record-test", UUID().uuidString, "-record-test-slip", "-uiTestFreshWindow"] + extra
    app.launch()
    XCTAssertTrue(app.waitForTab(HONOMEApp.tabNames[0]))
    let days = app.tabButton(HONOMEApp.tabNames[0])
    if !days.isSelected { days.tap() }
    return app
  }

  private func fixtureName(in field: XCUIElement) -> String {
    let name = field.value as? String ?? ""
    XCTAssertTrue(["Soup", "Tea"].contains(name))
    return name
  }

  private func tap(_ identifier: String, in app: XCUIApplication) {
    let control = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    XCTAssertTrue(
      waitFor(timeout: 12) { control.exists && control.isHittable && control.isEnabled })
    control.tap()
  }
}
