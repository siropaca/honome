import XCTest

/// Exercises the live sheet and card against the simulator's own record database.
@MainActor
final class RecordDishTests: XCTestCase {
  override func setUp() { continueAfterFailure = false }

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

  func testFeelingSavesAndClearsUnderPhoto() {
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
    let clear = app.buttons["record.feeling.clear"]
    XCTAssertTrue(clear.waitForExistence(timeout: 8))
    clear.tap()
    XCTAssertTrue(clear.waitForNonExistence(timeout: 8))
    XCTAssertTrue(feeling.label.contains(String(localized: .dishFeelingAdd)))
  }

  func testCancelContinueAndDiscard() {
    let app = launch()
    openMeal(app)
    edit(app)
    app.buttons["record.dish.place"].tap()
    let home = app.buttons["record.place.home"]
    XCTAssertTrue(home.waitForExistence(timeout: 8))
    home.tap()
    XCTAssertTrue(home.waitForNonExistence(timeout: 8))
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
    alert.buttons[String(localized: .dishDiscardNo)].tap()
    XCTAssertEqual(name(app).value as? String, "discard fixture")
    XCTAssertEqual(memo.value as? String, "memo fixture")
    cancel.tap()
    XCTAssertTrue(alert.buttons[String(localized: .dishDiscardYes)].waitForExistence(timeout: 6))
    alert.buttons[String(localized: .dishDiscardYes)].tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
    expectName(String(localized: .dishUnnamed), in: app)
    let title = app.staticTexts.matching(identifier: "record.meal.title")
      .matching(NSPredicate(format: "label == %@", String(localized: .placeNone))).firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 8))
    XCTAssertTrue(
      app.buttons["record.dish.feeling"].firstMatch.label.contains(
        String(localized: .dishFeelingAdd)))
    edit(app)
    cancel.tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
    XCTAssertFalse(alert.exists)
  }

  func testPlaceAndNameSaveTogether() {
    let app = launch()
    openMeal(app)
    edit(app)
    app.buttons["record.dish.place"].tap()
    let home = app.buttons["record.place.home"]
    XCTAssertTrue(home.waitForExistence(timeout: 8))
    home.tap()
    XCTAssertTrue(home.waitForNonExistence(timeout: 8))
    type("place fixture", into: name(app))
    app.buttons["record.dish.done"].tap()
    expectName("place fixture", in: app)
    XCTAssertEqual(app.staticTexts["record.meal.title"].label, String(localized: .placeHome))
    edit(app)
    app.buttons["record.dish.place"].tap()
    XCTAssertTrue(home.waitForExistence(timeout: 8))
    home.tap()
    XCTAssertTrue(home.waitForNonExistence(timeout: 8))
    let cancel = app.buttons["record.dish.cancel"]
    cancel.tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
    XCTAssertFalse(app.alerts.firstMatch.exists)
  }

  func testPreviousMealAllowsEditingWithoutPlaceOrRemoval() {
    let app = launch(flags: ["-record-test-dish-v2", "-record-test-earlier-meal"])
    XCTAssertTrue(app.buttons["record.meal.open"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["record.meal.open"].label.contains(String(localized: .mealEarlier)))
    openMeal(app)
    let more = app.descendants(matching: .any)["record.meal.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    more.tap()
    let edit = app.buttons["record.dish.edit"]
    XCTAssertTrue(edit.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["record.meal.remove"].exists)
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

  func testNameAndFeelingStayVisibleWhileTypingAtBothTextSizes() {
    var nameHeights: [CGFloat] = []
    for size in ["UICTContentSizeCategoryXS", "UICTContentSizeCategoryXXXL"] {
      let app = launch(flags: ["-UIPreferredContentSizeCategoryName", size])
      openMeal(app)
      edit(app)
      let field = name(app)
      type("size fixture", into: field)
      XCTAssertTrue(app.keyboards.firstMatch.exists)
      XCTAssertTrue(field.isHittable)
      XCTAssertTrue(app.buttons["record.feeling.love"].isHittable)
      nameHeights.append(field.frame.height)
      app.terminate()
    }
    XCTAssertGreaterThan(nameHeights[1], nameHeights[0])
  }

  private func launch(flags: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-record-test", UUID().uuidString, "-record-test-view-identity"] + flags
    app.launch()
    return app
  }

  private func openMeal(_ app: XCUIApplication) {
    let meal = app.buttons["record.meal.open"]
    XCTAssertTrue(meal.waitForExistence(timeout: 12))
    meal.tap()
    XCTAssertTrue(app.staticTexts["record.meal.title"].waitForExistence(timeout: 8))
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
    let field = app.staticTexts.matching(identifier: "record.dish.name")
      .matching(NSPredicate(format: "label == %@", label)).firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 8))
  }
}
