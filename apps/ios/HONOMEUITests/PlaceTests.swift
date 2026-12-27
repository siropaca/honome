import XCTest

/// The place a window was in comes back after the system ends the app in the background
/// (docs/tech/ios.md "状態"): the chosen tab is kept in the scene's storage. Run in the
/// development build (scheme HONOME Dev) and in the app of every day (scheme HONOME), whose
/// windows are made without the development build's scene delegate.
@MainActor
final class PlaceTests: XCTestCase {
  func testChosenTabComesBack() throws {
    // Without -route: the window takes back its place and writes it.
    let app = XCUIApplication()
    app.launchArguments = ["-uiTestState", "signedIn", "-uiTestBackgroundExit"]
    app.launch()
    let names = HONOMEApp.tabNames
    XCTAssertTrue(app.tabButton(names[0]).waitForExistence(timeout: 10))
    // A tab that is neither the one the last run left nor 日々, where a window opens anew: the
    // test passes only when this run's choice comes back.
    let shown = app.selectedTabName()
    let chosen = try XCTUnwrap(names.dropFirst().first { $0 != shown })
    app.tabButton(chosen).tap()
    XCTAssertTrue(app.tabButton(chosen).isSelected, "\(chosen) is not chosen after a tap")
    let process = app.signals("tests.pid").firstMatch
    XCTAssertTrue(process.waitForExistence(timeout: 5))
    let pid = try XCTUnwrap(pid_t(process.signalFields.first ?? "").flatMap { $0 > 1 ? $0 : nil })
    // The system writes the scene's storage when the app goes to the background. Another app is
    // brought to the front rather than the home button pressed: on the iPhone Duo simulator the
    // button goes to the inner screen, and the app on the closed outer screen stays in front.
    XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
    XCTAssertTrue(
      waitFor { app.state == .runningBackground || app.state == .runningBackgroundSuspended },
      "the app did not go to the background")
    RunLoop.current.run(until: .now.addingTimeInterval(2))
    // End only the background process. XCTest's terminate() asks SpringBoard to end the app
    // and can discard the scene with it, as if the user had closed it from the app switcher.
    try endBackgroundProcess(pid)
    XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
    // Bring the existing scene back as tapping the app icon would, retaining the test arguments.
    app.activate()
    // The tab bar can be drawn before SwiftUI delivers the restored scene storage.
    XCTAssertTrue(
      waitFor(timeout: 10) {
        let button = app.tabButton(chosen)
        return button.exists && button.isSelected
      },
      "\(chosen) did not come back; \(app.selectedTabName() ?? "no tab") is chosen")
  }

  /// Allows a local host to verify and end the test app by PID.
  private func endBackgroundProcess(_ pid: pid_t) throws {
    if ProcessInfo.processInfo.environment["HONOME_HOST_END_TEST_APP"] == "1" {
      let request = FileManager.default.temporaryDirectory.appendingPathComponent("host-exit-pid")
      try String(pid).write(to: request, atomically: true, encoding: .utf8)
    } else {
      XCTAssertEqual(kill(pid, SIGKILL), 0)
    }
  }
}
