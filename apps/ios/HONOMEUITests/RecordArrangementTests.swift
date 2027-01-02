import XCTest

@MainActor
final class RecordArrangementTests: XCTestCase {
  func testSplitFromBandOpensResultOnDaysAndKeepsBothMealsOnDisk() {
    let fixture = UUID().uuidString
    let app = launch(fixture: fixture, keepsToast: false)
    let library = HONOMEApp.tabNames[1]
    XCTAssertTrue(app.waitForTab(library))
    tap(app.tabButton(library))
    tap("record.meal.open", in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    waitForArrangement(in: app)
    tap("arrange.photo.1", in: app)
    tap("arrange.action.split", in: app)
    tap("arrange.confirm.no", in: app)
    XCTAssertTrue(app.buttons["arrange.confirm.no"].waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.buttons["arrange.photo.1"].isHittable)
    tap("arrange.action.split", in: app)
    tap("arrange.confirm.yes", in: app)
    expectResult("1" + String(localized: .arrangeDidSplit), in: app)
    XCTAssertTrue(app.tabButton(HONOMEApp.tabNames[0]).isSelected)
    expectPhotoAtTop(in: app)
    XCTAssertFalse(app.buttons["record.meal.photo"].firstMatch.exists)
    XCTAssertTrue(toast(in: app).waitForNonExistence(timeout: 8))

    app.terminate()
    app.launchArguments = ["-record-test", fixture]
    app.launch()
    selectDays(in: app)
    // The open meal is not kept over a launch.
    let meals = app.buttons.matching(identifier: "days.meal")
    XCTAssertTrue(waitFor(timeout: 12) { meals.count == 2 })
  }

  func testPairAndRestoreFromDishMenuInTheSameReview() {
    let app = launch(fixture: UUID().uuidString, flags: ["-record-test-arrangement-names"])
    tap("days.meal", in: app)
    tap("days.review.mealMore", in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    waitForArrangement(in: app)
    tap("arrange.photo.0", in: app)
    tap("arrange.photo.1", in: app)
    tap("arrange.action.pair", in: app)
    let names = options("arrange.name.", in: app)
    let chosen = "Dish fixture 2"  // check-literals: allow test input
    XCTAssertTrue(waitFor(timeout: 12) { names.count == 2 })
    XCTAssertTrue(names.element(boundBy: 1).label.contains(chosen))
    tap(names.element(boundBy: 1))
    expectResult(String(localized: .arrangeDidPair), in: app)
    expectPhotoAtTop(in: app)

    let scroll = app.scrollViews["days.review.scroll"]
    XCTAssertTrue(scroll.exists)
    let menus = app.descendants(matching: .any).matching(identifier: "days.review.more")
    XCTAssertEqual(menus.count, 1)
    XCTAssertEqual(app.staticTexts["days.review.name"].firstMatch.label, chosen)

    tap("record.meal.open", in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    waitForArrangement(in: app)
    tap("arrange.photo.0", in: app)
    let apart = app.buttons["arrange.action.apart"]
    XCTAssertTrue(apart.waitForExistence(timeout: 8))
    let earlierName = "Dish fixture 1"  // check-literals: allow test input
    XCTAssertTrue(apart.label.contains(earlierName))
    XCTAssertTrue(apart.label.contains(chosen))
    tap("arrange.close", in: app)
    XCTAssertTrue(app.buttons["arrange.close"].waitForNonExistence(timeout: 8))
    let closeMeal = app.buttons["record.meal.close"]
    if closeMeal.exists {
      tap(closeMeal)
    } else {
      let backdrop = app.buttons["record.meal.backdrop"]
      XCTAssertTrue(backdrop.waitForExistence(timeout: 8))
      // The sheet of the closed Duo starts higher.
      backdrop.coordinate(
        withNormalizedOffset: CGVector(dx: 0.5, dy: TestDevice.isDuo ? 0.05 : 0.13)
      ).tap()
    }
    XCTAssertTrue(app.buttons["record.meal.photo"].firstMatch.waitForNonExistence(timeout: 8))

    tap("days.review.more", in: app)
    tap("record.arrange.apart", in: app)
    // Cancelling leaves the dish as it is.
    tap("arrange.confirm.no", in: app)
    XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 8))
    XCTAssertEqual(menus.count, 1)
    tap("days.review.more", in: app)
    tap("record.arrange.apart", in: app)
    XCTAssertTrue(
      app.alerts.staticTexts[String(localized: .arrangeAskApart)].waitForExistence(timeout: 8))
    tap("arrange.confirm.yes", in: app)
    expectResult(String(localized: .arrangeDidApart), in: app)
    XCTAssertTrue(scroll.exists)
    XCTAssertTrue(waitFor(timeout: 8) { menus.count == 2 })
    XCTAssertEqual(app.staticTexts["days.review.name"].firstMatch.label, earlierName)
  }

  func testMoveToTheSecondPhotoAndMergeToTheChosenPlaceHeading() {
    let app = launch(
      fixture: UUID().uuidString,
      flags: ["-record-test-arrangement-neighbor", "-record-test-arrangement-names"])
    tap("days.meal", in: app)
    tap("days.review.mealMore", in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    waitForArrangement(in: app)
    tap("arrange.photo.1", in: app)
    tap("arrange.action.before", in: app)
    tap("arrange.confirm.yes", in: app)
    expectResult("1" + String(localized: .arrangeDidMove), in: app)
    expectPhotoAtTop(in: app)
    let moved = "Dish fixture 3"  // check-literals: allow test input
    let names = app.staticTexts.matching(identifier: "days.review.name")
    XCTAssertTrue(
      waitFor(timeout: 8) {
        names.allElementsBoundByIndex.contains { $0.isHittable && $0.label == moved }
      })

    tap("account.toast.close", in: app)
    tap("days.review.mealMore", in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    waitForArrangement(in: app)
    tap("arrange.merge.after", in: app)
    let places = options("arrange.place.", in: app)
    let chosen = "Later fixture shop"  // check-literals: allow test input
    XCTAssertTrue(waitFor(timeout: 12) { places.count == 2 })
    XCTAssertTrue(places.element(boundBy: 1).label.contains(chosen))
    tap(places.element(boundBy: 1))
    expectResult(String(localized: .arrangeDidMerge), in: app)
    let title = app.staticTexts["days.review.title"]
    XCTAssertTrue(title.isHittable)
    XCTAssertEqual(title.label, chosen)
    XCTAssertFalse(app.buttons["days.review.pinned"].isHittable)
  }

  func testReceivedMergeRepairsBothTabsAndKeepsStaleSelectionOpen() {
    let app = launch(
      fixture: UUID().uuidString,
      flags: ["-record-test-arrangement-neighbor", "-record-test-receive-merge"])
    let earlier = "Earlier fixture shop"  // check-literals: allow test input
    let later = "Later fixture shop"  // check-literals: allow test input
    let title = app.staticTexts["days.review.title"]
    tap("days.meal", in: app)
    XCTAssertTrue(waitFor(timeout: 8) { title.exists && title.label == later })

    let library = HONOMEApp.tabNames[1]
    XCTAssertTrue(app.waitForTab(library))
    tap(app.tabButton(library))
    tap("record.meal.open", in: app)
    tap("record.meal.title", in: app)
    XCTAssertTrue(waitFor(timeout: 8) { title.exists && title.label == later })
    touchMealMenuUnderBar(in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    waitForArrangement(in: app)
    tap("arrange.photo.1", in: app)

    XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
    XCTAssertTrue(
      waitFor { app.state == .runningBackground || app.state == .runningBackgroundSuspended })
    RunLoop.current.run(until: .now.addingTimeInterval(1))
    app.activate()
    XCTAssertTrue(app.buttons["arrange.photo.1"].exists)
    tap("arrange.action.split", in: app)
    tap("arrange.confirm.yes", in: app)
    XCTAssertTrue(app.buttons["arrange.photo.1"].waitForNonExistence(timeout: 12))
    XCTAssertTrue(app.buttons["arrange.close"].isHittable)
    tap("arrange.close", in: app)
    XCTAssertTrue(app.buttons["arrange.close"].waitForNonExistence(timeout: 8))
    XCTAssertTrue(waitFor(timeout: 8) { title.exists && title.label == earlier })
    XCTAssertTrue(app.tabButton(library).isSelected)

    tap(app.tabButton(HONOMEApp.tabNames[0]))
    XCTAssertTrue(waitFor(timeout: 8) { title.exists && title.label == earlier })
  }

  /// A SwiftUI stack puts its bar over the page, so the meal menu has to be reached through it.
  func testMealMenuOpensByTouchFromAnotherTab() {
    let app = launch(fixture: UUID().uuidString, flags: ["-record-test-arrangement-neighbor"])
    let library = HONOMEApp.tabNames[1]
    XCTAssertTrue(app.waitForTab(library))
    tap(app.tabButton(library))
    tap("record.meal.open", in: app)
    tap("record.meal.title", in: app)
    touchMealMenuUnderBar(in: app)
    XCTAssertTrue(waitFor(timeout: 8) { mealMenuRow("record.arrange.open", in: app) != nil })
  }

  func testFullStorageKeepsTheSheetAndDoesNotSplitTheMeal() {
    let app = launch(fixture: UUID().uuidString, flags: ["-record-test-arrangement-full"])
    tap("record.meal.open", in: app)
    tapMealMenuRow("record.arrange.open", in: app)
    waitForArrangement(in: app)
    tap("arrange.photo.1", in: app)
    tap("arrange.action.split", in: app)
    tap("arrange.confirm.yes", in: app)
    expectNotice(String(localized: .dishFailed), in: app)
    XCTAssertTrue(app.buttons["arrange.close"].exists)
    XCTAssertTrue(app.buttons["arrange.photo.0"].exists)
    XCTAssertTrue(app.buttons["arrange.photo.1"].exists)

    tap("account.toast.close", in: app)
    tap("arrange.close", in: app)
    XCTAssertTrue(app.buttons["arrange.close"].waitForNonExistence(timeout: 8))
    XCTAssertEqual(app.buttons.matching(identifier: "record.meal.photo").count, 2)
  }

  private func launch(
    fixture: String, flags: [String] = [], keepsToast: Bool = true
  ) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments =
      [
        "-record-test", fixture, "-record-test-view-identity", "-record-test-removal-meal",
        "-uiTestFreshWindow",
      ] + flags + (keepsToast ? ["-uiTestKeepToast"] : [])
    app.launch()
    selectDays(in: app)
    return app
  }

  private func selectDays(in app: XCUIApplication) {
    XCTAssertTrue(app.waitForTab(HONOMEApp.tabNames[0]))
    let days = app.tabButton(HONOMEApp.tabNames[0])
    if !days.isSelected { tap(days) }
  }

  private func tap(_ identifier: String, in app: XCUIApplication) {
    tap(app.descendants(matching: .any).matching(identifier: identifier).firstMatch)
  }

  private func tap(_ button: XCUIElement) {
    XCTAssertTrue(
      waitFor(timeout: 12) { button.exists && button.isHittable && button.isEnabled },
      button.debugDescription)
    button.tap()
  }

  /// The bar of a SwiftUI stack hides the menu from `isHittable`, though a finger reaches it.
  private func touchMealMenuUnderBar(in app: XCUIApplication) {
    let more = app.buttons["days.review.mealMore"]
    XCTAssertTrue(more.waitForExistence(timeout: 8))
    var last = CGRect.null
    XCTAssertTrue(
      waitFor(timeout: 8) {
        let frame = more.frame
        defer { last = frame }
        return frame == last
      })
    more.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
  }

  private func options(_ prefix: String, in app: XCUIApplication) -> XCUIElementQuery {
    app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
  }

  private func waitForArrangement(in app: XCUIApplication) {
    let close = app.buttons["arrange.close"]
    // A tap on a button that is still rising lands beside it.
    var last = CGRect.null
    XCTAssertTrue(
      waitFor(timeout: 12) {
        guard close.exists else { return false }
        let frame = close.frame
        defer { last = frame }
        return frame == last
      })
  }

  private func expectResult(_ message: String, in app: XCUIApplication) {
    XCTAssertTrue(app.buttons["arrange.close"].waitForNonExistence(timeout: 12))
    expectNotice(message, in: app)
  }

  private func expectNotice(_ message: String, in app: XCUIApplication) {
    XCTAssertTrue(
      waitFor(timeout: 5) {
        toast(in: app).staticTexts.allElementsBoundByIndex.contains { $0.label == message }
      }, message)
  }

  private func toast(in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: "account.toast").firstMatch
  }

  private func expectPhotoAtTop(in app: XCUIApplication) {
    let scroll = app.scrollViews["days.review.scroll"]
    let photos = app.buttons.matching(identifier: "days.review.photo")
    XCTAssertTrue(
      waitFor(timeout: 8) {
        guard scroll.exists else { return false }
        let top = scroll.frame.minY
        return photos.allElementsBoundByIndex.contains {
          $0.isHittable && abs($0.frame.minY - top) < 3
        }
      })
  }
}
