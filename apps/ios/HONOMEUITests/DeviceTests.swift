import XCTest

/// How the shell takes the phone's turns and the iPhone Duo's folds (ADR-0005,
/// docs/design/layouts.md, docs/tech/ios.md "向き" and "状態"): the iPhone stays upright, the
/// Duo's inner screen turns like a book, and the chosen tab stays when the Duo is opened or
/// closed. Folding the Duo needs Xcode 27.3 or later (Hinge).
@MainActor
final class DeviceTests: XCTestCase {
  func testPhoneStaysUpright() throws {
    try XCTSkipIf(TestDevice.isDuo, "a phone, not an iPhone Duo")
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.orientation = .portrait
    }
    XCUIDevice.shared.orientation = .portrait
    let app = HONOMEApp.launch()
    XCUIDevice.shared.orientation = .landscapeLeft
    let window = app.windows.firstMatch
    XCTAssertTrue(
      waitFor { window.frame.height > window.frame.width },
      "the window turned: \(window.frame)")
    attachScreenshot("held on its side")
  }

  /// A phone held on its side when the app opens still opens upright: the app's orientations are
  /// read before the window first lays out, not only when they change.
  func testPhoneOpensUprightWhenHeldOnItsSide() throws {
    try XCTSkipIf(TestDevice.isDuo, "a phone, not an iPhone Duo")
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.orientation = .portrait
    }
    XCUIDevice.shared.orientation = .landscapeLeft
    RunLoop.current.run(until: .now.addingTimeInterval(1))
    let app = HONOMEApp.launch()
    let window = app.windows.firstMatch
    XCTAssertTrue(
      waitFor { window.frame.height > window.frame.width },
      "the window opened on its side: \(window.frame)")
    attachScreenshot("opened on its side")
  }

  /// Opens and closes the iPhone Duo with ライブラリ chosen. Held as the outer screen is held, the
  /// opened inner screen is a book (wider than tall); turned on its side, it stands upright.
  func testDuoKeepsTheTabAndTurnsLikeABook() throws {
    try XCTSkipUnless(TestDevice.isDuo, "an iPhone Duo")
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.orientation = .portrait
      try? Hinge.setAngle(Hinge.open)
    }
    try Hinge.setAngle(Hinge.open)
    XCUIDevice.shared.orientation = .portrait
    let app = HONOMEApp.launch()
    let window = app.windows.firstMatch
    let library = String(localized: .tabsLibrary)
    app.tabButton(library).tap()
    XCTAssertTrue(
      waitFor { window.frame.width > window.frame.height }, "not a book: \(window.frame)")
    attachScreenshot("book")

    try Hinge.setAngle(Hinge.closed)
    XCTAssertTrue(waitFor { app.tabButton(library).isSelected }, "closed")
    attachScreenshot("closed")
    try Hinge.setAngle(Hinge.open)
    XCTAssertTrue(waitFor { app.tabButton(library).isSelected }, "opened")
    XCTAssertTrue(
      waitFor { window.frame.width > window.frame.height }, "not a book: \(window.frame)")

    XCUIDevice.shared.orientation = .landscapeLeft
    XCTAssertTrue(
      waitFor { window.frame.height > window.frame.width }, "did not stand: \(window.frame)")
    XCTAssertTrue(app.tabButton(library).isSelected, "turned")
    attachScreenshot("open upright")
  }

  /// Opening straight from the outer screen to the book must lay out the side bar and the page
  /// for the inner screen. The short Library page should return to its starting position after
  /// a swipe.
  /// On iOS 27.2, close the Duo in Device Hub before starting with `TEST_RUNNER_HONOME_EXTERNAL_HINGE=1`
  /// and open it from Device Hub when the test reports that it is ready.
  func testDuoLaysOutLibraryAfterOpeningFromClosed() throws {
    try XCTSkipUnless(TestDevice.isDuo, "an iPhone Duo")
    let externalHinge = ProcessInfo.processInfo.environment["HONOME_EXTERNAL_HINGE"] == "1"
    if !externalHinge {
      XCUIDevice.shared.orientation = .portrait
      try Hinge.setAngle(Hinge.closed)
      addTeardownBlock { @MainActor in
        try Hinge.setAngle(Hinge.open)
      }
    }
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn"]
    app.launch()

    let window = app.windows.firstMatch
    XCTAssertTrue(app.waitForTab(String(localized: .tabsLibrary)))
    let library = app.tabButton(String(localized: .tabsLibrary))
    XCTAssertGreaterThan(window.frame.height, window.frame.width, "not the outer screen")
    if !library.isSelected { library.tap() }
    let title = app.staticTexts[String(localized: .titlesLibrary)].firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 5))

    if externalHinge {
      print("HONOME is ready to unfold in Device Hub")
    } else {
      try Hinge.setAngle(Hinge.open)
    }
    XCTAssertTrue(
      waitFor(timeout: externalHinge ? 60 : 5) { window.frame.width > window.frame.height },
      "not a book: \(window.frame)")
    attachScreenshot("opened from the outer screen")
    XCTAssertTrue(library.isSelected)
    let bounds = window.frame
    for name in HONOMEApp.tabNames {
      let button = app.tabButton(name)
      XCTAssertTrue(
        button.exists && !button.frame.isEmpty && bounds.contains(button.frame),
        "\(name) is outside the window: \(button.frame) in \(bounds)")
    }

    XCTAssertTrue(title.isHittable, "the title is outside the visible page after unfolding")
    let titleTop = title.frame.minY
    app.scrollViews.firstMatch.swipeUp()
    attachScreenshot("after swiping the short Library page")
    XCTAssertTrue(title.isHittable, "the title is outside the visible page after swiping")
    XCTAssertEqual(title.frame.minY, titleTop, accuracy: 1, "the title stayed scrolled")
  }

  func testDuoSettingsGoesBackUprightAndClosesInBookForm() throws {
    try XCTSkipUnless(TestDevice.isDuo, "an iPhone Duo")
    try Hinge.setAngle(Hinge.open)
    XCUIDevice.shared.orientation = .landscapeLeft
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.orientation = .portrait
    }
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn", "-uiTestFreshWindow"]
    app.launch()
    let window = app.windows.firstMatch
    XCTAssertTrue(waitFor { window.frame.height > window.frame.width })
    let gear = app.buttons["settings.open"]
    XCTAssertTrue(gear.waitForExistence(timeout: 10))
    gear.tap()
    let row = app.buttons["settings.account"]
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    let signOut = app.buttons["settings.signOut"]
    XCTAssertTrue(signOut.exists)
    row.tap()

    let page = app.descendants(matching: .any)["account.page"].firstMatch
    XCTAssertTrue(page.waitForExistence(timeout: 5))
    let close = app.buttons["settings.close"]
    XCTAssertFalse(close.exists)
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    XCTAssertTrue(page.waitForNonExistence(timeout: 5))
    XCTAssertTrue(signOut.exists)

    row.tap()
    XCUIDevice.shared.orientation = .portrait
    XCTAssertTrue(waitFor { window.frame.width > window.frame.height })
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    // The rotated book can report no AX hit point for a button which is on screen.
    // Tap its center and check what the person should actually see.
    XCTAssertTrue(signOut.exists)
    signOut.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    let prompt = app.alerts.firstMatch
    XCTAssertTrue(prompt.waitForExistence(timeout: 5))
    let logout = prompt.buttons[String(localized: .settingsSignOut)]
    try Hinge.setAngle(Hinge.closed)
    XCTAssertTrue(waitFor(timeout: 6) { window.frame.height > window.frame.width })
    XCTAssertTrue(logout.waitForExistence(timeout: 5))
    try Hinge.setAngle(Hinge.open)
    XCTAssertTrue(waitFor(timeout: 6) { window.frame.width > window.frame.height })
    XCTAssertTrue(logout.waitForExistence(timeout: 5))
    prompt.buttons[String(localized: .settingsCancel)].tap()
    XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))
    XCTAssertTrue(page.exists)
    close.tap()
    XCTAssertTrue(gear.waitForExistence(timeout: 5))
  }

  /// Restores the selected book page after the system backgrounds and relaunches the app.
  func testDuoRestoresBookSourcesAfterRelaunch() throws {
    try XCTSkipUnless(TestDevice.isDuo, "an iPhone Duo")
    try Hinge.setAngle(Hinge.open)
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    addTeardownBlock { @MainActor in try Hinge.setAngle(Hinge.closed) }
    let app = XCUIApplication()
    app.launchArguments = [
      "-uiTestState", "signedIn", "-uiTestBackgroundExit", "-uiTestExitForRestoration",
    ]
    app.launch()
    let gear = app.buttons["settings.open"]
    let close = app.buttons["settings.close"]
    if close.exists { close.tap() }
    XCTAssertTrue(waitFor(timeout: 10) { gear.exists && gear.isHittable })
    gear.tap()
    XCTAssertTrue(close.waitForExistence(timeout: 6))
    app.buttons["settings.sources"].tap()
    let page = app.descendants(matching: .any)["sources.page"].firstMatch
    XCTAssertTrue(page.waitForExistence(timeout: 6))
    let process = app.signals("tests.pid").firstMatch
    XCTAssertTrue(process.waitForExistence(timeout: 5))
    _ = try XCTUnwrap(pid_t(process.signalFields.first ?? "").flatMap { $0 > 1 ? $0 : nil })
    XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
    XCTAssertTrue(
      waitFor(timeout: 6) {
        app.state == .runningBackground || app.state == .runningBackgroundSuspended
      })
    XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
    app.activate()
    XCTAssertTrue(close.waitForExistence(timeout: 10))
    XCTAssertTrue(page.waitForExistence(timeout: 6))
    close.tap()
    XCTAssertTrue(waitFor(timeout: 6) { gear.exists && gear.isHittable })
  }

  /// Changes the book's detail without stacking pages and keeps it through a fold.
  func testDuoSourcesSelectionSurvivesFolding() throws {
    try XCTSkipUnless(TestDevice.isDuo, "an iPhone Duo")
    try Hinge.setAngle(Hinge.open)
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    addTeardownBlock { @MainActor in try Hinge.setAngle(Hinge.closed) }
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn", "-uiTestFreshWindow"]
    app.launch()
    let gear = app.buttons["settings.open"]
    XCTAssertTrue(gear.waitForExistence(timeout: 10))
    gear.tap()
    let accountPage = app.descendants(matching: .any)["account.page"].firstMatch
    let sourcesPage = app.descendants(matching: .any)["sources.page"].firstMatch
    let sourcesRow = app.buttons["settings.sources"]
    XCTAssertTrue(accountPage.waitForExistence(timeout: 6))
    XCTAssertTrue(sourcesRow.isHittable)
    let listPosition = sourcesRow.frame.origin
    sourcesRow.tap()
    XCTAssertTrue(sourcesPage.waitForExistence(timeout: 6))
    XCTAssertTrue(accountPage.waitForNonExistence(timeout: 6))
    XCTAssertTrue(sourcesRow.isHittable)
    XCTAssertEqual(sourcesRow.frame.minX, listPosition.x, accuracy: 1)
    XCTAssertEqual(sourcesRow.frame.minY, listPosition.y, accuracy: 1)

    let close = app.buttons["settings.close"]
    try Hinge.setAngle(Hinge.closed)
    XCTAssertTrue(close.waitForNonExistence(timeout: 6))
    XCTAssertTrue(sourcesPage.waitForExistence(timeout: 6))
    try Hinge.setAngle(Hinge.open)
    XCTAssertTrue(close.waitForExistence(timeout: 6))
    XCTAssertTrue(sourcesPage.exists)
    app.buttons["settings.account"].tap()
    XCTAssertTrue(accountPage.waitForExistence(timeout: 6))
    XCTAssertTrue(sourcesPage.waitForNonExistence(timeout: 6))

    try Hinge.setAngle(Hinge.closed)
    XCTAssertTrue(close.waitForNonExistence(timeout: 6))
    XCTAssertTrue(accountPage.waitForExistence(timeout: 6))
    let back = app.buttons["BackButton"]
    XCTAssertTrue(back.waitForExistence(timeout: 6))
    back.tap()
    XCTAssertTrue(sourcesRow.waitForExistence(timeout: 6))
    XCTAssertTrue(accountPage.waitForNonExistence(timeout: 6))
    XCTAssertTrue(back.isHittable)
    back.tap()
    XCTAssertTrue(waitFor(timeout: 6) { gear.exists && gear.isHittable })
    XCTAssertTrue(sourcesRow.waitForNonExistence(timeout: 6))

    gear.tap()
    XCTAssertTrue(sourcesRow.waitForExistence(timeout: 6))
    sourcesRow.tap()
    XCTAssertTrue(sourcesPage.waitForExistence(timeout: 6))
    try Hinge.setAngle(Hinge.open)
    XCTAssertTrue(close.waitForExistence(timeout: 6))
    XCTAssertTrue(sourcesPage.exists)
    XCTAssertFalse(gear.isHittable)
    close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 6))
    XCTAssertTrue(sourcesPage.waitForNonExistence(timeout: 6))
    XCTAssertTrue(waitFor(timeout: 6) { gear.exists && gear.isHittable })
  }

  /// Keeps a screenshot of the screen in the test's result, to look at the shell on each form.
  /// - Parameter name: The name of the screenshot.
  private func attachScreenshot(_ name: String) {
    RunLoop.current.run(until: .now.addingTimeInterval(1))
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
