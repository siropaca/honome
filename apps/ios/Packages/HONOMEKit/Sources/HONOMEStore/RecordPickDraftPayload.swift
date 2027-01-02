import Foundation
import HONOMEAPI
import HONOMEDomain

/// A selected photo, independent of its position in the picker or its eventual record ID.
public struct RecordPickedPhoto: Codable, Equatable, Sendable {
  public struct Metadata: Codable, Equatable, Sendable {
    public let original: OriginalPhoto
    public let originalSHA256: String
    public let originalType: String
    public let atMs: Int64?
    public let offsetMinutes: Int?
    public let wallTime: String?
    public let position: CapturePosition?
    public let region: SaveRecordBodyLocationRegion?

    public init(
      original: OriginalPhoto, originalSHA256: String, originalType: String, atMs: Int64?,
      offsetMinutes: Int?, wallTime: String?, position: CapturePosition?,
      region: SaveRecordBodyLocationRegion? = nil
    ) {
      self.original = original
      self.originalSHA256 = originalSHA256
      self.originalType = originalType
      self.atMs = atMs
      self.offsetMinutes = offsetMinutes
      self.wallTime = wallTime
      self.position = position
      self.region = region
    }
  }

  public enum State: Codable, Equatable, Sendable {
    case loading, unread
    case ready(Metadata)
    case alreadyRecorded(mealID: UUID, metadata: Metadata?)
  }

  public let copyID: UUID
  public var libraryID: String?
  public var selectionNumber: Int
  public let selectedTimeZone: String
  public var name: String
  public var state: State
  public var isExcluded: Bool

  public init(
    copyID: UUID, libraryID: String?, selectionNumber: Int, selectedTimeZone: String,
    name: String = "", state: State = .loading, isExcluded: Bool = false
  ) {
    self.copyID = copyID
    self.libraryID = libraryID
    self.selectionNumber = selectionNumber
    self.selectedTimeZone = selectedTimeZone
    self.name = name
    self.state = state
    self.isExcluded = isExcluded
  }

  public var isReady: Bool {
    guard !isExcluded, case .ready = state else { return false }
    return true
  }

  public var metadata: Metadata? {
    switch state {
    case .ready(let metadata), .alreadyRecorded(_, .some(let metadata)): metadata
    default: nil
    }
  }

  public func offsetInput(isInJapan: Bool) -> PhotoOffsetInput {
    .init(
      id: copyID.recordKey, wallTime: metadata?.wallTime, offsetMinutes: metadata?.offsetMinutes,
      isInJapan: isInJapan, selectedTimeZone: selectedTimeZone)
  }

  func resuming() -> Self {
    guard case .loading = state else { return self }
    var photo = self
    photo.state = .unread
    return photo
  }
}

public struct RecordPickDraftPayload: Codable, Equatable, Sendable {
  public enum Entry: Codable, Equatable, Sendable {
    case plus
    case add(to: RecordWriteMealSnapshot)

    public var meal: RecordWriteMealSnapshot? {
      guard case .add(let meal) = self else { return nil }
      return meal
    }
  }

  public struct Meal: Codable, Equatable, Sendable {
    public enum ID: Codable, Hashable, Sendable {
      case recorded(UUID)
      case new(UUID)
    }

    public enum Destination: Codable, Equatable, Sendable {
      case recorded(RecordWriteMealSnapshot)
      case new(draftID: UUID)

      public var id: ID {
        switch self {
        case .recorded(let meal): .recorded(meal.mealID)
        case .new(let draftID): .new(draftID)
        }
      }
    }

    public struct Assignment: Codable, Equatable, Sendable {
      public enum ManualBasis: String, Codable, Sendable { case split, moved, merged }

      public enum Placement: Codable, Equatable, Sendable {
        case automatic
        case manual(automaticDestination: ID?)
      }

      public let copyID: UUID
      public var placement: Placement
      public var itemClock: ItemClock?
      public var manualBasis: ManualBasis?

      public init(
        copyID: UUID, placement: Placement = .automatic, itemClock: ItemClock? = nil,
        manualBasis: ManualBasis? = nil
      ) {
        self.copyID = copyID
        self.placement = placement
        self.itemClock = itemClock
        self.manualBasis = manualBasis
      }
    }

    /// The displayed item clock can differ from the photo's own metadata.
    public struct ItemClock: Codable, Equatable, Sendable {
      public enum Source: String, Codable, Sendable { case exif, opened, meal }
      public let atMs: Int64
      public let offsetMinutes: Int?
      public let wallTime: String?
      public let source: Source

      public init(atMs: Int64, offsetMinutes: Int?, wallTime: String?, source: Source) {
        self.atMs = atMs
        self.offsetMinutes = offsetMinutes
        self.wallTime = wallTime
        self.source = source
      }
    }

    public enum DefaultPlace: Codable, Equatable, Sendable {
      case automatic(RecordPlace?)
      case inherited(RecordPlace)

      var selection: RecordPlace? {
        switch self {
        case .automatic(let place): place
        case .inherited(let place): place
        }
      }
    }

    public var destination: Destination
    public var assignments: [Assignment]
    public var defaultPlace: DefaultPlace
    public var selectedPlace: RecordPlace?

    public init(
      destination: Destination, assignments: [Assignment],
      defaultPlace: DefaultPlace = .automatic(nil),
      selectedPlace: RecordPlace? = nil
    ) {
      self.destination = destination
      self.assignments = assignments
      self.defaultPlace = defaultPlace
      self.selectedPlace = selectedPlace
    }

    public var place: RecordPlace? { selectedPlace ?? originalPlace }

    private var originalPlace: RecordPlace? {
      if case .recorded(let meal) = destination { return meal.place.selection }
      return defaultPlace.selection
    }

    fileprivate func hasEdits(included: Set<UUID>) -> Bool {
      let visible = assignments.filter { included.contains($0.copyID) }
      guard !visible.isEmpty else { return false }
      if let selectedPlace, selectedPlace != originalPlace { return true }
      return visible.contains {
        guard case .manual(let automatic) = $0.placement else { return false }
        return automatic != destination.id
      }
    }
  }

  /// The members are in display order. An empty edited name explicitly clears the group name.
  public struct Group: Codable, Equatable, Sendable {
    public var copyIDs: [UUID]
    public var nameSourceCopyID: UUID?
    public var selectedName: String
    public var editedName: String?

    public init(
      copyIDs: [UUID], nameSourceCopyID: UUID?, selectedName: String, editedName: String? = nil
    ) {
      self.copyIDs = copyIDs
      self.nameSourceCopyID = nameSourceCopyID
      self.selectedName = selectedName
      self.editedName = editedName
    }

    public var name: String { editedName ?? selectedName }

    public var replacementName: String? {
      guard let editedName, !editedName.utf8.elementsEqual(selectedName.utf8) else { return nil }
      return editedName
    }

    func sourceOfSelectedName(in members: [UUID], value: String, names: [UUID: String]) -> UUID? {
      if let id = nameSourceCopyID, members.contains(id), sameItemText(names[id], value) {
        return id
      }
      return members.first { sameItemText(names[$0], value) }
    }
  }

  public enum Position: Codable, Equatable, Sendable {
    case page(anchorCopyID: UUID?)
    case photo(copyID: UUID)
    case arrange(meal: Meal.ID, selectedCopyIDs: [UUID])
  }

  public var openedAt: Int64
  public var offsetMinutes: Int
  public let entry: Entry
  public var photos: [RecordPickedPhoto]
  public var meals: [Meal]
  public var groups: [Group]
  public var position: Position

  public init(
    openedAt: Int64, offsetMinutes: Int, entry: Entry, photos: [RecordPickedPhoto],
    meals: [Meal] = [], groups: [Group] = [], position: Position = .page(anchorCopyID: nil)
  ) {
    self.openedAt = openedAt
    self.offsetMinutes = offsetMinutes
    self.entry = entry
    self.photos = photos
    self.meals = meals
    self.groups = groups
    self.position = position
  }

  public var hasEdits: Bool {
    let included = photos.filter { !$0.isExcluded }
    let ids = Set(included.map(\.copyID))
    return included.contains { !recordTrim($0.name).isEmpty }
      || meals.contains { $0.hasEdits(included: ids) }
      || groups.contains { group in
        let count = group.copyIDs.filter(ids.contains).count
        return count > 1 || (count == 1 && !recordTrim(group.name).isEmpty)
      }
  }

  /// Carries the group name to the first remaining photo when its original cannot supply it.
  public mutating func dissolveGroup(containing copyID: UUID) {
    guard let index = groups.firstIndex(where: { $0.copyIDs.contains(copyID) }) else { return }
    let group = groups.remove(at: index)
    let ready = Dictionary(
      uniqueKeysWithValues: photos.indices.filter { photos[$0].isReady }.map {
        (photos[$0].copyID, $0)
      })
    let remaining = group.copyIDs.compactMap { ready[$0] }
    guard let first = remaining.first else { return }
    if let name = group.replacementName {
      photos[first].name = name
    } else if let selected = try? normalizeItemName(
      group.selectedName, unnamedLabel: recordUnnamedLabel)
    {
      let members = remaining.map { photos[$0].copyID }
      let names = remaining.reduce(into: [UUID: String]()) { names, index in
        let photo = photos[index]
        names[photo.copyID] = try? normalizeItemName(photo.name, unnamedLabel: recordUnnamedLabel)
      }
      if group.sourceOfSelectedName(in: members, value: selected, names: names) == nil {
        photos[first].name = group.selectedName
      }
    }
  }

  var isValid: Bool {
    let copyIDs = Set(photos.map(\.copyID))
    let assigned = meals.flatMap { $0.assignments.map(\.copyID) }
    let grouped = groups.flatMap(\.copyIDs)
    return copyIDs.count == photos.count
      && Set(meals.map(\.destination.id)).count == meals.count
      && Set(assigned).count == assigned.count && copyIDs.isSuperset(of: assigned)
      && groups.allSatisfy { $0.copyIDs.count > 1 }
      && Set(grouped).count == grouped.count && copyIDs.isSuperset(of: grouped)
  }

  var shopReferences: Set<String> {
    var keys = Set(entry.meal?.draftShopReferences ?? [])
    for meal in meals {
      if case .recorded(let snapshot) = meal.destination {
        keys.formUnion(snapshot.draftShopReferences)
      }
      for place in [meal.defaultPlace.selection, meal.selectedPlace] {
        if case .shop(let id) = place { keys.insert(id.recordKey) }
      }
    }
    return keys
  }

  func resuming() -> Self {
    var payload = self
    payload.photos = photos.map { $0.resuming() }
    return payload
  }
}
