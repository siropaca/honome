import Foundation
import HONOMEStore

extension DaysRecordProjection {
  nonisolated static func leadPhoto(
    _ item: RecordItemView, attributes: RecordPhotoAttributes?, versions: [UUID: Int],
    wait: (UUID?) -> DaysPhoto.State?
  ) -> DaysPhoto {
    photo(
      id: item.photoID, attributes: attributes, itemID: item.id,
      photoAbsent: item.isWrittenWithoutPhoto,
      sourceItemID: item.isGrouped ? item.photos.first?.itemID : nil,
      version: item.photoID.flatMap { versions[$0] }, wait: wait(item.photoID))
  }

  nonisolated static func groupPhotos(
    _ item: RecordItemView, versions: [UUID: Int], wait: (UUID?) -> DaysPhoto.State?
  ) -> [DaysPhoto]? {
    guard item.photos.count > 1 else { return nil }
    return item.photos.dropFirst().map { entry in
      let result = photo(
        id: entry.photoID, version: versions[entry.photoID], wait: wait(entry.photoID))
      return .init(
        id: result.id, state: entry.hasReadablePhoto ? .ready : result.state,
        aspectRatio: RecordPhotoAttributes.displayAspectRatio(
          pixelWidth: entry.pixelWidth, pixelHeight: entry.pixelHeight,
          orientation: entry.orientation),
        originalRevision: entry.originalRevision,
        originalAvailable: entry.hasReadablePhoto, previewVersion: result.previewVersion,
        leadID: item.isGrouped ? item.id : nil, sourceItemID: item.isGrouped ? entry.itemID : nil)
    }
  }
}
