import Foundation

#if os(iOS)
  import UIKit
#endif

/// An execution assertion shared by the save caller and the synchronization worker.
@MainActor
public final class RecordSyncExecution {
  #if os(iOS)
    private var task = UIBackgroundTaskIdentifier.invalid
    /// Reports whether the OS granted this assertion and it has not ended.
    var isActive: Bool { task != .invalid }
  #else
    private(set) var isActive = true
  #endif

  /// Starts the assertion before the caller begins a save or transmission.
  public init(onExpiration: @escaping @MainActor @Sendable () -> Void) {
    #if os(iOS)
      task = UIApplication.shared.beginBackgroundTask { [weak self] in
        MainActor.assumeIsolated {
          onExpiration()
          self?.end()
        }
      }
    #endif
  }

  /// Returns the assertion once, including on cancellation and expiration.
  public func end() {
    #if os(iOS)
      guard task != .invalid else { return }
      let old = task
      task = .invalid
      UIApplication.shared.endBackgroundTask(old)
    #else
      isActive = false
    #endif
  }
}
