import CryptoKit
import Foundation
import HONOMEDomain
import HONOMEStore
import Synchronization

public struct StoredSession: Codable, Equatable, Sendable {
  public var account: RememberedAccount
  public var accessToken: String
  public var accessTokenExpiresAt: Date
  public var refreshToken: String

  public init(
    account: RememberedAccount, accessToken: String, accessTokenExpiresAt: Date,
    refreshToken: String
  ) {
    self.account = account
    self.accessToken = accessToken
    self.accessTokenExpiresAt = accessTokenExpiresAt
    self.refreshToken = refreshToken
  }

  private enum CodingKeys: String, CodingKey {
    case version, account, accessToken, accessTokenExpiresAt, refreshToken
  }

  private static let storageVersion = 1

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    if values.contains(.version),
      try values.decode(Int.self, forKey: .version) != Self.storageVersion
    {
      throw DecodingError.dataCorruptedError(
        forKey: .version, in: values, debugDescription: "Unsupported session version")
    }
    account = try values.decode(RememberedAccount.self, forKey: .account)
    accessToken = try values.decode(String.self, forKey: .accessToken)
    accessTokenExpiresAt = try values.decode(Date.self, forKey: .accessTokenExpiresAt)
    refreshToken = try values.decode(String.self, forKey: .refreshToken)
  }

  public func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(Self.storageVersion, forKey: .version)
    try values.encode(account, forKey: .account)
    try values.encode(accessToken, forKey: .accessToken)
    try values.encode(accessTokenExpiresAt, forKey: .accessTokenExpiresAt)
    try values.encode(refreshToken, forKey: .refreshToken)
  }

}

public enum SecureStoreError: Error {
  case protectedData, invalidItem
  case systemStatus(Int32)
}

/// Calls are synchronous so the manager can commit a session and its owner without reentrancy.
public protocol SecureStore: Sendable {
  func session() throws -> StoredSession?
  func saveSession(_ session: StoredSession) throws
  func deleteSession() throws
  func revocations() throws -> [String: String]
  func queueRevocation(sessionId: String, refreshToken: String) throws
  func deleteRevocation(sessionId: String) throws
  func clearAll() throws
}

public final class InMemorySecureStore: SecureStore {
  private struct Items {
    var session: StoredSession?
    var revocations: [String: String] = [:]
  }

  private let items = Mutex(Items())

  public init() {}
  public func session() -> StoredSession? { items.withLock { $0.session } }
  public func saveSession(_ session: StoredSession) { items.withLock { $0.session = session } }
  public func deleteSession() { items.withLock { $0.session = nil } }
  public func revocations() -> [String: String] { items.withLock { $0.revocations } }
  public func queueRevocation(sessionId: String, refreshToken: String) {
    items.withLock { $0.revocations[sessionId] = refreshToken }
  }
  public func deleteRevocation(sessionId: String) {
    items.withLock { $0.revocations[sessionId] = nil }
  }
  public func clearAll() { items.withLock { $0 = Items() } }
}

public protocol AccountClock: Sendable { func now() -> Date }
public struct SystemAccountClock: AccountClock {
  public init() {}
  public func now() -> Date { .now }
}

public protocol AccountRandom: Sendable { func bytes(count: Int) throws -> [UInt8] }
public struct SystemAccountRandom: AccountRandom {
  public init() {}
  public func bytes(count: Int) -> [UInt8] {
    var rng = SystemRandomNumberGenerator()
    return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &rng) }
  }
}

public enum GoogleSelection: Equatable, Sendable {
  case accountPicker
  case loginHint(String)
}

public struct GoogleIdentity: Sendable {
  public let idToken: String
  public let subject: String
  public let email: String
  public let expiresAt: Date

  public init(idToken: String, subject: String, email: String, expiresAt: Date) {
    self.idToken = idToken
    self.subject = subject
    self.email = email
    self.expiresAt = expiresAt
  }
}

public enum GoogleSignInError: Error, Sendable {
  case cancelled
  case failed
  case exchangeNetwork(URLError.Code)
  case exchangeHTTP(Int)
}

public protocol GoogleSignIn: Sendable {
  func identity(nonce: String, selection: GoogleSelection) async throws -> GoogleIdentity
}

extension Data {
  public var base64URL: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
}

public struct GoogleAuthorization: Sendable {
  public let clientId: String
  public let redirectScheme: String

  public init?(clientId: String, redirectScheme: String) {
    let suffix = ".apps.googleusercontent.com"
    guard clientId.hasSuffix(suffix),
      redirectScheme == "com.googleusercontent.apps." + clientId.dropLast(suffix.count),
      clientId.dropLast(suffix.count).wholeMatch(of: /[A-Za-z0-9-]+/) != nil
    else { return nil }
    self.clientId = clientId
    self.redirectScheme = redirectScheme
  }

  public var redirectURI: String { "\(redirectScheme):/oauth2redirect" }

  public static func challenge(verifier: String) -> String {
    Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
  }

  public func authorizeURL(
    state: String, verifier: String, nonce: String, selection: GoogleSelection
  ) throws -> URL {
    var parts = URLComponents()
    parts.scheme = "https"
    parts.host = "accounts.google.com"
    parts.path = "/o/oauth2/v2/auth"
    parts.queryItems = [
      .init(name: "client_id", value: clientId), .init(name: "redirect_uri", value: redirectURI),
      .init(name: "response_type", value: "code"), .init(name: "scope", value: "openid email"),
      .init(name: "state", value: state), .init(name: "nonce", value: nonce),
      .init(name: "code_challenge", value: Self.challenge(verifier: verifier)),
      .init(name: "code_challenge_method", value: "S256"),
    ]
    switch selection {
    case .accountPicker: parts.queryItems?.append(.init(name: "prompt", value: "select_account"))
    case .loginHint(let subject):
      parts.queryItems?.append(.init(name: "login_hint", value: subject))
    }
    guard let url = parts.url else { throw GoogleSignInError.failed }
    return url
  }

  public func authorizationCode(callback url: URL, state: String) throws -> String {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.scheme == redirectScheme, parts.host == nil, parts.user == nil, parts.port == nil,
      parts.percentEncodedPath == "/oauth2redirect", parts.fragment == nil
    else { throw GoogleSignInError.failed }
    let query = Dictionary(grouping: parts.queryItems ?? [], by: \.name)
    guard query["state"]?.count == 1, query["state"]?.first?.value == state else {
      throw GoogleSignInError.failed
    }
    if let error = query["error"] {
      guard error.count == 1, query["code"] == nil, error.first?.value == "access_denied"
      else { throw GoogleSignInError.failed }
      throw GoogleSignInError.cancelled
    }
    guard query["code"]?.count == 1, let code = query["code"]?.first?.value, !code.isEmpty else {
      throw GoogleSignInError.failed
    }
    return code
  }

  public func tokenRequest(code: String, verifier: String) throws -> URLRequest {
    guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
      throw GoogleSignInError.failed
    }
    let fields = [
      ("code", code), ("client_id", clientId), ("redirect_uri", redirectURI),
      ("code_verifier", verifier), ("grant_type", "authorization_code"),
    ]
    let allowed = CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    let encoded: [String] = try fields.map { key, value in
      guard let escaped = value.addingPercentEncoding(withAllowedCharacters: allowed) else {
        throw GoogleSignInError.failed
      }
      return "\(key)=\(escaped)"
    }
    var request = URLRequest(url: url, timeoutInterval: 30)
    request.httpMethod = "POST"
    request.httpBody = Data(encoded.joined(separator: "&").utf8)
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    return request
  }

  /// These claims are for the local flow only. The server verifies the original token's signature.
  public func identity(token: String, nonce: String, now: Date) throws -> GoogleIdentity {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else {
      throw GoogleSignInError.failed
    }
    var payload = parts[1].replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
    struct Claims: Decodable {
      let aud: String
      let nonce: String
      let exp: Double
      let sub: String
      let email: String
    }
    guard let data = Data(base64Encoded: payload),
      let claims = try? JSONDecoder().decode(Claims.self, from: data),
      claims.aud == clientId, claims.nonce == nonce, claims.exp.isFinite,
      claims.exp > now.timeIntervalSince1970, !claims.sub.isEmpty, !claims.email.isEmpty
    else { throw GoogleSignInError.failed }
    return .init(
      idToken: token, subject: claims.sub, email: claims.email,
      expiresAt: Date(timeIntervalSince1970: claims.exp))
  }
}
