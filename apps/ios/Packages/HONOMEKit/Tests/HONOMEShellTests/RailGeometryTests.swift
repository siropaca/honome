import Foundation
import Testing

@testable import HONOMEShell

struct RailGeometryTests {
  /// Keeps the page or Duo center when there is no hole in the button's path.
  @Test func clearControlKeepsItsPreferredCenter() {
    let phone = CGRect(x: 0, y: 0, width: 390, height: 844)
    let page = CGRect(x: 16, y: 51, width: 44, height: 44)
    let elsewhere = CGRect(x: 156, y: 0, width: 78, height: 70)
    #expect(
      RailGeometry.center(of: page, in: phone, avoiding: [elsewhere], clearance: 2)
        == CGPoint(x: 38, y: 73))

    let duo = CGRect(x: 0, y: 0, width: 440, height: 920)
    let rail = CGRect(x: 370, y: 148, width: 44, height: 44)
    let above = CGRect(x: 354, y: 0, width: 86, height: 140)
    #expect(
      RailGeometry.center(of: rail, in: duo, avoiding: [above], clearance: 2)
        == CGPoint(x: 392, y: 170))
  }

  /// Clears holes intersecting the full control, including holes below its original top.
  @Test func clearsSuccessiveOcclusionsInAnyOrder() {
    let duo = CGRect(x: 0, y: 0, width: 440, height: 920)
    let rail = CGRect(x: 370, y: 148, width: 44, height: 44)
    let first = CGRect(x: 396, y: 168, width: 44, height: 18)
    let second = CGRect(x: 371, y: 212, width: 44, height: 32)
    let otherSide = CGRect(x: 16, y: 148, width: 220, height: 188)
    #expect(
      RailGeometry.center(
        of: rail, in: duo, avoiding: [second, otherSide, first], clearance: 2
      ) == CGPoint(x: 392, y: 268))
  }

  /// Suppresses the control when moving past the hole would take it off the display.
  @Test func returnsNoPositionWhenAllRoomIsBlocked() {
    let bounds = CGRect(x: 0, y: 0, width: 440, height: 200)
    let rail = CGRect(x: 370, y: 148, width: 44, height: 44)
    let hole = CGRect(x: 388, y: 165, width: 52, height: 35)
    #expect(RailGeometry.center(of: rail, in: bounds, avoiding: [hole], clearance: 2) == nil)
  }
}
