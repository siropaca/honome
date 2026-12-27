import XCTest

/// Runs against an isolated S2 Camera simulator using the development entry point.
@MainActor
final class CameraTests: XCTestCase {
  /// A shutter press produces one frozen shot and retake restores the finder.
  func testFixedCaptureAndRetake() {
    let app = launch()
    let shutter = app.buttons["camera.shutter"]
    XCTAssertTrue(shutter.waitForExistence(timeout: 10))
    XCTAssertTrue(shutter.isEnabled)
    attachFrame("finder")
    shutter.tap()
    let retake = app.buttons["camera.retake"]
    XCTAssertTrue(retake.waitForExistence(timeout: 10))
    XCTAssertFalse(shutter.exists)
    retake.tap()
    XCTAssertTrue(shutter.waitForExistence(timeout: 10))
    let flash = app.buttons["camera.flash"]
    XCTAssertTrue(flash.exists)
    flash.tap()
    XCTAssertTrue(app.buttons["camera.flash.on"].waitForExistence(timeout: 5))
  }

  /// Verifies the OS asks for location after the first shutter instead of on opening.
  func testLocationPermissionStartsAtPreview() throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["HONOME_CAMERA_LOCATION"] == "1",
      "requires an isolated simulator with undecided location permission")
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/developer", "-s2-camera", "-s2-location"]
    app.launch()
    let shutter = app.buttons["camera.shutter"]
    XCTAssertTrue(shutter.waitForExistence(timeout: 15))
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let question = springboard.alerts.firstMatch
    XCTAssertFalse(question.exists)
    shutter.tap()
    XCTAssertTrue(question.waitForExistence(timeout: 10))
  }

  /// Exercises the three physical display modes on the isolated Duo and captures each view.
  func testDuoFrames() throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["HONOME_CAMERA_DUO"] == "1",
      "requires an isolated iPhone Duo simulator with a controllable hinge")
    XCUIDevice.shared.orientation = .portrait
    try Hinge.setAngle(Hinge.closed)
    let app = launch()
    try capture("duo-closed", app: app, width: 466, height: 678)
    try Hinge.setAngle(Hinge.open)
    try capture("duo-sideways", app: app, width: 951, height: 669)
    XCUIDevice.shared.orientation = .landscapeLeft
    try capture("duo-upright", app: app, width: 669, height: 951)
    app.buttons["camera.shutter"].tap()
    let retake = app.buttons["camera.retake"]
    XCTAssertTrue(retake.waitForExistence(timeout: 10))
    XCUIDevice.shared.orientation = .portrait
    try capture("duo-frozen-sideways", app: app, width: 951, height: 669, control: "camera.retake")
  }

  /// Opens the stable in-memory capture surface on a development build.
  private func launch() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-route", "/developer", "-s2-camera", "-s2-camera-export-fixture"]
    app.launch()
    return app
  }

  /// Waits until the requested display is in front before checking and attaching the camera.
  private func capture(
    _ name: String, app: XCUIApplication, width: CGFloat, height: CGFloat,
    control: String = "camera.shutter"
  ) throws {
    let shutter = app.buttons[control]
    let deadline = Date.now.addingTimeInterval(12)
    let window = app.windows.firstMatch
    while Date.now < deadline
      && (abs(window.frame.width - width) > 2 || abs(window.frame.height - height) > 2
        || !shutter.exists || !shutter.isEnabled || !shutter.isHittable)
    {
      RunLoop.current.run(until: .now.addingTimeInterval(0.25))
    }
    XCTAssertEqual(window.frame.width, width, accuracy: 2)
    XCTAssertEqual(window.frame.height, height, accuracy: 2)
    XCTAssertTrue(shutter.isEnabled)
    XCTAssertTrue(shutter.isHittable)
    attachFrame(name)
  }

  /// Attaches the displayed frame, including the status bar if it is present.
  private func attachFrame(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
