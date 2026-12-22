import Foundation
import Security
import Synchronization
import Testing

@testable import HONOMEAccount

@Suite("Keychain secure store")
struct KeychainSecureStoreTests {
  @Test(arguments: [errSecSuccess, errSecDuplicateItem])
  func writesSessionAsOneItem(addStatus: OSStatus) throws {
    let updates = Mutex(0)
    let store = KeychainSecureStore(
      operations: .init(
        copyMatching: { _ in (errSecItemNotFound, nil) },
        add: { attributes in
          #expect(attributes[kSecClass as String] as? String == kSecClassGenericPassword as String)
          #expect(attributes[kSecAttrService as String] as? String == "honome.session")
          #expect(attributes[kSecAttrAccount as String] as? String == "session")
          #expect(
            attributes[kSecAttrAccessible as String] as? String
              == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
          #expect(attributes[kSecAttrSynchronizable as String] == nil)
          Self.expectSession(attributes)
          return addStatus
        },
        update: { query, values in
          updates.withLock { $0 += 1 }
          #expect(query[kSecAttrService as String] as? String == "honome.session")
          #expect(query[kSecAttrAccount as String] as? String == "session")
          #expect(Set(values.keys) == [kSecValueData as String])
          Self.expectSession(values)
          return errSecSuccess
        },
        delete: { _ in errSecSuccess }))
    try store.saveSession(savedSession())
    #expect(updates.withLock { $0 } == (addStatus == errSecDuplicateItem ? 1 : 0))
  }

  @Test(arguments: [nil, 1, 2] as [Int?])
  func readsLegacyAndKnownVersionsOnly(version: Int?) throws {
    var json = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(savedSession())) as? [String: Any])
    json["version"] = version
    let data = try JSONSerialization.data(withJSONObject: json)
    let store = KeychainSecureStore(
      operations: .init(
        copyMatching: { query in
          #expect(query[kSecAttrAccount as String] as? String == "session")
          #expect(query[kSecReturnData as String] as? Bool == true)
          return (errSecSuccess, data as CFData)
        },
        add: { _ in errSecSuccess }, update: { _, _ in errSecSuccess },
        delete: { _ in errSecSuccess }))
    if version == 2 {
      do {
        _ = try store.session()
        Issue.record("Expected the unknown version to be rejected")
      } catch SecureStoreError.invalidItem {}
    } else {
      #expect(try store.session() == savedSession())
    }
  }

  @Test(arguments: [errSecItemNotFound, errSecInteractionNotAllowed, errSecParam])
  func preservesKeychainStatus(status: OSStatus) throws {
    let store = KeychainSecureStore(
      operations: .init(
        copyMatching: { _ in (status, nil) },
        add: { _ in errSecSuccess }, update: { _, _ in errSecSuccess }, delete: { _ in status }))
    switch status {
    case errSecItemNotFound:
      #expect(try store.session() == nil)
      try store.clearAll()
    case errSecInteractionNotAllowed:
      do {
        _ = try store.session()
        Issue.record("Expected the protected data status")
      } catch SecureStoreError.protectedData {}
    default:
      do {
        _ = try store.session()
        Issue.record("Expected the system status")
      } catch SecureStoreError.systemStatus(let code) {
        #expect(code == status)
      }
    }
  }

  @Test func separatesSessionAndRevocationQueries() throws {
    let deleted = Mutex<[String?]>([])
    let store = KeychainSecureStore(
      operations: .init(
        copyMatching: { query in
          #expect(query[kSecAttrAccount as String] == nil)
          #expect(query[kSecMatchLimit as String] as? String == kSecMatchLimitAll as String)
          return (
            errSecSuccess,
            [
              [kSecAttrAccount as String: "session", kSecValueData as String: Data([0])],
              [
                kSecAttrAccount as String: "revoke:queued",
                kSecValueData as String: Data("token".utf8),
              ],
            ] as CFArray
          )
        },
        add: { attributes in
          #expect(attributes[kSecAttrAccount as String] as? String == "revoke:queued")
          #expect(attributes[kSecValueData as String] as? Data == Data("token".utf8))
          return errSecSuccess
        },
        update: { _, _ in errSecSuccess },
        delete: { query in
          #expect(query[kSecAttrService as String] as? String == "honome.session")
          deleted.withLock { $0.append(query[kSecAttrAccount as String] as? String) }
          return errSecSuccess
        }))
    try store.queueRevocation(sessionId: "queued", refreshToken: "token")
    #expect(try store.revocations() == ["queued": "token"])
    try store.deleteSession()
    try store.deleteRevocation(sessionId: "queued")
    try store.clearAll()
    #expect(deleted.withLock { $0 } == ["session", "revoke:queued", nil])
  }

  private static func expectSession(_ attributes: [String: Any]) {
    guard let data = attributes[kSecValueData as String] as? Data else {
      Issue.record("Expected a single session value")
      return
    }
    #expect((try? JSONDecoder().decode(StoredSession.self, from: data)) == savedSession())
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    #expect(json?["version"] as? Int == 1)
  }
}
