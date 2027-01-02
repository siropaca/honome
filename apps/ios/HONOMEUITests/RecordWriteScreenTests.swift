import UIKit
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

  func testSavingCommitsMarkedName() {
    continueAfterFailure = false
    let app = launchLiveWriter()
    let name = app.textViews["write.name"]
    let save = app.buttons["write.save"]
    XCTAssertFalse(save.isEnabled)
    app.buttons["write.test.mark"].tap()
    XCTAssertTrue(waitFor { name.value as? String == "やきいも" && save.isEnabled })
    save.tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 10))
    let meal = app.buttons["record.meal.open"]
    XCTAssertTrue(meal.waitForExistence(timeout: 10))
    meal.tap()
    let slip = app.buttons["record.meal.slip"].firstMatch
    XCTAssertTrue(waitFor { slip.exists && slip.label.filter { !$0.isWhitespace } == "やきいも" })
  }

  func testGoingToBackgroundCheckpointsMarkedName() {
    continueAfterFailure = false
    let app = launchLiveWriter()
    let name = app.textViews["write.name"]
    app.buttons["write.test.mark"].tap()
    XCTAssertTrue(waitFor { name.value as? String == "やきいも" })
    // Launch arguments arrive decomposed, so the name has no voiced kana to change its length.
    let checkpoint = app.staticTexts["tests.write.nameCheckpointed:12"]
    XCTAssertFalse(checkpoint.exists)
    sendToBackground(app)
    app.activate()
    XCTAssertTrue(checkpoint.waitForExistence(timeout: 12))
    app.terminate()
    app.launch()
    XCTAssertTrue(name.waitForExistence(timeout: 15))
    XCTAssertEqual(name.value as? String, "やきいも")
  }

  func testClosingChecksForAnUncommittedName() {
    continueAfterFailure = false
    let app = launchLiveWriter()
    let name = app.textViews["write.name"]
    tap(app.buttons["write.test.mark"])
    XCTAssertTrue(waitFor { name.value as? String == "やきいも" })
    tap(app.buttons["write.close"])
    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 8))
    XCTAssertEqual(alert.label, String(localized: .writeDiscardAsk))
    tap(alert.buttons[String(localized: .writeDiscardNo)].firstMatch)
    XCTAssertTrue(waitFor { name.value as? String == "やきいも" })
    XCTAssertTrue(app.buttons["write.save"].isEnabled)
  }

  func testChoosingAPlaceKeepsTheNameBeingConverted() {
    continueAfterFailure = false
    let app = launchLiveWriter()
    let name = app.textViews["write.name"]
    tap(app.buttons["write.test.mark"])
    XCTAssertTrue(waitFor { name.value as? String == "やきいも" })
    tap(app.buttons["write.place"])
    let choice = app.buttons["record.place.home"]
    tap(choice)
    XCTAssertTrue(choice.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts[String(localized: .placeHome)].exists)
    XCTAssertTrue(waitFor { name.value as? String == "やきいも" && name.isHittable })
    XCTAssertTrue(app.buttons["write.save"].isEnabled)
  }

  func testChangingAndClosingTheLargePhotoCommitsEachDishName() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "-route-stage", "8", "-route", "/pick/large-writing", "-write-test-input",
      "-write-test-mark", "やきいも", "-write-test-extend", "おかゆ",
    ]
    app.launch()
    let name = app.textViews["pick.viewer.name"]
    XCTAssertTrue(waitFor(timeout: 15) { name.exists && app.keyboards.firstMatch.exists })
    XCTAssertTrue(app.textViews.matching(identifier: "pick.name").firstMatch.exists)

    tap(app.buttons["write.test.mark"])
    XCTAssertTrue(waitFor { name.value as? String == "やきいも" })
    tap(app.buttons["pick.viewer.next"])
    XCTAssertTrue(waitFor { name.exists && name.value as? String != "やきいも" })

    tap(app.buttons["write.test.extend"])
    XCTAssertTrue(waitFor { name.value as? String == "おかゆ" })
    tap(app.buttons["pick.viewer.close"])
    XCTAssertTrue(name.waitForNonExistence(timeout: 8))

    let rows = app.textViews.matching(identifier: "pick.name")
    for words in ["やきいも", "おかゆ"] {
      let matches = rows.matching(NSPredicate(format: "value == %@", words))
      XCTAssertTrue(waitFor { matches.count == 1 })
    }
  }

  func testFieldRegistrationUsesBothSurfaceAndDish() {
    let fields = RecordNameFields()
    let first = UUID()
    let pageKey = RecordNameFields.Key(.pickPage, first)
    let viewerKey = RecordNameFields.Key(.pickViewer, first)
    let nextKey = RecordNameFields.Key(.pickViewer, UUID())
    let page = UITextView()
    let viewer = UITextView()
    let next = UITextView()
    var committed: [RecordNameFields.Key] = []
    fields.register(page, for: pageKey) { committed.append(pageKey) }
    fields.register(viewer, for: viewerKey) { committed.append(viewerKey) }
    fields.register(next, for: nextKey) { committed.append(nextKey) }

    withExtendedLifetime((page, viewer, next)) {
      fields.commit(viewerKey)
      fields.commit(nextKey)
      fields.commit(pageKey)
      XCTAssertEqual(committed, [viewerKey, nextKey, pageKey])
    }

    let replacement = UITextView()
    fields.register(replacement, for: viewerKey) { committed.append(viewerKey) }
    fields.unregister(viewer, for: viewerKey)
    fields.commit(viewerKey)
    XCTAssertEqual(committed, [viewerKey, nextKey, pageKey, viewerKey])
    fields.unregister(replacement, for: viewerKey)
    fields.commit(viewerKey)
    XCTAssertEqual(committed.count, 4)
  }

  func testLandingUsesOrderedDishesAndTheRightDestination() {
    let meal = UUID()
    let first = RecordLanding.Print(
      itemID: UUID(), origin: CGRect(x: 10, y: 20, width: 30, height: 30))
    let second = RecordLanding.Print(
      itemID: UUID(), origin: CGRect(x: 10, y: 60, width: 30, height: 30))
    let third = RecordLanding.Print(itemID: UUID(), origin: .zero)
    let prints = [first, second, third]
    let band = RecordLanding(
      prints: prints, mealCount: 2, destination: .band(mealID: meal, placeChanged: true))
    XCTAssertEqual(
      band.bandPrints(mealID: meal, itemIDs: [third.itemID, first.itemID]), [first, third])
    XCTAssertTrue(band.bandPrints(mealID: UUID(), itemIDs: Set(prints.map(\.itemID))).isEmpty)
    XCTAssertTrue(band.bandPrints(mealID: meal, itemIDs: [UUID()]).isEmpty)
    XCTAssertEqual(band.notice.text, RecordWords.kept(meals: 2))

    let review = RecordLanding(
      prints: prints, mealCount: 1, destination: .meal(mealID: meal, firstItemID: second.itemID))
    XCTAssertEqual(review.destination, .meal(mealID: meal, firstItemID: second.itemID))
    XCTAssertEqual(review.notice.text, RecordWords.count(3, .writeAdded))
    XCTAssertTrue(review.bandPrints(mealID: meal, itemIDs: [first.itemID]).isEmpty)

    let source = RecordLanding(prints: [first], mealCount: 1, destination: .source)
    XCTAssertEqual(source.notice.message, .stripKept)
    XCTAssertTrue(source.bandPrints(mealID: meal, itemIDs: [first.itemID]).isEmpty)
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

  func testAddsToYesterdaysMealWithoutChangingTheBand() throws {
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
    assertPageEndsAtItsLastDish(in: app)

    let back =
      TestDevice.isDuo
      ? app.buttons["days.review.back"] : app.navigationBars.buttons["BackButton"]
    tap(back.firstMatch)
    XCTAssertTrue(waitFor(timeout: 12) { yesterday.isHittable })
    for _ in 0..<4 { yesterday.swipeLeft(velocity: .fast) }
    let prints = yesterday.buttons.matching(identifier: "days.photo").allElementsBoundByIndex
    tap(try XCTUnwrap(prints.max { $0.frame.maxX < $1.frame.maxX }))
    XCTAssertTrue(date.waitForExistence(timeout: 8))
    assertPageEndsAtItsLastDish(in: app)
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

  func testCurrentMealSheetOffersWritingAndTheCamera() {
    let app = launchAddition()
    let band = app.buttons["record.meal.open"]
    XCTAssertTrue(band.waitForExistence(timeout: 15))
    tap(band)
    tap(app.buttons["record.meal.add"])
    XCTAssertTrue(waitFor { mealMenuRow("record.shoot", in: app)?.isHittable == true })
    saveAddition("Dumplings", in: app)
    XCTAssertFalse(app.buttons["record.meal.title"].exists)
    XCTAssertTrue(band.label.contains(String(localized: .mealNow)))

    tap(band)
    tap(app.buttons["record.meal.add"])
    tapMealMenuRow("record.shoot", in: app)
    XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 12))
    tap(app.buttons["camera.close"])
    XCTAssertTrue(band.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["record.meal.title"].exists)
  }

  /// A short last dish stays just above the strip however far the page is scrolled.
  private func assertPageEndsAtItsLastDish(in app: XCUIApplication) {
    let review = app.scrollViews["days.review.scroll"]
    for _ in 0..<3 { review.swipeUp(velocity: .fast) }
    let feelings = review.buttons.matching(identifier: "record.dish.feeling")
    let strip = app.buttons["record.meal.open"]
    var gap = CGFloat.infinity
    let ends = waitFor(timeout: 8) {
      let last = feelings.element(boundBy: feelings.count - 1)
      guard last.exists, strip.exists else { return false }
      gap = strip.frame.minY - last.frame.maxY
      return (0...96).contains(gap)
    }
    XCTAssertTrue(ends, "The space above the strip is \(gap).")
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

  private func launchLiveWriter() -> XCUIApplication {
    let app = launch(extra: ["-write-test-input", "-write-test-mark", "やきいも"])
    _ = openWriter(in: app)
    XCTAssertTrue(waitFor(timeout: 15) { app.keyboards.firstMatch.exists })
    return app
  }

  private func launch(extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-record-test", UUID().uuidString, "-uiTestFreshWindow"] + extra
    app.launch()
    return app
  }
}
