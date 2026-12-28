import HONOMEShell
import Testing

private enum ReadFailure: Error { case temporary }

@MainActor @Test func recordObservationRecoversFromOneFailureWithItsLastValue() async {
  var attempts = 0
  var displayed = "previous"
  await RecordObservationRetry.run(delay: .zero) {
    attempts += 1
    if attempts == 1 { throw ReadFailure.temporary }
    #expect(displayed == "previous")
    displayed = "received"
  }
  #expect(attempts == 2)
  #expect(displayed == "received")
}

@MainActor @Test func recordObservationDoesNotRetryCancellation() async {
  var attempts = 0
  await RecordObservationRetry.run(delay: .zero) {
    attempts += 1
    throw CancellationError()
  }
  #expect(attempts == 1)
}
