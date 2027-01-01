/// A thumbnail can arrive or be repaired without changing the original's revision.
public struct RecordPhotoRevision: Equatable, Sendable {
  public let original: Int64?
  public let preview: Int?

  public init(original: Int64?, preview: Int?) {
    self.original = original
    self.preview = preview
  }
}
