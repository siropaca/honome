import XCTest

/// The iPhone Duo's hinge, to fold and open the Duo in a test. Whether a test runs on a Duo is
/// read from the simulator (TestDevice), so that it is known on any Xcode.
///
/// `XCUIDevice.hinge` and `XCUIHinge` came with the XCUIAutomation of Xcode 27.3 (module version
/// 25517), and their headers carry no availability that a check at run time could read. CI builds
/// with the Xcode of .xcode-version, which may be older, so the code that touches the hinge is
/// compiled only against that module or a newer one (`canImport(_:_version:)`, which compares
/// the module's own version), and a test that needs the hinge is skipped on an older Xcode. Once
/// .xcode-version reaches 27.3, the tests run again without a change here. The Swift compiler is
/// 6.4.4 in both 27.2 and 27.3, so `compiler(>=)` cannot tell them apart (docs/tech/ios.md
/// "CI").
@MainActor
enum Hinge {
  /// Why a test that needs the hinge is skipped on an older Xcode.
  static let needsNewerXcode = "needs Xcode 27.3 or later (XCUIDevice.hinge)"
  /// The angle of the Duo closed, in radians.
  static let closed: CGFloat = 0
  /// The angle of the Duo opened flat, in radians.
  static let open: CGFloat = .pi

  /// Folds or opens the Duo to an angle.
  /// - Parameter angle: The angle in radians: 0 is closed, pi is flat open.
  /// - Throws: `XCTSkip` on an older Xcode or simulator runtime; an error on a device without
  ///   a hinge.
  static func setAngle(_ angle: CGFloat) throws {
    #if canImport(XCUIAutomation, _version: 25517)
      guard #available(iOS 27.3, *) else {
        throw XCTSkip("the iOS 27.2 simulator does not accept XCUIHinge angle changes")
      }
      try XCTUnwrap(XCUIDevice.shared.hinge, "not an iPhone Duo").angle = angle
    #else
      throw XCTSkip(needsNewerXcode)
    #endif
  }
}

extension XCTestCase {
  /// Folds or opens the Duo for this test alone. The simulator keeps its posture between tests,
  /// so the test hands back a closed, upright Duo: the others are written for that screen.
  @MainActor
  func startDuo(at angle: CGFloat) throws {
    try Hinge.setAngle(angle)
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.orientation = .portrait
      try Hinge.setAngle(Hinge.closed)
    }
  }
}

/// The simulator the tests run on.
enum TestDevice {
  /// The model of the iPhone Duo (its simulator's device type, `iPhone Duo`).
  private static let duoModels: Set<String> = ["iPhone19,4"]

  /// Whether the tests run on an iPhone Duo. Read from the simulator's model, not the hinge, so
  /// that the tests that only leave the Duo out run on an Xcode without the hinge too. The UI
  /// tests run on simulators alone (apps/ios/README.md).
  static var isDuo: Bool {
    duoModels.contains(ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "")
  }
}
