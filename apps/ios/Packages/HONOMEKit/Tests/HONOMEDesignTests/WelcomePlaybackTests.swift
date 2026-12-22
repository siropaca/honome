import Testing

@testable import HONOMEDesign

@Suite("Welcome clock")
struct WelcomePlaybackTests {
  @Test func stopsFilmsWithSettledOverlay() {
    var clock = WelcomePlayback()
    clock.tick(at: 100)
    clock.tick(at: 100.7)
    let film = clock.frame.cards[0].film
    clock.stop(.manual)
    clock.tick(at: 103)
    #expect(clock.frame.m == 1)
    #expect(clock.frame.cards[0].film == film)
    #expect(!clock.isPlaying)
    clock.playByHand()
    #expect(clock.isPlaying)
    #expect(clock.time < 1)
    #expect(clock.frame.m == 1)
  }

  @Test(arguments: [
    WelcomePlayback.Reason.reduceMotion, .voiceOver, .returning, .largeText, .noFilm,
  ])
  func initialStillAndLatchedAccessibility(reason: WelcomePlayback.Reason) {
    var clock = WelcomePlayback(initiallyStopped: [reason])
    clock.tick(at: 100)
    clock.tick(at: 101)
    #expect(clock.time == WelcomeFilm.stillTime)
    clock.resume(reason)
    clock.playByHand()
    #expect(!clock.isPlaying)
  }

  @Test(arguments: [WelcomePlayback.Reason.autoplayDisabled, .lowPower, .thermal])
  func explicitPlayOverridesOnlyUntilTheConditionChanges(reason: WelcomePlayback.Reason) {
    var clock = WelcomePlayback(initiallyStopped: [reason])
    clock.playByHand()
    #expect(clock.isPlaying)
    clock.stop(reason)
    #expect(clock.isPlaying)
    clock.resume(reason)
    clock.stop(reason)
    #expect(!clock.isPlaying)
    clock.resume(reason)
    #expect(clock.isPlaying)
  }

  @Test func backgroundDoesNotOverrideOtherReasons() {
    var clock = WelcomePlayback()
    clock.stop(.background)
    clock.stop(.manual)
    clock.resume(.background)
    #expect(!clock.isPlaying)
    clock.playByHand()
    #expect(clock.isPlaying)
    clock.stop(.signingIn)
    clock.resume(.signingIn)
    clock.playByHand()
    #expect(!clock.isPlaying)
  }

  @Test func fixedDrawingKeepsItsExactTime() {
    var clock = WelcomePlayback(pinned: 11.2)
    clock.tick(at: 200)
    clock.tick(at: 301)
    clock.stop(.noFilm)
    clock.resume(.noFilm)
    #expect(clock.fixed)
    #expect(clock.time == 11.2)
    #expect(clock.frame.invite == welcomeFrame(11.2).invite)
  }
}
