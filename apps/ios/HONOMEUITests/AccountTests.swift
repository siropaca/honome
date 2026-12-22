import XCTest

@MainActor
final class AccountTests: XCTestCase {
  private func open(_ state: String, route: String? = nil) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments =
      route.map { ["-route", $0] } ?? ["-uiTestState", state, "-uiTestFreshWindow"]
    app.launch()
    return app
  }

  private func assertNoExternalRequests(_ app: XCUIApplication) {
    let audit = app.descendants(matching: .any)["tests.network"].firstMatch
    XCTAssertTrue(audit.waitForExistence(timeout: 5))
    XCTAssertEqual(audit.label, "0")
    XCTAssertGreaterThan(Int(audit.value as? String ?? "") ?? 0, 0)
  }

  func testWelcomeAndLegalLabels() {
    let app = open("signedOut")
    XCTAssertTrue(app.buttons["account.google"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.buttons["account.google"].label, String(localized: .welcomeGoogle))
    XCTAssertTrue(app.descendants(matching: .any)[String(localized: .welcomeTitle)].exists)
    XCTAssertTrue(app.descendants(matching: .any)[String(localized: .welcomeSampleSpoken)].exists)
    let terms = app.links[String(localized: .legalTermsTitle)].firstMatch
    XCTAssertTrue(terms.exists)
    terms.tap()
    let close = app.buttons[String(localized: .legalTermsClose)]
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["account.google"].isHittable)
    close.tap()
    XCTAssertTrue(app.buttons["account.google"].waitForExistence(timeout: 5))
    assertNoExternalRequests(app)
  }

  func testSignInUsesTheMockServerAndReturnsToDays() {
    let app = open("signedOut")
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).waitForExistence(timeout: 10))
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).isSelected)
    assertNoExternalRequests(app)
  }

  func testCancelSignOutKeepsAccountAndConfirmShowsWelcome() {
    let app = open("signedIn")
    let settings = app.buttons["settings.open"]
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    XCTAssertEqual(settings.label, String(localized: .settingsOpen))
    settings.tap()
    let account = app.buttons["settings.account"].firstMatch
    XCTAssertTrue(account.waitForExistence(timeout: 5))
    XCTAssertTrue(account.label.contains("honome-ui@example.com"))
    account.tap()
    let signOut = app.buttons["account.signOut"]
    XCTAssertTrue(signOut.waitForExistence(timeout: 5))
    signOut.tap()
    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 5))
    alert.buttons[String(localized: .settingsCancel)].tap()
    XCTAssertTrue(signOut.waitForExistence(timeout: 5))
    XCTAssertTrue(
      app.descendants(matching: .any).matching(
        NSPredicate(format: "label CONTAINS %@", "honome-ui@example.com")
      ).firstMatch.exists)
    assertNoExternalRequests(app)
    signOut.tap()
    alert.buttons[String(localized: .settingsSignOut)].tap()
    XCTAssertTrue(app.buttons["account.google"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons[String(localized: .signInCloseNotice)].exists)
    assertNoExternalRequests(app)
  }

  func testExpiredUsesRememberedAddressAndCanSignInAgain() {
    let app = open("expired")
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    XCTAssertEqual(google.label, String(localized: .expiredGoogle))
    let remembered = String(localized: .expiredAccount) + "、honome-ui@example.com"
    XCTAssertTrue(app.descendants(matching: .any)[remembered].exists)
    google.tap()
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).waitForExistence(timeout: 10))
    assertNoExternalRequests(app)
  }

  func testOtherAccountAndUpdateLabels() {
    let app = open("signedOut", route: "/expired/other-account")
    XCTAssertTrue(app.buttons[String(localized: .expiredChooseAgain)].waitForExistence(timeout: 10))
    XCTAssertTrue(
      app.descendants(matching: .any).matching(
        NSPredicate(format: "label BEGINSWITH %@", String(localized: .expiredChosen))
      ).firstMatch.exists)
    app.terminate()
    let update = open("signedOut", route: "/update")
    XCTAssertTrue(update.buttons[String(localized: .updateAppStore)].waitForExistence(timeout: 10))
    XCTAssertTrue(update.descendants(matching: .any)[String(localized: .updateTitle)].exists)
    XCTAssertTrue(
      update.descendants(matching: .any)[String(localized: .updateCurrent) + " 0.1（478）"].exists)
  }
  func testAppleButtonLeavesWelcomeAndConsentAvailable() {
    let app = open("signedOut")
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    let apple = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Apple"))
      .firstMatch
    XCTAssertTrue(apple.waitForExistence(timeout: 5))
    apple.tap()
    XCTAssertTrue(google.isHittable)
    XCTAssertFalse(app.alerts.firstMatch.exists)
    XCTAssertFalse(app.descendants(matching: .any)["account.toast"].exists)
    XCTAssertTrue(app.links[String(localized: .legalPrivacyTitle)].exists)
    assertNoExternalRequests(app)
  }

  func testServerMinimumCoversWelcome() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedOut", "-uiTestOldBuild"]
    app.launch()
    let update = app.descendants(matching: .any)[String(localized: .updateTitle)]
    XCTAssertTrue(update.waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["account.google"].isHittable)
    XCTAssertFalse(app.buttons[String(localized: .updateAppStore)].exists)
    assertNoExternalRequests(app)
  }

}
