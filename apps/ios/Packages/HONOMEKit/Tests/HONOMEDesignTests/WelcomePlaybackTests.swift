import Testing

@testable import HONOMEDesign

@Suite("Welcome clock")
struct WelcomePlaybackTests {
  @Test func stopsFilmsWithSettledOverlay() {
    var clock = WelcomePlayback()
    clock.tick(at: 100)
    clock.tick(at: 103.5)
    let film = clock.frame.cards[0].film
    clock.stop(.manual)
    clock.tick(at: 106)
    #expect(clock.frame.cards[1].a == 1)
    #expect(clock.frame.cards[0].film == film)
    #expect(!clock.isPlaying)
    clock.playByHand()
    #expect(clock.isPlaying)
    #expect(clock.time == 3.5)
    #expect(clock.frame.cards[1].a == 1)
  }

  @Test(arguments: [
    WelcomePlayback.Reason.reduceMotion, .voiceOver, .largeText, .noFilm,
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

  @Test(arguments: [WelcomePlayback.Reason.autoplayDisabled, .thermal])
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
  }

  @Test func signingInHoldsTheFilmOnlyWhileItLasts() {
    var clock = WelcomePlayback()
    clock.tick(at: 100)
    clock.tick(at: 102)
    clock.stop(.signingIn)
    clock.playByHand()
    #expect(!clock.isPlaying)
    clock.tick(at: 110)
    clock.resume(.signingIn)
    #expect(clock.isPlaying)
    #expect(clock.time == 2)

    clock.stop(.manual)
    clock.stop(.signingIn)
    clock.resume(.signingIn)
    #expect(!clock.isPlaying)
    #expect(clock.canPlayByHand)
  }

  @Test func startsWithTheFirstDishAlreadyThere() {
    let clock = WelcomePlayback()
    #expect(clock.isPlaying)
    #expect(clock.frame.cards.map(\.a) == [1, 0, 0, 0])
    #expect(clock.frame.cards[0].plays)
    #expect(clock.frame.records.allSatisfy { $0 == 0 })
    #expect(clock.frame.invite == 0)

    var still = WelcomePlayback()
    still.stop(.reduceMotion)
    #expect(still.time == WelcomeFilm.stillTime)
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
