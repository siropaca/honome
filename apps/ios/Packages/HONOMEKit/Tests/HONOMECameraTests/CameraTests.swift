import CoreGraphics
import Foundation
import Testing

@testable import HONOMECamera

/// Verifies the capture frame, status bar and shutter on the five supported shapes.
@Test func framesAndControls() {
  let phone = CameraLayout(size: CGSize(width: 402, height: 874), top: 62, bottom: 34)
  #expect(phone.frame == CGRect(x: 0, y: 122, width: 402, height: 536))
  #expect(!phone.hidesStatusBar)
  #expect(phone.shutterCenter.y < 874 - 34)
  #expect(phone.shutterCenter.y - 36 >= phone.placeCenter.y + 22)
  let se = CameraLayout(size: CGSize(width: 375, height: 667), top: 20, bottom: 0)
  #expect(se.frame == CGRect(x: 0, y: 52, width: 375, height: 500))
  #expect(se.hidesStatusBar)
  #expect(se.placeCenter.y + 22 == se.frame.maxY - 12)
  let closed = CameraLayout(
    size: CGSize(width: 466, height: 678), top: 0, bottom: 34, posture: .outer,
    reserved: [CGRect(x: 382, y: 0, width: 84, height: 82)])
  #expect(closed.frame == CGRect(x: 0, y: 0, width: 466, height: 678))
  #expect(closed.closeCenter.x == 38)
  #expect(closed.flashCenter.x + 22 == 382)
  #expect(closed.mealCenter.x == (closed.closeCenter.x + closed.flashCenter.x) / 2)
  let upright = CameraLayout(
    size: CGSize(width: 669, height: 951), top: 0, bottom: 34, posture: .innerUpright)
  #expect(upright.frame == CGRect(x: 0, y: 228, width: 669, height: 502))
  let sideways = CameraLayout(
    size: CGSize(width: 951, height: 669), top: 0, bottom: 34, posture: .innerSideways)
  #expect(sideways.frame == CGRect(x: 224, y: 0, width: 502, height: 669))
  #expect(sideways.shutterCenter.x > sideways.frame.maxX)
}

/// Uses the full standard field except for the modest outer-display crop.
@Test func photoPresentation() {
  let portrait = CGSize(width: 3024, height: 4032)
  let outer = CGRect(x: 0, y: 0, width: 466, height: 678)
  let visible = CameraLayout.imageRect(size: portrait, in: outer, fill: true)
  #expect(visible.midX == outer.midX && visible.height == outer.height)
  #expect(visible.minX < 0)
  let upright = CGRect(x: 0, y: 228, width: 669, height: 502)
  let rotated = CameraLayout.imageRect(size: portrait, in: upright, fill: false)
  #expect(rotated.height == upright.height && rotated.width < upright.width)
  #expect(rotated.midX == upright.midX)
}

/// Rejects oversize and non-native capture dimensions.
@Test func captureDimensions() {
  #expect(
    CameraPolicy.dimensions(from: [
      .init(width: 5712, height: 4284), .init(width: 1920, height: 1080),
      .init(width: 2048, height: 1536), .init(width: 4032, height: 3024),
    ]) == .init(width: 4032, height: 3024))
  #expect(CameraPolicy.dimensions(from: [.init(width: 5712, height: 4284)]) == nil)
}

/// Uses the first optical switch point only for an ultra-wide to wide virtual camera.
@Test func standardZoom() {
  #expect(CameraPolicy.standardZoom(ultraWideThenWide: true, switches: [2, 5], range: 1...6) == 2)
  #expect(CameraPolicy.standardZoom(ultraWideThenWide: true, switches: [2], range: 1...1) == nil)
  #expect(CameraPolicy.standardZoom(ultraWideThenWide: false, switches: [2], range: 1...6) == nil)
  #expect(CameraPolicy.zoom(magnification: 6, base: 2, maximum: 9) == 9)
}

/// Accounts for the original, a second copy and the database before accepting capture.
@Test func freeSpace() {
  let mib: Int64 = 1_048_576
  #expect(!CameraPolicy.hasCapacity(80 * mib - 1, recentLargest: nil))
  #expect(CameraPolicy.hasCapacity(80 * mib, recentLargest: nil))
  #expect(!CameraPolicy.hasCapacity(100 * mib, recentLargest: 40 * mib))
  #expect(CameraPolicy.hasCapacity(nil, recentLargest: nil))
}
