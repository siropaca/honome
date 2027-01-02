import Foundation
import HONOMEInternal
import HONOMEShell

/// How the app's windows start. Only the development build (INTERNAL) reads the launch argument
/// `-route "<path>"` to start on a pattern (docs/tech/ios.md "パターンを id で開く方法"); the
/// app of every day always opens as the person left it, and does not carry the route's code
/// into its calls.
enum LaunchOptions {
  static let route: LaunchRoute? = {
    #if targetEnvironment(simulator)
      if UITestAccount.active, ProcessInfo.processInfo.arguments.contains("-uiTestState") {
        return nil
      }
    #endif
    #if INTERNAL
      do { return try LaunchRoute.find(in: ProcessInfo.processInfo.arguments) } catch {
        fatalError("\(error)")
      }
    #else
      return nil
    #endif
  }()

  static let start = route?.windowStart ?? WindowStart.asLeft

  /// The recording pattern, when the app was launched to show frozen sample values.
  static var recordPattern: RecordPattern? {
    if case .record(let pattern)? = route?.screen { return pattern }
    return nil
  }

  static var stagedDays: (stage: Int, path: String)? {
    if case .stagedDays(let stage, let path)? = route?.screen { return (stage, path) }
    return nil
  }

  #if INTERNAL
    static var writePattern: String? {
      if case .stageSevenWrite(let name)? = route?.screen { return name }
      return nil
    }

    static var pickPattern: String? {
      if case .stageEightPick(let name)? = route?.screen { return name }
      return nil
    }

    /// The index or category of the component gallery to show at launch.
    static var parts: PartsRoute? {
      if case .parts(let part)? = route?.screen { return part }
      return nil
    }

    static let freezesPatternMotion = ProcessInfo.processInfo.arguments.contains("-static-shot")

    static var dishPattern: RecordPattern? {
      recordPattern.flatMap { $0.rawValue.hasPrefix("/dish/") ? $0 : nil }
    }

    /// The path given to `-route`, as it is written, or nil: the mark of the pattern shown holds
    /// it (PatternMarker).
    static let routePath: String? = try? LaunchRoute.path(in: ProcessInfo.processInfo.arguments)
  #endif
}
