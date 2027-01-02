import Foundation
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import HONOMEStore

@Suite(.serialized)
struct PickedPhotoLoaderTests {
  @Test func aLocalFifthPhotoUsesTheFirstYieldedSlot() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let clock = ManualClock()
    let loader = fixture.loader(clock: clock.value)
    let sources = (0..<5).map { _ in ControlledSource() }
    let ids = sources.map { _ in UUID() }
    var tasks: [Task<PickedPhoto, any Error>] = []
    for (id, source) in zip(ids, sources) {
      tasks.append(await loader.enqueue(id: id, from: source.value))
    }

    #expect(sources.map(\.count) == [1, 1, 1, 1, 0])
    await clock.advance(by: .seconds(29), loader: loader)
    #expect(sources[4].count == 0)
    await clock.advance(by: .seconds(1), loader: loader)
    #expect(sources.map(\.count) == [1, 1, 1, 1, 1])
    #expect(try sources[0].call(0).progress.isCancelled)
    for source in sources[1..<4] {
      #expect(try !source.call(0).progress.isCancelled)
    }

    let late = try fixture.file("late", bytes: Data([0]))
    try sources[0].call(0).complete(.success(late))
    let png = try fixture.encoded(.png)
    let input = try fixture.file("local", bytes: png)
    try sources[4].call(0).complete(.success(input))
    try FileManager.default.removeItem(at: input)
    #expect(try await tasks[4].value.id == ids[4])
    #expect(try Data(contentsOf: fixture.files.original(ids[4])) == png)
    #expect(sources[0].count == 2)

    let retry = try fixture.file("retry", bytes: png)
    try sources[0].call(1).complete(.success(retry))
    #expect(try await tasks[0].value.id == ids[0])
    #expect(try Data(contentsOf: fixture.files.original(ids[0])) == png)
    await loader.close()
    for task in tasks[1..<4] {
      await #expect(throws: CancellationError.self) { try await task.value }
    }
  }

  @Test func anUnmeasuredPhotoGetsDoubleTheTimeEachTimeItYields() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let clock = ManualClock()
    let loader = fixture.loader(clock: clock.value)
    let slow = ControlledSource()
    let id = UUID()
    let slowTask = await loader.enqueue(id: id, from: slow.value)
    let fillers = (0..<3).map { _ in ControlledSource(total: 100) }
    for filler in fillers { _ = await loader.enqueue(id: UUID(), from: filler.value) }

    let bytes = try fixture.encoded(.png)
    let input = try fixture.file("input", bytes: bytes)
    for allowance in [30, 60, 120] {
      let competitor = ControlledSource()
      let competingTask = await loader.enqueue(id: UUID(), from: competitor.value)
      let before = slow.count
      for second in stride(from: 15, through: allowance, by: 15) {
        for filler in fillers { try filler.call(0).progress.completedUnitCount += 1 }
        await clock.advance(by: .seconds(15), loader: loader)
        #expect(competitor.count == (second == allowance ? 1 : 0))
      }
      #expect(try slow.call(before - 1).progress.isCancelled)
      try competitor.call(0).complete(.success(input))
      _ = try await competingTask.value
      #expect(slow.count == before + 1)
    }

    let waiting = ControlledSource()
    _ = await loader.enqueue(id: UUID(), from: waiting.value)
    for _ in 0..<9 {
      for filler in fillers { try filler.call(0).progress.completedUnitCount += 1 }
      await clock.advance(by: .seconds(15), loader: loader)
    }
    #expect(slow.count == 4)
    #expect(waiting.count == 0)
    try slow.call(3).complete(.success(input))
    #expect(try await slowTask.value.id == id)
    #expect(waiting.count == 1)
    await loader.close()
  }

  @Test func onlyForegroundTimeCountsSinceTheLastMeasuredProgress() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let clock = ManualClock()
    let loader = fixture.loader(clock: clock.value)
    let source = ControlledSource(total: 10)
    let id = UUID()
    let task = await loader.enqueue(id: id, from: source.value)
    let receipt = try source.call(0)
    await clock.advance(by: .seconds(35), loader: loader)
    #expect(!receipt.progress.isCancelled)

    receipt.progress.completedUnitCount = 1
    await loader.checkProgress()
    await clock.advance(by: .seconds(20), loader: loader)
    await loader.setForeground(false)
    await clock.advance(by: .seconds(300), loader: loader)
    #expect(!receipt.progress.isCancelled)
    await loader.setForeground(true)
    await clock.advance(by: .seconds(9), loader: loader)
    #expect(!receipt.progress.isCancelled)
    receipt.progress.completedUnitCount = 2
    await loader.checkProgress()
    await clock.advance(by: .seconds(29), loader: loader)
    #expect(!receipt.progress.isCancelled)
    await clock.advance(by: .seconds(1), loader: loader)
    await #expect(throws: PickedPhotoFailure.receptionStalled) { try await task.value }
    #expect(receipt.progress.isCancelled)
    let input = try fixture.file("late", bytes: fixture.encoded(.png))
    receipt.complete(.success(input))
    #expect(try DurableRecordFiles.contents(fixture.files.directory).isEmpty)
    await loader.close()
  }

  @Test func aReceptionInterruptedInTheBackgroundRestartsOnReturn() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let loader = fixture.loader()
    let source = ControlledSource()
    let id = UUID()
    let task = await loader.enqueue(id: id, from: source.value)
    await loader.setForeground(false)
    try source.call(0).complete(.failure(CocoaError(.fileReadUnknown)))
    #expect(source.count == 1)
    await loader.setForeground(true)
    try await eventually { source.count == 2 }
    let input = try fixture.file("received", bytes: fixture.encoded(.png))
    try source.call(1).complete(.success(input))
    #expect(try await task.value.id == id)
    await loader.close()
  }

  @Test(arguments: [false, true])
  func aCallbackAfterRemovalOrClosingDoesNotWrite(_ close: Bool) async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let loader = fixture.loader()
    let source = ControlledSource()
    let id = UUID()
    let task = await loader.enqueue(id: id, from: source.value)
    if close {
      await loader.close()
    } else {
      await loader.remove(id)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    let sourceFile = try fixture.file("late", bytes: fixture.encoded(.png))
    let invocation = try source.call(0)
    #expect(invocation.progress.isCancelled)
    invocation.complete(.success(sourceFile))
    #expect(try DurableRecordFiles.contents(fixture.files.directory).isEmpty)
  }

  @Test func retryDuringACopyDiscardsOnlyTheOldAttempt() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let allowOldCopyToEnd = DispatchSemaphore(value: 0)
    let (copyBegan, began) = AsyncStream.makeStream(of: URL.self)
    let oldSource = ControlledSource()
    let newSource = ControlledSource()
    let id = UUID()
    let oldFile = try fixture.file("old", bytes: fixture.encoded(.png))
    let newBytes = try fixture.encoded(.jpeg)
    let newFile = try fixture.file("new", bytes: newBytes)
    let loader = fixture.loader { source, temporary, checkCurrent in
      if source != oldFile {
        try PickedPhotoFiles.copyBytes(source, to: temporary, checkCurrent: checkCurrent)
        return
      }
      try Data([1, 2, 3]).write(to: temporary)
      began.yield(temporary)
      guard allowOldCopyToEnd.wait(timeout: .now() + 5) == .success else {
        throw CocoaError(.fileWriteUnknown)
      }
      try checkCurrent()
    }
    defer {
      began.finish()
      allowOldCopyToEnd.signal()
    }
    let oldTask = await loader.enqueue(id: id, from: oldSource.value)
    let oldReceipt = try oldSource.call(0)
    let delivery = Task.detached { oldReceipt.complete(.success(oldFile)) }
    var started = copyBegan.makeAsyncIterator()
    let partial = try #require(await started.next())
    #expect(try Data(contentsOf: partial) == Data([1, 2, 3]))
    #expect(!FileManager.default.fileExists(atPath: fixture.files.original(id).path))
    #expect(!FileManager.default.fileExists(atPath: fixture.files.thumbnail(id).path))

    let replacement = await loader.enqueue(id: id, from: newSource.value)
    await #expect(throws: CancellationError.self) { try await oldTask.value }
    try newSource.call(0).complete(.success(newFile))
    #expect(try await replacement.value.original.mediaType == "image/jpeg")
    allowOldCopyToEnd.signal()
    await delivery.value
    #expect(!FileManager.default.fileExists(atPath: partial.deletingLastPathComponent().path))
    #expect(try Data(contentsOf: fixture.files.original(id)) == newBytes)
    await loader.close()
  }

  @Test func failuresReportTheirOriginAndLeaveNoPublishedFiles() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let input = try fixture.file("bad", bytes: Data([1, 2]))
    let loader = fixture.loader()
    let source = ControlledSource()
    let id = UUID()
    let reception = await loader.enqueue(id: id, from: source.value)
    try source.call(0).complete(.failure(CocoaError(.fileReadUnknown)))
    await #expect(throws: PickedPhotoFailure.receptionFailed) { try await reception.value }
    let decoding = await loader.enqueue(id: id, from: source.value)
    try source.call(1).complete(.success(input))
    await #expect(throws: PickedPhotoFailure.unreadable) { try await decoding.value }
    await loader.close()

    let full = fixture.loader { _, temporary, _ in
      try Data([1]).write(to: temporary)
      throw POSIXError(.ENOSPC)
    }
    let writing = await full.enqueue(id: id, from: source.value)
    try source.call(2).complete(.success(input))
    await #expect(throws: PickedPhotoFailure.outOfSpace) { try await writing.value }
    await full.close()
    #expect(try DurableRecordFiles.contents(fixture.files.directory).isEmpty)
  }

  @Test func anotherLoaderCannotReplaceAnAlreadyDeliveredCopy() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let png = try fixture.encoded(.png)
    let input = try fixture.file("png", bytes: png)
    let id = UUID()
    let first = fixture.loader()
    _ = try await first.enqueue(id: id, from: fixture.source(input)).value
    await first.close()

    let jpeg = try fixture.file("jpeg", bytes: fixture.encoded(.jpeg))
    let second = fixture.loader()
    let replacement = await second.enqueue(id: id, from: fixture.source(jpeg))
    await #expect(throws: PickedPhotoFailure.storageFailed) { try await replacement.value }
    await second.close()
    #expect(try Data(contentsOf: fixture.files.original(id)) == png)
    #expect(try DurableRecordFiles.contents(fixture.files.directory).count == 2)
  }

  @Test func bytesLeftByAnInterruptedWriteAreNeverTreatedAsAnOriginal() async throws {
    let fixture = try PickedPhotoFixture()
    defer { fixture.discard() }
    let id = UUID()
    let staged = fixture.files.stage()
    try DurableRecordFiles.directory(staged.directory)
    let partial = staged.directory.appending(path: ".interrupted.pending")
    try Data([0xFF, 0xD8]).write(to: partial)
    #expect(!FileManager.default.fileExists(atPath: fixture.files.original(id).path))

    let png = try fixture.encoded(.png)
    let input = try fixture.file("reselected", bytes: png)
    let reopened = fixture.loader()
    let photo = try await reopened.enqueue(id: id, from: fixture.source(input)).value
    #expect(photo.original.matches(png))
    #expect(try Data(contentsOf: fixture.files.original(id)) == png)
    await reopened.close()
  }

  private func eventually(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
      try #require(ContinuousClock.now < deadline)
      try await Task.sleep(for: .milliseconds(1))
    }
  }
}

private final class ControlledSource: Sendable {
  struct Call: Sendable {
    let progress: Progress
    let complete: PickedPhotoSource.Completion
  }

  private let calls = Mutex<[Call]>([])
  private let total: Int64

  init(total: Int64 = -1) {
    self.total = total
  }

  var value: PickedPhotoSource {
    .init { completion in
      let progress = Progress(totalUnitCount: self.total)
      self.calls.withLock { $0.append(.init(progress: progress, complete: completion)) }
      return progress
    }
  }

  var count: Int { calls.withLock(\.count) }

  func call(_ index: Int) throws -> Call {
    let call = calls.withLock { $0.indices.contains(index) ? $0[index] : nil }
    return try #require(call)
  }
}

private final class ManualClock: Sendable {
  private let instant = Mutex(ContinuousClock.now)

  var value: PickedPhotoClock {
    .init(
      now: { self.instant.withLock { $0 } },
      sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
  }

  func advance(by elapsed: Duration, loader: PickedPhotoLoader) async {
    instant.withLock { $0 += elapsed }
    await loader.checkProgress()
  }
}
