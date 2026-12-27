import XCTest

@MainActor
final class DishPatternTests: XCTestCase {
  func testChooseFeelingUnderPhoto() {
    let app = open("feeling")
    let option = app.buttons["record.feeling.love"]
    XCTAssertTrue(option.waitForExistence(timeout: 5))
    option.tap()
    XCTAssertTrue(option.waitForNonExistence(timeout: 5))
    XCTAssertEqual(app.buttons.matching(identifier: "record.dish.feeling").count, 4)
  }

  func testReturnFromNameMovesToMemoAndDoneCloses() {
    let app = open("name")
    let name = app.textViews["record.dish.nameInput"]
    let memo = app.textViews["record.dish.memoInput"]
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    name.typeText("\n")
    memo.typeText("note")
    XCTAssertEqual(memo.value as? String, "note")
    app.buttons["record.dish.done"].tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 5))
  }

  func testEditFromPhotoMenuOpensCard() {
    let app = open("mixed")
    let menu = app.buttons.matching(identifier: "record.meal.more").firstMatch
    XCTAssertTrue(menu.waitForExistence(timeout: 5))
    menu.tap()
    let edit = app.buttons["record.dish.edit"]
    XCTAssertTrue(edit.waitForExistence(timeout: 5))
    edit.tap()
    XCTAssertTrue(app.textViews["record.dish.nameInput"].waitForExistence(timeout: 5))
  }

  func testUnchangedCardClosesIfDiscardFails() {
    for action in ["cancel", "done"] {
      let app = open("filled", options: ["-dish-discard-unavailable"])
      let button = app.buttons["record.dish.\(action)"]
      XCTAssertTrue(button.waitForExistence(timeout: 8))
      button.tap()
      XCTAssertTrue(button.waitForNonExistence(timeout: 4))
      XCTAssertFalse(app.alerts.firstMatch.exists)
    }
  }

  func testChangedCardCanResumeOrCloseIfDiscardFails() {
    let app = open("discard", options: ["-dish-discard-unavailable"])
    let alert = app.alerts.firstMatch
    let discard = String(localized: .dishDiscardYes)
    let resume = String(localized: .dishDiscardNo)
    let close = String(localized: .dishDiscardFailedClose)
    XCTAssertTrue(alert.buttons[discard].waitForExistence(timeout: 8))
    alert.buttons[discard].tap()
    guard alert.buttons[close].waitForExistence(timeout: 4) else {
      return XCTFail("The discard failure must offer a way to close")
    }
    XCTAssertTrue(alert.staticTexts["次にアプリを開いたとき、書きかけがもう一度出ます。"].exists)
    alert.buttons[resume].tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 4))
    let cancel = app.buttons["record.dish.cancel"]
    XCTAssertTrue(cancel.waitForExistence(timeout: 4))
    cancel.tap()
    XCTAssertTrue(alert.buttons[discard].waitForExistence(timeout: 4))
    alert.buttons[discard].tap()
    XCTAssertTrue(alert.buttons[close].waitForExistence(timeout: 4))
    alert.buttons[close].tap()
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 4))
  }

  func testUnavailablePlaceDoesNotBlockSavingTheOtherFields() {
    let app = open("filled", options: ["-dish-test-place-unavailable"])
    let name = app.textViews["record.dish.nameInput"]
    XCTAssertTrue(name.waitForExistence(timeout: 8))
    name.tap()
    name.typeText("x")
    let done = app.buttons["record.dish.done"]
    done.tap()
    let alert = app.alerts.firstMatch
    guard alert.staticTexts["食事の場所は変更できませんでした"].waitForExistence(timeout: 4) else {
      return XCTFail("The card must explain why the place is no longer selected")
    }
    XCTAssertTrue(alert.staticTexts["名前、メモ、好みは、このまま保存できます。"].exists)
    alert.buttons.firstMatch.tap()
    done.tap()
    XCTAssertTrue(name.waitForNonExistence(timeout: 5))
    XCTAssertTrue(
      app.staticTexts.matching(identifier: "record.dish.name").allElementsBoundByIndex
        .contains { $0.label.contains("x") })
  }

  func testPulledCardReturnsWhileDiscardIsPending() {
    let app = open("filled", options: ["-dish-discard-unavailable", "-dish-test-slow-discard"])
    let cancel = app.buttons["record.dish.cancel"]
    XCTAssertTrue(cancel.waitForExistence(timeout: 8))
    let y = cancel.frame.minY
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.69))
    start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    let restored = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in cancel.exists && abs(cancel.frame.minY - y) < 3 },
      object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 2), .completed)
    XCTAssertTrue(cancel.waitForNonExistence(timeout: 7))
  }

  func testNextRequestForTheSameDishSurvivesDismissal() {
    let app = open("name", options: ["-dish-test-queue-card"])
    let name = app.textViews["record.dish.nameInput"]
    XCTAssertTrue(name.waitForExistence(timeout: 8))
    name.typeText("x")
    app.buttons["record.dish.done"].tap()
    let memo = app.textViews["record.dish.memoInput"]
    let pending = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == true AND value == %@", "next draft"), object: memo)
    XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 6), .completed)
  }

  func testLeavingAtAnAwakeFeelingDeadlineFinishesOnce() {
    let app = open("mixed", options: ["-dish-test-feeling-deadline"])
    XCTAssertTrue(app.staticTexts["tests.dish.feelingEndCount:1"].waitForExistence(timeout: 8))
  }

  func testDuoOuterCardUsesTheSettingsButtonHeight() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    XCUIDevice.shared.orientation = .portrait
    try Hinge.setAngle(Hinge.closed)
    defer { try? Hinge.setAngle(Hinge.open) }

    let sheet = open("mixed")
    let settings = sheet.buttons["settings.open"]
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    let settingsCenter = settings.frame.midY
    sheet.terminate()

    for state in ["filled", "name"] {
      let app = open(state)
      let close = app.buttons["record.dish.cancel"]
      let done = app.buttons["record.dish.done"]
      XCTAssertTrue(close.waitForExistence(timeout: 8))
      XCTAssertTrue(done.exists)
      XCTAssertEqual(close.frame.midY, settingsCenter, accuracy: 3, state)
      XCTAssertEqual(done.frame.midY - close.frame.midY, 56, accuracy: 1, state)
      app.terminate()
    }
  }

  func testDuoBookCardKeepsTheBandButtonHeight() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    XCUIDevice.shared.orientation = .portrait
    try Hinge.setAngle(Hinge.open)

    for state in ["filled", "name"] {
      let app = open(state)
      let close = app.buttons["record.dish.cancel"]
      let done = app.buttons["record.dish.done"]
      XCTAssertTrue(close.waitForExistence(timeout: 8))
      XCTAssertTrue(done.exists)
      XCTAssertEqual(close.frame.midY, 170, accuracy: 2, state)
      XCTAssertEqual(done.frame.midY - close.frame.midY, 56, accuracy: 1, state)
      app.terminate()
    }
  }

  private func open(_ state: String, options: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/dish/\(state)"] + options
    app.launch()
    return app
  }
}
