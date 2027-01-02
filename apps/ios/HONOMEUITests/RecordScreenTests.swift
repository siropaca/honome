import XCTest

#if INTERNAL && targetEnvironment(simulator)
  import CoreFoundation
  import HONOMEAPI
  import HONOMEAccount
  import HONOMEStore
#endif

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

  /// The whole meal strip opens the sheet; short pulls settle and long pulls dismiss it.
  func testStripEdgeSheetPullAndSettings() {
    continueAfterFailure = false
    let app = launch(flags: [
      "-record-test-long-meal", "-record-test-view-identity", "-record-test-motion",
    ])
    let meal = app.buttons["record.meal.open"]
    XCTAssertTrue(meal.waitForExistence(timeout: 10))
    meal.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.5)).tap()
    let title = app.descendants(matching: .any)["record.meal.title"].firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 8))
    let head = title.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
    let y = title.frame.midY
    head.press(
      forDuration: 0.1, thenDragTo: head.withOffset(CGVector(dx: 0, dy: 40)),
      withVelocity: .slow, thenHoldForDuration: 0.3)
    XCTAssertTrue(waitFor { title.exists && abs(title.frame.midY - y) < 2 })
    head.press(
      forDuration: 0.1, thenDragTo: head.withOffset(CGVector(dx: 0, dy: 145)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(title.waitForNonExistence(timeout: 8))
    app.buttons["settings.open"].tap()
    XCTAssertTrue(app.buttons["settings.signOut"].waitForExistence(timeout: 6))
    XCTAssertTrue(app.buttons["record.add"].waitForNonExistence(timeout: 5))
    let days = app.tabButton(HONOMEApp.tabNames[0])
    days.tap()
    XCTAssertTrue(app.buttons["record.add"].waitForExistence(timeout: 6))
  }

  /// Dragging from interactive sheet content must not activate that control.
  func testDraggingMealControlsDoesNotTapThem() {
    continueAfterFailure = false
    let app = launch(flags: ["-record-test-view-identity", "-record-test-motion"])
    let meal = app.buttons["record.meal.open"]
    XCTAssertTrue(meal.waitForExistence(timeout: 10))
    meal.tap()
    let title = app.descendants(matching: .any)["record.meal.title"].firstMatch
    let add = app.buttons["record.meal.add"]
    XCTAssertTrue(add.waitForExistence(timeout: 8))
    XCTAssertTrue(title.exists)
    let footer = add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
    footer.press(
      forDuration: 0.1, thenDragTo: footer.withOffset(CGVector(dx: 0, dy: 44)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(title.exists)
    XCTAssertFalse(app.buttons["camera.shutter"].exists)

    let more = app.descendants(matching: .any)["record.meal.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 6))
    let menuFrame = more.frame
    let menu = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: menuFrame.midX, dy: menuFrame.midY))
    menu.press(
      forDuration: 0.55, thenDragTo: menu.withOffset(CGVector(dx: 0, dy: 44)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertFalse(app.alerts[String(localized: .mealRemoveAsk)].exists)
    if app.buttons["record.meal.remove"].exists {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25)).tap()
    }
    XCTAssertTrue(title.exists)

    let photo = app.buttons["record.meal.photo"]
    XCTAssertTrue(photo.exists)
    let image = photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
    image.press(
      forDuration: 0.1, thenDragTo: image.withOffset(CGVector(dx: 0, dy: 125)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(title.waitForNonExistence(timeout: 6))
    XCTAssertFalse(app.buttons["record.viewer.close"].exists)
    XCTAssertFalse(app.buttons["camera.shutter"].exists)
  }

  /// Keeps the finger down from the native menu button until it reaches Remove.
  func testMealMenuSelectsRemovalBySliding() {
    continueAfterFailure = false
    let app = launch(flags: ["-record-test-view-identity"])
    let band = app.buttons["record.meal.open"]
    XCTAssertTrue(band.waitForExistence(timeout: 10))
    band.tap()
    let more = app.descendants(matching: .any)["record.meal.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    more.tap()
    let remove = app.buttons["record.meal.remove"]
    XCTAssertTrue(remove.waitForExistence(timeout: 6))
    let destination = remove.frame
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.1)).tap()
    XCTAssertTrue(remove.waitForNonExistence(timeout: 6))
    let start = more.frame
    let origin = app.coordinate(withNormalizedOffset: .zero)
    origin.withOffset(CGVector(dx: start.midX, dy: start.midY)).press(
      forDuration: 0.75,
      thenDragTo: origin.withOffset(CGVector(dx: destination.midX, dy: destination.midY)),
      withVelocity: .slow, thenHoldForDuration: 0)
    XCTAssertTrue(app.alerts[String(localized: .mealRemoveAsk)].waitForExistence(timeout: 8))
  }

  func testStageFiveCancelsThenRemovesEarlierSheetItem() {
    continueAfterFailure = false
    let app = launch(flags: [
      "-record-test-view-identity", "-record-test-earlier-meal", "-uiTestKeepToast",
    ])
    let strip = app.buttons["record.meal.open"]
    XCTAssertTrue(strip.waitForExistence(timeout: 10))
    XCTAssertTrue(strip.label.contains(String(localized: .mealEarlier)))
    strip.tap()
    let more = app.descendants(matching: .any)["record.meal.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 6))
    more.tap()
    let remove = app.buttons["record.meal.remove"]
    XCTAssertTrue(remove.waitForExistence(timeout: 6))
    remove.tap()
    let cancel = app.alerts.buttons.matching(identifier: "record.removeItem.cancel").firstMatch
    XCTAssertTrue(cancel.waitForExistence(timeout: 6))
    cancel.tap()
    XCTAssertTrue(more.waitForExistence(timeout: 6))
    more.tap()
    XCTAssertTrue(remove.waitForExistence(timeout: 6))
    remove.tap()
    let confirm = removalConfirmation(in: app)
    XCTAssertTrue(confirm.waitForExistence(timeout: 6))
    confirm.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["account.toast"].firstMatch.waitForExistence(timeout: 8))
    XCTAssertTrue(more.waitForNonExistence(timeout: 8))
    XCTAssertTrue(strip.waitForNonExistence(timeout: 8))
  }

  func testStageFiveDamagedDraftNoticeAcknowledgedOnlyOnDismissal() {
    continueAfterFailure = false
    let id = UUID().uuidString
    let app = launch(id: id, flags: ["-record-test-damaged-photo"])
    let alert = damagedPhotoAlert(in: app)
    XCTAssertTrue(alert.waitForExistence(timeout: 15))
    app.terminate()
    let reopened = launch(id: id)
    let reopenedAlert = damagedPhotoAlert(in: reopened)
    XCTAssertTrue(reopenedAlert.waitForExistence(timeout: 15))
    reopenedAlert.buttons.firstMatch.tap()
    XCTAssertTrue(reopenedAlert.waitForNonExistence(timeout: 8))
    reopened.terminate()
    let acknowledged = launch(id: id)
    XCTAssertTrue(acknowledged.buttons["record.add"].waitForExistence(timeout: 10))
    XCTAssertFalse(damagedPhotoAlert(in: acknowledged).waitForExistence(timeout: 4))
  }

  func testStageFiveRemovesWholeMealFromReview() {
    continueAfterFailure = false
    let app = launch(flags: [
      "-record-test-view-identity", "-record-test-removal-meal", "-uiTestKeepToast",
    ])
    let photo = app.buttons["days.photo"].firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 12))
    photo.tap()
    let more = app.buttons["days.review.mealMore"]
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    more.tap()
    tapMealMenuRow("record.removeMeal.open", in: app)
    let confirm = app.buttons["record.removeMeal.confirm"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 8))
    confirm.tap()
    XCTAssertTrue(more.waitForNonExistence(timeout: 12))
    XCTAssertTrue(
      app.descendants(matching: .any)["account.toast"].firstMatch.waitForExistence(timeout: 8))
  }

  func testStageFiveRemovesWholeMealFromAnotherTab() {
    continueAfterFailure = false
    let app = launch(flags: ["-record-test-view-identity", "-record-test-removal-meal"])
    let libraryName = HONOMEApp.tabNames[1]
    XCTAssertTrue(app.waitForTab(libraryName, timeout: 10))
    let library = app.tabButton(libraryName)
    library.tap()
    let strip = app.buttons["record.meal.open"]
    XCTAssertTrue(strip.waitForExistence(timeout: 8))
    strip.tap()
    let title = app.buttons["record.meal.title"]
    XCTAssertTrue(title.waitForExistence(timeout: 8))
    title.tap()
    let more = app.buttons["days.review.mealMore"]
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    // The bar of this tab lies over both controls at the top of the page.
    let date = app.staticTexts["days.review.date"]
    app.swipeUp()
    let pinned = app.buttons["days.review.pinned"]
    XCTAssertTrue(pinned.waitForExistence(timeout: 8))
    XCTAssertTrue(date.wait(for: \.isHittable, toEqual: false, timeout: 8))
    pinned.tap()
    XCTAssertTrue(date.wait(for: \.isHittable, toEqual: true, timeout: 8))
    more.tap()
    tapMealMenuRow("record.removeMeal.open", in: app)
    let confirm = app.buttons["record.removeMeal.confirm"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 8))
    confirm.tap()
    XCTAssertTrue(more.waitForNonExistence(timeout: 12))
    XCTAssertTrue(library.isSelected)
  }

  func testStageFiveRemovesOneDishAndKeepsReview() {
    continueAfterFailure = false
    let app = launch(flags: ["-record-test-view-identity", "-record-test-removal-meal"])
    let photo = app.buttons["days.photo"].firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 12))
    photo.tap()
    let more = app.buttons["days.review.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    more.tap()
    let remove = app.buttons["record.meal.remove"]
    XCTAssertTrue(remove.waitForExistence(timeout: 8))
    remove.tap()
    let confirm = removalConfirmation(in: app)
    XCTAssertTrue(confirm.waitForExistence(timeout: 8))
    confirm.tap()
    XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.buttons["days.review.mealMore"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.descendants(matching: .any)["account.toast"].firstMatch.exists)
  }

  /// Opens the real strip, enlarges its photo, changes its place and removes the last item.
  func testMealSheetPhotoPlaceAndRemoval() {
    continueAfterFailure = false
    let app = launch(flags: ["-uiTestKeepToast"])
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
    // The photo flies back over the sheet, and takes the touches until it is gone.
    XCTAssertTrue(closePhoto.waitForNonExistence(timeout: 8))
    app.buttons["record.meal.place"].tap()
    let home = app.buttons["record.place.home"]
    XCTAssertTrue(home.waitForExistence(timeout: 6))
    let name = home.label
    home.tap()
    let title = app.descendants(matching: .any)["record.meal.title"].firstMatch
    waitForLabel(name, on: title)
    app.descendants(matching: .any)["record.meal.more"].firstMatch.tap()
    let remove = app.buttons["record.meal.remove"]
    XCTAssertTrue(remove.waitForExistence(timeout: 6))
    remove.tap()
    let confirm = removalConfirmation(in: app)
    XCTAssertTrue(confirm.waitForExistence(timeout: 6))
    confirm.tap()
    XCTAssertTrue(openMeal.waitForNonExistence(timeout: 8))
    let toast = app.descendants(matching: .any).matching(identifier: "account.toast").firstMatch
    XCTAssertTrue(toast.waitForExistence(timeout: 5))
    XCTAssertTrue(toast.staticTexts[String(localized: .stripRemoved)].exists)
    XCTAssertTrue(title.waitForNonExistence(timeout: 4))
  }

  /// Opens and dismisses the meal, its photo and its place picker.
  func testMealSheetOpensPhotoAndPlacePicker() {
    continueAfterFailure = false
    let app = launch()
    let settings = app.buttons["settings.open"]
    let record = app.buttons["record.add"]
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    XCTAssertTrue(record.exists)
    for name in HONOMEApp.tabNames {
      XCTAssertTrue(app.waitForTab(name), name)
    }
    openCamera(app)
    take(app)
    permitSystemQuestion()
    save(app)
    permitSystemQuestion()
    let open = app.buttons["record.meal.open"]
    XCTAssertTrue(open.waitForExistence(timeout: 8))
    open.tap()
    let more = app.descendants(matching: .any)["record.meal.more"].firstMatch
    XCTAssertTrue(more.waitForExistence(timeout: 8))

    app.buttons["record.meal.photo"].firstMatch.tap()
    let viewerClose = app.buttons["record.viewer.close"]
    XCTAssertTrue(viewerClose.waitForExistence(timeout: 8))
    viewerClose.tap()
    XCTAssertTrue(viewerClose.waitForNonExistence(timeout: 8))

    let place = app.buttons["record.meal.place"]
    XCTAssertTrue(place.waitForExistence(timeout: 8))
    place.tap()
    XCTAssertTrue(app.textFields["record.shop.search"].waitForExistence(timeout: 8))
    dismissMeal(app, controlID: "record.meal.place")
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    dismissMeal(app)
    XCTAssertTrue(more.waitForNonExistence(timeout: 8))
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    XCTAssertTrue(record.exists)
    for name in HONOMEApp.tabNames {
      XCTAssertTrue(app.waitForTab(name), name)
    }
  }

  /// A pull that returns must leave the viewer ready to accept a pinch and close.
  func testViewerReturnsFromPullAndPinch() {
    continueAfterFailure = false
    let app = launch(flags: ["-record-test-view-identity", "-record-test-motion"])
    let meal = app.buttons["record.meal.open"]
    XCTAssertTrue(meal.waitForExistence(timeout: 10))
    meal.tap()
    let photo = app.buttons["record.meal.photo"]
    XCTAssertTrue(photo.waitForExistence(timeout: 8))
    photo.tap()
    let close = app.buttons["record.viewer.close"]
    XCTAssertTrue(close.waitForExistence(timeout: 6))
    let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    center.press(
      forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 0, dy: 44)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(close.exists)
    app.pinch(withScale: 1.4, velocity: 1)
    XCTAssertTrue(
      app.descendants(matching: .any)["tests.photoZoomed:1"].waitForExistence(timeout: 6))
    // XCTest starts the two pinches at different separations, so use a full contraction.
    app.pinch(withScale: 0.2, velocity: -1)
    XCTAssertTrue(
      app.descendants(matching: .any)["tests.photoZoomed:0"].waitForExistence(timeout: 6))
    XCTAssertTrue(close.exists)
    center.press(
      forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 0, dy: 145)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(photo.waitForExistence(timeout: 6))
    XCTAssertTrue(close.waitForNonExistence(timeout: 6))
  }

  /// A short pull over a focused search field leaves its keyboard and layout in place.
  func testCameraPlacePullKeepsKeyboardLayout() {
    continueAfterFailure = false
    let app = launch()
    openCamera(app)
    take(app)
    permitSystemQuestion()
    let place = app.buttons["record.place"]
    XCTAssertTrue(place.waitForExistence(timeout: 8))
    place.tap()
    let field = app.textFields["record.shop.search"]
    XCTAssertTrue(field.waitForExistence(timeout: 8))
    field.tap()
    field.typeText("Fixture")
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
    let top = field.frame.minY
    let point = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: field.frame.midX, dy: top - 14))
    point.press(
      forDuration: 0.1, thenDragTo: point.withOffset(CGVector(dx: 0, dy: 42)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(waitFor { field.exists && abs(field.frame.minY - top) < 3 })
    XCTAssertTrue(keyboard.exists)
    XCTAssertEqual(field.value as? String, "Fixture")
  }

  /// Opening and closing a meal does not recreate the page or accessory.
  func testMealSheetKeepsBackgroundViewState() {
    let app = launch(flags: ["-record-test-view-identity"])
    let page = app.signals("tests.record.pageIdentity").firstMatch
    let band = app.signals("tests.record.bandIdentity").firstMatch
    let open = app.buttons["record.meal.open"]
    XCTAssertTrue(open.waitForExistence(timeout: 12))
    XCTAssertTrue(page.exists)
    XCTAssertTrue(band.exists)
    let pageBefore = page.identifier
    let bandBefore = band.identifier
    open.tap()
    // The strip stays in the tree under the sheet: only the grid's going says the sheet closed.
    let photo = app.buttons["record.meal.photo"].firstMatch
    XCTAssertTrue(photo.waitForExistence(timeout: 8))
    dismissMeal(app)
    XCTAssertTrue(photo.waitForNonExistence(timeout: 8))
    XCTAssertTrue(open.waitForExistence(timeout: 8))
    XCTAssertEqual(page.identifier, pageBefore)
    XCTAssertEqual(band.identifier, bandBefore)
  }

  /// Returning from zoom does not recreate the grid or change the sheet's scroll position.
  func testMealViewerKeepsGridAndScrollPosition() throws {
    continueAfterFailure = false
    let app = launch(flags: ["-record-test-long-meal", "-record-test-view-identity"])
    let grid = app.signals("tests.record.gridIdentity").firstMatch
    let open = app.buttons["record.meal.open"]
    XCTAssertTrue(open.waitForExistence(timeout: 12))
    open.tap()
    XCTAssertTrue(grid.waitForExistence(timeout: 8))
    let gridBefore = grid.identifier
    let photos = app.buttons.matching(identifier: "record.meal.photo")
    let title = app.descendants(matching: .any)["record.meal.title"].firstMatch
    let initialY = title.frame.midY
    let sheet = app.scrollViews.containing(
      NSPredicate(format: "identifier == %@", "record.meal.photo")
    ).firstMatch
    sheet.swipeUp()
    let target = try XCTUnwrap(
      photos.allElementsBoundByIndex.enumerated().first { _, button in
        button.isHittable
          && sheet.frame.insetBy(dx: 0, dy: 70).contains(
            CGPoint(x: button.frame.midX, y: button.frame.midY))
      })
    let y = target.element.frame.midY
    XCTAssertTrue(!title.exists || title.frame.midY < initialY - 40)
    target.element.tap()
    let viewerClose = app.buttons["record.viewer.close"]
    XCTAssertTrue(viewerClose.waitForExistence(timeout: 8))
    viewerClose.tap()
    XCTAssertTrue(viewerClose.waitForNonExistence(timeout: 8))
    let restored = photos.element(boundBy: target.offset)
    XCTAssertTrue(restored.waitForExistence(timeout: 8))
    XCTAssertEqual(restored.frame.midY, y, accuracy: 2)
    sheet.swipeDown()
    XCTAssertTrue(grid.waitForExistence(timeout: 8))
    XCTAssertEqual(grid.identifier, gridBefore)
  }

  /// Taps the visible part of the full-screen dismiss button above the sheet.
  private func dismissMeal(_ app: XCUIApplication, controlID: String = "record.meal") {
    let backdrop = app.buttons["\(controlID).backdrop"]
    let close = app.buttons["\(controlID).close"]
    XCTAssertTrue(waitFor(timeout: 8) { backdrop.exists || close.exists })
    if backdrop.exists {
      backdrop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
    } else {
      close.tap()
    }
  }

  /// Keeps the two preview buttons separate on the Duo's wide inner display.
  func testDuoBookPlacesRetakeBelowSave() throws {
    try XCTSkipUnless(TestDevice.isDuo, "Requires the iPhone Duo simulator")
    try Hinge.setAngle(Hinge.open)
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    addTeardownBlock { @MainActor in try Hinge.setAngle(Hinge.closed) }
    let app = launch()
    let window = app.windows.firstMatch
    XCTAssertTrue(waitFor(timeout: 10) { window.frame.width > window.frame.height })
    openCamera(app)
    take(app)
    permitSystemQuestion()
    let save = app.buttons["record.save"]
    let retake = app.buttons["record.retake"]
    XCTAssertTrue(waitFor(timeout: 8) { save.exists && save.isEnabled && retake.exists })
    XCTAssertEqual(save.frame.midX, retake.frame.midX, accuracy: 1)
    XCTAssertGreaterThan(retake.frame.minY, save.frame.maxY)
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
    let retake = app.buttons["record.retake"]
    let close = app.buttons["camera.close"]
    let saveButton = app.buttons["record.save"]
    XCTAssertTrue(retake.waitForExistence(timeout: 6))
    XCTAssertFalse(close.exists)
    XCTAssertEqual(retake.frame.width, saveButton.frame.width, accuracy: 1)
    XCTAssertEqual(retake.frame.height, saveButton.frame.height, accuracy: 1)
    XCTAssertLessThan(retake.frame.midX, saveButton.frame.midX)
    retake.tap()
    XCTAssertTrue(close.waitForExistence(timeout: 6))
    XCTAssertFalse(saveButton.exists)
    XCTAssertFalse(retake.exists)
    waitForLabel(homeName, on: place)
    take(app)
    XCTAssertTrue(saveButton.waitForExistence(timeout: 10))
    waitForLabel(homeName, on: place)
    app.terminate()
    app.launch()
    XCTAssertTrue(saveButton.waitForExistence(timeout: 12))
    XCTAssertFalse(close.exists)
    waitForLabel(homeName, on: place)
    save(app)
  }

  /// A recovered preview must appear automatically after Notification Center interrupts launch.
  func testRecoveredPreviewReturnsAfterInactiveLaunch() {
    continueAfterFailure = false
    let app = launch()
    openCamera(app)
    take(app)
    XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 8))
    permitSystemQuestion()

    app.terminate()
    app.launchArguments.append("-record-test-delay-recovery")
    app.launch()
    let waiting = app.descendants(matching: .any)["tests.recordRecoveryWaiting"].firstMatch
    XCTAssertTrue(waiting.waitForExistence(timeout: 12))
    let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let top = system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0))
    let center = system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
    top.press(forDuration: 0.05, thenDragTo: center)
    RunLoop.current.run(until: .now.addingTimeInterval(8))
    app.activate()
    XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 12))
  }

  /// Keeps the protected capture until a retake has a replacement or the finder is closed.
  func testRelaunchBeforeReplacement() {
    let app = launch()
    openCamera(app)
    take(app)
    permitSystemQuestion()
    let retake = app.buttons["record.retake"]
    XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 10))
    retake.tap()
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
    let openMeal = app.buttons["record.meal.open"]
    let later = String(localized: .syncLater)
    XCTAssertTrue(waitFor(timeout: 6) { openMeal.exists && openMeal.label.contains(later) })
    openMeal.tap()
    XCTAssertTrue(app.staticTexts[String(localized: .mealUnsentTitle)].waitForExistence(timeout: 6))
    // The count and its counter are joined by an invisible U+2060 on screen.
    let note = "1" + String(localized: .mealDishes) + String(localized: .mealUnsentNote)
    XCTAssertTrue(
      waitFor(timeout: 6) {
        app.staticTexts.allElementsBoundByIndex.contains {
          $0.label.replacingOccurrences(of: "\u{2060}", with: "") == note
        }
      })
    app.terminate()
    let full = launch(flags: ["-record-storage-full"])
    openCamera(full, expectReady: false)
    let shutter = full.buttons["camera.shutter"]
    XCTAssertTrue(!shutter.exists || !shutter.isEnabled)
    XCTAssertTrue(full.buttons["camera.retry"].waitForExistence(timeout: 6))
  }

  private func removalConfirmation(in app: XCUIApplication) -> XCUIElement {
    app.alerts.buttons.matching(identifier: "record.removeItem.confirm").firstMatch
  }

  private func damagedPhotoAlert(in app: XCUIApplication) -> XCUIElement {
    // The system supplies the single OK action without a custom identifier.
    app.alerts[String(localized: .syncUnsavedLostTitle)].firstMatch
  }

  /// Waits for the stored place to replace the previous visible text.
  private func waitForLabel(_ label: String, on button: XCUIElement) {
    let match = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", label), object: button)
    XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed)
  }

  /// Launches a fresh database, or reuses only the ID explicitly supplied by this case.
  private func launch(id: String = UUID().uuidString, flags: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    // The window otherwise reopens the tab that the previous test left open.
    app.launchArguments = ["-record-test", id, "-uiTestFreshWindow"] + flags
    app.launch()
    return app
  }

  /// Uses the bottom accessory's product entry.
  private func openCamera(_ app: XCUIElement, expectReady: Bool = true) {
    let add = app.buttons["record.add"]
    // It is there behind the camera too, until the camera has gone.
    XCTAssertTrue(waitFor(timeout: 12) { add.exists && add.isHittable })
    add.tap()
    let shoot = app.buttons["record.shoot"]
    XCTAssertTrue(shoot.waitForExistence(timeout: 8))
    shoot.tap()
    if expectReady { XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 8)) }
  }

  /// Waits for a usable shutter and presses it once.
  private func take(_ app: XCUIElement) {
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

}

#if INTERNAL && targetEnvironment(simulator)
  extension RecordScreenTests {
    /// Removing the last item elsewhere dismisses both the place picker and the meal sheet.
    func testPlacePickerClosesWithRemotelyRemovedMeal() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let subject = syncSubject()
      let installation = UUID()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      let owner = try await peer(base, subject: subject)
      let meal = try await waitForPeerItems(owner, count: 1)
      let band = app.buttons["record.meal.open"]
      XCTAssertTrue(band.waitForExistence(timeout: 12))
      band.tap()
      let place = app.buttons["record.meal.place"]
      XCTAssertTrue(place.waitForExistence(timeout: 8))
      place.tap()
      let query = app.textFields["record.shop.search"]
      XCTAssertTrue(query.waitForExistence(timeout: 8))

      let item = try XCTUnwrap(meal.items.first?.id)
      _ = try await owner.storage.removeItem(item, request: readRequest(mealID: meal.id))
      try await publishPeerChanges(owner)
      setFixtureOnline(false, installation: installation, app: app)
      setFixtureOnline(true, installation: installation, app: app)

      XCTAssertTrue(query.waitForNonExistence(timeout: 15))
      XCTAssertTrue(
        app.descendants(matching: .any)["record.meal.title"].firstMatch.waitForNonExistence(
          timeout: 6))
      XCTAssertTrue(band.waitForNonExistence(timeout: 6))
      XCTAssertTrue(app.buttons["record.add"].isHittable)
    }

    /// A print must become visible even if its camera goes behind another app during a save.
    func testBandPrintSurvivesBackgroundSaveAndImmediateReopening() {
      continueAfterFailure = false
      let app = launch(flags: ["-record-test-delay-save"])
      openCamera(app)
      take(app)
      permitSystemQuestion()
      let save = app.buttons["record.save"]
      XCTAssertTrue(waitFor(timeout: 8) { save.exists && save.isEnabled })
      save.tap()
      XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
      XCTAssertTrue(
        waitFor { app.state == .runningBackground || app.state == .runningBackgroundSuspended })
      app.activate()
      XCTAssertTrue(save.waitForNonExistence(timeout: 8))
      XCTAssertTrue(app.buttons["camera.close"].waitForNonExistence(timeout: 8))
      openCamera(app)
      app.buttons["camera.close"].tap()
      let band = app.buttons["record.meal.open"]
      XCTAssertTrue(waitFor(timeout: 12) { containsPicture(band, printOnly: true) })
    }

    /// Exercises both account boundaries and the authenticated receiver through the normal screens.
    func testLiveSyncReconnectAndAccountIsolation() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      setFixtureOnline(false, installation: installation, app: app)
      openCamera(app)
      take(app)
      save(app)
      permitSystemQuestion()
      let offlineMeal = app.buttons["record.meal.open"]
      let later = String(localized: .syncLater)
      XCTAssertTrue(
        waitFor(timeout: 12) { offlineMeal.exists && offlineMeal.label.contains(later) })
      openCamera(app)
      take(app)
      XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 8))
      sendFixtureEvent("dismiss-camera", installation: installation)
      XCTAssertTrue(app.buttons["settings.open"].waitForExistence(timeout: 8))
      showSignOut(app)
      XCTAssertTrue(app.alerts[String(localized: .settingsUnsentQuestion)].exists)
      XCTAssertTrue(
        app.alerts.staticTexts.matching(
          NSPredicate(
            format: "label CONTAINS %@", String(localized: .settingsUnsavedMessage))
        ).firstMatch.exists)
      confirmSignOut(app)
      app.terminate()

      let other = launchSync(base, installation: installation, subject: syncSubject())
      signIn(other)
      XCTAssertFalse(other.buttons["record.meal.open"].exists)
      openCamera(other)
      XCTAssertTrue(other.buttons["camera.shutter"].exists)
      XCTAssertFalse(other.buttons["record.save"].exists)
      other.buttons["camera.close"].tap()
      showSignOut(other)
      confirmSignOut(other)
      other.terminate()

      let restored = launchSync(base, installation: installation, subject: subject)
      signIn(restored)
      let saveDraft = restored.buttons["record.save"]
      XCTAssertTrue(saveDraft.waitForExistence(timeout: 12))
      save(restored)
      XCTAssertTrue(restored.buttons["record.meal.open"].waitForExistence(timeout: 12))
      let owner = try await peer(base, subject: subject)
      let meal = try await waitForPeerItems(owner, count: 2)
      XCTAssertEqual(meal.items.count, 2)
      restored.terminate()

      let second = UUID()
      let received = launchSync(base, installation: second, subject: subject)
      signIn(received)
      let openMeal = received.buttons["record.meal.open"]
      XCTAssertTrue(openMeal.waitForExistence(timeout: 25))
      openMeal.tap()
      let photos = received.buttons.matching(identifier: "record.meal.photo")
      XCTAssertTrue(waitFor(timeout: 12) { photos.count == 2 })
      XCTAssertTrue(waitFor(timeout: 20) { containsPicture(photos.firstMatch) })
      photos.firstMatch.tap()
      let closePhoto = received.buttons["record.viewer.close"]
      XCTAssertTrue(closePhoto.waitForExistence(timeout: 8))
      XCTAssertTrue(waitFor(timeout: 12) { containsPicture(received) })
      closePhoto.tap()
      setFixtureOnline(false, installation: second, app: received)
      received.buttons["record.meal.place"].tap()
      let home = received.buttons["record.place.home"]
      XCTAssertTrue(home.waitForExistence(timeout: 8))
      let homeLabel = home.label
      home.tap()
      let title = received.descendants(matching: .any)["record.meal.title"].firstMatch
      waitForLabel(homeLabel, on: title)
      let peerPlace = "Fixture Cafe"
      _ = try await owner.storage.changeMealPlace(
        shown: meal, place: .newShop(id: RecordClock.id(), name: peerPlace),
        atMs: RecordClock.milliseconds())
      try await publishPeerChanges(owner)
      setFixtureOnline(true, installation: second, app: received)
      waitForLabel(peerPlace, on: title)

      received.buttons["record.meal.more"].firstMatch.tap()
      received.buttons["record.meal.remove"].tap()
      let confirm = removalConfirmation(in: received)
      XCTAssertTrue(confirm.waitForExistence(timeout: 8))
      let target = try XCTUnwrap(meal.items.first?.id)
      _ = try await owner.storage.removeItem(target, request: readRequest(mealID: meal.id))
      try await publishPeerChanges(owner)
      setFixtureOnline(false, installation: second, app: received)
      setFixtureOnline(true, installation: second, app: received)
      XCTAssertTrue(confirm.waitForNonExistence(timeout: 15))
      XCTAssertTrue(waitFor(timeout: 12) { photos.count == 1 })
    }

    /// Receives an earlier meal whose sheet allows changing its place and removing its item.
    func testLiveSyncEarlierMeal() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let subject = syncSubject()
      try await publishEarlierSingleDish(base, subject: subject, rated: true)

      let app = launchSync(base, installation: UUID(), subject: subject)
      signIn(app)
      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(strip.waitForExistence(timeout: 20))
      XCTAssertTrue(strip.label.contains(String(localized: .mealEarlier)))
      strip.tap()
      XCTAssertTrue(app.buttons["record.meal.photo"].firstMatch.waitForExistence(timeout: 8))
      let menu = app.buttons["record.meal.more"].firstMatch
      XCTAssertTrue(menu.waitForExistence(timeout: 5))
      XCTAssertTrue(app.buttons["record.meal.place"].exists)
      menu.tap()
      XCTAssertTrue(app.buttons["record.dish.edit"].waitForExistence(timeout: 5))
      XCTAssertTrue(app.buttons["record.meal.remove"].waitForExistence(timeout: 5))
    }

    func testLiveSyncSingleDishQuestionOpensTheFeelingPickerOnce() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let subject = syncSubject()
      try await publishEarlierSingleDish(base, subject: subject)
      let app = launchSync(base, installation: UUID(), subject: subject)
      signIn(app)
      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(
        waitFor(timeout: 20) {
          strip.exists && strip.label.contains(String(localized: .dishFeelingAsk))
        })
      strip.tap()
      let decline = app.buttons["record.feeling.declined"]
      XCTAssertTrue(decline.waitForExistence(timeout: 8))
      decline.tap()
      XCTAssertTrue(decline.waitForNonExistence(timeout: 8))
      app.buttons["record.meal.backdrop"].tap()
      XCTAssertTrue(
        waitFor(timeout: 8) {
          strip.isHittable && !strip.label.contains(String(localized: .dishFeelingAsk))
        })
      strip.tap()
      XCTAssertTrue(app.buttons["record.dish.feeling"].firstMatch.waitForExistence(timeout: 8))
      XCTAssertFalse(decline.exists)
    }

    func testLiveSyncWrittenDishInQuestionBandAndSettings() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: syncSubject(), earlierWrittenDish: true)
      signIn(app)

      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(
        waitFor(timeout: 25) {
          strip.exists && strip.label.contains(String(localized: .dishFeelingAsk))
        })
      attachWrittenSurface(strip.screenshot(), name: "Written item in the question band")

      // A dish without a photo leaves at once, so it stays pending only without a connection.
      setFixtureOnline(false, installation: installation, app: app)
      let name = openWriter(in: app)
      name.typeText("Toast")
      let save = app.buttons["write.save"]
      XCTAssertTrue(waitFor { save.isEnabled })
      save.tap()
      XCTAssertTrue(name.waitForNonExistence(timeout: 10))

      let settings = app.buttons["settings.open"]
      XCTAssertTrue(settings.waitForExistence(timeout: 8))
      settings.tap()
      let pending = app.descendants(matching: .any)["sync.settings.pending"].firstMatch
      XCTAssertTrue(pending.waitForExistence(timeout: 15))
      XCTAssertTrue(pending.staticTexts["Toast"].exists || app.staticTexts["Toast"].exists)
      attachWrittenSurface(app.screenshot(), name: "Written item pending in sync settings")
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(pending.waitForNonExistence(timeout: 15))
    }

    private func attachWrittenSurface(_ screenshot: XCUIScreenshot, name: String) {
      let attachment = XCTAttachment(screenshot: screenshot)
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
    }

    private func publishEarlierSingleDish(_ base: URL, subject: String, rated: Bool = false)
      async throws
    {
      let owner = try await peer(base, subject: subject)
      let time = RecordClock.milliseconds() - 4 * 60 * 60 * 1_000
      let capture = CaptureContext(
        itemID: RecordClock.id(at: time), photoID: RecordClock.id(at: time), atMs: time,
        offsetMinutes: TimeZone.current.secondsFromGMT() / 60, timeZone: nil, position: nil,
        appVersion: "1", build: 478, installID: try await owner.storage.recordInstallID())
      let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 32))
        .jpegData(withCompressionQuality: 0.9) { _ in }
      _ = try await owner.storage.protect(image, capture: capture)
      let request = RecordReadRequest(
        nowMs: time, offsetMinutes: capture.offsetMinutes, online: false,
        preview: .init(capture: capture, newMealID: RecordClock.id(at: time)))
      let projected = try await owner.storage.recordSnapshot(request)
      let shown = try XCTUnwrap(projected.preview)
      _ = try await owner.storage.save(capture: capture, shown: shown, atMs: time)
      if rated {
        var edit = RecordEditDraftPayload(
          start: try await owner.storage.itemEditContext(capture.itemID))
        edit.setFeelingAnswer(.like, answeredAt: time)
        _ = try await owner.storage.completeItemEdit(
          edit, expectedRevision: 0, unnamedLabel: "", atMs: time,
          offsetMinutes: TimeZone.current.secondsFromGMT() / 60)
      }
      try await publishPeerChanges(owner)
    }

    func testLiveSyncDishDraftMovesToForegroundWindow() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: syncSubject(), multipleWindows: true,
        closesWindow: true)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      openSecondWindow(app, installation: installation)
      selectRecordWindow(2, app: app, installation: installation)
      let second = recordWindow(app, number: 2)
      openDishCard(in: second)
      let input = second.textViews["record.dish.nameInput"]
      input.tap()
      input.typeText("window fixture")
      closeSecondWindow(app, installation: installation)
      let first = recordWindow(app, number: 1)
      let recovered = first.textViews["record.dish.nameInput"]
      XCTAssertTrue(recovered.waitForExistence(timeout: 12))
      XCTAssertEqual(recovered.value as? String, "window fixture")
      first.buttons["record.dish.done"].tap()
      let strip = first.buttons["record.meal.open"]
      XCTAssertTrue(waitFor(timeout: 10) { strip.exists && strip.isHittable })
      strip.tap()
      let name = first.staticTexts["record.dish.name"].firstMatch
      XCTAssertTrue(waitFor(timeout: 8) { name.exists && name.label == "window fixture" })
    }

    func testLiveSyncDishDraftSurvivesLogout() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: syncSubject(), multipleWindows: true)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      openSecondWindow(app, installation: installation)
      selectRecordWindow(2, app: app, installation: installation)
      let second = recordWindow(app, number: 2)
      openDishCard(in: second)
      let input = second.textViews["record.dish.nameInput"]
      input.tap()
      input.typeText("logout fixture")
      selectRecordWindow(1, app: app, installation: installation)
      let first = recordWindow(app, number: 1)
      showSignOut(first)
      confirmSignOut(first)
      signIn(first)
      let restored = first.textViews["record.dish.nameInput"]
      XCTAssertTrue(restored.waitForExistence(timeout: 15))
      XCTAssertEqual(restored.value as? String, "logout fixture")
    }

    func testLiveSyncDishDraftSurvivesSessionExpiry() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(
        base, installation: installation, subject: subject, multipleWindows: true)
      signIn(app)
      openSecondWindow(app, installation: installation)
      let first = recordWindow(app, number: 1)
      let second = recordWindow(app, number: 2)
      selectRecordWindow(1, app: app, installation: installation)
      openCamera(first)
      take(first)
      save(app)
      openDishCard(in: app)
      let input = first.textViews["record.dish.nameInput"]
      let name = "expiry fixture"  // check-literals: allow test input
      input.tap()
      input.typeText(name)
      try await expireFixtureSession(base, subject: subject)
      sendFixtureEvent("offline", installation: installation)
      XCTAssertTrue(waitFor(timeout: 8) { fixtureConnectivity(in: app, online: false) })
      sendFixtureEvent("online", installation: installation)
      XCTAssertTrue(waitFor(timeout: 15) { fixtureConnectivity(in: app, allowsSync: false) })
      XCTAssertEqual(input.value as? String, name)
      selectRecordWindow(2, app: app, installation: installation)
      openReauthentication(second)
      signIn(second)
      let restored = second.textViews["record.dish.nameInput"]
      XCTAssertTrue(restored.waitForExistence(timeout: 15))
      XCTAssertEqual(restored.value as? String, name)
    }

    func testLiveSyncOpenFeelingCanSaveAfterSessionExpiry() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      app.buttons["record.meal.open"].tap()
      let feeling = app.buttons["record.dish.feeling"].firstMatch
      XCTAssertTrue(feeling.waitForExistence(timeout: 8))
      feeling.tap()
      let love = app.buttons["record.feeling.love"]
      XCTAssertTrue(love.waitForExistence(timeout: 8))
      try await expireFixtureSession(base, subject: subject)
      setFixtureOnline(false, installation: installation, app: app)
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(waitFor(timeout: 15) { fixtureConnectivity(in: app, allowsSync: false) })
      XCTAssertTrue(love.isEnabled)
      love.tap()
      openReauthentication(app)
      signIn(app)
      app.buttons["record.meal.open"].tap()
      XCTAssertTrue(feeling.waitForExistence(timeout: 12))
      XCTAssertTrue(feeling.label.contains(String(localized: .feelingLove)))
    }

    func testLiveSyncDishCardClosesAfterRemoteRemoval() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      let owner = try await peer(base, subject: subject)
      let meal = try await waitForPeerItems(owner, count: 1)
      setFixtureOnline(false, installation: installation, app: app)
      openDishCard(in: app)
      let field = app.textViews["record.dish.nameInput"]
      field.tap()
      field.typeText("removed fixture")
      let item = try XCTUnwrap(meal.items.first?.id)
      _ = try await owner.storage.removeItem(item, request: readRequest(mealID: meal.id))
      try await publishPeerChanges(owner)
      sendFixtureEvent("online", installation: installation)
      let alert = app.alerts[String(localized: .dishGone)]
      XCTAssertTrue(alert.waitForExistence(timeout: 15))
      XCTAssertTrue(alert.buttons[String(localized: .dishGoneCopy)].exists)
      alert.buttons[String(localized: .dishGoneClose)].firstMatch.tap()
      XCTAssertTrue(field.waitForNonExistence(timeout: 8))
      XCTAssertTrue(app.buttons["record.meal.open"].waitForNonExistence(timeout: 8))
    }

    func testLiveSyncReopensRemovedMealMemoAfterRelaunch() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      let owner = try await peer(base, subject: subject)
      let meal = try await waitForPeerItems(owner, count: 1)

      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(strip.waitForExistence(timeout: 12))
      strip.tap()
      let title = app.buttons["record.meal.title"]
      XCTAssertTrue(title.waitForExistence(timeout: 8))
      title.tap()
      let memo = app.buttons["days.review.mealMemo"]
      XCTAssertTrue(memo.waitForExistence(timeout: 8))
      memo.tap()
      let input = app.textViews["days.memo.input"]
      XCTAssertTrue(input.waitForExistence(timeout: 8))
      input.tap()
      input.typeText("uncommitted meal memo")
      let item = try XCTUnwrap(meal.items.first?.id)
      _ = try await owner.storage.removeItem(item, request: readRequest(mealID: meal.id))
      try await publishPeerChanges(owner)
      reconnectFixture(app, installation: installation)
      let alert = app.alerts[String(localized: .daysMemoGone)]
      XCTAssertTrue(alert.waitForExistence(timeout: 18))
      XCUIDevice.shared.press(.home)
      app.terminate()

      // The fixture's credentials do not survive the restart. The card opens over the tabs.
      app.launch()
      XCTAssertTrue(alert.waitForExistence(timeout: 18))
      XCTAssertTrue(alert.buttons[String(localized: .dishGoneCopy)].exists)
      XCTAssertEqual(input.value as? String, "uncommitted meal memo")
      alert.buttons[String(localized: .dishGoneClose)].firstMatch.tap()
      XCTAssertTrue(input.waitForNonExistence(timeout: 8))
    }

    func testLiveSyncMealMemoResumesAfterAReplacementArrives() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      let remover = try await peer(base, subject: subject)
      let meal = try await waitForPeerItems(remover, count: 1)
      let replacing = try await peer(base, subject: subject)
      _ = try await waitForPeerItems(replacing, count: 1)
      let time = RecordClock.milliseconds()
      let capture = CaptureContext(
        itemID: RecordClock.id(at: time), photoID: RecordClock.id(at: time), atMs: time,
        offsetMinutes: TimeZone.current.secondsFromGMT() / 60, timeZone: nil, position: nil,
        appVersion: "1", build: 478, installID: try await replacing.storage.recordInstallID())
      let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 32))
        .jpegData(withCompressionQuality: 0.9) { _ in }
      _ = try await replacing.storage.protect(image, capture: capture, intent: .init(mode: .join))
      let projection = try await replacing.storage.recordSnapshot(
        .init(
          nowMs: time, offsetMinutes: capture.offsetMinutes, online: false,
          preview: .init(capture: capture, newMealID: RecordClock.id(at: time))))
      let shown = try XCTUnwrap(projection.preview)
      XCTAssertEqual(shown.mealID, meal.id)
      _ = try await replacing.storage.save(capture: capture, shown: shown, atMs: time)

      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(strip.waitForExistence(timeout: 12))
      strip.tap()
      let title = app.buttons["record.meal.title"]
      XCTAssertTrue(title.waitForExistence(timeout: 8))
      title.tap()
      let memo = app.buttons["days.review.mealMemo"]
      XCTAssertTrue(memo.waitForExistence(timeout: 8))
      memo.tap()
      let input = app.textViews["days.memo.input"]
      XCTAssertTrue(input.waitForExistence(timeout: 8))
      input.tap()
      input.typeText("before replacement")

      let item = try XCTUnwrap(meal.items.first?.id)
      setFixtureOnline(false, installation: installation, app: app)
      _ = try await remover.storage.removeItem(item, request: readRequest(mealID: meal.id))
      try await publishPeerChanges(remover)
      setFixtureOnline(true, installation: installation, app: app)
      let gone = app.alerts[String(localized: .daysMemoGone)]
      XCTAssertTrue(gone.waitForExistence(timeout: 15))
      setFixtureOnline(false, installation: installation, app: app)
      try await publishPeerChanges(replacing)
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(gone.waitForNonExistence(timeout: 15))
      XCTAssertTrue(input.exists)
      XCTAssertEqual(input.value as? String, "before replacement")
      input.tap()
      input.typeText(" and after")
      app.buttons["record.dish.done"].tap()
      XCTAssertTrue(input.waitForNonExistence(timeout: 8))
    }

    private func openDishCard(in window: XCUIElement) {
      let strip = window.buttons["record.meal.open"]
      XCTAssertTrue(strip.waitForExistence(timeout: 12))
      strip.tap()
      let more = window.buttons["record.meal.more"].firstMatch
      XCTAssertTrue(more.waitForExistence(timeout: 8))
      more.tap()
      let edit = window.buttons["record.dish.edit"]
      XCTAssertTrue(edit.waitForExistence(timeout: 5))
      edit.tap()
      XCTAssertTrue(window.textViews["record.dish.nameInput"].waitForExistence(timeout: 8))
    }

    func testLiveSyncReviewShowsOfflineDishBadgeUntilSynced() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(base, installation: installation, subject: syncSubject())
      signIn(app)
      setFixtureOnline(false, installation: installation, app: app)
      openCamera(app)
      take(app)
      permitSystemQuestion()
      let save = app.buttons["record.save"]
      XCTAssertTrue(waitFor { save.exists && save.isEnabled })
      save.tap()
      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(strip.waitForExistence(timeout: 10))
      strip.tap()
      let sheetBadge = app.staticTexts["record.dish.unsent"]
      XCTAssertTrue(sheetBadge.waitForExistence(timeout: 5))
      app.buttons["record.meal.title"].tap()
      let reviewBadge = app.staticTexts["days.review.unsent"]
      XCTAssertTrue(reviewBadge.waitForExistence(timeout: 3))
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(reviewBadge.waitForNonExistence(timeout: 15))
    }

    func testLiveSyncOfflineBandSaysSyncLater() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(base, installation: installation, subject: syncSubject())
      signIn(app)
      setFixtureOnline(false, installation: installation, app: app)
      openCamera(app)
      take(app)
      save(app)
      let meal = app.buttons["record.meal.open"]
      XCTAssertTrue(
        waitFor(timeout: 10) {
          meal.exists && meal.label.contains(String(localized: .syncLater))
        })
    }

    func testLiveSyncExpiredNoticeOpensReauthentication() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      try await expireFixtureSession(base, subject: subject)
      setFixtureOnline(false, installation: installation, app: app)
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(waitFor(timeout: 15) { fixtureConnectivity(in: app, allowsSync: false) })
      let notice = app.descendants(matching: .any).matching(identifier: "days.sync.notice")
        .firstMatch
      XCTAssertTrue(notice.waitForExistence(timeout: 10))
      notice.tap()
      XCTAssertTrue(app.buttons["expired.close"].waitForExistence(timeout: 5))
      signIn(app)
      XCTAssertTrue(notice.waitForNonExistence(timeout: 10))
    }

    func testLiveSyncSettingsRetriesUnknownFailure() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase().appending(path: "ui-retry")
      let app = launchSync(base, installation: UUID(), subject: syncSubject())
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      let settings = app.buttons["settings.open"]
      XCTAssertTrue(settings.waitForExistence(timeout: 10))
      settings.tap()
      let retry = app.buttons["sync.settings.retry"]
      XCTAssertTrue(retry.waitForExistence(timeout: 15))
      var resume = URLRequest(url: base.appending(path: "__record_ui_resume"))
      resume.httpMethod = "POST"
      let (_, response) = try await URLSession.shared.data(for: resume)
      XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
      retry.tap()
      XCTAssertTrue(
        app.descendants(matching: .any)["sync.settings.done"].firstMatch
          .waitForExistence(timeout: 15))
    }

    /// Reconnects without relaunching and counts an offline deletion in the logout warning.
    func testLiveSyncOnlineClearsBadgeAndCountsRemoval() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      setFixtureOnline(false, installation: installation, app: app)
      openCamera(app)
      take(app)
      save(app)
      permitSystemQuestion()
      let openMeal = app.buttons["record.meal.open"]
      let later = String(localized: .syncLater)
      let unsent = String(localized: .mealUnsent)
      XCTAssertTrue(waitFor(timeout: 10) { openMeal.exists && openMeal.label.contains(later) })
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(
        waitFor(timeout: 15) {
          openMeal.exists && !openMeal.label.contains(later) && !openMeal.label.contains(unsent)
        })
      let owner = try await peer(base, subject: subject)
      _ = try await waitForPeerItems(owner, count: 1)
      setFixtureOnline(false, installation: installation, app: app)
      openMeal.tap()
      app.buttons["record.meal.more"].firstMatch.tap()
      app.buttons["record.meal.remove"].tap()
      removalConfirmation(in: app).tap()
      XCTAssertTrue(openMeal.waitForNonExistence(timeout: 12))
      showSignOut(app)
      XCTAssertTrue(
        app.alerts[String(localized: .settingsUnsentQuestion)].waitForExistence(timeout: 8))
      XCTAssertTrue(
        app.alerts.staticTexts.matching(
          NSPredicate(
            format: "label CONTAINS %@", "1" + String(localized: .mealDishes))
        ).firstMatch.exists)
      sendFixtureEvent("online", installation: installation)
      try await waitForPeerRemoval(owner)
      let frozenWarning = app.alerts[String(localized: .settingsUnsentQuestion)]
      XCTAssertTrue(frozenWarning.exists)
      frozenWarning.buttons["signOut.confirm"].firstMatch.tap()
      let ordinaryQuestion = app.alerts[String(localized: .settingsSignOutQuestion)]
      XCTAssertTrue(ordinaryQuestion.waitForExistence(timeout: 15))
      confirmSignOut(app)
    }

    func testLiveSyncOfflineRemovalDoesNotResurrect() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let subject = syncSubject()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: subject, multipleWindows: true)
      signIn(app)
      setFixtureOnline(false, installation: installation, app: app)
      openCamera(app)
      take(app)
      save(app)
      let saved = try await probeRecords(app, installation: installation, items: 1)
      XCTAssertFalse(saved.originals.isEmpty)
      openStripRemoval(app)
      removalConfirmation(in: app).tap()
      XCTAssertTrue(app.buttons["record.meal.open"].waitForNonExistence(timeout: 12))
      let removed = try await probeRecords(app, installation: installation, items: 0, originals: 0)
      XCTAssertTrue(removed.originals.isEmpty)
      setFixtureOnline(true, installation: installation, app: app)
      waitForSettingsDone(app)

      let server = try await integrationProjection(base, subject: subject)
      let original = try XCTUnwrap(saved.originals.first)
      let identifiers = (original as NSString).deletingPathExtension.split(separator: "_")
        .compactMap { UUID(uuidString: String($0)) }
      XCTAssertEqual(identifiers.count, 2)
      XCTAssertEqual(server.removed, Array(identifiers.prefix(1)))
      XCTAssertEqual(server.retiredPhotos, Array(identifiers.suffix(1)))
      XCTAssertTrue(server.items.isEmpty)
      XCTAssertTrue(server.photoRows.isEmpty)
      XCTAssertTrue(server.objects.isEmpty)
      let receiver = try await peer(base, subject: subject)
      try await receiver.sync.synchronize()
      let status = try await receiver.storage.syncStatus()
      XCTAssertFalse(status.restoring)
      XCTAssertEqual(status.totalCount, 0)
      closeIntegrationSettings(app)
      XCTAssertFalse(app.buttons["record.meal.open"].exists)
    }

    func testLiveSyncDuplicateRemovalAndAdditionDuringMealConfirmation() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let subject = syncSubject()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: subject, multipleWindows: true)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      let other = try await peer(base, subject: subject)
      let shared = try await waitForPeerItems(other, count: 1)
      let sharedID = try XCTUnwrap(shared.items.first?.id)
      setFixtureOnline(false, installation: installation, app: app)
      openStripRemoval(app)
      removalConfirmation(in: app).tap()
      XCTAssertTrue(app.buttons["record.meal.open"].waitForNonExistence(timeout: 12))
      _ = try await other.storage.removeItem(sharedID, request: readRequest(mealID: shared.id))
      try await publishPeerChanges(other)
      setFixtureOnline(true, installation: installation, app: app)
      waitForSettingsDone(app)
      let afterDuplicate = try await integrationProjection(base, subject: subject)
      XCTAssertEqual(afterDuplicate.removed, [sharedID])
      XCTAssertTrue(afterDuplicate.items.isEmpty)
      closeIntegrationSettings(app)

      let first = try await saveOnPeer(other, mode: .new)
      let second = try await saveOnPeer(other, mode: .join)
      try await publishPeerChanges(other)
      reconnectFixture(app, installation: installation)
      _ = try await probeRecords(app, installation: installation, items: 2)
      let photo = app.buttons["days.photo"].firstMatch
      XCTAssertTrue(photo.waitForExistence(timeout: 12))
      photo.tap()
      let confirm = app.buttons["record.removeMeal.confirm"]
      openMealRemoval(app)
      let shown = confirm.label

      let addition = try await saveOnPeer(other, mode: .join)
      try await publishPeerChanges(other)
      reconnectFixture(app, installation: installation)
      _ = try await probeRecords(app, installation: installation, items: 3)
      XCTAssertEqual(confirm.label, shown)
      confirm.tap()
      XCTAssertTrue(waitFor(timeout: 8) { confirm.exists && confirm.label != shown })
      let afterRefresh = try await integrationProjection(base, subject: subject)
      XCTAssertEqual(Set(afterRefresh.items), [first.itemID, second.itemID, addition.itemID])
      let cancel = app.buttons["record.removeMeal.cancel"]
      waitUntilStill(cancel)
      cancel.tap()
      XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))

      // A save that reaches the server during the prompt must also survive an offline confirmation.
      setFixtureOnline(false, installation: installation, app: app)
      openMealRemoval(app)
      let unconfirmed = try await saveOnPeer(other, mode: .join)
      try await publishPeerChanges(other)
      confirm.tap()
      XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
      _ = try await probeRecords(app, installation: installation, items: 0)
      setFixtureOnline(true, installation: installation, app: app)

      let remaining = try await waitForPeerItems(other, count: 1)
      XCTAssertEqual(remaining.items.map(\.id), [unconfirmed.itemID])
      _ = try await probeRecords(app, installation: installation, items: 1)
      let server = try await integrationProjection(base, subject: subject)
      XCTAssertEqual(server.items, [unconfirmed.itemID])
      XCTAssertEqual(Set(server.removed), [sharedID, first.itemID, second.itemID, addition.itemID])
    }

    func testLiveSyncExpiredCaptureAndDraftReturnOnlyToOwner() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let subject = syncSubject()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: subject, multipleWindows: true)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      let owner = try await peer(base, subject: subject)
      let original = try await waitForPeerItems(owner, count: 1)

      try await expireFixtureSession(base, subject: subject)
      setFixtureOnline(false, installation: installation, app: app)
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(waitFor(timeout: 15) { fixtureConnectivity(in: app, allowsSync: false) })
      let notice = app.descendants(matching: .any)["days.sync.notice"].firstMatch
      XCTAssertTrue(notice.waitForExistence(timeout: 10))
      notice.tap()
      let close = app.buttons["expired.close"]
      XCTAssertTrue(close.waitForExistence(timeout: 8))
      close.tap()
      XCTAssertTrue(close.waitForNonExistence(timeout: 8))
      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(waitFor(timeout: 10) { containsPicture(strip, printOnly: true) })

      openCamera(app)
      take(app)
      save(app)
      openCamera(app)
      take(app)
      XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 8))
      sendFixtureEvent("dismiss-camera", installation: installation)
      let expired = try await probeRecords(app, installation: installation, items: 2, draft: true)
      XCTAssertGreaterThanOrEqual(expired.originals.count, 3)

      XCTAssertTrue(waitFor(timeout: 8) { notice.exists && notice.isHittable })
      notice.tap()
      XCTAssertTrue(close.waitForExistence(timeout: 8))
      sendFixtureEvent("other-account", installation: installation)
      let identity = app.signals("tests.alternateIdentity").firstMatch
      XCTAssertTrue(identity.waitForExistence(timeout: 8))
      let alternate = "sync-fixture-" + (try XCTUnwrap(identity.signalFields.first)).lowercased()
      app.buttons["account.google"].tap()
      let retry = app.buttons["expired.chooseAgain"]
      XCTAssertTrue(retry.waitForExistence(timeout: 15))
      let refused = try await integrationProjection(base, subject: subject)
      XCTAssertEqual(refused.items, original.items.map(\.id))
      sendFixtureEvent("original-account", installation: installation)
      XCTAssertTrue(identity.waitForNonExistence(timeout: 8))
      retry.tap()
      XCTAssertTrue(close.waitForNonExistence(timeout: 15))
      let restored = try await probeRecords(app, installation: installation, items: 2, draft: true)
      XCTAssertEqual(restored.originals, expired.originals)
      if !app.buttons["record.save"].exists {
        openCamera(app, expectReady: false)
      }
      save(app)

      let receiver = try await peer(base, subject: subject)
      let received = try await waitForPeerItems(receiver, count: 3)
      XCTAssertTrue(Set(original.items.map(\.id)).isSubset(of: Set(received.items.map(\.id))))
      waitForSettingsDone(app)
      for item in received.items {
        let photo = try XCTUnwrap(item.photoID)
        try await waitForPeerOriginal(receiver, photo: photo)
      }
      let stranger = try await peer(base, subject: alternate)
      try await stranger.sync.synchronize()
      let status = try await stranger.storage.syncStatus()
      XCTAssertEqual(status.totalCount, 0)
      let strangersServer = try await integrationProjection(base, subject: alternate)
      XCTAssertTrue(strangersServer.items.isEmpty)
      XCTAssertTrue(strangersServer.objects.isEmpty)
    }

    func testLiveSyncBlockedOriginalsDoNotBlockRecordDelivery() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase().appending(path: "ui-photos")
      let subject = syncSubject()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: subject, multipleWindows: true)
      signIn(app)
      let source = try await peer(base, subject: subject)
      try await source.sync.synchronize()
      let first = try await saveOnPeer(source, mode: .new)
      try await source.sync.synchronize()
      reconnectFixture(app, installation: installation)
      _ = try await probeRecords(app, installation: installation, items: 1, waitingPhotos: 1)
      waitForPhotosNotice(app, count: 1)
      let initial = try await integrationProjection(base, subject: subject)
      XCTAssertEqual(initial.items, [first.itemID])
      XCTAssertGreaterThan(initial.blockedPuts, 0)
      let second = try await saveOnPeer(source, mode: .new)
      try await source.sync.synchronize()
      reconnectFixture(app, installation: installation)
      _ = try await probeRecords(app, installation: installation, items: 2, waitingPhotos: 2)
      let pending = try await source.storage.syncStatus()
      XCTAssertEqual(pending.unsyncedItemCount, 2)
      waitForPhotosNotice(app, count: 2)
      XCTAssertTrue(
        waitFor(timeout: 8) { app.buttons.matching(identifier: "days.photo").count == 2 })

      let settings = app.buttons["settings.open"]
      XCTAssertTrue(settings.waitForExistence(timeout: 8))
      settings.tap()
      let mute = app.buttons["sync.settings.mute"]
      XCTAssertTrue(mute.waitForExistence(timeout: 8))
      let summary = app.descendants(matching: .any)["sync.settings.elsewhere"].firstMatch
      XCTAssertTrue(summary.waitForExistence(timeout: 8))
      XCTAssertTrue(summary.label.contains("2" + String(localized: .syncElsewhere)))
      let blocked = try await integrationProjection(base, subject: subject)
      XCTAssertGreaterThan(blocked.blockedPuts, 0)
      XCTAssertEqual(Set(blocked.items), [first.itemID, second.itemID])
      XCTAssertTrue(blocked.verifiedPhotos.isEmpty)
      try await releaseIntegrationPhotos(base)
      try await publishPeerChanges(source)
      reconnectFixture(app, installation: installation)
      _ = try await probeRecords(app, installation: installation, items: 2, waitingPhotos: 0)
      XCTAssertTrue(mute.waitForNonExistence(timeout: 15))
      XCTAssertTrue(app.descendants(matching: .any)["sync.settings.done"].firstMatch.exists)
      let finished = try await integrationProjection(base, subject: subject)
      XCTAssertEqual(Set(finished.verifiedPhotos), [first.photoID, second.photoID])
      XCTAssertEqual(Set(finished.objects), Set(finished.verifiedPhotos))
      closeIntegrationSettings(app)
      _ = try await probeRecords(app, installation: installation, items: 2, originals: 2)
      XCTAssertTrue(
        app.descendants(matching: .any)["days.sync.notice"].firstMatch
          .waitForNonExistence(timeout: 12))
      let photo = app.buttons["days.photo"].firstMatch
      XCTAssertTrue(waitFor(timeout: 15) { containsPicture(photo) })
    }

    private func openStripRemoval(_ app: XCUIApplication) {
      let strip = app.buttons["record.meal.open"]
      XCTAssertTrue(strip.waitForExistence(timeout: 12))
      strip.tap()
      let more = app.buttons["record.meal.more"].firstMatch
      XCTAssertTrue(more.waitForExistence(timeout: 8))
      more.tap()
      let remove = app.buttons["record.meal.remove"]
      XCTAssertTrue(remove.waitForExistence(timeout: 8))
      remove.tap()
      XCTAssertTrue(removalConfirmation(in: app).waitForExistence(timeout: 8))
    }

    private func openMealRemoval(_ app: XCUIApplication) {
      let more = app.buttons["days.review.mealMore"]
      XCTAssertTrue(more.waitForExistence(timeout: 8))
      more.tap()
      tapMealMenuRow("record.removeMeal.open", in: app)
      XCTAssertTrue(app.buttons["record.removeMeal.confirm"].waitForExistence(timeout: 8))
    }

    private func reconnectFixture(_ app: XCUIApplication, installation: UUID) {
      setFixtureOnline(false, installation: installation, app: app)
      setFixtureOnline(true, installation: installation, app: app)
    }

    private func waitForSettingsDone(_ app: XCUIApplication) {
      let settings = app.buttons["settings.open"]
      XCTAssertTrue(settings.waitForExistence(timeout: 10))
      settings.tap()
      XCTAssertTrue(
        app.descendants(matching: .any)["sync.settings.done"].firstMatch
          .waitForExistence(timeout: 18))
    }

    private func closeIntegrationSettings(_ app: XCUIApplication) {
      let back = app.navigationBars.buttons["BackButton"]
      XCTAssertTrue(back.waitForExistence(timeout: 8))
      back.tap()
    }

    private func waitForPhotosNotice(_ app: XCUIApplication, count: Int) {
      let notice = app.descendants(matching: .any)["days.sync.notice"].firstMatch
      XCTAssertTrue(
        waitFor(timeout: 12) {
          notice.exists && notice.label.contains("\(count)" + String(localized: .syncElsewhere))
        })
    }

    private func probeRecords(
      _ app: XCUIApplication, installation: UUID, items: Int, originals: Int? = nil,
      draft: Bool? = nil, waitingPhotos: Int? = nil
    ) async throws -> (originals: [String], waitingPhotos: Int) {
      let signal = app.signals("tests.recordIntegration").firstMatch
      let found = waitFor(timeout: 18) {
        sendFixtureEvent("probe-integration", installation: installation)
        guard signal.exists else { return false }
        let fields = signal.signalFields
        return fields.first == String(items)
          && (originals == nil || Int(fields.dropFirst(3).first ?? "") == originals)
          && (draft == nil || fields.dropFirst().first == (draft == true ? "1" : "0"))
          && (waitingPhotos == nil || Int(fields.dropFirst(2).first ?? "") == waitingPhotos)
      }
      XCTAssertTrue(found, "Record probe: \(signal.exists ? signal.signalFields : [])")
      let fields = signal.signalFields
      return (Array(fields.dropFirst(4)), Int(fields.dropFirst(2).first ?? "") ?? 0)
    }

    private struct IntegrationProjection: Decodable {
      let items: [UUID]
      let removed: [UUID]
      let photoRows: [UUID]
      let retiredPhotos: [UUID]
      let verifiedPhotos: [UUID]
      let objects: [UUID]
      let blockedPuts: Int
    }

    private func integrationProjection(_ base: URL, subject: String) async throws
      -> IntegrationProjection
    {
      var request = URLRequest(url: base.appending(path: "__record_ui_projection"))
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONEncoder().encode(["subject": subject])
      let (data, response) = try await URLSession.shared.data(for: request)
      XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
      return try JSONDecoder().decode(IntegrationProjection.self, from: data)
    }

    private func releaseIntegrationPhotos(_ base: URL) async throws {
      var request = URLRequest(url: base.appending(path: "__record_ui_release_photos"))
      request.httpMethod = "POST"
      let (_, response) = try await URLSession.shared.data(for: request)
      XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
    }

    private func saveOnPeer(_ peer: SyncPeer, mode: RecordPreviewIntent.Switch) async throws
      -> CaptureContext
    {
      let time = RecordClock.milliseconds()
      let capture = CaptureContext(
        itemID: RecordClock.id(at: time), photoID: RecordClock.id(at: time), atMs: time,
        offsetMinutes: TimeZone.current.secondsFromGMT() / 60, timeZone: nil, position: nil,
        appVersion: "1", build: 478, installID: try await peer.storage.recordInstallID())
      let image = UIGraphicsImageRenderer(size: CGSize(width: 36, height: 48))
        .jpegData(withCompressionQuality: 0.9) { drawing in
          let colors = [UIColor.black.cgColor, UIColor.white.cgColor] as CFArray
          if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)
          {
            drawing.cgContext.drawLinearGradient(
              gradient, start: .zero, end: CGPoint(x: 36, y: 48), options: [])
          }
        }
      _ = try await peer.storage.protect(image, capture: capture, intent: .init(mode: mode))
      let projected = try await peer.storage.recordSnapshot(
        .init(
          nowMs: time, offsetMinutes: capture.offsetMinutes, online: false,
          preview: .init(capture: capture, newMealID: RecordClock.id(at: time))))
      let shown = try XCTUnwrap(projected.preview)
      _ = try await peer.storage.save(capture: capture, shown: shown, atMs: time)
      return capture
    }

    private func waitForPeerOriginal(_ peer: SyncPeer, photo: UUID) async throws {
      let deadline = ContinuousClock.now.advanced(by: .seconds(12))
      while .now < deadline {
        try await peer.sync.synchronize(preferredPhotos: [photo])
        if (try? await peer.storage.syncOriginalURL(photoID: photo)) != nil { return }
        try await Task.sleep(for: .milliseconds(200))
      }
      XCTFail("The receiver did not verify the original")
    }

    /// An authenticated 401 can stop transfer while the protected preview stays available to save.
    func testLiveSyncExpiryWaitsForPreviewSave() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject)
      signIn(app)
      openCamera(app)
      take(app)
      XCTAssertTrue(app.buttons["record.save"].waitForExistence(timeout: 8))
      try await expireFixtureSession(base, subject: subject)
      setFixtureOnline(false, installation: installation, app: app)
      setFixtureOnline(true, installation: installation, app: app)
      XCTAssertTrue(waitFor(timeout: 15) { fixtureConnectivity(in: app, allowsSync: false) })
      XCTAssertTrue(app.buttons["record.save"].exists)
      save(app)
      XCTAssertFalse(app.buttons["expired.close"].exists)
      XCTAssertTrue(app.buttons["record.meal.open"].waitForExistence(timeout: 12))
      openReauthentication(app)
      signIn(app)
      XCTAssertTrue(app.buttons["record.meal.open"].waitForExistence(timeout: 12))
    }

    /// The expired account's alternate-login page warns about the previous owner's local work.
    func testLiveSyncOtherAccountSignOutWarning() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let first = launchSync(base, installation: installation, subject: syncSubject())
      signIn(first)
      setFixtureOnline(false, installation: installation, app: first)
      openCamera(first)
      take(first)
      save(first)
      first.terminate()

      let other = launchSync(base, installation: installation, subject: syncSubject())
      openReauthentication(other)
      let google = other.buttons["account.google"]
      XCTAssertTrue(google.waitForExistence(timeout: 12))
      google.tap()
      let chooseAgain = other.buttons["expired.chooseAgain"]
      XCTAssertTrue(chooseAgain.waitForExistence(timeout: 15))
      other.buttons["expired.signOut"].tap()
      let warning = other.alerts[String(localized: .settingsUnsentQuestion)]
      XCTAssertTrue(warning.waitForExistence(timeout: 8))
      warning.buttons["signOut.cancel"].firstMatch.tap()
      XCTAssertTrue(chooseAgain.waitForExistence(timeout: 8))
      other.buttons["expired.signOut"].tap()
      confirmSignOut(other)
    }

    /// Generates application timestamps on the same account path with and without the worker.
    func testLiveSyncSaveTiming() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      for baseline in [true, false] {
        let app = launchSync(base, installation: UUID(), subject: syncSubject(), baseline: baseline)
        signIn(app)
        for _ in 0..<4 {
          openCamera(app)
          take(app)
          save(app)
          permitSystemQuestion()
        }
        openCamera(app)
        XCTAssertTrue(app.buttons["camera.shutter"].isEnabled)
        app.terminate()
      }
    }

    /// Shows persisted prints after a zero-budget sweep and upgrades the offline viewer on receipt.
    func testLiveSyncReleasedOriginalOnScreen() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(base, installation: installation, subject: subject, zeroBudget: true)
      signIn(app)
      openCamera(app)
      take(app)
      save(app)
      permitSystemQuestion()
      let owner = try await peer(base, subject: subject)
      _ = try await waitForPeerItems(owner, count: 1)
      let open = app.buttons["record.meal.open"]
      XCTAssertTrue(open.waitForExistence(timeout: 12))
      XCTAssertTrue(waitFor(timeout: 12) { containsPicture(open, printOnly: true) })
      openCamera(app)
      waitForEvictedOriginal(app, installation: installation)
      setFixtureOnline(false, installation: installation, app: app)
      app.buttons["camera.close"].tap()
      XCTAssertTrue(waitFor(timeout: 8) { containsPicture(open, printOnly: true) })
      open.tap()
      let print = app.buttons["record.meal.photo"].firstMatch
      XCTAssertTrue(waitFor(timeout: 8) { containsPicture(print) })
      print.tap()
      let close = app.buttons["record.viewer.close"]
      XCTAssertTrue(close.waitForExistence(timeout: 8))
      XCTAssertTrue(waitFor(timeout: 8) { containsPicture(app) })
      setFixtureOnline(true, installation: installation, app: app)
      let present = app.descendants(matching: .any)["tests.originalPresent:1"].firstMatch
      XCTAssertTrue(
        waitFor(timeout: 15) {
          sendFixtureEvent("probe-original", installation: installation)
          return present.exists
        })
      XCTAssertTrue(waitFor(timeout: 12) { containsPicture(app) })
      app.terminate()

      let reopened = launchSync(
        base, installation: installation, subject: subject, baseline: true, zeroBudget: true)
      let restored = reopened.buttons["record.meal.open"]
      XCTAssertTrue(waitFor(timeout: 15) { containsPicture(restored, printOnly: true) })
      openCamera(reopened)
      waitForEvictedOriginal(reopened, installation: installation, sweep: false)
      reopened.buttons["camera.close"].tap()
      XCTAssertTrue(waitFor(timeout: 8) { containsPicture(restored, printOnly: true) })
      restored.tap()
      XCTAssertTrue(
        waitFor(timeout: 12) {
          containsPicture(reopened.buttons["record.meal.photo"].firstMatch)
        })
    }

    /// Checks that a local sweep evicted the original, optionally requesting the sweep.
    private func waitForEvictedOriginal(
      _ app: XCUIApplication, installation: UUID, sweep: Bool = true
    ) {
      let released = app.descendants(matching: .any)["tests.evictedOriginal:1"].firstMatch
      XCTAssertTrue(
        waitFor(timeout: 20) {
          sendFixtureEvent(sweep ? "trim-originals" : "probe-eviction", installation: installation)
          return released.exists
        })
    }

    /// Keeps regular UI suites independent of the optional local HTTP fixture.
    private func syncFixtureBase() throws -> URL {
      guard let raw = ProcessInfo.processInfo.environment["HONOME_RECORD_UI_BASE"] else {
        throw XCTSkip("Requires the isolated record sync HTTP fixture")
      }
      return try XCTUnwrap(URL(string: raw))
    }

    /// Tries logout with a failed original in either window, then retries protection before exiting.
    func testLiveSyncWindowsLogoutKeepsBothRecorders() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      for failed in [1, 2] {
        let installation = UUID()
        let app = launchSync(
          base, installation: installation, subject: syncSubject(), multipleWindows: true,
          closesWindow: true)
        signIn(app)
        openSecondWindow(app, installation: installation)
        let recording = recordWindow(app, number: failed)
        let name = failed == 1 ? "first" : "second"
        selectRecordWindow(failed, app: app, installation: installation)
        sendFixtureEvent("fail-" + name, installation: installation)
        XCTAssertTrue(
          waitFor(timeout: 8) { windowProtectionFailure(true, number: failed, in: app) })
        openCamera(recording)
        take(recording)
        XCTAssertTrue(recording.buttons["camera.retry"].waitForExistence(timeout: 8))

        let settingsWindow = 1
        let settings = recordWindow(app, number: settingsWindow)
        if failed == settingsWindow {
          dismissFailedWindowCamera(recording, installation: installation)
        }
        selectRecordWindow(settingsWindow, app: app, installation: installation)
        showSignOut(settings)
        settings.alerts.element.buttons["signOut.confirm"].firstMatch.tap()
        XCTAssertTrue(settings.alerts.element.waitForNonExistence(timeout: 8))
        selectRecordWindow(failed, app: app, installation: installation)
        XCTAssertTrue(recording.buttons["camera.retry"].waitForExistence(timeout: 8))

        sendFixtureEvent("allow-" + name, installation: installation)
        XCTAssertTrue(
          waitFor(timeout: 8) { windowProtectionFailure(false, number: failed, in: app) })
        if failed == settingsWindow {
          dismissFailedWindowCamera(recording, installation: installation)
        }
        selectRecordWindow(settingsWindow, app: app, installation: installation)
        showSignOutFromSettings(settings)
        confirmSignOut(settings, mayReconfirm: true)
        closeSecondWindow(app, installation: installation)
        signIn(settings)
        XCTAssertTrue(settings.buttons["record.save"].waitForExistence(timeout: 12))
        app.terminate()
      }
    }

    /// Keeps each window's recorder when expiry stops synchronization.
    func testLiveSyncWindowsExpiryWaitsForEitherRecorder() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      for failed in [1, 2] {
        let installation = UUID()
        let subject = syncSubject()
        let app = launchSync(
          base, installation: installation, subject: subject, multipleWindows: true,
          closesWindow: true)
        signIn(app)
        openSecondWindow(app, installation: installation)
        let recording = recordWindow(app, number: failed)
        let foreground = recordWindow(app, number: 3 - failed)
        let name = failed == 1 ? "first" : "second"
        selectRecordWindow(failed, app: app, installation: installation)
        sendFixtureEvent("fail-" + name, installation: installation)
        XCTAssertTrue(
          waitFor(timeout: 8) { windowProtectionFailure(true, number: failed, in: app) })
        openCamera(recording)
        take(recording)
        XCTAssertTrue(recording.buttons["camera.retry"].waitForExistence(timeout: 8))

        try await expireFixtureSession(base, subject: subject)
        selectRecordWindow(3 - failed, app: app, installation: installation)
        setFixtureOnline(false, installation: installation, app: foreground)
        setFixtureOnline(true, installation: installation, app: foreground)
        XCTAssertTrue(
          waitFor(timeout: 15) { fixtureConnectivity(in: foreground, allowsSync: false) })
        selectRecordWindow(failed, app: app, installation: installation)
        let retry = recording.buttons["camera.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertTrue(windowMarkers(app, number: failed).count > 0)
        sendFixtureEvent("allow-" + name, installation: installation)
        retry.tap()
        let save = recording.buttons["record.save"]
        XCTAssertTrue(waitFor(timeout: 12) { save.exists && save.isEnabled })
        save.tap()
        XCTAssertFalse(recording.buttons["expired.close"].exists)
        XCTAssertTrue(recording.buttons["record.meal.open"].waitForExistence(timeout: 15))
        selectRecordWindow(1, app: app, installation: installation)
        closeSecondWindow(app, installation: installation)
        app.terminate()
      }
    }

    /// A durable preview in the other window is available after reauthentication.
    func testLiveSyncWindowsExpiryParksBackgroundPreview() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(
        base, installation: installation, subject: subject, multipleWindows: true,
        closesWindow: true)
      signIn(app)
      openSecondWindow(app, installation: installation)
      let first = recordWindow(app, number: 1)
      let second = recordWindow(app, number: 2)
      openCamera(second)
      take(second)
      XCTAssertTrue(second.buttons["record.save"].waitForExistence(timeout: 8))
      selectRecordWindow(1, app: app, installation: installation)
      try await expireFixtureSession(base, subject: subject)
      setFixtureOnline(false, installation: installation, app: first)
      setFixtureOnline(true, installation: installation, app: first)
      XCTAssertTrue(waitFor(timeout: 15) { fixtureConnectivity(in: first, allowsSync: false) })
      selectRecordWindow(2, app: app, installation: installation)
      XCTAssertTrue(second.buttons["record.save"].exists)
      selectRecordWindow(1, app: app, installation: installation)
      openReauthentication(first)
      signIn(first)
      XCTAssertTrue(first.buttons["record.save"].waitForExistence(timeout: 12))
      closeSecondWindow(app, installation: installation)
    }

    /// Refuses logout and displays the background window's unwritten photo in the active window.
    func testLiveSyncWindowsLogoutShowsBackgroundProtectionFailure() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: syncSubject(), multipleWindows: true,
        closesWindow: true)
      signIn(app)
      openSecondWindow(app, installation: installation)
      let first = recordWindow(app, number: 1)
      let second = recordWindow(app, number: 2)
      sendFixtureEvent("fail-second", installation: installation)
      XCTAssertTrue(waitFor(timeout: 8) { windowProtectionFailure(true, number: 2, in: app) })
      openCamera(second)
      take(second)
      XCTAssertTrue(second.buttons["camera.retry"].waitForExistence(timeout: 8))
      selectRecordWindow(1, app: app, installation: installation)
      showSignOut(first)
      first.alerts.element.buttons["signOut.confirm"].firstMatch.tap()
      let retry = first.buttons["camera.retry"]
      XCTAssertTrue(retry.waitForExistence(timeout: 8))
      XCTAssertTrue(windowMarkers(app, number: 1).count > 0)
      sendFixtureEvent("allow-second", installation: installation)
      retry.tap()
      let save = first.buttons["record.save"]
      XCTAssertTrue(waitFor(timeout: 12) { save.exists && save.isEnabled })
      save.tap()
      permitSystemQuestion()
      XCTAssertTrue(first.buttons["settings.signOut"].waitForExistence(timeout: 12))
      showSignOutFromSettings(first)
      confirmSignOut(first)
      closeSecondWindow(app, installation: installation)
    }

    /// Closing the rescued preview discards its draft without opening a finder.
    func testLiveSyncWindowsCloseDoesNotKeepBorrowedDraft() throws {
      try closeBorrowedDraft(inBook: false)
    }

    /// Presents the rescue over book Settings and returns to its selected detail.
    func testLiveSyncWindowsRescueReturnsToBookSettings() throws {
      try XCTSkipUnless(TestDevice.isDuo, "an iPhone Duo")
      _ = try syncFixtureBase()
      try Hinge.setAngle(Hinge.open)
      XCUIDevice.shared.orientation = .portrait
      addTeardownBlock { @MainActor in try Hinge.setAngle(Hinge.closed) }
      try closeBorrowedDraft(inBook: true)
    }

    /// Applies the same borrowed-photo flow to narrow or book Settings.
    private func closeBorrowedDraft(inBook: Bool) throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: syncSubject(), multipleWindows: true,
        closesWindow: true)
      signIn(app)
      openSecondWindow(app, installation: installation)
      sendFixtureEvent("fail-second", installation: installation)
      XCTAssertTrue(waitFor(timeout: 8) { windowProtectionFailure(true, number: 2, in: app) })
      let first = recordWindow(app, number: 1)
      let second = recordWindow(app, number: 2)
      openCamera(second)
      take(second)
      XCTAssertTrue(second.buttons["camera.retry"].waitForExistence(timeout: 8))
      selectRecordWindow(1, app: app, installation: installation)
      let sources = first.descendants(matching: .any)["sources.page"].firstMatch
      if inBook {
        let gear = first.buttons["settings.open"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        XCTAssertTrue(first.buttons["settings.close"].waitForExistence(timeout: 6))
        first.buttons["settings.sources"].tap()
        XCTAssertTrue(sources.waitForExistence(timeout: 6))
        showSignOutFromSettings(first)
      } else {
        showSignOut(first)
      }
      first.alerts.firstMatch.buttons["signOut.confirm"].firstMatch.tap()
      let retry = first.buttons["camera.retry"]
      let close = first.buttons["camera.close"]
      XCTAssertTrue(retry.waitForExistence(timeout: 8))
      XCTAssertTrue(close.exists)
      XCTAssertFalse(first.buttons["record.retake"].exists)
      let retryWidth = retry.frame.width
      sendFixtureEvent("allow-second", installation: installation)
      retry.tap()
      let save = first.buttons["record.save"]
      XCTAssertTrue(waitFor(timeout: 12) { save.exists && save.isEnabled })
      XCTAssertEqual(save.frame.width, retryWidth, accuracy: 1)
      XCTAssertFalse(first.buttons["record.retake"].exists)
      close.tap()
      XCTAssertTrue(first.buttons["settings.signOut"].waitForExistence(timeout: 12))
      if inBook {
        XCTAssertTrue(first.buttons["settings.close"].isHittable)
        XCTAssertTrue(sources.exists)
      }
      showSignOutFromSettings(first)
      let warning = first.alerts.staticTexts.matching(
        NSPredicate(format: "label CONTAINS %@", String(localized: .settingsUnsavedOnlyMessage)))
      XCTAssertFalse(warning.firstMatch.exists)
      confirmSignOut(first)
      closeSecondWindow(app, installation: installation)
      assertRecorderCount(0, in: first, installation: installation, registered: true)
      signIn(app)
      XCTAssertFalse(first.buttons["record.save"].exists)
    }

    /// Switches users without closing either window and recovers the old draft only for its owner.
    func testLiveSyncWindowsSwitchAccountKeepsDraftPrivate() async throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let subject = syncSubject()
      let app = launchSync(
        base, installation: installation, subject: subject, multipleWindows: true)
      signIn(app)
      openSecondWindow(app, installation: installation)
      let first = recordWindow(app, number: 1)
      let second = recordWindow(app, number: 2)
      openCamera(second)
      take(second)
      XCTAssertTrue(second.buttons["record.save"].waitForExistence(timeout: 8))
      selectRecordWindow(1, app: app, installation: installation)
      try await expireFixtureSession(base, subject: subject)
      setFixtureOnline(false, installation: installation, app: first)
      setFixtureOnline(true, installation: installation, app: first)
      openReauthentication(first)
      sendFixtureEvent("other-account", installation: installation)
      first.buttons["account.google"].tap()
      XCTAssertTrue(
        first.buttons["expired.chooseAgain"].waitForExistence(timeout: 15))
      first.buttons["expired.signOut"].tap()
      XCTAssertTrue(
        first.alerts[String(localized: .settingsSignOutQuestion)].waitForExistence(timeout: 8))
      confirmSignOut(first)
      signIn(first)
      for number in [1, 2] {
        selectRecordWindow(number, app: app, installation: installation)
        let window = recordWindow(app, number: number)
        XCTAssertTrue(window.buttons["record.add"].waitForExistence(timeout: 8))
        XCTAssertFalse(window.buttons["record.save"].exists)
      }
      showSignOut(second)
      confirmSignOut(second)
      sendFixtureEvent("original-account", installation: installation)
      signIn(second)
      XCTAssertTrue(windowMarkers(app, number: 2).count > 0)
      XCTAssertTrue(second.buttons["record.save"].waitForExistence(timeout: 12))
      selectRecordWindow(1, app: app, installation: installation)
      XCTAssertFalse(first.buttons["record.save"].exists)
    }

    /// The internal fault hook must not retain a window recorder after account exit.
    func testLiveSyncWindowsReleaseRecorderOnLogout() throws {
      continueAfterFailure = false
      let base = try syncFixtureBase()
      let installation = UUID()
      let app = launchSync(
        base, installation: installation, subject: syncSubject(), multipleWindows: true)
      signIn(app)
      let first = recordWindow(app, number: 1)
      assertRecorderCount(1, in: first, installation: installation)
      showSignOut(first)
      confirmSignOut(first)
      assertRecorderCount(0, in: first, installation: installation)
    }

    /// Requests expiry from the test server while two windows share the same session.
    private func expireFixtureSession(_ base: URL, subject: String) async throws {
      var revoke = URLRequest(url: base.appending(path: "__record_ui_expire"))
      revoke.httpMethod = "POST"
      revoke.setValue("application/json", forHTTPHeaderField: "Content-Type")
      revoke.httpBody = try JSONEncoder().encode(["subject": subject])
      let (_, response) = try await URLSession.shared.data(for: revoke)
      XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
    }

    /// Identifies the foreground system window without relying on window ordering in XCTest.
    private func windowMarkers(_ app: XCUIApplication, number: Int) -> XCUIElementQuery {
      app.signals("tests.recordWindow:\(number)")
    }

    /// Waits for any transient copy of the marker under a cover to report the same state.
    private func windowProtectionFailure(
      _ failing: Bool, number: Int, in app: XCUIApplication
    ) -> Bool {
      let markers = windowMarkers(app, number: number).allElementsBoundByIndex
      return !markers.isEmpty
        && markers.allSatisfy { $0.signalFields.last == (failing ? "1" : "0") }
    }

    /// Limits queries to the requested scene even when Duo exposes both windows.
    private func recordWindow(_ app: XCUIApplication, number: Int) -> XCUIElement {
      app.windows.containing(
        NSPredicate(
          format: "identifier BEGINSWITH %@", "tests.recordWindow:\(number):")
      ).element
    }

    /// Opens a real second scene through the simulator-only entry.
    private func openSecondWindow(_ app: XCUIApplication, installation: UUID) {
      XCTAssertTrue(waitFor(timeout: 8) { windowMarkers(app, number: 1).count > 0 })
      sendFixtureEvent("open-window", installation: installation)
      XCTAssertTrue(waitFor(timeout: 15) { windowMarkers(app, number: 2).count > 0 })
    }

    /// Waits for system scene activation before sending any touches.
    private func selectRecordWindow(_ number: Int, app: XCUIApplication, installation: UUID) {
      sendFixtureEvent(number == 1 ? "first-window" : "second-window", installation: installation)
      XCTAssertTrue(waitFor(timeout: 10) { windowMarkers(app, number: number).count > 0 })
    }

    /// Leaves only the original scene before the next fixture installation.
    private func closeSecondWindow(_ app: XCUIApplication, installation: UUID) {
      selectRecordWindow(1, app: app, installation: installation)
      sendFixtureEvent("close-second", installation: installation)
      let closed = recordWindow(app, number: 1).descendants(matching: .any)
        .matching(identifier: "tests.recordWindowClosed")
      let removed = waitFor(timeout: 10) {
        closed.count > 0 && windowMarkers(app, number: 2).count == 0
      }
      if !removed {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTFail("The second window is still registered")
      }
    }

    /// Checks live references or the recorders still participating in the account.
    private func assertRecorderCount(
      _ expected: Int, in window: XCUIElement, installation: UUID, registered: Bool = false
    ) {
      let count = window.signals("tests.liveRecorders").element
      let readCount = { count.signalFields.dropFirst(registered ? 1 : 0).first }
      let released = waitFor(timeout: 10) {
        sendFixtureEvent("count-recorders", installation: installation)
        return count.exists && readCount() == String(expected)
      }
      let actual = count.exists ? readCount() ?? "?" : "?"
      XCTAssertTrue(released, "Expected \(expected) recorders, found \(actual)")
    }

    /// Simulates a window-driven dismissal without the preview's explicit retake action.
    private func dismissFailedWindowCamera(_ window: XCUIElement, installation: UUID) {
      sendFixtureEvent("dismiss-camera", installation: installation)
      XCTAssertTrue(window.buttons["camera.retry"].waitForNonExistence(timeout: 8))
    }

    /// Reopens the confirmation in whichever window holds Settings.
    private func showSignOutFromSettings(_ app: XCUIElement) {
      let signOut = app.buttons["settings.signOut"]
      XCTAssertTrue(signOut.waitForExistence(timeout: 8))
      signOut.tap()
      XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8))
    }

    /// Uses the server fixture's synthetic namespace for every independent scenario.
    private func syncSubject() -> String { "sync-fixture-" + UUID().uuidString.lowercased() }

    /// Starts an isolated installation with normal app navigation and fixed simulator pixels.
    private func launchSync(
      _ base: URL, installation: UUID, subject: String, baseline: Bool = false,
      zeroBudget: Bool = false, multipleWindows: Bool = false, closesWindow: Bool = false,
      earlierWrittenDish: Bool = false
    ) -> XCUIApplication {
      let app = XCUIApplication()
      app.launchArguments =
        [
          "-record-sync-fixture", base.absoluteString, installation.uuidString, subject,
          "-uiTestFreshWindow",
        ] + (baseline ? ["-record-sync-baseline"] : [])
        + (zeroBudget ? ["-record-sync-zero-budget"] : [])
        + (multipleWindows ? ["-record-sync-windows"] : [])
        + (closesWindow ? ["-record-sync-close-window"] : [])
        + (earlierWrittenDish ? ["-record-sync-earlier-written-dish"] : [])
      app.launch()
      return app
    }

    /// A tap at a control that is still moving lands beside it.
    private func waitUntilStill(_ element: XCUIElement) {
      XCTAssertTrue(
        waitFor(timeout: 8) {
          guard element.isHittable else { return false }
          let frame = element.frame
          RunLoop.current.run(until: .now.addingTimeInterval(0.4))
          return element.exists && element.frame == frame
        })
    }

    /// Opens the cover using the simulator-only entry.
    private func openReauthentication(_ app: XCUIElement) {
      let entry = app.buttons["tests.reauthentication.open"]
      XCTAssertTrue(entry.waitForExistence(timeout: 15))
      entry.tap()
      XCTAssertTrue(app.buttons["expired.close"].waitForExistence(timeout: 5))
    }

    /// Uses the product's login button with the fixture issuer behind it.
    private func signIn(_ app: XCUIElement) {
      let google = app.buttons["account.google"]
      XCTAssertTrue(google.waitForExistence(timeout: 15))
      google.tap()
      XCTAssertTrue(app.buttons["expired.close"].waitForNonExistence(timeout: 15))
      XCTAssertTrue(app.buttons["record.add"].waitForExistence(timeout: 18))
    }

    /// Sends reachability to this installation and waits for the app to observe it.
    private func setFixtureOnline(_ online: Bool, installation: UUID, app: XCUIElement) {
      sendFixtureEvent(online ? "online" : "offline", installation: installation)
      XCTAssertTrue(waitFor(timeout: 8) { fixtureConnectivity(in: app, online: online) })
    }

    /// Verifies every copy of the account probe in the requested window, including during a cover.
    private func fixtureConnectivity(
      in window: XCUIElement, online: Bool? = nil, allowsSync: Bool? = nil
    ) -> Bool {
      let probes = window.signals("tests.recordConnectivity").allElementsBoundByIndex
      return !probes.isEmpty
        && probes.allSatisfy { probe in
          let reportsOnline = online.map { probe.signalFields.first == ($0 ? "1" : "0") } ?? true
          let reportsSync = allowsSync.map { probe.signalFields.last == ($0 ? "1" : "0") } ?? true
          return reportsOnline && reportsSync
        }
    }

    /// Simulates a system-driven event without inserting an extra control into the product UI.
    private func sendFixtureEvent(_ name: String, installation: UUID) {
      let event = "dev.honome.record-fixture." + installation.uuidString + "." + name
      CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(), .init(event as CFString), nil, nil, true)
    }

    /// Opens the actual system confirmation from Settings.
    private func showSignOut(_ app: XCUIElement) {
      let settings = app.buttons["settings.open"]
      XCTAssertTrue(settings.waitForExistence(timeout: 10))
      settings.tap()
      showSignOutFromSettings(app)
    }

    /// Confirms a sign-out and waits until the previous session's UI is gone.
    private func confirmSignOut(_ app: XCUIElement, mayReconfirm: Bool = false) {
      let confirm = app.alerts.firstMatch.buttons["signOut.confirm"].firstMatch
      let welcome = app.buttons["account.google"]
      confirm.tap()
      if mayReconfirm, !welcome.waitForExistence(timeout: 5), confirm.exists {
        let draftWarning = app.alerts.staticTexts.matching(
          NSPredicate(format: "label CONTAINS %@", String(localized: .settingsUnsavedOnlyMessage)))
        XCTAssertTrue(draftWarning.firstMatch.exists)
        confirm.tap()
      }
      XCTAssertTrue(welcome.waitForExistence(timeout: 8))
    }

    /// Detects real photo pixels in the middle of a print, clear of the zoom icon and frame.
    private func containsPicture(_ photo: XCUIElement, printOnly: Bool = false) -> Bool {
      guard photo.exists, let image = photo.screenshot().image.cgImage else { return false }
      let edge = printOnly ? min(image.width, image.height) : image.width
      guard
        let center = image.cropping(
          to: CGRect(
            x: edge / 4, y: image.height / 4, width: edge / 2, height: image.height / 2))
      else { return false }
      var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
      let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
        guard
          let context = CGContext(
            data: buffer.baseAddress, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
          )
        else { return false }
        context.draw(center, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        return true
      }
      return drawn && Int(pixels.max() ?? 0) - Int(pixels.min() ?? 0) > 45
        && Set(stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }).count > 20
    }

    private typealias SyncPeer = (storage: RecordStorage, sync: RecordSync)

    /// Pumps the manual peer until the independent upload and the commit both complete.
    private func publishPeerChanges(_ peer: SyncPeer) async throws {
      let deadline = ContinuousClock.now.advanced(by: .seconds(20))
      repeat {
        try await peer.sync.synchronize()
        if try await peer.storage.syncStatus().unsentCount == 0 { return }
        try await Task.sleep(for: .milliseconds(200))
      } while .now < deadline
      let remaining = try await peer.storage.syncStatus().unsentCount
      XCTAssertEqual(remaining, 0, "The peer has not committed its changes")
    }

    /// Runs another authenticated installation while the first one's confirmation remains visible.
    private func peer(_ base: URL, subject: String) async throws -> SyncPeer {
      let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
      addTeardownBlock { try? FileManager.default.removeItem(at: root) }
      let api = try XCTUnwrap(HTTPClient(simulatorFixture: base, build: 478))
      let manager = SessionManager(
        files: SQLiteAccountFiles(folder: root), secure: InMemorySecureStore(), api: api,
        google: RecordFixtureGoogle(base: base, subject: subject), build: 478, channel: .direct)
      try await manager.launch()
      await manager.signIn(connected: true)
      let opened = await manager.recordSync(version: "1")
      let session = try XCTUnwrap(opened)
      return (session.storage, session.worker)
    }

    /// Confirms that the local UI save actually arrived at an independent receiver.
    private func waitForPeerItems(_ peer: SyncPeer, count: Int) async throws -> RecordMealView {
      let deadline = ContinuousClock.now.advanced(by: .seconds(18))
      while .now < deadline {
        try await peer.sync.synchronize()
        if let meal = try await peer.storage.recordSnapshot(readRequest()).meal,
          meal.items.count == count
        {
          return meal
        }
        try await Task.sleep(for: .milliseconds(300))
      }
      let received = try await peer.storage.recordSnapshot(readRequest()).meal
      XCTAssertEqual(received?.items.count, count, "The HTTP fixture did not deliver in time")
      return try XCTUnwrap(received)
    }

    /// Waits for the deletion on another installation while the source's native alert stays open.
    private func waitForPeerRemoval(_ peer: SyncPeer) async throws {
      let deadline = ContinuousClock.now.advanced(by: .seconds(15))
      while .now < deadline {
        try await peer.sync.synchronize()
        if try await peer.storage.recordSnapshot(readRequest()).meal == nil { return }
        try await Task.sleep(for: .milliseconds(300))
      }
      XCTFail("The deletion did not reach the other installation")
    }

    /// Uses the same wall-clock reading as the app when opening a meal.
    private func readRequest(mealID: UUID? = nil) -> RecordReadRequest {
      .init(
        nowMs: RecordClock.milliseconds(), offsetMinutes: TimeZone.current.secondsFromGMT() / 60,
        online: true, mealID: mealID)
    }
  }
#endif
