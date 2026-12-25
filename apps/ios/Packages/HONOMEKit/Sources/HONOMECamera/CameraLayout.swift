import CoreGraphics
import Foundation

/// Screen geometry shared by the live finder, the frozen photo and the save transition.
public struct CameraLayout: Sendable {
  public enum Posture: Equatable, Sendable { case phone, outer, innerUpright, innerSideways }

  public let frame: CGRect
  public let hidesStatusBar: Bool
  public let closeCenter: CGPoint
  public let mealCenter: CGPoint
  public let flashCenter: CGPoint
  public let shutterCenter: CGPoint
  public let saveCenter: CGPoint
  public let placeCenter: CGPoint
  public let placeWidth: CGFloat
  public let posture: Posture

  /// Computes control positions independently of their content and the keyboard.
  public init(
    size: CGSize, top: CGFloat, bottom: CGFloat, posture: Posture = .phone,
    reserved: [CGRect] = []
  ) {
    let width = size.width
    let height = size.height
    let safeBottom = max(bottom, 12)
    let portraitHeight = width / 0.75
    let regularStart = top + 60
    let free = height - safeBottom - regularStart - portraitHeight - 44 - 52
    let short = posture == .phone && top <= 20 && floor(free * 0.4) < 24
    let side = posture == .innerSideways
    let controlTop: CGFloat
    switch posture {
    case .innerSideways: controlTop = 16
    case .innerUpright: controlTop = max(top, 30)
    case .outer: controlTop = max(top, 24)
    case .phone: controlTop = short ? 0 : top
    }
    let controlY = controlTop + 26
    let safeRight =
      reserved.filter { $0.minY < controlY + 22 && $0.maxY > controlY - 22 }
      .map(\.minX).min() ?? width
    let rightEdge = posture == .outer ? min(width - 16, safeRight) : width - 16
    closeCenter = CGPoint(x: 38, y: controlY)
    flashCenter = CGPoint(x: rightEdge - 22, y: controlY)
    mealCenter = CGPoint(x: (38 + rightEdge - 22) / 2, y: controlY)
    hidesStatusBar = posture != .phone || short
    self.posture = posture

    switch posture {
    case .innerSideways:
      let pictureWidth = (height * 0.75).rounded()
      frame = CGRect(
        x: floor((width - pictureWidth) / 2), y: 0, width: pictureWidth, height: height)
    case .innerUpright:
      frame = CGRect(
        x: 0, y: (height * 0.24).rounded(), width: width, height: (width * 0.75).rounded())
    case .outer:
      frame = CGRect(origin: .zero, size: size)
    case .phone:
      frame = CGRect(x: 0, y: short ? 52 : regularStart, width: width, height: portraitHeight)
    }
    placeWidth = frame.width

    if side {
      saveCenter = CGPoint(x: (frame.maxX + width) / 2, y: height / 2)
      shutterCenter = saveCenter
      placeCenter = CGPoint(x: frame.midX, y: height - safeBottom - 12 - 22)
    } else if short {
      saveCenter = CGPoint(x: width / 2, y: (height + frame.maxY) / 2)
      shutterCenter = saveCenter
      placeCenter = CGPoint(x: width / 2, y: frame.maxY - 12 - 22)
    } else if posture == .outer {
      saveCenter = CGPoint(x: width / 2, y: height - safeBottom - 8 - 26)
      shutterCenter = CGPoint(x: width / 2, y: saveCenter.y + 4)
      placeCenter = CGPoint(x: width / 2, y: saveCenter.y - 26 - 32 - 22)
    } else {
      let remaining = max(0, height - safeBottom - frame.maxY - 44 - 52)
      let share = floor(remaining * 0.4)
      let gap = min(remaining, max(32, share))
      let under = min(remaining - gap, remaining - share * 2)
      saveCenter = CGPoint(x: width / 2, y: height - safeBottom - under - 26)
      shutterCenter = CGPoint(x: width / 2, y: saveCenter.y + 4)
      placeCenter = CGPoint(x: width / 2, y: saveCenter.y - 26 - gap - 22)
    }
  }

  /// Fits the whole captured field, or fills only the nearly 3:4 outer display.
  public static func imageRect(size: CGSize, in frame: CGRect, fill: Bool) -> CGRect {
    let scaleX = frame.width / size.width
    let scaleY = frame.height / size.height
    let scale = fill ? max(scaleX, scaleY) : min(scaleX, scaleY)
    let width = size.width * scale
    let height = size.height * scale
    return CGRect(
      x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
  }
}
