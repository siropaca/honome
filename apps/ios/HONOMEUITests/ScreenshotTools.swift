import XCTest

/// What the screenshot tool (apps/ios/Scripts/shoot-ios.ts) cannot do with `simctl`: fold the
/// iPhone Duo, bring the home screen's page with the app's icons into view, and go back to the
/// first page afterwards. The tool runs one of these tests alone with an environment value set
/// (`TEST_RUNNER_HONOME_…` on the command line), and what it leaves stays after it ends. Run any
/// other way, they are skipped.
@MainActor
final class ScreenshotTools: XCTestCase {
  func testShowPatternMenu() throws {
    let environment = ProcessInfo.processInfo.environment
    try XCTSkipIf(environment["HONOME_MENU_ROUTE"] == nil, "run by the screenshot tool")
    let route = try XCTUnwrap(environment["HONOME_MENU_ROUTE"])
    let stage = try XCTUnwrap(environment["HONOME_MENU_STAGE"])
    let entry = try XCTUnwrap(environment["HONOME_MENU_ENTRY"])
    let row = try XCTUnwrap(environment["HONOME_MENU_ROW"])
    let app = XCUIApplication()
    app.launchArguments = ["-route", route, "-route-stage", stage, "-static-shot"]
    app.launch()
    let button = app.buttons[entry].firstMatch
    XCTAssertTrue(waitFor(timeout: 25) { button.isHittable })
    button.tap()
    if let submenu = environment["HONOME_MENU_SUBMENU"] {
      tapMealMenuRow(submenu, in: app)
    }
    XCTAssertTrue(waitFor(timeout: 10) { mealMenuRow(row, in: app)?.isHittable == true })
    let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    capture.name = "PatternMenu"
    capture.lifetime = .keepAlways
    add(capture)
  }

  /// A form of the iPhone Duo: the hinge's angle and the way it is held.
  private struct Posture {
    let angle: CGFloat
    let orientation: UIDeviceOrientation
  }

  /// The forms of the iPhone Duo, by the names the screenshot tool gives them.
  private static let postures: [String: Posture] = [
    // Closed: the outer screen, upright.
    "closed": Posture(angle: Hinge.closed, orientation: .portrait),
    // Open and held as the outer screen is held: the inner screen is a book, wider than tall.
    "book": Posture(angle: Hinge.open, orientation: .portrait),
    // Open and turned on its side: the inner screen stands upright.
    "open": Posture(angle: Hinge.open, orientation: .landscapeLeft),
  ]

  /// Puts the iPhone Duo into the form named by `HONOME_POSTURE` (closed, book, open).
  /// The caller waits for and checks the named display because XCTest's main screen can still
  /// refer to the inactive display after a fold. Needs Xcode 27.3 or later (Hinge).
  func testSetPosture() throws {
    let name = ProcessInfo.processInfo.environment["HONOME_POSTURE"]
    try XCTSkipIf(name == nil, "run by the screenshot tool with HONOME_POSTURE")
    let posture = try XCTUnwrap(Self.postures[name ?? ""], "no posture named \(name ?? "")")
    // Stood upright before the hinge moves: closed while on its side, the Duo kept its inner
    // screen in front.
    XCUIDevice.shared.orientation = .portrait
    try Hinge.setAngle(posture.angle)
    if posture.orientation != .portrait {
      // Turn the device once the system has finished handing over to the inner display.
      RunLoop.current.run(until: .now.addingTimeInterval(1))
    }
    XCUIDevice.shared.orientation = posture.orientation
  }

  /// Goes to the home screen and pages to the icon named by `HONOME_HOME_ICON` (the name under
  /// the icon): from the first page, to the right until the icon is on the screen.
  func testShowHomeIcon() throws {
    let name = ProcessInfo.processInfo.environment["HONOME_HOME_ICON"]
    try XCTSkipIf(name == nil, "run by the screenshot tool with HONOME_HOME_ICON")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    goToFirstHomePage()
    let icon = springboard.icons[name ?? ""]
    XCTAssertTrue(icon.waitForExistence(timeout: 10), "no icon named \(name ?? "")")
    for _ in 0..<10 where !icon.isHittable {
      springboard.swipeLeft()
      RunLoop.current.run(until: .now.addingTimeInterval(1))
    }
    XCTAssertTrue(icon.isHittable, "the icon \(name ?? "") is on no page")
  }

  /// Goes to the first page of the home screen: the first press of the home button leaves any
  /// app, the second goes to the first page.
  private func goToFirstHomePage() {
    for _ in 0..<2 {
      XCUIDevice.shared.press(.home)
      RunLoop.current.run(until: .now.addingTimeInterval(1))
    }
  }
}
