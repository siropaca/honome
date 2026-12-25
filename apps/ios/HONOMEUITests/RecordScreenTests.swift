import XCTest

/// Exercises the normal recording surface against isolated local storage and fixed camera bytes.
@MainActor
final class RecordScreenTests: XCTestCase {
  /// Saves the first and second item, then explicitly starts another meal.
  func testSaveJoinAndSeparate() {
    let app = launch()
    XCTAssertTrue(app.buttons["settings.open"].waitForExistence(timeout: 6))
    openCamera(app)
    take(app)
    permitSystemQuestion()
    save(app)
    permitSystemQuestion()
    openCamera(app)
    XCTAssertTrue(app.buttons["record.meal.join"].waitForExistence(timeout: 6))
    take(app)
    save(app)
    openCamera(app)
    app.buttons["record.meal.new"].tap()
    take(app)
    save(app)
  }

  /// Opens the real strip, enlarges its photo, changes its place and removes the last item.
  func testMealSheetPhotoPlaceAndRemoval() {
    continueAfterFailure = false
    let app = launch()
    openCamera(app)
    take(app)
    permitSystemQuestion()
    save(app)
    permitSystemQuestion()
    let openMeal = app.buttons["record.meal.open"]
    XCTAssertTrue(openMeal.waitForExistence(timeout: 8))
    openMeal.tap()
    let photo = app.buttons["record.meal.photo"].firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 6))
    photo.tap()
    let closePhoto = app.buttons["record.viewer.close"]
    XCTAssertTrue(closePhoto.waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons[String(localized: .previewDownload)].exists)
    closePhoto.tap()
    app.buttons["record.meal.place"].tap()
    let home = app.buttons["record.place.home"]
    XCTAssertTrue(home.waitForExistence(timeout: 6))
    let name = home.label
    home.tap()
    let title = app.staticTexts["record.meal.title"]
    waitForLabel(name, on: title)
    app.buttons["record.meal.more"].firstMatch.tap()
    let remove = app.buttons["record.meal.remove"]
    XCTAssertTrue(remove.waitForExistence(timeout: 6))
    remove.tap()
    let confirm = app.alerts.buttons[String(localized: .mealRemoveYes)]
    XCTAssertTrue(confirm.waitForExistence(timeout: 6))
    confirm.tap()
    XCTAssertTrue(openMeal.waitForNonExistence(timeout: 8))
    let band = app.descendants(matching: .any).matching(identifier: "record.band").firstMatch
    let notice = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label CONTAINS %@", String(localized: .stripRemoved)),
      object: band)
    XCTAssertEqual(XCTWaiter.wait(for: [notice], timeout: 3), .completed)
  }

  /// Uses the tall inner display's safe close position ten times, including after rotation.
  func testDuoViewerCloseTenTimes() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    continueAfterFailure = false
    try Hinge.setAngle(Hinge.open)
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = launch()
    let window = app.windows.firstMatch
    let tall = { window.frame.width >= 600 && window.frame.height > window.frame.width }
    XCTAssertTrue(waitFor(timeout: 10, tall))
    openCamera(app)
    let cameraClose = app.buttons["camera.close"]
    XCTAssertTrue(cameraClose.waitForExistence(timeout: 6))
    let closeY = cameraClose.frame.midY
    take(app)
    permitSystemQuestion()
    save(app)
    permitSystemQuestion()
    app.buttons["record.meal.open"].tap()
    let photo = app.buttons["record.meal.photo"].firstMatch
    let close = app.buttons["record.viewer.close"]
    for round in 1...10 {
      if round == 5 {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitFor(timeout: 10) { window.frame.width > window.frame.height })
      }
      XCTAssertTrue(photo.waitForExistence(timeout: 6), "Round \(round)")
      photo.tap()
      XCTAssertTrue(close.waitForExistence(timeout: 6), "Round \(round)")
      if round == 5 {
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitFor(timeout: 10, tall))
      }
      XCTAssertEqual(close.frame.midY, closeY, accuracy: 1, "Round \(round)")
      XCTAssertTrue(close.isHittable, "Round \(round)")
      close.tap()
      XCTAssertTrue(close.waitForNonExistence(timeout: 6), "Round \(round)")
    }
  }

  /// Edits the place on a retake, then verifies it survives a terminated preview.
  func testPlaceRetakeAndDraftRecovery() {
    let id = UUID().uuidString
    let app = launch(id: id)
    openCamera(app)
    take(app)
    permitSystemQuestion()
    let place = app.buttons["record.place"]
    XCTAssertTrue(place.waitForExistence(timeout: 6))
    place.tap()
    let home = app.buttons["record.place.home"]
    XCTAssertTrue(home.waitForExistence(timeout: 6))
    let homeName = home.label
    home.tap()
    waitForLabel(homeName, on: place)
    let retake = app.buttons["camera.close"]
    XCTAssertTrue(retake.waitForExistence(timeout: 6))
    retake.tap()
    take(app)
    XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 10))
    app.terminate()
    app.launch()
    XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 12))
    waitForLabel(homeName, on: place)
    save(app)
  }

  /// Keeps the protected capture until a retake has a replacement or the finder is closed.
  func testRelaunchBeforeReplacement() {
    let app = launch()
    openCamera(app)
    take(app)
    permitSystemQuestion()
    let close = app.buttons["camera.close"]
    XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 10))
    close.tap()
    XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 10))
    app.terminate()
    app.launch()
    XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 12))
    save(app)
  }

  /// Retains a typed shop name and a protected preview when switching Duo displays.
  func testDuoKeepsTypedShopAcrossPostures() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    try Hinge.setAngle(Hinge.closed)
    XCUIDevice.shared.orientation = .portrait
    defer {
      XCUIDevice.shared.orientation = .portrait
      try? Hinge.setAngle(Hinge.open)
    }
    let app = launch()
    openCamera(app)
    take(app)
    permitSystemQuestion()
    let place = app.buttons["record.place"]
    XCTAssertTrue(place.waitForExistence(timeout: 6))
    place.tap()
    let field = app.textFields["record.shop.search"]
    XCTAssertTrue(field.waitForExistence(timeout: 6))
    field.tap()
    let name = "Cafe Fixture"
    field.typeText(name)
    try Hinge.setAngle(Hinge.open)
    XCUIDevice.shared.orientation = .landscapeLeft
    XCTAssertTrue(field.waitForExistence(timeout: 6))
    XCTAssertEqual(field.value as? String, name)
    XCUIDevice.shared.orientation = .portrait
    try Hinge.setAngle(Hinge.closed)
    XCTAssertTrue(field.waitForExistence(timeout: 6))
    XCTAssertEqual(field.value as? String, name)
    app.buttons["record.shop.add"].tap()
    waitForLabel(name, on: place)
    save(app)
  }

  /// Offline records can save and an admission failure never presents an enabled shutter.
  func testOfflineAndFullStorage() {
    let app = launch(flags: ["-record-offline"])
    openCamera(app)
    take(app)
    permitSystemQuestion()
    save(app)
    permitSystemQuestion()
    XCTAssertTrue(
      app.otherElements.matching(identifier: "record.band").firstMatch.waitForExistence(timeout: 6)
        || app.staticTexts.matching(identifier: "record.band").firstMatch.exists)
    app.terminate()
    let full = launch(flags: ["-record-storage-full"])
    openCamera(full, expectReady: false)
    let shutter = full.buttons["camera.shutter"]
    XCTAssertTrue(!shutter.exists || !shutter.isEnabled)
    XCTAssertTrue(full.buttons["camera.retry"].waitForExistence(timeout: 6))
  }

  /// Waits for the stored place to replace the previous accessible label.
  private func waitForLabel(_ label: String, on button: XCUIElement) {
    let match = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", label), object: button)
    XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed)
  }

  /// Launches a fresh database, or reuses only the ID explicitly supplied by this case.
  private func launch(id: String = UUID().uuidString, flags: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-record-test", id] + flags
    app.launch()
    return app
  }

  /// Uses the bottom accessory's product entry.
  private func openCamera(_ app: XCUIApplication, expectReady: Bool = true) {
    let add = app.buttons["record.add"]
    XCTAssertTrue(add.waitForExistence(timeout: 12))
    add.tap()
    let shoot = app.buttons["record.shoot"]
    XCTAssertTrue(shoot.waitForExistence(timeout: 8))
    shoot.tap()
    if expectReady { XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 8)) }
  }

  /// Waits for a usable shutter and presses it once.
  private func take(_ app: XCUIApplication) {
    let shutter = app.buttons["camera.shutter"]
    XCTAssertTrue(shutter.waitForExistence(timeout: 8))
    let ready = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: shutter)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
    shutter.tap()
  }

  /// Waits for a drawn preview selection and returns to the tab.
  private func save(_ app: XCUIApplication) {
    let save = app.buttons["record.save"]
    XCTAssertTrue(save.waitForExistence(timeout: 10))
    let ready = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "enabled == true"), object: save)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
    save.tap()
    permitSystemQuestion()
    XCTAssertTrue(app.buttons["record.add"].waitForExistence(timeout: 12))
  }

  /// Answers the simulator's standard system prompts if permission has not yet been decided.
  private func permitSystemQuestion() {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let alert = springboard.alerts.firstMatch
    guard alert.waitForExistence(timeout: 2) else { return }
    let buttons = alert.buttons
    let positiveLabels = [
      "アプリの使用中は許可",  // check-literals: allow Matches a Japanese system dialog in the UI test.
      "Appの使用中は許可",  // check-literals: allow Matches a Japanese system dialog in the UI test.
      "許可",  // check-literals: allow Matches a Japanese system dialog in the UI test.
      "Allow While Using App", "Allow", "OK",
    ]
    for text in positiveLabels {
      let button = buttons.matching(NSPredicate(format: "label == %@", text)).firstMatch
      if button.exists {
        button.tap()
        return
      }
    }
  }
}
