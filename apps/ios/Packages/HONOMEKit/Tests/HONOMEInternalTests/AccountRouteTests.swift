import Testing

@testable import HONOMEInternal

struct AccountRouteTests {
  @Test(arguments: AccountPattern.allCases)
  func everyStageOneRoute(pattern: AccountPattern) throws {
    let route = try LaunchRoute.parse(pattern.rawValue + "?t=1800&nofilm=1&grain=0&theme=dark")
    #expect(route.screen == .account(pattern))
    #expect(route.seconds == 1.8)
    #expect(route.noFilm)
    #expect(!route.showsGrain)
    #expect(route.windowStart.isPattern)
  }

  @Test(arguments: ["t=-1", "t=NaN", "nofilm=2", "other=1"])
  func rejectsInvalidKeysOrValues(query: String) {
    #expect(throws: LaunchRoute.ParseError.self) {
      try LaunchRoute.parse("/welcome?" + query)
    }
  }
}
