import Foundation

public struct WelcomeCardFrame: Codable, Sendable {
  public var a: Double
  public var z: Int
  public var film: Double
  public var rate: Double
  public var plays: Bool
}

public struct WelcomeFrame: Codable, Sendable {
  public var m: Double
  public var g: Double
  public var cards: [WelcomeCardFrame]
  public var records: [Double]
  public var invite: Double
  public var inviteA: Double
}

public struct WelcomePin: Sendable {
  public let until: Double
  public let frame: WelcomeFrame

  public init(resumingFrom pause: Double) {
    until = restEnd(pause)
    frame = welcomeFrame(until + 0.05, pausedAt: pause)
  }
}

private let lengths = WelcomeFilm.moments.map(\.length) + [WelcomeFilm.quietTable.length]

private func sine(_ progress: Double) -> Double {
  (1 - cos(.pi * progress)) / 2
}

private func sineArea(_ progress: Double) -> Double {
  progress / 2 - sin(.pi * progress) / (2 * .pi)
}

private func span(
  _ time: Double, _ start: Double, _ duration: Double, ease: (Double) -> Double = sine
) -> Double {
  ease(min(max((time - start) / duration, 0), 1))
}

private func dissolveInto(_ item: Int) -> Double {
  item == WelcomeFilm.tableCard ? WelcomeFilm.dissolve.table : WelcomeFilm.dissolve.moment
}

private func stretch(at time: Double) -> (item: Int, start: Double, end: Double, previous: Int?) {
  let first = WelcomeFilm.firstEnd
  if time < first { return (0, 0, first, nil) }
  let period = WelcomeFilm.period
  var start = first + floor((time - first) / period) * period
  var previous = 0
  for item in WelcomeFilm.order {
    let end = start + lengths[item]
    if time < end { return (item, start, end, previous) }
    start = end
    previous = item
  }
  return (0, start - lengths[0], start, WelcomeFilm.tableCard)
}

private func rate(at remaining: Double) -> Double {
  let slow = WelcomeFilm.slow
  let fraction = 1 - slow.to
  if remaining >= slow.from || remaining <= slow.back { return 1 }
  if remaining > slow.low {
    return 1 - fraction * sine((slow.from - remaining) / (slow.from - slow.low))
  }
  if remaining >= slow.rise { return slow.to }
  return slow.to + fraction * sine((slow.rise - remaining) / (slow.rise - slow.back))
}

private func lag(at remaining: Double) -> Double {
  let slow = WelcomeFilm.slow
  let fraction = 1 - slow.to
  let down = slow.from - slow.low
  let hold = slow.low - slow.rise
  let up = slow.rise - slow.back
  if remaining >= slow.from { return 0 }
  if remaining >= slow.low {
    return fraction * down * sineArea((slow.from - remaining) / down)
  }
  if remaining >= slow.rise { return fraction * (down / 2 + slow.low - remaining) }
  if remaining >= slow.back {
    let progress = (slow.rise - remaining) / up
    return fraction * (down / 2 + hold + up * (progress - sineArea(progress)))
  }
  return fraction * (down / 2 + hold + up / 2)
}

private func film(_ item: Int, end: Double, time: Double) -> (position: Double, rate: Double) {
  guard WelcomeFilm.moments.indices.contains(item) else { return (WelcomeFilm.quietTable.at, 0) }
  let remaining = end - time
  let low = WelcomeFilm.slow.low
  return (
    WelcomeFilm.moments[item].moment + (low - remaining) - (lag(at: remaining) - lag(at: low)),
    rate(at: remaining)
  )
}

public func stillFilm(_ item: Int) -> Double {
  let length = lengths.indices.contains(item) ? lengths[item] : 0
  return film(item, end: length, time: length - (WelcomeFilm.firstEnd - WelcomeFilm.stillTime))
    .position
}

private func liveFrame(_ time: Double) -> WelcomeFrame {
  let stretch = stretch(at: time)
  let table = WelcomeFilm.tableCard
  var cards = lengths.indices.map {
    WelcomeCardFrame(
      a: 0, z: 10, film: film($0, end: lengths[$0], time: 0).position, rate: 0,
      plays: false)
  }
  let current = film(stretch.item, end: stretch.end, time: time)
  cards[stretch.item] = .init(
    a: 1, z: 11, film: current.position, rate: current.rate, plays: stretch.item != table)
  if let previous = stretch.previous {
    let dissolve = span(time, stretch.start, dissolveInto(stretch.item))
    if dissolve < 1 {
      let outgoing = film(previous, end: stretch.start, time: time)
      cards[previous] = .init(
        a: 1 - dissolve, z: 12, film: outgoing.position, rate: outgoing.rate,
        plays: previous != table)
    }
  }
  let record = WelcomeFilm.record
  let records = WelcomeFilm.moments.indices.map { item in
    guard item == stretch.item else { return 0.0 }
    return min(
      span(time, stretch.end - record.lead, record.comeIn) { 1 - pow(1 - $0, 3) },
      1 - span(time, stretch.end - record.goOut, record.goOut))
  }
  let invite = WelcomeFilm.invite
  let onTable = stretch.item == table
  return .init(
    m: span(time, WelcomeFilm.paperAway.at, WelcomeFilm.paperAway.length),
    g: span(time, WelcomeFilm.logoMove.at, WelcomeFilm.logoMove.length),
    cards: cards, records: records,
    invite: onTable ? span(time, stretch.start + invite.after, invite.length) : 0,
    inviteA: onTable ? 1 - span(time, stretch.end - invite.goOut, invite.goOut) : 0)
}

public func restEnd(_ pause: Double, pin: WelcomePin? = nil) -> Double {
  if let pin, pause < pin.until { return pin.until }
  let stretch = stretch(at: pause)
  var end = max(pause, WelcomeFilm.paperAway.at + WelcomeFilm.paperAway.length)
  if stretch.previous != nil { end = max(end, stretch.start + dissolveInto(stretch.item)) }
  if stretch.item == WelcomeFilm.tableCard {
    let invite = WelcomeFilm.invite
    let afterTable =
      WelcomeFilm.order.drop(while: { $0 != WelcomeFilm.tableCard }).dropFirst().first
      ?? WelcomeFilm.order[0]
    end = max(
      end,
      pause >= stretch.end - invite.goOut
        ? stretch.end + dissolveInto(afterTable) : stretch.start + invite.after + invite.length)
  } else {
    let record = WelcomeFilm.record
    let from = stretch.end - record.lead
    if pause >= from, pause < from + record.comeIn { end = max(end, from + record.comeIn) }
    if pause >= stretch.end - record.goOut { end = max(end, stretch.end - 0.0001) }
  }
  return end
}

/// Evaluates the shared film timing in seconds, including stopping and resuming.
public func welcomeFrame(
  _ time: Double, pausedAt pause: Double = .infinity, pin: WelcomePin? = nil
) -> WelcomeFrame {
  if pause < time {
    let rest = restEnd(pause, pin: pin)
    let held = liveFrame(pause)
    var frame = liveFrame(pin.map { pause < $0.until } == true ? rest : min(time, rest))
    for index in frame.cards.indices {
      frame.cards[index].film = held.cards[index].film
      frame.cards[index].rate = 0
      frame.cards[index].plays = false
    }
    return frame
  }
  var frame = liveFrame(time)
  guard let pin, time < pin.until else { return frame }
  frame.m = pin.frame.m
  frame.g = pin.frame.g
  frame.records = pin.frame.records
  frame.invite = pin.frame.invite
  frame.inviteA = pin.frame.inviteA
  for index in frame.cards.indices {
    frame.cards[index].a = pin.frame.cards[index].a
    frame.cards[index].z = pin.frame.cards[index].z
  }
  return frame
}
