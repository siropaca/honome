#if os(iOS)
  import AuthenticationServices
  import Foundation
  import HONOMEAPI
  import UIKit

  /// Owns the browser session on the main actor. The originating account view can set its window.
  @MainActor
  public final class GoogleWebSignIn: GoogleSignIn {
    private final class PresentationAnchor: NSObject,
      ASWebAuthenticationPresentationContextProviding
    {
      let window: UIWindow

      init(window: UIWindow) { self.window = window }

      func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
      }
    }
    public weak var presentingWindow: UIWindow?
    private let authorization: GoogleAuthorization
    private let clock: any AccountClock
    private let random: any AccountRandom
    private let transport: URLSession
    private var active: ASWebAuthenticationSession?
    private var anchor: PresentationAnchor?
    private var callback = BrowserCallback()
    private var activeId: UUID?
    struct BrowserCallback {
      var continuation: CheckedContinuation<URL, any Error>?
      private var duplicate = false

      mutating func finish(_ result: Result<URL, any Error>) -> Bool {
        guard let continuation else {
          duplicate = true
          return false
        }
        self.continuation = nil
        continuation.resume(with: result)
        return true
      }

      func checkForDuplicate() throws {
        if duplicate { throw GoogleSignInError.failed }
      }
    }

    public init(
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

    public func identity(nonce: String, selection: GoogleSelection) async throws -> GoogleIdentity {
      guard activeId == nil else { throw GoogleSignInError.failed }
      let state = try randomValue()
      let verifier = try randomValue()
      let url = try authorization.authorizeURL(
        state: state, verifier: verifier, nonce: nonce, selection: selection)
      let id = UUID()
      activeId = id
      callback = BrowserCallback()
      defer { activeId = nil }
      let returned: URL
      do {
        returned = try await withTaskCancellationHandler {
          try await open(url, id: id)
        } onCancel: {
          Task { @MainActor in
            guard self.activeId == id, let active = self.active else { return }
            active.cancel()
            self.finish(id: id, result: .failure(GoogleSignInError.cancelled))
          }
        }
      } catch {
        try callback.checkForDuplicate()
        throw error
      }
      try callback.checkForDuplicate()
      let code = try authorization.authorizationCode(callback: returned, state: state)
      let request = try authorization.tokenRequest(code: code, verifier: verifier)
      let data: Data
      let response: URLResponse
      do { (data, response) = try await transport.data(for: request) } catch let error as URLError {
        try callback.checkForDuplicate()
        throw GoogleSignInError.exchangeNetwork(error.code)
      }
      try callback.checkForDuplicate()
      guard let http = response as? HTTPURLResponse else {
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
      guard
        let window = Self.foregroundWindow(
          presenting: presentingWindow,
          isForeground: { $0.windowScene?.activationState == .foregroundActive },
          activeKeyWindows: UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .compactMap(\.keyWindow))
      else { throw GoogleSignInError.failed }
      let anchor = PresentationAnchor(window: window)
      self.anchor = anchor
      return try await withCheckedThrowingContinuation { continuation in
        callback.continuation = continuation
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
      guard activeId == id, callback.finish(result) else { return }
      active = nil
      anchor = nil
    }

    static func foregroundWindow<Window>(
      presenting: Window?, isForeground: (Window) -> Bool,
      activeKeyWindows: @autoclosure () -> [Window]
    ) -> Window? {
      if let presenting, isForeground(presenting) { return presenting }
      let windows = activeKeyWindows()
      return windows.count == 1 ? windows.first : nil
    }
  }
#endif
