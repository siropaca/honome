import SwiftUI

/// The recording choices and their order are shared by every entry menu.
struct RecordWayRows: View {
  enum Origin: Equatable {
    case strip
    case currentMeal
    case earlierMeal
  }

  enum Way: String, Identifiable {
    case write, shoot

    var id: String { "record.\(rawValue)" }

    var label: (title: LocalizedStringResource, icon: HonomeIconName) {
      switch self {
      case .write: (.recordNoPhoto, .edit)
      case .shoot: (.recordShoot, .camera)
      }
    }
  }

  let origin: Origin
  var canSelect: () -> Bool = { true }
  let choose: (Way) -> Void

  private var ways: [Way] {
    switch origin {
    case .strip, .currentMeal: [.write, .shoot]
    case .earlierMeal: [.write]
    }
  }

  var body: some View {
    ForEach(ways) { way in
      let label = way.label
      MenuRow(title: label.title, icon: label.icon, id: way.id) {
        if canSelect() { choose(way) }
      }
    }
  }
}
