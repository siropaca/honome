import HONOMEShell
import Testing

@Test func daysMonthsLeaveSpaceAtYearBoundariesAndKeepTheSelectionOnTies() {
  let scale = DaysMonthScale(["2026-02", "2026-02", "2026-01", "2025-12", "2025-08"]) { $0 }
  #expect(scale.marks.map(\.slot) == [0, 1, 3, 4])
  #expect(scale.nearest(to: 2, keeping: 1) == 1)
  #expect(scale.nearest(to: 2, keeping: 2) == 2)
  #expect(scale.nearest(to: 100, keeping: 0) == 3)
  #expect(scale.nearest(to: -100, keeping: -1) == 0)
  #expect(DaysMonthScale<String>([], month: { $0 }).nearest(to: 1, keeping: 0) == 0)
}

@Test func daysThumbRecoversOnlyTheTapThatStoppedMomentum() {
  var touch = DaysThumbInteraction()
  touch.begin(stoppedMomentum: true)
  let recovered = touch.endTap()
  let duplicate = touch.endTap()
  #expect(recovered)
  #expect(!duplicate)

  touch.begin(stoppedMomentum: false)
  let ordinary = touch.endTap()
  #expect(!ordinary)

  touch.begin(stoppedMomentum: true)
  let released = touch.reset()
  let cancelled = touch.endTap()
  #expect(!released)
  #expect(!cancelled)
}

@Test func daysThumbResetReleasesAHoldOnce() {
  var touch = DaysThumbInteraction()
  touch.begin(stoppedMomentum: true)
  touch.startHold()
  let tap = touch.endTap()
  let firstRelease = touch.reset()
  let lateEnd = touch.endHold()
  let repeatedReset = touch.reset()
  #expect(!tap)
  #expect(firstRelease)
  #expect(!lateEnd)
  #expect(!repeatedReset)
}

@Test func daysListKeepsOnlyTheLatestStructuralUpdateWhileMoving() {
  var updates = DaysListUpdates<String>()
  let first = updates.submit("second", current: "first", moving: true)
  let duplicate = updates.submit("second", current: "first", moving: true)
  let newer = updates.submit("third", current: "first", moving: true)
  let beforeStop = updates.takeWhenStill(moving: true)
  let afterStop = updates.takeWhenStill(moving: false)
  let duplicateStop = updates.takeWhenStill(moving: false)
  #expect(first == .maskRemoved)
  #expect(duplicate == .ignore)
  #expect(newer == .maskRemoved)
  #expect(beforeStop == nil)
  #expect(afterStop == "third")
  #expect(duplicateStop == nil)
}

@Test func daysListDropsADeferredUpdateWhenTheDisplayedSnapshotReturns() {
  var updates = DaysListUpdates<String>()
  let first = updates.submit("second", current: "first", moving: true)
  let reversion = updates.submit("first", current: "first", moving: true)
  let afterStop = updates.takeWhenStill(moving: false)
  let stationary = updates.submit("third", current: "first", moving: false)
  #expect(first == .maskRemoved)
  #expect(reversion == .maskRemoved)
  #expect(afterStop == nil)
  #expect(stationary == .apply)
}
