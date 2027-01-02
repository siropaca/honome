import HONOMEShell

/// Which pattern to open, read from the launch argument `-route "<path>"` of the development build
/// (docs/tech/ios.md "パターンを id で開く方法"). The path is written as in the spec mock and
/// in `stage.json` (`/library?grain=0`). Of its query, `grain` is read; `device`, `theme` and
/// `text` are read past, as the screenshot tool sets them on the simulator itself; any other key
/// is refused, so that a misspelt key does not quietly give a screenshot of another pattern.
public struct LaunchRoute: Equatable, Sendable {
  /// The screen to open.
  public enum Screen: Equatable, Sendable {
    /// The first page of a tab: `/`, `/library`, `/friends`, `/search`.
    case tab(TabKey)
    /// The launch screen: `/launch`.
    case launch
    /// The development screen over the first page of 日々: `/developer`. Not a pattern of a
    /// stage; it lets an agent open the screen on the simulator without the icon's quick action.
    case developer
    case parts(PartsRoute)
    case account(AccountPattern)
    case record(RecordPattern)
    case stagedDays(stage: Int, path: String)
    case stageSevenWrite(String)
    case stageEightPick(String)
  }

  /// What is wrong with a route.
  public enum ParseError: Error, Equatable, CustomStringConvertible {
    /// `-route` is given without a path after it.
    case missingPath
    /// `-route-stage` must identify a stage supported by the development build.
    case badStage(String)
    /// The path names no screen.
    case unknownPath(String)
    /// The query has a key that is neither read nor read past.
    case unknownKey(String)
    /// A query value that is read is not one it can take.
    case badValue(key: String, value: String)

    public var description: String {
      switch self {
      case .missingPath: "-route needs a path, as in -route /library"
      case .badStage(let value): "-route-stage needs a stage number from 0 to 8 (got \(value))"
      case .unknownPath(let path): "-route \(path) names no screen"
      case .unknownKey(let key):
        "-route: \(key) is not a key of a pattern (device, theme, text, grain)"
      case .badValue(let key, let value): "-route: \(key)=\(value) is not 0 or 1"
      }
    }
  }

  /// The screen to open.
  public var screen: Screen
  /// Whether the paper shows its grain (`grain=0` turns it off).
  public var showsGrain: Bool
  public var seconds: Double?
  public var noFilm = false

  /// Makes a route.
  /// - Parameters:
  ///   - screen: The screen to open.
  ///   - showsGrain: Whether the paper shows its grain.
  public init(screen: Screen, showsGrain: Bool = true) {
    self.screen = screen
    self.showsGrain = showsGrain
  }

  /// The keys of the query that the simulator, not the app, takes care of.
  private static let keysReadPast: Set<String> = ["device", "theme", "text"]

  /// The paths and the screens they open.
  private static let screens: [String: Screen] = [
    "/": .tab(.days),
    "/library": .tab(.library),
    "/friends": .tab(.friends),
    "/search": .tab(.search),
    "/launch": .launch,
    "/developer": .developer,
    "/strip": .record(.stripNow),
    "/camera": .record(.cameraFresh),
    "/preview": .record(.previewFresh),
    "/place": .record(.placeFirst),
    "/meal": .record(.mealTwo),
  ]

  /// Reads a path written as in `stage.json`.
  /// - Parameter text: The path, with its query if any (`/library?grain=0`).
  /// - Returns: The route.
  /// - Throws: `ParseError` when the path names no screen, the query has another key, or a value
  ///   is not one it can take.
  public static func parse(_ text: String) throws(ParseError) -> LaunchRoute {
    try parse(text, stage: nil)
  }

  /// Resolves the same path independently for each stage with days fixtures.
  private static func parse(_ text: String, stage: Int?) throws(ParseError) -> LaunchRoute {
    let parts = text.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
    let path = parts.first.map(String.init) ?? ""
    let screen: Screen
    let state = path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init)
    if stage == 7, let state, path == "/write/\(state)", !state.isEmpty {
      screen = .stageSevenWrite(state)
    } else if stage == 8, let state, path == "/pick/\(state)", !state.isEmpty {
      screen = .stageEightPick(state)
    } else if let stage, stage >= 6 {
      let segments = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
      guard path.hasPrefix("/"), segments.count == 2, !segments[1].isEmpty,
        segments[0] == "days" || (stage == 7 && segments[0] == "settings")
      else {
        throw .unknownPath(text)
      }
      screen = .stagedDays(stage: stage, path: path)
    } else if let legacy = screens[path] ?? PartsRoute(rawValue: path).map(Screen.parts)
      ?? AccountPattern(rawValue: path).map(Screen.account)
      ?? RecordPattern(rawValue: path).map(Screen.record)
    {
      screen = legacy
    } else {
      throw .unknownPath(text)
    }
    var route = LaunchRoute(screen: screen)
    let query = parts.count > 1 ? parts[1] : ""
    for pair in query.split(separator: "&") {
      let entry = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let key = String(entry[0])
      let value = entry.count > 1 ? String(entry[1]) : ""
      if keysReadPast.contains(key) { continue }
      switch (key, value) {
      case ("sync", "1") where path == "/update":
        route.screen = .record(.syncUpdateCover)
      case ("grain", "0"): route.showsGrain = false
      case ("grain", "1"): route.showsGrain = true
      case ("nofilm", "0"): route.noFilm = false
      case ("nofilm", "1"): route.noFilm = true
      case ("t", _):
        guard let milliseconds = Double(value), milliseconds.isFinite, milliseconds >= 0
        else { throw .badValue(key: key, value: value) }
        route.seconds = milliseconds / 1000
      case ("grain", _), ("nofilm", _): throw .badValue(key: key, value: value)
      default: throw .unknownKey(key)
      }
    }
    return route
  }

  /// Finds `-route "<path>"` among the launch arguments.
  /// - Parameter arguments: The process's arguments.
  /// - Returns: The route, or nil when there is no `-route`.
  /// - Throws: `ParseError` when the route cannot be read.
  public static func find(in arguments: [String]) throws(ParseError) -> LaunchRoute? {
    guard let path = try path(in: arguments) else { return nil }
    guard let index = arguments.firstIndex(of: "-route-stage") else { return try parse(path) }
    let value = arguments.dropFirst(index + 1).first ?? ""
    guard let stage = Int(value), (0...8).contains(stage) else { throw .badStage(value) }
    return try parse(path, stage: stage)
  }

  /// Finds the path given to `-route` among the launch arguments, as it is written.
  /// - Parameter arguments: The process's arguments.
  /// - Returns: The path (`/library?grain=0`), or nil when there is no `-route`.
  /// - Throws: `ParseError.missingPath` when `-route` has no path after it.
  public static func path(in arguments: [String]) throws(ParseError) -> String? {
    guard let index = arguments.firstIndex(of: "-route") else { return nil }
    let next = arguments.index(after: index)
    guard next < arguments.endIndex else { throw .missingPath }
    return arguments[next]
  }

  /// How the window starts on this route.
  public var windowStart: WindowStart {
    switch screen {
    case .tab(let tab): WindowStart(screen: .tab(tab), showsGrain: showsGrain)
    case .launch: WindowStart(screen: .launchScreen, showsGrain: showsGrain)
    case .account, .record, .stagedDays, .stageSevenWrite, .stageEightPick, .parts:
      WindowStart(screen: .tab(.days), showsGrain: showsGrain)
    case .developer:
      WindowStart(screen: .tab(.days), showsGrain: showsGrain, showsDeveloperScreen: true)
    }
  }
}

/// The index and categories of the development-only component gallery.
public enum PartsRoute: String, CaseIterable, Sendable {
  case index = "/parts"
  case buttons = "/parts/buttons"
  case marks = "/parts/marks"
  case rows = "/parts/rows"
}

/// The poses of the stage 1 account flow. They never use the live account.
public enum AccountPattern: String, CaseIterable, Sendable {
  case welcome = "/welcome"
  case terms = "/welcome/terms"
  case privacy = "/welcome/privacy"
  case signingIn = "/welcome/signing-in"
  case signedOut = "/welcome/signed-out"
  case cancelled = "/welcome/cancelled"
  case failed = "/welcome/failed"
  case offline = "/welcome/offline"
  case lostConnection = "/welcome/lost-connection"
  case serverDown = "/welcome/server-down"
  case signedIn = "/signed-in"
  case settings = "/settings"
  case sources = "/settings/sources"
  case signOut = "/settings/sign-out"
  case signOutUnsent = "/settings/sign-out/unsent"
  case signOutUnsaved = "/settings/sign-out/unsaved"
  case signOutUnsavedOnly = "/settings/sign-out/unsaved-only"
  case account = "/settings/account"
  case longEmail = "/settings/account/long-email"
  case expired = "/expired"
  case expiredCancel = "/expired/cancel"
  case expiredOffline = "/expired/offline"
  case otherAccount = "/expired/other-account"
  case update = "/update"
  case directUpdate = "/update/direct"
}
