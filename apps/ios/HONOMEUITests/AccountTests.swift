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
    let audit = app.signals("tests.network").firstMatch
    XCTAssertTrue(audit.waitForExistence(timeout: 5))
    XCTAssertEqual(audit.signalFields.first, "0")
    XCTAssertGreaterThan(Int(audit.signalFields.last ?? "") ?? 0, 0)
  }

  func testWelcomeOpensAndClosesTerms() {
    let app = open("signedOut")
    XCTAssertTrue(app.buttons["account.google"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.buttons["account.google"].label, String(localized: .welcomeGoogle))
    let terms = app.links[String(localized: .legalTermsTitle)].firstMatch
    XCTAssertTrue(terms.exists)
    terms.tap()
    let close = app.buttons["legal.close"]
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    assertSignInIsCovered(app, by: close)
    close.tap()
    XCTAssertTrue(app.buttons["account.google"].waitForExistence(timeout: 5))
    assertNoExternalRequests(app)
  }

  /// Opens each card and scrolls to the end of its last paragraph.
  func testLegalCardsReadToTheEnd() {
    continueAfterFailure = false
    let app = open("signedOut")
    let cards: [(LocalizedStringResource, [LocalizedStringResource])] = [
      (
        .legalTermsTitle,
        [.legalTermsSectionsRecordsHeading, .legalTermsSectionsChangesBody]
      ),
      (
        .legalPrivacyTitle,
        [
          .legalPrivacySectionsLoginHeading, .legalPrivacySectionsPreferencesHeading,
          .legalPrivacySectionsRemovedHeading, .legalPrivacySectionsStoragePart,
          .legalPrivacySectionsUsesPart, .legalPrivacySectionsDeletingBody,
        ]
      ),
    ]
    for (title, sections) in cards {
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
      let close = app.buttons["legal.close"]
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
    XCTAssertTrue(app.waitForTab(HONOMEApp.tabNames[0]))
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).isSelected)
    assertSignInStrip(app, ending: .signInCreated)
    assertNoExternalRequests(app)
  }

  /// A successful sign-in produces a top notice that expires without any touch.
  func testSignInToastClosesAutomatically() {
    let app = open("signedOut")
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    let close = app.buttons["account.toast.close"]
    XCTAssertTrue(close.waitForExistence(timeout: 10))
    XCTAssertTrue(close.waitForNonExistence(timeout: 8))
  }

  /// The film is not in the repository, so a build without it has no control to look for.
  func testWelcomeFilmPlaysAgainAfterCancellingAndAfterSigningOut() throws {
    let app = open("signedOut", extra: ["-uiTestGoogleResults", "cancelled,ok"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    let pause = app.buttons["welcome.playback"]
    try XCTSkipUnless(pause.waitForExistence(timeout: 5), "This build has no welcome film")

    google.tap()
    let closeNotice = app.buttons["account.toast.close"]
    XCTAssertTrue(closeNotice.waitForExistence(timeout: 5))
    closeNotice.tap()
    XCTAssertTrue(pause.waitForExistence(timeout: 5))

    google.tap()
    let settings = app.buttons["settings.open"]
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    settings.tap()
    app.buttons["settings.signOut"].tap()
    app.alerts.firstMatch.buttons["signOut.confirm"].firstMatch.tap()
    XCTAssertTrue(closeNotice.waitForExistence(timeout: 10))
    closeNotice.tap()
    XCTAssertTrue(pause.waitForExistence(timeout: 5))
    assertNoExternalRequests(app)
  }

  /// Opens the sources from Settings and returns using the same back button as Account.
  func testPlaceSourcesOpensAndGoesBack() throws {
    continueAfterFailure = false
    if TestDevice.isDuo {
      XCUIDevice.shared.orientation = .portrait
      do { try Hinge.setAngle(Hinge.closed) } catch is XCTSkip {
        // The 27.2 Duo starts on its outer display and cannot drive the hinge in a test.
      }
    }
    let app = open("signedIn")
    let settings = app.buttons["settings.open"]
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    settings.tap()
    let row = app.buttons["settings.sources"]
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    XCTAssertTrue(row.isHittable)
    row.tap()
    let page = app.descendants(matching: .any)["sources.page"].firstMatch
    XCTAssertTrue(page.waitForExistence(timeout: 5))
    XCTAssertTrue(page.staticTexts[String(localized: .settingsSourcesNote)].exists)
    let back =
      TestDevice.isDuo ? app.buttons["settings.back"] : app.navigationBars.buttons.firstMatch
    XCTAssertTrue(back.waitForExistence(timeout: 5))
    back.tap()
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    XCTAssertTrue(page.waitForNonExistence(timeout: 5))
  }

  func testCancelSignOutKeepsAccountAndConfirmShowsWelcome() {
    let app = open("signedIn")
    let settings = app.buttons["settings.open"]
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    settings.tap()
    let account = app.buttons["settings.account"].firstMatch
    XCTAssertTrue(account.waitForExistence(timeout: 5))
    XCTAssertTrue(
      account.label.replacingOccurrences(of: "\u{200B}", with: "").contains("honome-ui@example.com")
    )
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
    alert.buttons["signOut.cancel"].firstMatch.tap()
    XCTAssertTrue(signOut.waitForExistence(timeout: 5))
    XCTAssertTrue(
      account.label.replacingOccurrences(of: "\u{200B}", with: "").contains("honome-ui@example.com")
    )
    assertNoExternalRequests(app)
    signOut.tap()
    alert.buttons["signOut.confirm"].firstMatch.tap()
    XCTAssertTrue(app.buttons["account.google"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.buttons["account.toast.close"].exists)
    assertNoExternalRequests(app)
  }

  /// The toast follows a finger only upward, and comes back when it is let go early.
  func testSwipingTheToastUpClosesIt() {
    let app = open("signedOut", extra: ["-uiTestGoogleResults", "cancelled"])
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    let closeNotice = app.buttons["account.toast.close"]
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

  func testExpiredKeepsSelectedTabWhenReauthenticationIsClosed() {
    continueAfterFailure = false
    let app = open("expired", extra: ["-uiTestReauthenticationEntry"])
    let search = HONOMEApp.tabNames[3]
    XCTAssertTrue(app.waitForTab(search, timeout: 10))
    app.tabButton(search).tap()
    let google = app.buttons["account.google"]
    XCTAssertFalse(google.exists)
    app.buttons["tests.reauthentication.open"].tap()
    XCTAssertTrue(google.waitForExistence(timeout: 5))
    app.buttons["expired.close"].tap()
    XCTAssertTrue(waitFor { !google.exists && app.tabButton(search).isSelected })
  }

  func testExpiredCanCloseAnInFlightSignInAndOpenItAgain() {
    continueAfterFailure = false
    let app = open(
      "expired",
      extra: ["-uiTestReauthenticationEntry", "-uiTestGoogleResults", "waiting,ok"])
    let entry = app.buttons["tests.reauthentication.open"]
    XCTAssertTrue(entry.waitForExistence(timeout: 10))
    entry.tap()
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 5))
    google.tap()
    let waiting = app.descendants(matching: .any)["tests.google.waiting"].firstMatch
    XCTAssertTrue(waiting.waitForExistence(timeout: 10))
    app.buttons["expired.close"].tap()
    XCTAssertTrue(entry.waitForExistence(timeout: 5))
    entry.tap()
    XCTAssertTrue(waitFor(timeout: 5) { google.exists && google.isEnabled })
    google.tap()
    XCTAssertTrue(app.buttons["expired.close"].waitForNonExistence(timeout: 10))
    assertNoExternalRequests(app)
  }

  func testExpiredNoticeDoesNotReturnAfterClosingTheCover() {
    continueAfterFailure = false
    let app = open(
      "expired",
      extra: ["-uiTestReauthenticationEntry", "-uiTestServerResults", "lostConnection"])
    let entry = app.buttons["tests.reauthentication.open"]
    XCTAssertTrue(entry.waitForExistence(timeout: 10))
    entry.tap()
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 5))
    google.tap()
    let toast = app.buttons["account.toast.close"]
    XCTAssertTrue(toast.waitForExistence(timeout: 5))
    app.buttons["expired.close"].tap()
    XCTAssertTrue(entry.waitForExistence(timeout: 5))
    entry.tap()
    XCTAssertTrue(app.buttons["expired.close"].waitForExistence(timeout: 5))
    XCTAssertFalse(toast.exists)
    assertNoExternalRequests(app)
  }

  func testExpiredUsesRememberedAddressAndCanSignInAgain() {
    continueAfterFailure = false
    let app = open(
      "expired",
      extra: [
        "-uiTestReauthenticationEntry", "-uiTestServerResults", "existing",
        "-uiTestKeepSignInStrip",
      ])
    let search = HONOMEApp.tabNames[3]
    XCTAssertTrue(app.waitForTab(search, timeout: 10))
    app.tabButton(search).tap()
    app.buttons["tests.reauthentication.open"].tap()
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    XCTAssertEqual(google.label, String(localized: .expiredGoogle))
    XCTAssertTrue(app.staticTexts[String(localized: .expiredAccount)].exists)
    XCTAssertTrue(app.staticTexts["honome-ui\u{200B}@example.com"].exists)
    google.tap()
    XCTAssertTrue(waitFor { !google.exists && app.tabButton(search).isSelected })
    assertSignInStrip(app, ending: .signInSignedIn)
    assertNoExternalRequests(app)
  }

  func testMissingAccountRequiresExplicitSignOut() {
    continueAfterFailure = false
    let app = open(
      "expired",
      extra: ["-uiTestReauthenticationEntry", "-uiTestAttemptResults", "accountNotFound"])
    let entry = app.buttons["tests.reauthentication.open"]
    XCTAssertTrue(entry.waitForExistence(timeout: 10))
    entry.tap()
    app.buttons["account.google"].tap()
    let signOut = app.buttons["expired.signOut"]
    XCTAssertTrue(signOut.waitForExistence(timeout: 5))
    signOut.tap()
    let confirmation = app.alerts.firstMatch
    XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
    confirmation.buttons["signOut.cancel"].firstMatch.tap()
    XCTAssertTrue(signOut.exists)
    signOut.tap()
    confirmation.buttons["signOut.confirm"].firstMatch.tap()
    XCTAssertTrue(app.buttons["expired.close"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["account.google"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.tabButton(HONOMEApp.tabNames[0]).exists)
    assertNoExternalRequests(app)
  }

  /// Matches the notice and its visible wording in the same query.
  private func assertSignInStrip(_ app: XCUIApplication, ending: LocalizedStringResource) {
    let expected = "honome-ui@example.com " + String(localized: ending)
    let strip = app.descendants(matching: .any)["account.toast"].staticTexts.matching(
      NSPredicate(format: "label == %@", expected)
    ).firstMatch
    XCTAssertTrue(strip.waitForExistence(timeout: 5), "Missing sign-in notice: \(expected)")
  }

  func testOtherAccountAndUpdateShowExpectedDetails() {
    let app = open("signedOut", route: "/expired/other-account")
    XCTAssertTrue(app.buttons["expired.chooseAgain"].waitForExistence(timeout: 10))
    XCTAssertTrue(app.staticTexts[String(localized: .expiredChosen)].exists)
    app.terminate()
    let update = open("signedOut", route: "/update")
    XCTAssertTrue(update.buttons[String(localized: .updateAppStore)].waitForExistence(timeout: 10))
    XCTAssertTrue(update.descendants(matching: .any)[String(localized: .updateTitle)].exists)
    XCTAssertTrue(update.staticTexts[String(localized: .updateCurrent)].exists)
    XCTAssertTrue(update.staticTexts["0.1（478）"].exists)
  }
  func testAppleButtonLeavesWelcomeAndConsentAvailable() {
    let app = open("signedOut")
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    let apple = app.buttons["account.apple"]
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
    assertSignInIsCovered(app, by: update)
    XCTAssertFalse(app.buttons[String(localized: .updateAppStore)].exists)
    assertNoExternalRequests(app)
  }

  /// A covered button must not start a sign-in when its former position is tapped.
  private func assertSignInIsCovered(_ app: XCUIApplication, by cover: XCUIElement) {
    let google = app.buttons["account.google"]
    guard google.exists else {
      XCTAssertTrue(cover.exists)
      return
    }
    let network = app.signals("tests.network").firstMatch
    XCTAssertTrue(network.waitForExistence(timeout: 5))
    let before = network.identifier
    google.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    let started = waitFor(timeout: 2) { !cover.exists || network.identifier != before }
    XCTAssertFalse(started)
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
    app.alerts.firstMatch.buttons["signOut.confirm"].firstMatch.tap()
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    XCTAssertTrue(app.links[String(localized: .legalTermsTitle)].exists)
    XCTAssertFalse(retry.exists)
    assertNoExternalRequests(app)
  }

  func testCancellingAfterAnotherAccountKeepsTheSamePage() {
    let app = open(
      "expired",
      extra: ["-uiTestReauthenticationEntry", "-uiTestGoogleResults", "other,cancelled,ok"])
    let entry = app.buttons["tests.reauthentication.open"]
    XCTAssertTrue(entry.waitForExistence(timeout: 10))
    entry.tap()
    let google = app.buttons["account.google"]
    XCTAssertTrue(google.waitForExistence(timeout: 10))
    google.tap()
    let chooseAgain = app.buttons["expired.chooseAgain"]
    XCTAssertTrue(chooseAgain.waitForExistence(timeout: 5))
    chooseAgain.tap()
    XCTAssertTrue(waitFor { chooseAgain.isEnabled })
    XCTAssertFalse(app.buttons["account.toast.close"].exists)
    chooseAgain.tap()
    XCTAssertTrue(
      waitFor { !chooseAgain.exists && app.tabButton(HONOMEApp.tabNames[0]).isSelected })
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
