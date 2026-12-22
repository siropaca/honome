import Foundation
import HONOMEDomain
import StoreKit

public enum Feature: Sendable { case premium }

public enum Entitlements {
  public static func isAvailable(_ feature: Feature) -> Bool {
    switch feature {
    case .premium: true
    }
  }
}

extension SessionTicket {
  public func appAccountToken() -> Product.PurchaseOption? {
    UUID(uuidString: accountId).map { .appAccountToken($0) }
  }
}
