#if os(iOS)
  import Foundation
  import Testing

  @testable import HONOMEAccount

  @MainActor
  @Suite("Google browser")
  struct GoogleWebSignInTests {
    @Test func browserCallbackIsResumedOnlyOnce() async throws {
      var callback = GoogleWebSignIn.BrowserCallback()
      let first = try #require(URL(string: "example:/first"))
      let second = try #require(URL(string: "example:/second"))
      let result = try await withCheckedThrowingContinuation { continuation in
        callback.continuation = continuation
        let completedFirst = callback.finish(.success(first))
        let completedAgain = callback.finish(.success(second))
        #expect(completedFirst)
        #expect(!completedAgain)
      }
      #expect(result == first)
      do {
        try callback.checkForDuplicate()
        Issue.record("Expected failed")
      } catch GoogleSignInError.failed {}
    }

    @Test func foregroundWindowPrefersTheOriginOrRequiresOneActiveKeyWindow() {
      let origin = "origin"
      let activeKey = "active-key"
      let anotherKey = "another-key"
      #expect(
        GoogleWebSignIn.foregroundWindow(
          presenting: origin, isForeground: { $0 == origin },
          activeKeyWindows: [activeKey, anotherKey]
        ) == origin)
      #expect(
        GoogleWebSignIn.foregroundWindow(
          presenting: origin, isForeground: { _ in false }, activeKeyWindows: [activeKey]
        ) == activeKey)
      #expect(
        GoogleWebSignIn.foregroundWindow(
          presenting: nil, isForeground: { _ in false }, activeKeyWindows: [activeKey, anotherKey]
        ) == nil)
      #expect(
        GoogleWebSignIn.foregroundWindow(
          presenting: nil as String?, isForeground: { _ in false }, activeKeyWindows: []
        ) == nil)
    }
  }
#endif
