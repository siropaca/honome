import XCTest

/// Exercises the live sheet and card against the simulator's own record database.
@MainActor
final class RecordDishTests: XCTestCase {
  override func setUp() { continueAfterFailure = false }

  func testUnreadableDraftIsSkippedAtLaunchAndDiscardedWhenEditing() {
    let app = launch(flags: ["-record-test-unreadable-draft"])
    openMeal(app)
    XCTAssertFalse(name(app).exists)
    edit(app)
    let notice = app.alerts[String(localized: .dishDraftUnreadable)]
    XCTAssertTrue(notice.waitForExistence(timeout: 8))
    notice.buttons.firstMatch.tap()
    app.buttons["record.dish.cancel"].tap()
    XCTAssertTrue(name(app).waitForNonExistence(timeout: 8))
    edit(app)
    XCTAssertFalse(notice.exists)
  }

  func testEmptyCardStaysOpenAcrossBackground() {
    let app = launch()
    openMeal(app)
    edit(app)
    returnFromBackground(app)
    XCTAssertTrue(name(app).waitForExistence(timeout: 8))
  }

  func testDraftsRestoreInOrderAfterFinishingTheFirst() {
    let app = launch(flags: ["-record-test-two-drafts"])
    let input = name(app)
    XCTAssertTrue(input.waitForExistence(timeout: 12))
    XCTAssertEqual(input.value as? String, "draft 1")
    app.buttons["record.dish.done"].tap()
    let older = app.textViews.matching(identifier: "record.dish.nameInput")
      .matching(NSPredicate(format: "value == %@", "draft 0")).firstMatch
    XCTAssertTrue(older.waitForExistence(timeout: 12))
  }

  func testNewestMealMemoRestoresBeforeAnOlderItemDraft() {
    let app = launch(flags: ["-record-test-mixed-drafts"])
    let memo = app.textViews["days.memo.input"]
    XCTAssertTrue(memo.waitForExistence(timeout: 12))
    XCTAssertEqual(memo.value as? String, "newer memo fixture")
    XCTAssertFalse(name(app).exists)
    app.buttons["record.dish.done"].tap()
    let item = name(app)
    XCTAssertTrue(item.waitForExistence(timeout: 12))
    XCTAssertEqual(item.value as? String, "draft 0")
  }

  func testDraftRecoverySkipsAnItemWithAnOpenFeelingRound() {
    let app = launch(flags: ["-record-test-two-drafts", "-record-test-busy-newest-draft"])
    let input = name(app)
    XCTAssertTrue(input.waitForExistence(timeout: 12))
    XCTAssertEqual(input.value as? String, "draft 0")
  }

  func testEditedCardKeepsUndoAcrossBackground() {
    let app = launch(flags: ["-record-test-dish-undo"])
    openMeal(app)
    edit(app)
    let input = name(app)
    let memo = app.textViews["record.dish.memoInput"]
    let undo = app.buttons["tests.dish.undo"]
    undo.tap()
    XCTAssertEqual(input.value as? String, "undo fixture")
    XCTAssertEqual(memo.value as? String, "memo fixture")
    returnFromBackground(app)
    XCTAssertTrue(input.waitForExistence(timeout: 8))
    XCTAssertEqual(input.value as? String, "undo fixture")
    undo.tap()
    XCTAssertEqual(input.value as? String ?? "", "")
    XCTAssertEqual(memo.value as? String ?? "", "")
  }

  func testEditedCardKeepsItsConfirmationAcrossBackground() {
    let app = launch()
    openMeal(app)
    edit(app)
    type("background fixture", into: name(app))
    app.buttons["record.dish.cancel"].tap()
    let keep = app.alerts.buttons[String(localized: .dishDiscardNo)].firstMatch
    XCTAssertTrue(keep.waitForExistence(timeout: 5))
    returnFromBackground(app)
    XCTAssertTrue(keep.waitForExistence(timeout: 8))
    keep.tap()
    XCTAssertEqual(name(app).value as? String, "background fixture")
  }

  private func returnFromBackground(_ app: XCUIApplication) {
    XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
    XCTAssertTrue(
      waitFor(timeout: 8) {
        app.state == .runningBackground || app.state == .runningBackgroundSuspended
      })
    app.activate()
  }

  func testNameSavesAndSurvivesRelaunch() {
    let app = launch()
    openMeal(app)
    edit(app)
    type("fixture", into: name(app))
    app.buttons["record.dish.done"].tap()
    expectName("fixture", in: app)
    app.terminate()
    app.launch()
    openMeal(app)
    expectName("fixture", in: app)
    edit(app)
    let field = name(app)
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.5)).doubleTap()
    let delete = app.keyboards.firstMatch.keys["delete"]
    XCTAssertTrue(delete.waitForExistence(timeout: 8))
    for _ in "fixture" where (field.value as? String)?.isEmpty == false {
      delete.tap()
    }
    XCTAssertEqual(field.value as? String ?? "", "")
    app.buttons["record.dish.done"].tap()
    expectName(String(localized: .dishUnnamed), in: app)
  }

  func testMealMemoDraftRestoresAndSavesToReviewAndList() {
    let app = launch()
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 10))
    place.tap()
    let memo = app.buttons["days.review.mealMemo"]
    XCTAssertTrue(memo.waitForExistence(timeout: 8))
    memo.tap()
    let input = app.textViews["days.memo.input"]
    XCTAssertTrue(input.waitForExistence(timeout: 8))
    type("first line\nsecond line", into: input)
    XCUIDevice.shared.press(.home)
    app.terminate()
    app.launch()
    XCTAssertTrue(input.waitForExistence(timeout: 10))
    XCTAssertEqual(input.value as? String, "first line\nsecond line")
    app.buttons["record.dish.done"].tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 8))
    let list = app.collectionViews["days.list"]
    XCTAssertTrue(list.waitForExistence(timeout: 8))
    XCTAssertTrue(waitFor { place.label.contains("first line second line") })
    place.tap()
    let written = app.staticTexts["days.review.mealMemo"]
    XCTAssertTrue(written.waitForExistence(timeout: 8))
    XCTAssertTrue(written.label.contains("second line"))
    written.tap()
    XCTAssertFalse(input.exists)
    app.buttons["days.review.mealMore"].tap()
    tapMealMenuRow("record.meal.memo", in: app)
    XCTAssertTrue(input.waitForExistence(timeout: 8))
  }

  func testWhitespaceMealMemoDoesNotAddAListLine() {
    let app = launch()
    let place = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(place.waitForExistence(timeout: 10))
    let original = place.frame.height
    place.tap()
    let memo = app.buttons["days.review.mealMemo"]
    XCTAssertTrue(memo.waitForExistence(timeout: 8))
    memo.tap()
    let input = app.textViews["days.memo.input"]
    XCTAssertTrue(input.waitForExistence(timeout: 8))
    type("   ", into: input)
    let spaces = input.value as? String ?? ""
    XCTAssertFalse(spaces.isEmpty)
    XCTAssertTrue(spaces.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    app.buttons["record.dish.done"].tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 8))
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 8))
    let edge = review.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.45))
    edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 330, dy: 0)))
    XCTAssertTrue(place.waitForExistence(timeout: 8))
    XCTAssertEqual(place.frame.height, original, accuracy: 1)
    XCTAssertFalse(app.descendants(matching: .any)["days.meal.memoExcerpt"].firstMatch.exists)
  }

  func testReviewOnlyEditsAndSheetRemovalMentionsTheMemo() {
    let app = launch()
    openMeal(app)
    let title = app.buttons["record.meal.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 8))
    title.tap()
    let memo = app.buttons["days.review.mealMemo"]
    XCTAssertTrue(memo.waitForExistence(timeout: 8))
    memo.tap()
    let input = app.textViews["days.memo.input"]
    XCTAssertTrue(input.waitForExistence(timeout: 8))
    type("meal memo", into: input)
    app.buttons["record.dish.done"].tap()
    let written = app.staticTexts["days.review.mealMemo"]
    XCTAssertTrue(waitFor { written.label.contains("meal memo") })
    let review = app.scrollViews["days.review.scroll"]
    let reviewMore = app.buttons["days.review.more"].firstMatch
    for _ in 0..<3 {
      if reviewMore.isHittable && reviewMore.frame.midY < app.buttons["record.meal.open"].frame.minY
      {
        break
      }
      review.swipeUp(velocity: .slow)
    }
    reviewMore.tap()
    XCTAssertTrue(app.buttons["record.dish.edit"].exists)
    XCTAssertFalse(app.buttons["days.review.remove"].exists)
    app.buttons["record.dish.edit"].tap()
    XCTAssertTrue(name(app).waitForExistence(timeout: 8))
    app.buttons["record.dish.cancel"].tap()
    XCTAssertTrue(name(app).waitForNonExistence(timeout: 8))
    let alert = app.alerts.firstMatch
    let note = alert.staticTexts[String(localized: .mealRemoveMemoNote)]

    openMeal(app)
    app.descendants(matching: .any)["record.meal.more"].firstMatch.tap()
    app.buttons["record.meal.remove"].firstMatch.tap()
    XCTAssertTrue(note.waitForExistence(timeout: 6))
    alert.buttons[String(localized: .mealRemoveNo)].firstMatch.tap()
    XCTAssertTrue(note.waitForNonExistence(timeout: 6))
    app.descendants(matching: .any)["record.meal.more"].firstMatch.tap()
    app.buttons["record.meal.remove"].firstMatch.tap()
    XCTAssertTrue(note.waitForExistence(timeout: 6))
    alert.buttons[String(localized: .mealRemoveYes)].firstMatch.tap()
    XCTAssertTrue(note.waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.buttons["record.meal.open"].exists)
  }

  func testLiveReviewEditsTheDishDisplayedInTheSheet() {
    let app = launch()
    XCTAssertTrue(
      app.buttons.matching(identifier: "days.meal").firstMatch.waitForExistence(timeout: 10))
    openMeal(app)
    let title = app.buttons["record.meal.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    title.tap()
    XCTAssertTrue(title.waitForNonExistence(timeout: 5))
    let review = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(review.waitForExistence(timeout: 8))
    let dish = app.descendants(matching: .any)["days.review.name"].firstMatch
    let accessory = app.buttons["record.meal.open"]
    for _ in 0..<3 {
      if dish.isHittable, dish.frame.maxY < accessory.frame.minY { break }
      let start = review.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.64))
      let end = review.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27))
      start.press(forDuration: 0, thenDragTo: end)
    }
    XCTAssertTrue(dish.isHittable, "Review name must scroll above the accessory")
    dish.tap()
    XCTAssertTrue(name(app).waitForExistence(timeout: 8))
    type("review fixture", into: name(app))
    app.buttons["record.dish.done"].tap()
    XCTAssertTrue(waitFor { dish.label.contains("review fixture") })
    openMeal(app)
    expectName("review fixture", in: app)
  }

  func testDraftRestoresAfterRelaunch() {
    let app = launch()
    openMeal(app)
    edit(app)
    type("draft fixture", into: name(app))
    app.terminate()
    app.launch()
    XCTAssertTrue(name(app).waitForExistence(timeout: 12))
    XCTAssertEqual(name(app).value as? String, "draft fixture")
  }

  func testReopeningAndClearingFeelingKeepsThePanelOpen() {
    let app = launch()
    openMeal(app)
    let feeling = app.buttons["record.dish.feeling"].firstMatch
    XCTAssertTrue(feeling.waitForExistence(timeout: 8))
    feeling.tap()
    let love = app.buttons["record.feeling.love"]
    XCTAssertTrue(love.waitForExistence(timeout: 8))
    love.tap()
    XCTAssertTrue(love.waitForNonExistence(timeout: 8))
    XCTAssertTrue(feeling.label.contains(String(localized: .feelingLove)))
    feeling.tap()
    XCTAssertTrue(love.waitForExistence(timeout: 8))
    love.tap()
    let cleared = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label CONTAINS %@", String(localized: .dishFeelingAdd)),
      object: feeling)
    XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 8), .completed)
    let decline = app.buttons["record.feeling.declined"]
    XCTAssertTrue(decline.waitForExistence(timeout: 8))
    decline.tap()
    XCTAssertTrue(decline.waitForNonExistence(timeout: 8))
    XCTAssertTrue(feeling.label.contains(String(localized: .dishFeelingDecline)))
  }

  func testTheSingleDishQuestionOpensTheFeelingPanel() {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/days/strip-asks-one"]
    app.launch()
    openMeal(app)
    let decline = app.buttons["record.feeling.declined"]
    XCTAssertTrue(decline.waitForExistence(timeout: 8))
    decline.tap()
    XCTAssertTrue(decline.waitForNonExistence(timeout: 8))
    let feeling = app.buttons["record.dish.feeling"].firstMatch
    XCTAssertTrue(feeling.label.contains(String(localized: .dishFeelingDecline)))
  }

  func testCancelContinueAndDiscard() {
    let app = launch()
    openMeal(app)
    edit(app)
    let love = app.buttons["record.feeling.love"]
    XCTAssertTrue(love.waitForExistence(timeout: 8))
    love.tap()
    type("discard fixture", into: name(app))
    let memo = app.textViews["record.dish.memoInput"]
    type("memo fixture", into: memo)
    let cancel = app.buttons["record.dish.cancel"]
    let alert = app.alerts.firstMatch
    cancel.tap()
    XCTAssertTrue(alert.buttons[String(localized: .dishDiscardNo)].waitForExistence(timeout: 6))
    alert.buttons[String(localized: .dishDiscardNo)].firstMatch.tap()
    XCTAssertEqual(name(app).value as? String, "discard fixture")
    XCTAssertEqual(memo.value as? String, "memo fixture")
    cancel.tap()
    XCTAssertTrue(alert.buttons[String(localized: .dishDiscardYes)].waitForExistence(timeout: 6))
    alert.buttons[String(localized: .dishDiscardYes)].firstMatch.tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
    expectName(String(localized: .dishUnnamed), in: app)
    XCTAssertTrue(
      app.buttons["record.dish.feeling"].firstMatch.label.contains(
        String(localized: .dishFeelingAdd)))
    edit(app)
    cancel.tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
    XCTAssertFalse(alert.exists)
  }

  func testCurrentMealPlaceChangesFromItsSheetAndIsAbsentInTheCard() {
    let app = launch()
    openMeal(app)
    let title = app.buttons["record.meal.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 8))
    app.buttons["record.meal.place"].tap()
    let home = app.buttons["record.place.home"]
    XCTAssertTrue(home.waitForExistence(timeout: 8))
    home.tap()
    XCTAssertTrue(home.waitForNonExistence(timeout: 8))
    XCTAssertTrue(waitFor { title.label == String(localized: .placeHome) })
    edit(app)
    XCTAssertFalse(app.buttons["record.dish.place"].exists)
    type("place fixture", into: name(app))
    app.buttons["record.dish.done"].tap()
    expectName("place fixture", in: app)
    XCTAssertEqual(title.label, String(localized: .placeHome))
  }

  /// The sheet names いまの食事 only while the meal is still the current one.
  func testPlaceSheetNamesTheMealItChanges() {
    for earlier in [false, true] {
      let app = launch(
        flags: ["-record-test-removal-meal"] + (earlier ? ["-record-test-earlier-meal"] : []))
      let meal = app.buttons.matching(identifier: "days.meal").firstMatch
      XCTAssertTrue(meal.waitForExistence(timeout: 12))
      meal.tap()
      app.buttons["days.review.mealMore"].tap()
      tapMealMenuRow("record.meal.changePlace", in: app)
      XCTAssertTrue(app.buttons["record.place.home"].waitForExistence(timeout: 8))
      let words = app.staticTexts["record.place.explanation.\(earlier ? "this" : "now")"]
      XCTAssertTrue(words.waitForExistence(timeout: 4))
      app.terminate()
    }
  }

  func testPreviousMealAllowsPlaceChangesFromReviewAndSheet() {
    let app = launch(flags: ["-record-test-dish-v2", "-record-test-earlier-meal"])
    XCTAssertTrue(app.buttons["record.meal.open"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["record.meal.open"].label.contains(String(localized: .mealEarlier)))
    let meal = app.buttons.matching(identifier: "days.meal").firstMatch
    XCTAssertTrue(meal.waitForExistence(timeout: 8))
    meal.tap()
    app.buttons["days.review.mealMore"].tap()
    tapMealMenuRow("record.meal.changePlace", in: app)
    let home = app.buttons["record.place.home"]
    XCTAssertTrue(home.waitForExistence(timeout: 8))
    home.tap()
    XCTAssertTrue(home.waitForNonExistence(timeout: 8))
    let heading = app.staticTexts["days.review.title"]
    XCTAssertTrue(waitFor { heading.exists && heading.label == String(localized: .placeHome) })
    // The closed Duo keeps the back button on the rail.
    let back =
      TestDevice.isDuo
      ? app.buttons["days.review.back"] : app.navigationBars.buttons["BackButton"]
    back.tap()
    openMeal(app)
    app.buttons["record.meal.place"].tap()
    XCTAssertTrue(home.waitForExistence(timeout: 8))
    let backdrop = app.buttons["record.meal.place.backdrop"]
    if backdrop.exists {
      backdrop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
    } else {
      app.buttons["record.meal.place.close"].tap()
    }
    let more = app.descendants(matching: .any)["record.meal.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    more.tap()
    let edit = app.buttons["record.dish.edit"]
    XCTAssertTrue(edit.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["record.meal.remove"].exists)
    edit.tap()
    XCTAssertTrue(name(app).waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["record.dish.place"].exists)
    type("earlier fixture", into: name(app))
    app.buttons["record.dish.done"].tap()
    expectName("earlier fixture", in: app)
    setFeeling(in: app)
  }

  func testStageTwoDatabaseUpgradesWithoutLosingItsItem() {
    let app = launch(flags: ["-record-test-dish-v2"])
    openMeal(app)
    XCTAssertEqual(app.buttons.matching(identifier: "record.meal.photo").count, 1)
    edit(app)
    type("upgraded fixture", into: name(app))
    app.buttons["record.dish.done"].tap()
    expectName("upgraded fixture", in: app)
    setFeeling(in: app)
    app.terminate()
    app.launch()
    openMeal(app)
    XCTAssertEqual(app.buttons.matching(identifier: "record.meal.photo").count, 1)
    expectName("upgraded fixture", in: app)
    XCTAssertTrue(
      app.buttons["record.dish.feeling"].firstMatch.label.contains(String(localized: .feelingLove)))
  }

  func testSaveFailureRetainsWords() {
    let app = launch(flags: ["-record-test-edit-failure"])
    openMeal(app)
    edit(app)
    type("retained fixture", into: name(app))
    app.buttons["record.dish.done"].tap()
    XCTAssertTrue(app.alerts[String(localized: .dishFailed)].waitForExistence(timeout: 8))
    XCTAssertTrue(name(app).exists)
    XCTAssertEqual(name(app).value as? String, "retained fixture")
  }

  func testNameStaysAboveKeyboardWhileTypingAtBothTextSizes() {
    var nameHeights: [CGFloat] = []
    for size in ["UICTContentSizeCategoryXS", "UICTContentSizeCategoryXXXL"] {
      let app = launch(flags: ["-UIPreferredContentSizeCategoryName", size])
      openMeal(app)
      edit(app)
      let field = name(app)
      type("size fixture", into: field)
      let keyboard = app.keyboards.firstMatch
      XCTAssertTrue(keyboard.exists)
      XCTAssertTrue(field.isHittable)
      XCTAssertLessThan(field.frame.midY, keyboard.frame.minY)
      nameHeights.append(field.frame.height)
      app.terminate()
    }
    XCTAssertGreaterThan(nameHeights[1], nameHeights[0])
  }

  private func launch(flags: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments =
      ["-record-test", UUID().uuidString, "-record-test-view-identity", "-uiTestFreshWindow"]
      + flags
    app.launch()
    return app
  }

  private func openMeal(_ app: XCUIApplication) {
    let meal = app.buttons["record.meal.open"]
    XCTAssertTrue(meal.waitForExistence(timeout: 12))
    meal.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["record.meal.title"].firstMatch.waitForExistence(timeout: 8))
  }

  private func edit(_ app: XCUIApplication) {
    let more = app.descendants(matching: .any)["record.meal.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    more.tap()
    let edit = app.buttons["record.dish.edit"]
    XCTAssertTrue(edit.waitForExistence(timeout: 5))
    edit.tap()
    XCTAssertTrue(name(app).waitForExistence(timeout: 8))
  }

  private func name(_ app: XCUIApplication) -> XCUIElement {
    app.textViews["record.dish.nameInput"]
  }

  private func type(_ text: String, into field: XCUIElement) {
    field.tap()
    field.typeText(text)
  }

  private func setFeeling(in app: XCUIApplication) {
    let feeling = app.buttons["record.dish.feeling"].firstMatch
    XCTAssertTrue(feeling.waitForExistence(timeout: 8))
    feeling.tap()
    let love = app.buttons["record.feeling.love"]
    XCTAssertTrue(love.waitForExistence(timeout: 8))
    love.tap()
    XCTAssertTrue(love.waitForNonExistence(timeout: 8))
    XCTAssertTrue(feeling.label.contains(String(localized: .feelingLove)))
  }

  private func expectName(_ label: String, in app: XCUIApplication) {
    // A dish without a name is a button, which opens the card.
    let field = app.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier IN {'record.dish.name', 'record.dish.openName'}"))
      .matching(NSPredicate(format: "label == %@", label)).firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 8))
  }
}
