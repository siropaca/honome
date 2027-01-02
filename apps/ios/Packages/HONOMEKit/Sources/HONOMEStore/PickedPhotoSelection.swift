import Foundation

public enum PickedPhotoSelection {
  public struct Result: Sendable {
    public let libraryID: String?
    public let source: PickedPhotoSource?

    public init(libraryID: String?, source: PickedPhotoSource?) {
      self.libraryID = libraryID
      self.source = source
    }
  }

  public enum Decision: Equatable, Sendable {
    public enum Change: Equatable, Sendable {
      case add(resultIndex: Int, number: Int)
      case remove(copyID: UUID)
      case renumber(copyID: UUID, number: Int)
      // The copy's owner can keep its edits and discard the old file after the replacement is ready.
      case replace(copyID: UUID, resultIndex: Int)
    }

    case unchanged
    case allRemoved
    case changes([Change])
  }

  public static func preselectedLibraryIDs(in photos: [RecordPickedPhoto]) -> [String] {
    includedInOrder(photos).compactMap(\.libraryID)
  }

  /// Use the IDs passed to the picker when it opened. Result indices refer to the original callback.
  public static func reconcile(
    _ results: [Result], current photos: [RecordPickedPhoto], preselectedLibraryIDs: [String]
  ) -> Decision {
    let current = includedInOrder(photos)
    let indices = distinctIndices(in: results)
    let returnedIDs = indices.map { results[$0].libraryID }
    let identified = Set(returnedIDs.compactMap { $0 })
    let preselected = Set(preselectedLibraryIDs)
    // An unidentified result could be a previously selected photo.
    let canRemove = !returnedIDs.contains(nil)
    let retained = current.filter { photo in
      guard canRemove, let id = photo.libraryID, preselected.contains(id) else { return true }
      return identified.contains(id)
    }
    if results.isEmpty, !preselected.isEmpty, retained.isEmpty {
      return .allRemoved
    }

    let retainedCopies = Set(retained.map(\.copyID))
    var changes: [Decision.Change] = current.compactMap {
      retainedCopies.contains($0.copyID) ? nil : .remove(copyID: $0.copyID)
    }
    guard !results.isEmpty else { return decision(changes) }

    let byLibraryID = Dictionary(
      retained.compactMap { photo in photo.libraryID.map { ($0, photo) } },
      uniquingKeysWith: { first, _ in first })
    let reordered = returnedIDs != preselectedLibraryIDs.map(Optional.some)
    var placed: Set<UUID> = []
    for (offset, index) in indices.enumerated() {
      let result = results[index]
      let number = offset + 1
      guard let photo = result.libraryID.flatMap({ byLibraryID[$0] }) else {
        changes.append(.add(resultIndex: index, number: number))
        continue
      }
      placed.insert(photo.copyID)
      if reordered, photo.selectionNumber != number {
        changes.append(.renumber(copyID: photo.copyID, number: number))
      }
      if result.source != nil {
        changes.append(.replace(copyID: photo.copyID, resultIndex: index))
      }
    }
    if reordered {
      let unplaced = retained.filter { !placed.contains($0.copyID) }
      for (offset, photo) in unplaced.enumerated() {
        let number = indices.count + offset + 1
        if photo.selectionNumber != number {
          changes.append(.renumber(copyID: photo.copyID, number: number))
        }
      }
    }
    return decision(changes)
  }

  public static func retry(
    _ results: [Result], replacing copyID: UUID, current photos: [RecordPickedPhoto]
  ) -> Decision {
    let current = includedInOrder(photos)
    guard current.contains(where: { $0.copyID == copyID }),
      let result = results.first, result.source != nil
    else { return .unchanged }
    guard let id = result.libraryID else {
      let number = (current.last?.selectionNumber ?? 0) + 1
      return .changes([.add(resultIndex: 0, number: number)])
    }
    guard !current.contains(where: { $0.copyID != copyID && $0.libraryID == id }) else {
      return .unchanged
    }
    return .changes([.replace(copyID: copyID, resultIndex: 0)])
  }

  private static func includedInOrder(_ photos: [RecordPickedPhoto]) -> [RecordPickedPhoto] {
    photos.filter { !$0.isExcluded }.sorted { $0.selectionNumber < $1.selectionNumber }
  }

  private static func decision(_ changes: [Decision.Change]) -> Decision {
    changes.isEmpty ? .unchanged : .changes(changes)
  }

  private static func distinctIndices(in results: [Result]) -> [Int] {
    var indices: [Int] = []
    var positions: [String: Int] = [:]
    for (index, result) in results.enumerated() {
      if let id = result.libraryID {
        if let position = positions[id] {
          if results[indices[position]].source == nil, result.source != nil {
            indices[position] = index
          }
          continue
        }
        positions[id] = indices.count
      }
      indices.append(index)
    }
    return indices
  }
}
