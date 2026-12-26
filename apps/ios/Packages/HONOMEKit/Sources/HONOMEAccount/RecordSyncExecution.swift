import Foundation

#if os(iOS)
  import UIKit
#endif

/// An execution assertion shared by the save caller and the synchronization worker.
@MainActor
public final class RecordSyncExecution {
  private var finish: (() -> Void)?

  /// Reports whether the OS granted this assertion and it has not ended.
  var isActive: Bool { finish != nil }

  /// Starts the assertion before the caller begins a save or transmission.
  public convenience init(onExpiration: @escaping @MainActor @Sendable () -> Void) {
    #if os(iOS)
      self.init(onExpiration: onExpiration) { expire in
        let task = UIApplication.shared.beginBackgroundTask {
          MainActor.assumeIsolated { expire() }
        }
        guard task != .invalid else { return nil }
        return { UIApplication.shared.endBackgroundTask(task) }
      }
    #else
      self.init(onExpiration: onExpiration) { _ in {} }
    #endif
  }

  /// Starts an assertion with the given execution provider and adapts its expiration to a release.
  init(
    onExpiration: @escaping @MainActor @Sendable () -> Void,
    begin: (@escaping @MainActor @Sendable () -> Void) -> (() -> Void)?
  ) {
    finish = begin { [weak self] in
      guard let self, self.isActive else { return }
      self.end()
      onExpiration()
    }
  }

  /// Returns a grant even if its last owner releases it without calling end.
  isolated deinit {
    end()
  }

  /// Returns the assertion once, including on cancellation and expiration.
  public func end() {
    let finish = self.finish
    self.finish = nil
    finish?()
  }
}
