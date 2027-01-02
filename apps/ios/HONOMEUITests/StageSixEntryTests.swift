import XCTest

@MainActor
final class StageSixEntryTests: XCTestCase {
  func testMealMenuOpensArrangementAndReturnsToReview() {
    let app = launch("/days/detail-arrange")
    tap("days.review.mealMore", in: app)
    let identifiers = [
      "record.meal.changePlace", "record.meal.memo", "record.arrange.open",
      "record.removeMeal.open",
    ]
    XCTAssertTrue(
      waitFor(timeout: 8) {
        identifiers.allSatisfy { mealMenuRow($0, in: app)?.isHittable == true }
      })
    let positions = identifiers.compactMap { mealMenuRow($0, in: app)?.frame.midY }
    XCTAssertEqual(positions, positions.sorted())
    tapMealMenuRow("record.arrange.open", in: app)
    tap("arrange.close", in: app)
    XCTAssertTrue(app.buttons["arrange.close"].waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.buttons["days.review.mealMore"].isHittable)
  }

  func testEarlierMealSheetHasPlaceAndArrangementEntries() {
    let app = launch("/days/sheet-previous")
    tap("record.meal.place", in: app)
    XCTAssertTrue(app.textFields["record.shop.search"].waitForExistence(timeout: 8))
    dismissPlace(in: app)
    tap("record.arrange.open", in: app)
    tap("arrange.close", in: app)
    XCTAssertTrue(app.buttons["arrange.close"].waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.buttons["record.arrange.open"].isHittable)
  }

  func testUnnamedDishHasAPaddedRowButOnlyTheWordsOpenEditing() {
    let app = launch("/days/sheet-previous")
    let name = app.buttons["record.dish.openName"].firstMatch
    XCTAssertTrue(name.waitForExistence(timeout: 8))
    let input = app.textViews["record.dish.nameInput"]
    name.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      .withOffset(CGVector(dx: 68, dy: 0)).tap()
    XCTAssertFalse(input.waitForExistence(timeout: 2))
    name.tap()
    XCTAssertTrue(input.waitForExistence(timeout: 8))
  }

  func testSingleDishWithNoNeighborOmitsArrangement() {
    let app = launch("/days/detail-menu-one")
    tap("days.review.mealMore", in: app)
    XCTAssertTrue(waitFor(timeout: 8) { mealMenuRow("record.meal.changePlace", in: app) != nil })
    XCTAssertNil(mealMenuRow("record.arrange.open", in: app))
  }

  func testRemovalFixtureShowsAllNinePhotosInTheMessage() {
    let app = launch("/days/detail-photos-remove")
    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 8))
    let photos = "この品の写真9枚がすべて外れます。"  // check-literals: allow test input
    XCTAssertTrue(
      alert.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", photos)).firstMatch
        .exists)
    alert.buttons[String(localized: .mealRemoveNo)].firstMatch.tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.scrollViews["days.review.scroll"].exists)
  }

  private func dismissPlace(in app: XCUIApplication) {
    let backdrop = app.buttons["record.meal.place.backdrop"]
    if backdrop.exists {
      backdrop.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
    } else {
      tap("record.meal.place.close", in: app)
    }
  }

  private func launch(_ route: String) -> XCUIApplication {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["-route", route, "-route-stage", "6"]
    app.launch()
    return app
  }

  private func tap(_ id: String, in app: XCUIApplication) {
    let button = app.buttons[id].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 12), id)
    button.tap()
  }
}
