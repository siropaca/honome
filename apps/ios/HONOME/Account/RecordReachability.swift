import HONOMEAccount
import Network
import Observation

/// Reachability and the currently reported interface from one network update.
struct RecordConnection: Equatable, Sendable {
  let online: Bool
  let interface: RecordSyncNetworkInterface?
}

/// Publishes the effective account connection to interested screens.
@MainActor @Observable
final class RecordReachability {
  private(set) var value = RecordConnection(online: true, interface: nil)

  /// Keeps offline and unclassified paths from supplying a replacement interface.
  func update(online: Bool, interface: RecordSyncNetworkInterface?) {
    let next = RecordConnection(online: online, interface: online ? interface : nil)
    if value != next { value = next }
  }

  /// Classifies a path only when its reported interfaces agree on a type.
  nonisolated static func interface(for types: [NWInterface.InterfaceType])
    -> RecordSyncNetworkInterface?
  {
    guard let type = types.first, types.allSatisfy({ $0 == type }) else { return nil }
    switch type {
    case .wifi: return .wifi
    case .cellular: return .cellular
    case .wiredEthernet: return .wiredEthernet
    case .loopback, .other: return .other
    @unknown default: return nil
    }
  }
}
