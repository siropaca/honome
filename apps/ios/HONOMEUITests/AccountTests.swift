import XCTest

@MainActor
final class AccountTests: XCTestCase {
  private func open(_ state: String, route: String? = nil, extra: [String] = []) -> XCUIApplication
  {
    let app = XCUIApplication()
    app.launchArguments =
      (route.map { ["-route", $0] } ?? ["-uiTestState", state, "-uiTestFreshWindow"]) + extra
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

  /// Opens each card and scrolls to the end of its last paragraph.
  func testLegalCardsReadToTheEnd() {
    continueAfterFailure = false
    let app = open("signedOut")
    let cards: [(LocalizedStringResource, LocalizedStringResource, [LocalizedStringResource])] = [
      (
        .legalTermsTitle, .legalTermsClose,
        [.legalTermsSectionsRecordsHeading, .legalTermsSectionsChangesBody]
      ),
      (
        .legalPrivacyTitle, .legalPrivacyClose,
        [
          .legalPrivacySectionsLoginHeading, .legalPrivacySectionsRemovedHeading,
          .legalPrivacySectionsLaterPart, .legalPrivacySectionsStoragePart,
          .legalPrivacySectionsUsesPart, .legalPrivacySectionsDeletingBody,
        ]
      ),
    ]
    for (title, closeLabel, sections) in cards {
      guard let finalParagraph = sections.last else { continue }
      let link = app.links[String(localized: title)].firstMatch
      XCTAssertTrue(link.waitForExistence(timeout: 10))
      let termsTitle = String(localized: .legalTermsTitle)
      let terms = app.links[termsTitle].firstMatch
      if link.label != termsTitle, terms.exists, link.frame.intersects(terms.frame) {
        // UIKit reports the union of the wrapped link's lines. Tap its first line's visible text.
        let firstLineCenter = terms.frame.height / (2 * link.frame.height)
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: firstLineCenter)).tap()
      } else {
        link.tap()
      }
      let close = app.buttons[String(localized: closeLabel)]
      XCTAssertTrue(close.waitForExistence(timeout: 5))
      let scroll = app.scrollViews["legal.scroll"].firstMatch
      XCTAssertTrue(scroll.exists)
      for section in sections {
        let text = scroll.staticTexts[String(localized: section)].firstMatch
        XCTAssertTrue(text.exists)
        for _ in 0..<20 {
          if scroll.frame.intersects(text.frame) { break }
          scroll.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(scroll.frame.intersects(text.frame), String(localized: section))
      }
      let last = scroll.staticTexts[String(localized: finalParagraph)].firstMatch
      for _ in 0..<3 {
        if last.frame.maxY <= scroll.frame.maxY + 1 { break }
        scroll.swipeUp()
      }
      XCTAssertGreaterThanOrEqual(last.frame.minY, scroll.frame.minY)
      XCTAssertLessThanOrEqual(last.frame.maxY, scroll.frame.maxY + 1)
      let screenshot = XCTAttachment(screenshot: app.screenshot())
      screenshot.name = String(localized: title)
      screenshot.lifetime = .keepAlways
      add(screenshot)
      close.tap()
    }
    assertNoExternalRequests(app)
  }

  func testSignInUsesTheMockServerAndReturnsToDays() {
    let app = open("signedOut", extra: ["-uiTestKeepSignInStrip"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).waitForExistence(timeout: 10))
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).isSelected)
    assertSignInStrip(app, ending: .signInCreated)
    assertNoExternalRequests(app)
  }

  /// The film is not in the repository, so a build without it has no control to look for.
  func testWelcomeFilmPlaysAgainAfterCancellingAndAfterSigningOut() throws {
    let app = open("signedOut", extra: ["-uiTestGoogleResults", "cancelled,ok"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    let pause = app.buttons[String(localized: .welcomePauseSample)]
    try XCTSkipUnless(pause.waitForExistence(timeout: 5), "This build has no welcome film")

    google.tap()
    let closeNotice = app.buttons[String(localized: .signInCloseNotice)]
    XCTAssertTrue(closeNotice.waitForExistence(timeout: 5))
    closeNotice.tap()
    XCTAssertTrue(pause.waitForExistence(timeout: 5))

    google.tap()
    let settings = app.buttons["settings.open"]
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    settings.tap()
    app.buttons["settings.signOut"].tap()
    app.alerts.firstMatch.buttons[String(localized: .settingsSignOut)].tap()
    XCTAssertTrue(closeNotice.waitForExistence(timeout: 10))
    closeNotice.tap()
    XCTAssertTrue(pause.waitForExistence(timeout: 5))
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
    let signOut = app.buttons["settings.signOut"]
    XCTAssertTrue(signOut.waitForExistence(timeout: 5))
    if !TestDevice.isDuo {
      account.tap()
      XCTAssertTrue(
        app.descendants(matching: .any)["account.page"].firstMatch.waitForExistence(timeout: 5))
      let window = app.windows.firstMatch
      let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
      let middle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
      edge.press(forDuration: 0.05, thenDragTo: middle)
      XCTAssertTrue(signOut.waitForExistence(timeout: 5))
      XCTAssertTrue(waitFor { signOut.isHittable })
    }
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

  /// The toast follows a finger only upward, and comes back when it is let go early.
  func testSwipingTheToastUpClosesIt() {
    let app = open("signedOut", extra: ["-uiTestGoogleResults", "cancelled"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    let closeNotice = app.buttons[String(localized: .signInCloseNotice)]
    XCTAssertTrue(closeNotice.waitForExistence(timeout: 5))
    let place = closeNotice.frame
    let words = app.staticTexts[String(localized: .signInCancelled)].firstMatch
      .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))

    words.press(
      forDuration: 0.05, thenDragTo: words.withOffset(CGVector(dx: 0, dy: 80)),
      withVelocity: .slow, thenHoldForDuration: 0.3)
    XCTAssertTrue(closeNotice.exists)
    words.press(
      forDuration: 0.05, thenDragTo: words.withOffset(CGVector(dx: 0, dy: -14)),
      withVelocity: .slow, thenHoldForDuration: 0.3)
    XCTAssertTrue(closeNotice.exists)
    XCTAssertTrue(waitFor { abs(closeNotice.frame.minY - place.minY) < 1 })

    words.press(forDuration: 0.05, thenDragTo: words.withOffset(CGVector(dx: 0, dy: -70)))
    XCTAssertTrue(closeNotice.waitForNonExistence(timeout: 5))
    XCTAssertTrue(google.isHittable)
    assertNoExternalRequests(app)
  }

  func testExpiredUsesRememberedAddressAndCanSignInAgain() {
    let app = open(
      "expired", extra: ["-uiTestServerResults", "existing", "-uiTestKeepSignInStrip"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    XCTAssertEqual(google.label, String(localized: .expiredGoogle))
    let remembered = String(localized: .expiredAccount) + "、honome-ui@example.com"
    XCTAssertTrue(app.descendants(matching: .any)[remembered].exists)
    google.tap()
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).waitForExistence(timeout: 10))
    assertSignInStrip(app, ending: .signInSignedIn)
    assertNoExternalRequests(app)
  }

  /// Matches the notice and its exact label in the same accessibility query.
  private func assertSignInStrip(_ app: XCUIApplication, ending: LocalizedStringResource) {
    let expected = "honome-ui@example.com " + String(localized: ending)
    let strip = app.staticTexts.matching(identifier: "account.stripNotice").matching(
      NSPredicate(format: "label == %@", expected)
    ).firstMatch
    XCTAssertTrue(strip.waitForExistence(timeout: 5), "Missing sign-in notice: \(expected)")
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

  func testRetryThenSignOutRestoresTheWelcomeButtonsAndConsent() {
    let app = open("signedOut", extra: ["-uiTestServerResults", "serverDown,ok"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    let retry = app.buttons[String(localized: .signInRetry)]
    XCTAssertTrue(retry.waitForExistence(timeout: 5))
    retry.tap()
    let settings = app.buttons["settings.open"]
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    settings.tap()
    app.buttons["settings.signOut"].tap()
    app.alerts.firstMatch.buttons[String(localized: .settingsSignOut)].tap()
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    XCTAssertTrue(app.links[String(localized: .legalTermsTitle)].exists)
    XCTAssertFalse(retry.exists)
    assertNoExternalRequests(app)
  }

  func testCancellingAfterAnotherAccountKeepsTheSamePage() {
    let app = open("expired", extra: ["-uiTestGoogleResults", "other,cancelled,ok"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    let chooseAgain = app.buttons[String(localized: .expiredChooseAgain)]
    XCTAssertTrue(chooseAgain.waitForExistence(timeout: 5))
    chooseAgain.tap()
    XCTAssertTrue(waitFor { chooseAgain.isEnabled })
    XCTAssertFalse(app.buttons[String(localized: .signInCloseNotice)].exists)
    chooseAgain.tap()
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).waitForExistence(timeout: 10))
    assertNoExternalRequests(app)
  }

  func testLiftingTheMinimumRestoresWelcome() {
    let app = open("signedOut", extra: ["-uiTestStatusResults", "old,ok"])
    let update = app.descendants(matching: .any)[String(localized: .updateTitle)]
    XCTAssertTrue(update.waitForExistence(timeout: 10))
    XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
    app.activate()
    XCTAssertTrue(waitFor { !update.exists && app.buttons["account.google"].isHittable })
    assertNoExternalRequests(app)
  }

}
