import SwiftUI

struct DishFeelingAnchors: PreferenceKey {
  static let defaultValue: [UUID: CGRect] = [:]

  /// Keeps the last measured location for each dish.
  static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
    value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
  }
}
