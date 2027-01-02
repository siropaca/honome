import XCTest

@MainActor
final class RecordWriteScreenTests: XCTestCase {
  func testWriteFromStripAndSave() {
    let app = launch()
    let name = openWriter(in: app)
    name.typeText("Toast")
    let save = app.buttons["write.save"]
    XCTAssertTrue(waitFor { save.isEnabled })
    save.tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 10))
    let strip = app.buttons["record.meal.open"]
    XCTAssertTrue(
      waitFor(timeout: 10) {
        strip.exists && strip.label.contains(String(localized: .stripKept))
      })
  }

  func testCloseAndDiscardWriting() {
    let app = launch()
    let name = openWriter(in: app)
    name.typeText("Soup")
    app.buttons["write.close"].tap()
    let discard = app.alerts.buttons.matching(identifier: "record.words.discard").firstMatch
    XCTAssertTrue(discard.waitForExistence(timeout: 6))
    discard.tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 8))
    XCTAssertNotEqual(openWriter(in: app).value as? String, "Soup")
    XCTAssertFalse(app.buttons["write.save"].isEnabled)
    app.buttons["write.close"].tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.alerts.firstMatch.exists)
  }

  func testCloseAndCopyCanLeaveTheDraftWhenStorageIsFull() {
    continueAfterFailure = false
    for action in ["record.words.close", "record.words.copyAndClose"] {
      let app = launch(extra: ["-record-test-write-full"])
      let name = openWriter(in: app)
      name.typeText("Toast")
      tap(app.buttons["write.save"])
      tap(app.alerts.buttons[action].firstMatch)

      let failure = app.alerts.firstMatch
      XCTAssertTrue(
        waitFor { failure.exists && failure.label == String(localized: .dishDiscardFailed) })
      tap(failure.buttons["record.words.keepDraft"].firstMatch)
      XCTAssertTrue(name.waitForNonExistence(timeout: 8))
      XCTAssertTrue(waitFor { app.buttons["record.add"].isHittable && !failure.exists })
      XCTAssertEqual(openWriter(in: app).value as? String, "Toast")
      app.terminate()
    }
  }

  func testClosingAnEmptyDraftWithFullStorageDoesNotShowAnAlert() {
    continueAfterFailure = false
    let app = launch(extra: ["-record-test-write-full"])
    let name = openWriter(in: app)
    tap(app.buttons["write.close"])
    XCTAssertTrue(name.waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.alerts.firstMatch.exists)
    _ = openWriter(in: app)
    XCTAssertFalse(app.buttons["write.save"].isEnabled)
  }

  func testUnreadableDraftOpensAnEmptyWriterWithOneNotice() {
    continueAfterFailure = false
    let app = launch(extra: ["-record-test-unreadable-write-draft"])
    permitSystemQuestion()
    let notice = app.alerts.firstMatch
    XCTAssertTrue(notice.waitForExistence(timeout: 12))
    XCTAssertEqual(notice.label, String(localized: .dishDraftUnreadable))
    tap(notice.buttons.firstMatch)
    let name = app.textViews["write.name"]
    XCTAssertTrue(waitFor { name.exists && name.isHittable })
    XCTAssertFalse(app.buttons["write.save"].isEnabled)
    tap(app.buttons["write.close"])
    XCTAssertTrue(name.waitForNonExistence(timeout: 8))
    _ = openWriter(in: app)
    XCTAssertFalse(app.alerts.firstMatch.exists)
  }

  func testWritingResumesAfterTermination() {
    let app = launch()
    let name = openWriter(in: app)
    name.typeText("Pudding")
    let checkpoint = app.staticTexts["tests.write.nameCheckpointed:7"]
    XCTAssertTrue(waitFor(timeout: 12) { name.value as? String == "Pudding" && checkpoint.exists })
    app.terminate()
    app.launch()
    XCTAssertTrue(name.waitForExistence(timeout: 15))
    XCTAssertEqual(name.value as? String, "Pudding")
    XCTAssertTrue(app.buttons["write.save"].isEnabled)
  }

  func testAddsToYesterdaysMealWithoutChangingTheBand() {
    let app = launchAddition(extra: ["-record-test-write-yesterday"])
    let band = app.buttons["record.meal.open"]
    XCTAssertTrue(band.waitForExistence(timeout: 15))
    let original = bandTime(band)
    let yesterday = app.collectionViews.matching(identifier: "days.tray").element(boundBy: 1)
    tap(yesterday.buttons["days.photo"].firstMatch)
    let date = app.staticTexts["days.review.date"]
    XCTAssertTrue(date.waitForExistence(timeout: 8))
    XCTAssertTrue(date.label.contains(String(localized: .mealYesterday)))
    openMealAdd(in: app, current: false)
    saveAddition("Custard", in: app)
    XCTAssertEqual(bandTime(band), original)
  }

  func testAddsFromThePreviousMealSheetAndOpensItsReview() {
    let app = launchAddition(extra: ["-record-test-earlier-meal"])
    let band = app.buttons["record.meal.open"]
    XCTAssertTrue(band.waitForExistence(timeout: 15))
    let original = bandTime(band)
    tap(band)
    tap(app.buttons["record.meal.add"])
    XCTAssertFalse(app.buttons["record.shoot"].exists)
    saveAddition("Pickles", in: app)
    XCTAssertFalse(app.buttons["record.meal.title"].exists)
    XCTAssertEqual(bandTime(band), original)
  }

  func testAddsToTheOpenCurrentMealAndKeepsItCurrent() {
    let app = launchAddition()
    let band = app.buttons["record.meal.open"]
    XCTAssertTrue(band.waitForExistence(timeout: 15))
    tap(app.buttons["days.photo"].firstMatch)
    openMealAdd(in: app, current: true)
    saveAddition("Dumplings", in: app)
    XCTAssertTrue(band.label.contains(String(localized: .mealNow)))
    tap(band)
    XCTAssertTrue(app.buttons["record.meal.slip"].firstMatch.waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["record.meal.photo"].firstMatch.exists)
  }

  /// The place and sync status can settle while the same meal remains on the strip.
  private func bandTime(_ band: XCUIElement) -> [String] {
    Array(band.label.components(separatedBy: RecordWords.separator).prefix(2))
  }

  private func launchAddition(extra: [String] = []) -> XCUIApplication {
    continueAfterFailure = false
    return launch(
      extra: [
        "-record-test-view-identity", "-record-test-long-meal",
        "-uiTestKeepToast",
      ] + extra)
  }

  private func openMealAdd(in app: XCUIApplication, current: Bool) {
    tap(app.buttons["days.review.mealMore"])
    tapMealMenuRow("record.meal.add", in: app)
    XCTAssertTrue(waitFor { mealMenuRow("record.write", in: app)?.isHittable == true })
    XCTAssertEqual(mealMenuRow("record.shoot", in: app)?.isHittable == true, current)
  }

  private func saveAddition(_ words: String, in app: XCUIApplication) {
    tapMealMenuRow("record.write", in: app)
    let name = app.textViews["write.name"]
    XCTAssertTrue(name.waitForExistence(timeout: 10))
    name.typeText(words)
    let save = app.buttons["write.save"]
    XCTAssertTrue(waitFor { save.isEnabled })
    tap(save)
    XCTAssertTrue(name.waitForNonExistence(timeout: 10))
    let review = app.scrollViews["days.review.scroll"]
    let slip = review.buttons["days.review.slip"].firstMatch
    let band = app.buttons["record.meal.open"]
    XCTAssertTrue(
      waitFor(timeout: 12) {
        slip.exists && slip.frame.intersects(review.frame) && slip.frame.maxY <= band.frame.minY
      })
    let toast = app.descendants(matching: .any)["account.toast"].firstMatch
    XCTAssertTrue(toast.waitForExistence(timeout: 8))
    let message = "1" + String(localized: .writeAdded)
    XCTAssertTrue(toast.staticTexts[message].exists || toast.label.contains(message))
  }

  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(waitFor(timeout: 12) { element.exists && element.isHittable })
    element.tap()
  }

  private func launch(extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-record-test", UUID().uuidString, "-uiTestFreshWindow"] + extra
    app.launch()
    return app
  }

  private func openWriter(in app: XCUIApplication) -> XCUIElement {
    let add = app.buttons["record.add"]
    XCTAssertTrue(waitFor(timeout: 12) { add.exists && add.isHittable })
    add.tap()
    let write = app.buttons["record.write"]
    XCTAssertTrue(write.waitForExistence(timeout: 8))
    write.tap()
    permitSystemQuestion()
    let name = app.textViews["write.name"]
    XCTAssertTrue(name.waitForExistence(timeout: 10))
    XCTAssertTrue(waitFor { name.isHittable })
    return name
  }
}
