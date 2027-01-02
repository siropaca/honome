import HONOMEShell
import Testing

@testable import HONOMEInternal

@Suite("Launch route")
struct LaunchRouteTests {
  /// Opens each component category directly and preserves the shared paper query.
  @Test(arguments: PartsRoute.allCases)
  func componentGallery(_ part: PartsRoute) throws {
    let route = try LaunchRoute.find(in: ["HONOME", "-route", part.rawValue + "?grain=0"])
    #expect(route?.screen == .parts(part))
    #expect(route?.windowStart == WindowStart(screen: .tab(.days), showsGrain: false))
  }

  @Test(
    "the paths of stage.json open their tabs",
    arguments: [
      ("/", TabKey.days), ("/library", .library), ("/friends", .friends), ("/search", .search),
    ])
  func tabs(path: String, tab: TabKey) throws {
    #expect(try LaunchRoute.parse(path) == LaunchRoute(screen: .tab(tab)))
  }

  @Test("grain=0 turns the grain off, and the values the simulator sets are read past")
  func query() throws {
    #expect(
      try LaunchRoute.parse("/?grain=0") == LaunchRoute(screen: .tab(.days), showsGrain: false))
    #expect(
      try LaunchRoute.parse("/?theme=dark&grain=0")
        == LaunchRoute(screen: .tab(.days), showsGrain: false))
    #expect(
      try LaunchRoute.parse("/library?device=se&text=xxxl") == LaunchRoute(screen: .tab(.library)))
  }

  @Test("the launch screen and the development screen")
  func otherScreens() throws {
    #expect(try LaunchRoute.parse("/launch").screen == .launch)
    #expect(try LaunchRoute.parse("/developer").screen == .developer)
  }

  @Test("the partial update is dismissible and the ordinary update uses the account route")
  func partialUpdate() throws {
    #expect(try LaunchRoute.parse("/update?sync=1").screen == .record(.syncUpdateCover))
    #expect(try LaunchRoute.parse("/update").screen == .account(.update))
    #expect(throws: LaunchRoute.ParseError.unknownKey("sync")) {
      try LaunchRoute.parse("/library?sync=1")
    }
  }

  @Test("sync settings variants keep the same fixture route")
  func syncSettings() throws {
    #expect(
      try LaunchRoute.parse("/settings/sync-stuck?theme=dark&device=duo-book&text=xxxl").screen
        == .record(.settingsSyncStuck))
  }

  @Test("a path that names no screen is refused")
  func unknown() {
    #expect(throws: LaunchRoute.ParseError.unknownPath("/app-icon")) {
      try LaunchRoute.parse("/app-icon")
    }
    #expect(throws: LaunchRoute.ParseError.badValue(key: "grain", value: "no")) {
      try LaunchRoute.parse("/?grain=no")
    }
  }

  @Test(
    "a key that is neither read nor read past is refused",
    arguments: ["/?gran=0", "/library?device=se&size=xxxl", "/?=0"])
  func unknownKey(path: String) {
    #expect(throws: LaunchRoute.ParseError.self) { try LaunchRoute.parse(path) }
  }

  @Test("an unknown key is named in the error")
  func unknownKeyNamed() {
    #expect(throws: LaunchRoute.ParseError.unknownKey("gran")) {
      try LaunchRoute.parse("/?gran=0")
    }
  }

  @Test("each route starts its window on its pattern")
  func windowStart() throws {
    #expect(
      try LaunchRoute.parse("/friends?grain=0").windowStart
        == WindowStart(screen: .tab(.friends), showsGrain: false))
    #expect(try LaunchRoute.parse("/launch").windowStart == WindowStart(screen: .launchScreen))
    let developer = try LaunchRoute.parse("/developer").windowStart
    #expect(developer == WindowStart(screen: .tab(.days), showsDeveloperScreen: true))
    #expect(developer.isPattern)
    #expect(!WindowStart.asLeft.isPattern)
    #expect(WindowStart.asLeft.tab == .days)
  }

  @Test("the route is found among the launch arguments")
  func arguments() throws {
    #expect(try LaunchRoute.find(in: ["HONOME"]) == nil)
    #expect(
      try LaunchRoute.find(in: ["HONOME", "-route", "/search"])
        == LaunchRoute(screen: .tab(.search)))
    #expect(throws: LaunchRoute.ParseError.missingPath) {
      try LaunchRoute.find(in: ["HONOME", "-route"])
    }
  }

  @Test("the path is found as it is written, for the mark of the pattern shown")
  func path() throws {
    #expect(try LaunchRoute.path(in: ["HONOME"]) == nil)
    #expect(try LaunchRoute.path(in: ["HONOME", "-route", "/?grain=0"]) == "/?grain=0")
    #expect(throws: LaunchRoute.ParseError.missingPath) {
      try LaunchRoute.path(in: ["HONOME", "-route"])
    }
  }

  @Test func stageSevenSettings() throws {
    let path = "/settings/sync-waiting-slip"
    let route = try LaunchRoute.find(in: ["-route-stage", "7", "-route", path])
    #expect(route?.screen == .stagedDays(stage: 7, path: path))
    #expect(throws: LaunchRoute.ParseError.self) {
      try LaunchRoute.find(in: ["-route-stage", "6", "-route", path])
    }
  }

  @Test func stageEightPick() throws {
    let path = "/pick/trip"  // check-literals: allow test input
    let route = try LaunchRoute.find(in: ["-route-stage", "8", "-route", path])
    #expect(route?.screen == .stageEightPick("trip"))
    #expect(route?.windowStart == WindowStart(screen: .tab(.days), showsGrain: true))
    let days = "/days/pick-menu"  // check-literals: allow test input
    #expect(
      try LaunchRoute.find(in: ["-route-stage", "8", "-route", days])?.screen
        == .stagedDays(stage: 8, path: days))
    for (stage, refused) in [("7", path), ("8", "/pick/"), ("8", "/write/name"), ("9", path)] {
      #expect(throws: LaunchRoute.ParseError.self) {
        try LaunchRoute.find(in: ["-route-stage", stage, "-route", refused])
      }
    }
  }

  @Test("stage 6 disambiguates a days route while earlier stages keep their fixture")
  func stagedDays() throws {
    let path = "/days/detail-menu?theme=dark&text=xxxl&grain=0"  // check-literals: allow test input
    let legacy = ["HONOME", "-route", path]
    let stageSix = legacy + ["-route-stage", "6"]
    #expect(try LaunchRoute.find(in: legacy)?.screen == .record(.daysDetailMenu))
    #expect(
      try LaunchRoute.find(in: legacy + ["-route-stage", "5"])?.screen == .record(.daysDetailMenu))
    let route = try LaunchRoute.find(in: stageSix)
    let menu = "/days/detail-menu"  // check-literals: allow test input
    #expect(route?.screen == .stagedDays(stage: 6, path: menu))
    #expect(route?.windowStart == WindowStart(screen: .tab(.days), showsGrain: false))
    #expect(try LaunchRoute.path(in: stageSix) == path)
    let otherTab = "/library"  // check-literals: allow test input
    #expect(throws: LaunchRoute.ParseError.self) {
      try LaunchRoute.find(in: ["HONOME", "-route", otherTab, "-route-stage", "6"])
    }
  }
}

/// Accepts every stage 2 recording pose through the same parser as the screenshot tool.
@Test func recordingPatternRoutes() throws {
  for pattern in RecordPattern.allCases {
    let route = try LaunchRoute.parse(pattern.rawValue + "?theme=dark&text=xxxl&device=duo-book")
    #expect(route.screen == .record(pattern))
  }
  #expect(throws: LaunchRoute.ParseError.self) { try LaunchRoute.parse("/preview/unknown") }
}
