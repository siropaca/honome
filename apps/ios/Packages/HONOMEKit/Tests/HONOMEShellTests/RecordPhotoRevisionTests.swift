import Testing

@testable import HONOMEShell

struct RecordPhotoRevisionTests {
  @Test func previewArrivalChangesTheLoadKeyEvenWhenOriginalIsUnchanged() {
    let waiting = RecordPhotoRevision(original: 0, preview: nil)
    #expect(waiting == RecordPhotoRevision(original: 0, preview: nil))
    #expect(waiting != RecordPhotoRevision(original: 0, preview: 1))
    #expect(RecordPhotoRevision(original: 0, preview: 1) != .init(original: 0, preview: 2))
    #expect(RecordPhotoRevision(original: 0, preview: 1) != .init(original: 1, preview: 1))
  }
}
