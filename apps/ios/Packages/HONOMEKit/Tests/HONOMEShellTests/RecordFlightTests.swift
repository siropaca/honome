import Foundation
import Testing

@testable import HONOMEShell

/// A second save can start while the first print is still moving.
@Test func overlappingRecordFlights() {
  var flights = RecordFlights()
  let first = UUID()
  let second = UUID()
  let missing = flights.land(first)
  #expect(!missing)
  #expect(flights.start(first, reduceMotion: false) == .animate)
  #expect(flights.start(second, reduceMotion: false) == .animate)
  #expect(flights.moving == [first, second])
  let landed = flights.land(first)
  #expect(landed)
  #expect(flights.moving == [second])
  let duplicate = flights.land(first)
  #expect(!duplicate)
}

/// Reduced motion lands immediately and never inserts a moving overlay.
@Test func recordFlightWithReducedMotion() {
  var flights = RecordFlights()
  let id = UUID()
  #expect(flights.start(id, reduceMotion: true) == .land)
  #expect(flights.moving.isEmpty)
  let missing = flights.land(id)
  #expect(!missing)
}
