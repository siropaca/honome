#if os(iOS)
  import Foundation
  import Security
  import Testing

  @testable import HONOMEAccount

  @Suite("Keychain secure store")
  struct KeychainSecureStoreTests {
    @Test func storesUpdatesAndClearsOnlyItsService() throws {
      let store = KeychainSecureStore(service: "example.session.\(UUID())")
      let other = KeychainSecureStore(service: "example.session.\(UUID())")
      defer {
        try? store.clearAll()
        try? other.clearAll()
      }
      let original = savedSession()
      var updated = original
      updated.refreshToken = "updated-example"
      try store.saveSession(original)
      #expect(try store.session() == original)
      try store.saveSession(updated)
      #expect(try store.session() == updated)

      try other.saveSession(original)
      try store.queueRevocation(sessionId: "queued", refreshToken: "revoke-example")
      try store.deleteSession()
      #expect(try store.session() == nil)
      #expect(try store.revocations() == ["queued": "revoke-example"])
      try store.queueRevocation(sessionId: "queued", refreshToken: "updated-revoke-example")
      #expect(try store.revocations() == ["queued": "updated-revoke-example"])
      try store.deleteRevocation(sessionId: "queued")
      #expect(try store.revocations().isEmpty)
      try store.queueRevocation(sessionId: "queued", refreshToken: "revoke-example")
      try store.saveSession(updated)
      try store.clearAll()
      #expect(try store.session() == nil)
      #expect(try store.revocations().isEmpty)
      #expect(try other.session() == original)
    }

    @Test(arguments: [false, true])
    func readsLegacyDataAndRejectsUnknownVersion(future: Bool) throws {
      let service = "example.session.\(UUID())"
      let store = KeychainSecureStore(service: service)
      defer { try? store.clearAll() }
      var json = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(savedSession())) as? [String: Any])
      json["version"] = future ? 2 : nil
      let attributes: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: "session",
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        kSecValueData as String: try JSONSerialization.data(withJSONObject: json),
      ]
      try #require(SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess)
      if future {
        do {
          _ = try store.session()
          Issue.record("Expected invalidItem")
        } catch SecureStoreError.invalidItem {}
      } else {
        #expect(try store.session() == savedSession())
      }
    }
  }
#endif
