import Foundation
import HONOMELocation
import HONOMERegion
import os

/// Keeps the optional mapped dictionary and all first-block checks off the main actor.
actor BundledRecordRegions: RegionResolving {
  static let shared = BundledRecordRegions()
  private var opened = false
  private var dictionary: RegionDictionary?

  /// Returns the persisted name and provenance, or no name if the resource or match is missing.
  func region(_ location: CaptureLocation) async -> Region? {
    if !opened {
      opened = true
      dictionary = RegionDictionary.bundled()
      if dictionary == nil {
        Logger(subsystem: "HONOME", category: "Regions").notice("Region dictionary unavailable")
      }
    }
    guard
      let match = dictionary?.region(
        latitude: location.latitude, longitude: location.longitude,
        horizontalAccuracy: location.accuracy, reduced: location.reduced)
    else { return nil }
    let level: Region.Level =
      switch match.level {
      case .town: .town
      case .groupedTown: .groupedTown
      case .municipality: .municipality
      }
    return Region(
      datasetYear: match.datasetYear, areaCode: match.areaCode, level: level,
      originalName: match.originalName, label: match.label,
      dictionaryVersion: match.dictionaryVersion)
  }
}
