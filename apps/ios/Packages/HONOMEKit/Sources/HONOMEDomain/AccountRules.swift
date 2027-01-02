import Foundation

public struct SessionTicket: Codable, Equatable, Hashable, Sendable {
  public let accountId: String
  public let sessionId: String
  public let generation: Int

  public init(accountId: String, sessionId: String, generation: Int) {
    self.accountId = accountId
    self.sessionId = sessionId
    self.generation = generation
  }
}

public enum BuildVerdict: String, Codable, Sendable {
  case ok
  case tooOld = "too_old"
}

public struct BuildStatus: Codable, Equatable, Sendable {
  public let build: Int
  public let verdict: BuildVerdict
  public let updateUrl: String?

  public init(build: Int, verdict: BuildVerdict, updateUrl: String? = nil) {
    self.build = build
    self.verdict = verdict
    self.updateUrl = updateUrl
  }
}

public enum LaunchDatabase: Sendable {
  case missing
  case unreadable
  case ready(account: SessionTicket?, status: BuildStatus?)
}

public struct LaunchDecision: Codable, Equatable, Sendable {
  public enum Phase: String, Codable, Sendable {
    case launching, welcome, update, tabs, expired
  }

  public enum DatabaseAction: String, Codable, Sendable {
    case keep, create, quarantineAndCreate, quarantineAndRestoreAccount
  }

  public enum KeychainAction: String, Codable, Sendable {
    case keep, clearAll, queueRevocation
  }

  public let phase: Phase
  public let database: DatabaseAction
  public let keychain: KeychainAction
}

/// Determines which local repairs a launch needs before using a session.
public func launchDecision(
  protectedDataAvailable: Bool, build: Int, database: LaunchDatabase, session: SessionTicket?
) -> LaunchDecision {
  guard protectedDataAvailable else {
    return .init(phase: .launching, database: .keep, keychain: .keep)
  }
  switch database {
  case .missing:
    return .init(phase: .welcome, database: .create, keychain: .clearAll)
  case .unreadable:
    return session == nil
      ? .init(phase: .welcome, database: .quarantineAndCreate, keychain: .keep)
      : .init(phase: .tabs, database: .quarantineAndRestoreAccount, keychain: .keep)
  case .ready(let account, let status):
    if status?.verdict == .tooOld, status?.build == build {
      return .init(phase: .update, database: .keep, keychain: .keep)
    }
    if let account, account == session {
      return .init(phase: .tabs, database: .keep, keychain: .keep)
    }
    return .init(
      phase: account == nil ? .welcome : .expired, database: .keep,
      keychain: session == nil ? .keep : .queueRevocation)
  }
}

public enum ConsentPurpose: String, Codable, Sendable {
  case terms, privacy, improve
  case photoAI = "photo_ai"
}

public struct ConsentEvent: Codable, Sendable {
  public enum Source: String, Codable, Sendable { case welcome, settings }
  public enum Action: String, Codable, Sendable { case agree, withdraw, resume }

  public let purpose: ConsentPurpose
  public let seq: Int
  public let ordinal: Int
  public let source: Source
  public let action: Action

  public init(purpose: ConsentPurpose, seq: Int, ordinal: Int, source: Source, action: Action) {
    self.purpose = purpose
    self.seq = seq
    self.ordinal = ordinal
    self.source = source
    self.action = action
  }
}

public struct EffectiveConsent: Encodable, Sendable {
  public let allowed: Bool
  public let confirmedOrdinal: Int?

  public func encode(to encoder: any Encoder) throws {
    var value = encoder.container(keyedBy: CodingKeys.self)
    try value.encode(allowed, forKey: .allowed)
    try value.encode(confirmedOrdinal, forKey: .confirmedOrdinal)
  }

  private enum CodingKeys: String, CodingKey { case allowed, confirmedOrdinal }
}

public func effectiveConsent(purpose: ConsentPurpose, events: [ConsentEvent]) -> EffectiveConsent {
  let relevant = events.filter { $0.purpose == purpose }
  let settings = relevant.filter { $0.source == .settings }.max { $0.seq < $1.seq }
  return EffectiveConsent(
    allowed: settings.map { $0.action == .resume } ?? relevant.contains { $0.action == .agree },
    confirmedOrdinal: relevant.filter { $0.action != .withdraw }.map(\.ordinal).max())
}

public enum UUIDV7Error: Error { case invalidTimestamp, invalidByteCount }

public func uuidV7(timestampMs: Int64, randomBytes: [UInt8]) throws -> UUID {
  guard (0..<(1 << 48)).contains(timestampMs) else { throw UUIDV7Error.invalidTimestamp }
  guard randomBytes.count == 10 else { throw UUIDV7Error.invalidByteCount }
  let prefix = (0..<6).reversed().map { UInt8(truncatingIfNeeded: timestampMs >> ($0 * 8)) }
  var bytes = prefix + randomBytes
  bytes[6] = (bytes[6] & 0x0f) | 0x70
  bytes[8] = (bytes[8] & 0x3f) | 0x80
  return UUID(
    uuid: (
      bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
      bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
    ))
}

package func uuidV7Timestamp(_ id: UUID) -> Int64? {
  let bytes = id.uuid
  guard bytes.6 >> 4 == 7, bytes.8 >> 6 == 2 else { return nil }
  return [bytes.0, bytes.1, bytes.2, bytes.3, bytes.4, bytes.5].reduce(0) {
    ($0 << 8) | Int64($1)
  }
}
