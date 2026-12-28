import Foundation

/// The month marks that exist in the record list, with an empty stop at a year boundary.
public struct DaysMonthScale<Day: Equatable> {
  public struct Mark: Equatable {
    public let day: Day
    public let slot: Int
  }

  public let marks: [Mark]

  public init(_ days: [Day], month: (Day) -> String) {
    var marks: [Mark] = []
    var previous = ""
    var slot = 0
    for day in days {
      let current = month(day)
      guard current != previous else { continue }
      if !previous.isEmpty, previous.prefix(4) != current.prefix(4) { slot += 1 }
      marks.append(.init(day: day, slot: slot))
      previous = current
      slot += 1
    }
    self.marks = marks
  }

  public func nearest(to value: CGFloat, keeping selected: Int) -> Int {
    guard !marks.isEmpty else { return 0 }
    var nearest = max(0, min(selected, marks.count - 1))
    for (index, mark) in marks.enumerated()
    where abs(CGFloat(mark.slot) - value) < abs(CGFloat(marks[nearest].slot) - value) {
      nearest = index
    }
    return nearest
  }
}
