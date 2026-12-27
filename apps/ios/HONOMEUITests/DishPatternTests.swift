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

  private func open(_ state: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/dish/\(state)"]
    app.launch()
    return app
  }
}
