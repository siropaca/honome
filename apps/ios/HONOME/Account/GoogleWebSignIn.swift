import AuthenticationServices
import Foundation
import HONOMEAPI
import HONOMEAccount
import UIKit

/// Owns the browser session on the main actor. The originating account view can set its window.
@MainActor
final class GoogleWebSignIn: GoogleSignIn {
  private final class PresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding
  {
    let window: UIWindow

    init(window: UIWindow) { self.window = window }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
      window
    }
  }
  weak var presentingWindow: UIWindow?
  private let authorization: GoogleAuthorization
  private let clock: any AccountClock
  private let random: any AccountRandom
  private let transport: URLSession
  private var active: ASWebAuthenticationSession?
  private var anchor: PresentationAnchor?
  private var callback: CheckedContinuation<URL, any Error>?
  private var activeId: UUID?
  private var duplicateCallback = false

  init(
    authorization: GoogleAuthorization, clock: any AccountClock = SystemAccountClock(),
    random: any AccountRandom = SystemAccountRandom(),
    configuration: URLSessionConfiguration = .ephemeral
  ) {
    self.authorization = authorization
    self.clock = clock
    self.random = random
    configuration.timeoutIntervalForResource = 30
    configuration.urlCredentialStorage = nil
    configuration.httpCookieStorage = nil
    transport = URLSession(
      configuration: configuration, delegate: NoHTTPRedirects(), delegateQueue: nil)
  }

  func identity(nonce: String, selection: GoogleSelection) async throws -> GoogleIdentity {
    guard activeId == nil else { throw GoogleSignInError.failed }
    let state = try randomValue()
    let verifier = try randomValue()
    let url = try authorization.authorizeURL(
      state: state, verifier: verifier, nonce: nonce, selection: selection)
    let id = UUID()
    activeId = id
    duplicateCallback = false
    defer { activeId = nil }
    let returned = try await withTaskCancellationHandler {
      try await open(url, id: id)
    } onCancel: {
      Task { @MainActor in
        guard self.activeId == id else { return }
        self.active?.cancel()
        self.finish(id: id, result: .failure(GoogleSignInError.cancelled))
      }
    }
    guard !duplicateCallback else { throw GoogleSignInError.failed }
    let code = try authorization.authorizationCode(callback: returned, state: state)
    let request = try authorization.tokenRequest(code: code, verifier: verifier)
    let data: Data
    let response: URLResponse
    do { (data, response) = try await transport.data(for: request) } catch let error as URLError {
      throw GoogleSignInError.exchangeNetwork(error.code)
    }
    guard !duplicateCallback, let http = response as? HTTPURLResponse else {
      throw GoogleSignInError.failed
    }
    guard http.statusCode == 200 else { throw GoogleSignInError.exchangeHTTP(http.statusCode) }
    struct TokenReply: Decodable {
      let idToken: String
      enum CodingKeys: String, CodingKey { case idToken = "id_token" }
    }
    guard let reply = try? JSONDecoder().decode(TokenReply.self, from: data) else {
      throw GoogleSignInError.failed
    }
    return try authorization.identity(token: reply.idToken, nonce: nonce, now: clock.now())
  }

  private func randomValue() throws -> String {
    let bytes = try random.bytes(count: 32)
    guard bytes.count == 32 else { throw GoogleSignInError.failed }
    return Data(bytes).base64URL
  }

  private func open(_ url: URL, id: UUID) async throws -> URL {
    try Task.checkCancellation()
    guard let window = foregroundWindow() else { throw GoogleSignInError.failed }
    let anchor = PresentationAnchor(window: window)
    self.anchor = anchor
    return try await withCheckedThrowingContinuation { continuation in
      callback = continuation
      let session = ASWebAuthenticationSession(
        url: url, callback: .customScheme(authorization.redirectScheme)
      ) { [weak self] url, error in
        let result: Result<URL, GoogleSignInError>
        if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
          result = .failure(.cancelled)
        } else if let url, error == nil {
          result = .success(url)
        } else {
          result = .failure(.failed)
        }
        Task { @MainActor in
          self?.finish(id: id, result: result.mapError { $0 as any Error })
        }
      }
      session.presentationContextProvider = anchor
      session.prefersEphemeralWebBrowserSession = false
      active = session
      if !session.start() { finish(id: id, result: .failure(GoogleSignInError.failed)) }
    }
  }

  private func finish(id: UUID, result: Result<URL, any Error>) {
    guard activeId == id else { return }
    guard let callback else {
      duplicateCallback = true
      return
    }
    self.callback = nil
    active = nil
    anchor = nil
    callback.resume(with: result)
  }

  private func foregroundWindow() -> UIWindow? {
    if let presentingWindow, presentingWindow.windowScene?.activationState == .foregroundActive {
      return presentingWindow
    }
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .compactMap(\.keyWindow)
    return windows.count == 1 ? windows.first : nil
  }
}
