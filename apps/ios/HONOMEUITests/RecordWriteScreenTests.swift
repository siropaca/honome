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

  private func launch() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-record-test", UUID().uuidString, "-uiTestFreshWindow"]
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
