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
    XCTAssertTrue(waitFor { name.value as? String == "朝食 昼食!かき" && save.isEnabled })
    app.buttons["write.test.extend"].tap()
    XCTAssertTrue(waitFor { name.value as? String == "朝食 昼食!かきく" && save.isEnabled })

    app.buttons["write.test.commit"].tap()
    XCTAssertTrue(waitFor { save.isEnabled })
    XCTAssertEqual(name.value as? String, "朝食 昼食!かきく")
    let slip = app.buttons["write.slip"]
    XCTAssertTrue(waitFor { slip.label.filter { !$0.isWhitespace } == "朝食昼食!かきく" })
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
    XCUIDevice.shared.press(.home)
    // Returning before the app leaves the screen would cancel the switch on a busy machine.
    XCTAssertTrue(
      waitFor(timeout: 15) {
        app.state == .runningBackground || app.state == .runningBackgroundSuspended
      })
    app.activate()
    XCTAssertTrue(checkpoint.waitForExistence(timeout: 12))
    app.terminate()
    app.launch()
    XCTAssertTrue(name.waitForExistence(timeout: 15))
    XCTAssertEqual(name.value as? String, "やきいも")
  }

  func testTooLongNameCanBeCopiedWithoutClosing() {
    continueAfterFailure = false
    let words = String(repeating: "a", count: 65_536)
    let paste = Data(words.utf8).base64EncodedString()
    let app = launchLiveWriter(extra: ["-write-test-paste", paste])
    app.buttons["write.test.paste"].tap()
    let save = app.buttons["write.save"]
    XCTAssertTrue(waitFor(timeout: 12) { save.isEnabled })
    save.tap()
    let notice = app.alerts.firstMatch
    XCTAssertTrue(notice.waitForExistence(timeout: 12))
    XCTAssertEqual(notice.label, String(localized: .dishTextTooLong))
    let copy = notice.buttons["record.words.copyAll"].firstMatch
    XCTAssertTrue(copy.exists)
    copy.tap()
    XCTAssertTrue(notice.waitForNonExistence(timeout: 8))
    XCTAssertEqual(app.textViews["write.name"].value as? String, words)
  }

  private func launchLiveWriter(extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments =
      [
        "-record-test", UUID().uuidString, "-uiTestFreshWindow", "-write-test-input",
        "-write-test-mark", "やきいも",
      ] + extra
    app.launch()
    let add = app.buttons["record.add"]
    XCTAssertTrue(waitFor(timeout: 12) { add.exists && add.isHittable })
    add.tap()
    let write = app.buttons["record.write"]
    XCTAssertTrue(write.waitForExistence(timeout: 8))
    write.tap()
    permitSystemQuestion()
    let name = app.textViews["write.name"]
    XCTAssertTrue(waitFor(timeout: 15) { name.exists && app.keyboards.firstMatch.exists })
    return app
  }
}
