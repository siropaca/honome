import XCTest

/// Launching the app for a test, always on the same tab, so that no test depends on the tab an
/// earlier test left behind.
enum HONOMEApp {
  /// The tabs' names, in the order of the bar. The words are the app's own, from its String
  /// Catalog (packages/copy), compiled into the tests too.
  static let tabNames = [
    String(localized: .tabsDays), String(localized: .tabsLibrary),
    String(localized: .tabsFriends), String(localized: .tabsSearch),
  ]
  static let tabIDs = ["tab.days", "tab.library", "tab.friends", "tab.search"]

  /// Launches the app on the first page of 日々. The development build opens where `-route`
  /// says, without the place the last run left and without writing it; the app of every day
  /// reads past `-route` and opens where the last run left it, so 日々 is chosen by a tap.
  /// - Parameter arguments: More launch arguments.
  /// - Returns: The app.
  @MainActor
  static func launch(_ arguments: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn"] + arguments
    app.launch()
    XCTAssertTrue(app.waitForTab(tabNames[0]), "the tabs did not come")
    let days = app.tabButton(tabNames[0])
    if !days.isSelected { days.tap() }
    XCTAssertTrue(days.isSelected, "the app did not start on \(tabNames[0])")
    return app
  }
}

@MainActor
extension XCUIApplication {
  /// A tab's button, wherever the OS puts the tabs: in the tab bar on a phone, in the band at the
  /// side of the iPhone Duo's screen (which is not a tab bar to the tests).
  /// - Parameter name: The tab's name.
  /// - Returns: The button.
  func tabButton(_ name: String) -> XCUIElement {
    let index = HONOMEApp.tabNames.firstIndex(of: name)
    let identifier = index.map { HONOMEApp.tabIDs[$0] } ?? name
    let tab = buttons.matching(identifier: identifier).firstMatch
    // SwiftUI can expose the symbol's identifier before assigning one to the native tab.
    let symbolButton = buttons.containing(.image, identifier: "honome.\(identifier)").firstMatch
    if !tab.exists, symbolButton.exists {
      return symbolButton
    }
    return tab
  }

  /// Waits for a tab, asking again each time under which identifier SwiftUI exposes it: a query
  /// made before the tabs are drawn would keep to the one it was made with.
  /// - Parameters:
  ///   - name: The tab's name.
  ///   - timeout: How long to wait, in seconds; long enough for a slow CI Mac.
  /// - Returns: Whether the tab came in time.
  func waitForTab(_ name: String, timeout: TimeInterval = 45) -> Bool {
    let deadline = Date.now.addingTimeInterval(timeout)
    while Date.now < deadline {
      if tabButton(name).exists { return true }
      RunLoop.current.run(until: .now.addingTimeInterval(0.2))
    }
    return tabButton(name).exists
  }

  /// The name of the tab that is chosen.
  /// - Returns: The name, or nil when no tab reads as chosen.
  func selectedTabName() -> String? {
    HONOMEApp.tabNames.first { tabButton($0).isSelected }
  }
}

extension XCTestCase {
  /// Waits for a condition the UI comes to.
  /// - Parameters:
  ///   - timeout: How long to wait, in seconds.
  ///   - condition: The condition.
  /// - Returns: Whether it came true in time.
  @MainActor
  func waitFor(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date.now.addingTimeInterval(timeout)
    while Date.now < deadline {
      if condition() { return true }
      RunLoop.current.run(until: .now.addingTimeInterval(0.2))
    }
    return condition()
  }

  /// Brings another app to the front and waits until this one is in the background.
  ///
  /// The home button is not pressed: on the iPhone Duo simulator it goes to the inner screen, and
  /// the app on the closed outer screen stays in front.
  /// - Parameter app: The app that leaves the screen.
  @MainActor
  func sendToBackground(_ app: XCUIApplication) {
    XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
    XCTAssertTrue(
      waitFor(timeout: 8) {
        app.state == .runningBackground || app.state == .runningBackgroundSuspended
      },
      "the app did not go to the background")
  }

  /// Opens the page for a dish without a photo from the band's menu.
  @MainActor
  func openWriter(in app: XCUIApplication) -> XCUIElement {
    let add = app.buttons["record.add"]
    XCTAssertTrue(waitFor(timeout: 12) { add.exists && add.isHittable })
    add.tap()
    let write = app.buttons["record.write"]
    XCTAssertTrue(write.waitForExistence(timeout: 8))
    write.tap()
    permitSystemQuestion()
    let name = app.textViews["write.name"]
    XCTAssertTrue(name.waitForExistence(timeout: 10))
    XCTAssertTrue(waitFor { name.isHittable })
    return name
  }

  /// Answers the simulator's standard system prompts if permission has not yet been decided.
  @MainActor
  func permitSystemQuestion() {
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

extension XCUIElement {
  /// Finds simulator fixture probes by identifier without reading narration labels.
  func signals(_ name: String) -> XCUIElementQuery {
    descendants(matching: .any)
      .matching(NSPredicate(format: "identifier BEGINSWITH %@", name + ":"))
  }

  /// Returns the test-only fields after a fixture probe's identifier prefix.
  var signalFields: [String] {
    identifier.split(separator: ":").dropFirst().map(String.init)
  }
}

extension XCTestCase {
  /// UIKit menus presented from a SwiftUI hosting view can omit row identifiers.
  @MainActor
  func mealMenuRow(_ id: String, in app: XCUIApplication) -> XCUIElement? {
    let tagged = app.buttons[id].firstMatch
    if tagged.exists { return tagged }
    let symbol: String
    switch id {
    case "record.meal.add": symbol = "plus"
    case "record.meal.changePlace": symbol = "honome.pin"
    case "record.meal.memo", "record.write": symbol = "pencil"
    case "record.pick": symbol = "photo.on.rectangle"
    case "record.shoot": symbol = "camera"
    case "record.arrange.open": symbol = "honome.merge"
    case "record.removeMeal.open": symbol = "nosign"
    default: return nil
    }
    return app.collectionViews.cells.buttons.containing(.image, identifier: symbol)
      .allElementsBoundByIndex.last
  }

  @MainActor
  func tapMealMenuRow(_ id: String, in app: XCUIApplication) {
    XCTAssertTrue(waitFor(timeout: 8) { mealMenuRow(id, in: app)?.isHittable == true })
    mealMenuRow(id, in: app)?.tap()
  }
}
