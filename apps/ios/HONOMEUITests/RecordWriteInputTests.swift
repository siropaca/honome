import XCTest

@MainActor
final class RecordWriteInputTests: XCTestCase {
  func testPastingAndCommittingMarkedText() {
    continueAfterFailure = false
    let app = XCUIApplication()
    let paste = Data("朝食\r\n\n昼食".utf8).base64EncodedString()
    app.launchArguments = [
      "-route-stage", "7", "-route", "/write/empty", "-write-test-input",
      "-write-test-paste", paste, "-write-test-mark", "かき", "-write-test-extend", "かきく",
    ]
    app.launch()

    let name = app.textViews["write.name"]
    let save = app.buttons["write.save"]
    XCTAssertTrue(waitFor(timeout: 15) { name.exists && app.keyboards.firstMatch.exists })
    XCTAssertFalse(save.isEnabled)

    app.buttons["write.test.paste"].tap()
    XCTAssertTrue(waitFor { name.value as? String == "朝食 昼食" && save.isEnabled })
    name.typeText("!")
    XCTAssertEqual(name.value as? String, "朝食 昼食!")

    app.buttons["write.test.mark"].tap()
    XCTAssertTrue(waitFor { name.value as? String == "朝食 昼食!かき" && !save.isEnabled })
    app.buttons["write.test.extend"].tap()
    XCTAssertTrue(waitFor { name.value as? String == "朝食 昼食!かきく" && !save.isEnabled })

    app.buttons["write.test.commit"].tap()
    XCTAssertTrue(waitFor { save.isEnabled })
    XCTAssertEqual(name.value as? String, "朝食 昼食!かきく")
    let slip = app.buttons["write.slip"]
    XCTAssertTrue(waitFor { slip.label.filter { !$0.isWhitespace } == "朝食昼食!かきく" })
  }
}
