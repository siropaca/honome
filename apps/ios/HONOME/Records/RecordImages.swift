import Foundation
import ImageIO
import SwiftUI

/// Decodes a bounded image on a worker; views hold only its pixels.
enum RecordImages {
  /// Reads and orients a thumbnail for the band or a recovered preview.
  nonisolated static func thumbnail(_ url: URL, maxPixels: Int) async -> CGImage? {
    await Task.detached {
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      return CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceShouldCacheImmediately: true,
          kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }.value
  }
}

extension View {
  /// Lets a visible print schedule its own reload after the thumbnail cache has been purged.
  func onPhotoMemoryWarning(perform action: @escaping () -> Void) -> some View {
    onReceive(
      NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
    ) { _ in action() }
  }
}
