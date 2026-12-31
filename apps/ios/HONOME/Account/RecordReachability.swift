import HONOMEAccount
import Network
import Observation

/// Reachability and the currently reported interface from one network update.
struct RecordConnection: Equatable, Sendable {
  let online: Bool
  let interface: RecordSyncNetworkInterface?
  let path: RecordSyncNetworkPath

  init(online: Bool, interface: RecordSyncNetworkInterface?, path: RecordSyncNetworkPath? = nil) {
    self.online = online
    self.interface = online ? interface : nil
    self.path = path ?? (online ? .unreported : .offline)
  }
}

/// Publishes the effective account connection to interested screens.
@MainActor @Observable
final class RecordReachability {
  private(set) var value = RecordConnection(online: true, interface: nil)

  /// Keeps offline and unclassified paths from supplying a replacement interface.
  func update(
    online: Bool, interface: RecordSyncNetworkInterface?, path: RecordSyncNetworkPath? = nil
  ) {
    let next = RecordConnection(
      online: online, interface: interface, path: path ?? (online ? .available : .offline))
    if value != next { value = next }
  }

  nonisolated static func path(for status: NWPath.Status) -> RecordSyncNetworkPath {
    switch status {
    case .satisfied: .available
    case .unsatisfied: .offline
    case .requiresConnection: .requiresConnection
    @unknown default: .unreported
    }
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
