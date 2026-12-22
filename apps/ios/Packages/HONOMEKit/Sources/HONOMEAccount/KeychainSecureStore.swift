#if os(iOS)
  import Foundation
  import Security

  public struct KeychainSecureStore: SecureStore {
    private let service: String
    private let sessionKey = "session"
    private let revocationPrefix = "revoke:"

    public init() { self.init(service: "honome.session") }

    init(service: String) { self.service = service }

    public func session() throws -> StoredSession? {
      guard let data = try read(sessionKey) else { return nil }
      do { return try JSONDecoder().decode(StoredSession.self, from: data) } catch {
        throw SecureStoreError.invalidItem
      }
    }

    public func saveSession(_ session: StoredSession) throws {
      try write(sessionKey, data: JSONEncoder().encode(session))
    }

    public func deleteSession() throws { try remove(sessionKey) }
    public func clearAll() throws { try remove(nil) }

    public func revocations() throws -> [String: String] {
      var query = base(nil)
      query[kSecMatchLimit as String] = kSecMatchLimitAll
      query[kSecReturnAttributes as String] = true
      query[kSecReturnData as String] = true
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      if status == errSecItemNotFound { return [:] }
      try check(status)
      guard let rows = result as? [[String: Any]] else { throw SecureStoreError.invalidItem }
      var queued: [String: String] = [:]
      for row in rows {
        guard let key = row[kSecAttrAccount as String] as? String, key.hasPrefix(revocationPrefix)
        else { continue }
        guard let data = row[kSecValueData as String] as? Data,
          let token = String(data: data, encoding: .utf8)
        else { throw SecureStoreError.invalidItem }
        queued[String(key.dropFirst(revocationPrefix.count))] = token
      }
      return queued
    }

    public func queueRevocation(sessionId: String, refreshToken: String) throws {
      try write(revocationPrefix + sessionId, data: Data(refreshToken.utf8))
    }

    public func deleteRevocation(sessionId: String) throws {
      try remove(revocationPrefix + sessionId)
    }

    private func base(_ key: String?) -> [String: Any] {
      var query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
      ]
      if let key { query[kSecAttrAccount as String] = key }
      return query
    }

    private func read(_ key: String) throws -> Data? {
      var query = base(key)
      query[kSecReturnData as String] = true
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecItemNotFound { return nil }
      try check(status)
      guard let data = item as? Data else { throw SecureStoreError.invalidItem }
      return data
    }

    private func write(_ key: String, data: Data) throws {
      let query = base(key)
      var added = query
      added[kSecValueData as String] = data
      added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      let status = SecItemAdd(added as CFDictionary, nil)
      if status == errSecDuplicateItem {
        try check(SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary))
      } else {
        try check(status)
      }
    }

    private func remove(_ key: String?) throws {
      let status = SecItemDelete(base(key) as CFDictionary)
      if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
      if status == errSecInteractionNotAllowed { throw SecureStoreError.protectedData }
      if status != errSecSuccess { throw SecureStoreError.systemStatus(status) }
    }
  }
#endif
