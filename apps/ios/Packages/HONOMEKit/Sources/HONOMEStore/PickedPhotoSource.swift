import Foundation
import UniformTypeIdentifiers

public struct PickedPhotoSource: Sendable {
  public typealias Completion = @Sendable (Result<URL, any Error>) -> Void
  let receive: @Sendable (@escaping Completion) -> Progress

  /// The delivered URL only needs to remain valid until the completion returns.
  public init(receive: @escaping @Sendable (@escaping Completion) -> Progress) {
    self.receive = receive
  }

  public init(_ provider: NSItemProvider) {
    let item = PickerItem(provider)
    self.init(receive: item.receive)
  }

  @_spi(RecordDiagnostics)
  public func receiveForDiagnostics(_ complete: @escaping Completion) -> Progress {
    receive(complete)
  }
}

// Only this wrapper calls into the copied provider, serializing request registration.
private final class PickerItem: @unchecked Sendable {
  private let provider: NSItemProvider?
  private let lock = NSLock()

  init(_ provider: NSItemProvider) {
    self.provider = provider.copy() as? NSItemProvider
  }

  func receive(_ complete: @escaping PickedPhotoSource.Completion) -> Progress {
    lock.withLock {
      guard let provider else {
        complete(.failure(PickedPhotoFailure.receptionFailed))
        return Progress()
      }
      return provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) {
        url, error in
        if let error {
          complete(.failure(error))
        } else if let url {
          complete(.success(url))
        } else {
          complete(.failure(PickedPhotoFailure.receptionFailed))
        }
      }
    }
  }
}
