import Foundation
import HONOMEAccount
import Testing

@Suite("Google authorization")
struct GoogleAuthorizationTests {
  private func configuration() throws -> GoogleAuthorization {
    try #require(
      GoogleAuthorization(
        clientId: "example.apps.googleusercontent.com",
        redirectScheme: "com.googleusercontent.apps.example"))
  }

  @Test func rfc7636Challenge() {
    #expect(
      GoogleAuthorization.challenge(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
  }

  @Test(arguments: [GoogleSelection.accountPicker, .loginHint("account+example")])
  func authorizationArguments(selection: GoogleSelection) throws {
    let oauth = try configuration()
    let url = try oauth.authorizeURL(
      state: "state", verifier: "verifier", nonce: "nonce", selection: selection)
    let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    let query = Dictionary(
      uniqueKeysWithValues: try #require(parts.queryItems).map { ($0.name, $0.value) })
    #expect(parts.host == "accounts.google.com")
    #expect(query["scope"] == "openid email")
    #expect(query["response_type"] == "code")
    #expect(query["redirect_uri"] == oauth.redirectURI)
    #expect(query["code_challenge_method"] == "S256")
    #expect(query["nonce"] == "nonce")
    #expect(query["state"] == "state")
    if case .loginHint(let subject) = selection {
      #expect(query["login_hint"] == subject)
      #expect(query["prompt"] == nil)
    } else {
      #expect(query["prompt"] == "select_account")
      #expect(query["login_hint"] == nil)
    }
  }

  @Test(arguments: [
    ":/oauth2redirect?state=wrong&code=example", ":/oauth2redirect?state=right&code=a&code=b",
    ":/oauth2redirect?state=right&state=right&code=example",
    "://example/oauth2redirect?state=right&code=example",
    ":/another?state=right&code=example", ":/oauth2redirect?state=right&code=example#fragment",
  ])
  func rejectsUnexpectedCallback(suffix: String) throws {
    let oauth = try configuration()
    let url = try #require(URL(string: oauth.redirectScheme + suffix))
    #expect(throws: GoogleSignInError.self) {
      try oauth.authorizationCode(callback: url, state: "right")
    }
  }

  @Test func callbackAndTokenForm() throws {
    let oauth = try configuration()
    let url = try #require(URL(string: oauth.redirectURI + "?state=right&code=ex%2Bample"))
    let code = try oauth.authorizationCode(callback: url, state: "right")
    #expect(code == "ex+ample")
    let request = try oauth.tokenRequest(code: code, verifier: "example-verifier")
    let form = String(decoding: try #require(request.httpBody), as: UTF8.self)
    #expect(form.contains("code=ex%2Bample"))
    #expect(!form.contains("client_secret"))
    #expect(request.url?.host == "oauth2.googleapis.com")
  }
  @Test(arguments: ["right", "wrong"])
  func accessDeniedIsCancellationOnlyForTheCurrentAttempt(state: String) throws {
    let oauth = try configuration()
    let url = try #require(URL(string: oauth.redirectURI + "?state=\(state)&error=access_denied"))
    do {
      _ = try oauth.authorizationCode(callback: url, state: "right")
      Issue.record("Expected access to be denied")
    } catch GoogleSignInError.cancelled {
      #expect(state == "right")
    } catch GoogleSignInError.failed {
      #expect(state == "wrong")
    }
  }

  @Test(arguments: ["audience", "nonce", "expiry", "valid"])
  func readsOnlyMatchingUnexpiredIdentity(change: String) throws {
    let oauth = try configuration()
    let payload = try JSONSerialization.data(withJSONObject: [
      "aud": change == "audience" ? "wrong.apps.googleusercontent.com" : oauth.clientId,
      "nonce": change == "nonce" ? "wrong" : "right",
      "exp": testNow.timeIntervalSince1970 + (change == "expiry" ? -1 : 60),
      "sub": "example-subject",
      "email": "person@example.com",
    ])
    let token = "example.\(payload.base64URL).example"
    if change == "valid" {
      let identity = try oauth.identity(token: token, nonce: "right", now: testNow)
      #expect(identity.subject == "example-subject")
      #expect(identity.email == "person@example.com")
    } else {
      #expect(throws: GoogleSignInError.self) {
        try oauth.identity(token: token, nonce: "right", now: testNow)
      }
    }
  }

}
