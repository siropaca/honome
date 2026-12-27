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

  private func open(_ state: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/dish/\(state)"]
    app.launch()
    return app
  }
}
