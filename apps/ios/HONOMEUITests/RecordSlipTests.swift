import XCTest

@MainActor
final class RecordSlipTests: XCTestCase {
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
    tap("record.removeMeal.open", in: app)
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
    tap("record.arrange.open", in: app)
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
