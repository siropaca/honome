import SwiftUI

/// A forward arrow for navigation or a downward arrow for expansion.
struct Chevron: View {
  enum Direction {
    case right
    case down
  }

  var direction: Direction = .right

  var body: some View {
    switch direction {
    case .right: HonomeIcon(.forward, size: .chevron)
    case .down: HonomeIcon(.down, size: .chevronDown)
    }
  }
}
