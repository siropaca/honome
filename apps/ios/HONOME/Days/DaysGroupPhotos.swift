import Foundation
import HONOMEStore

extension DaysRecordProjection {
  nonisolated static func leadPhoto(
    _ item: RecordItemView, attributes: RecordPhotoAttributes?, versions: [UUID: Int],
    wait: (UUID?) -> DaysPhoto.State?
  ) -> DaysPhoto {
    var result = photo(
      id: item.photoID, attributes: attributes,
      version: item.photoID.flatMap { versions[$0] }, wait: wait(item.photoID))
    if item.photos.count > 1, let lead = item.photos.first {
      result.leadID = item.id
      result.sourceItemID = lead.itemID
    }
    return result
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
        leadID: item.id, sourceItemID: entry.itemID)
    }
  }
}
