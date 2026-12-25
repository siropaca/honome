import CoreGraphics
import Foundation

#if canImport(UIKit)
  import SwiftUI
  import UIKit
#endif

extension TextStyleToken {
  /// Applies the token's cap and the cap of its current placement to a type scale ratio.
  public func scale(styleRatio: CGFloat, placeCap: CGFloat? = nil) -> CGFloat {
    min(styleRatio, maxScale ?? .infinity, placeCap ?? .infinity)
  }

  /// Uses the shared table, with the default size as the reference.
  func scale(step: Int, placeCap: CGFloat? = nil) -> CGFloat {
    let sizes = dynamicType.pointSizes
    return scale(styleRatio: sizes[step] / sizes[3], placeCap: placeCap)
  }
}

#if canImport(UIKit)
  extension TextStyleToken {
    /// Reads the current category using the same nominal sizes as the browser mock.
    public func scale(compatibleWith traits: UITraitCollection? = nil, placeCap: CGFloat? = nil)
      -> CGFloat
    {
      let category = (traits ?? .current).preferredContentSizeCategory
      let size = DynamicTypeSize(category) ?? .large
      return scale(at: size, placeCap: placeCap)
    }

    /// Resolves the SwiftUI Dynamic Type setting to the shared table.
    public func scale(at dynamicTypeSize: DynamicTypeSize, placeCap: CGFloat? = nil) -> CGFloat {
      let size = DynamicTypeSize.allCases.firstIndex(of: dynamicTypeSize) ?? 3
      return scale(step: size, placeCap: placeCap)
    }
  }
#endif
