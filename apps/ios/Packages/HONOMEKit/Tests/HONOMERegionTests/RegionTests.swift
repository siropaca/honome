import Foundation
import Testing

@testable import HONOMERegion

struct RegionTests {
  /// Loads a synthetic district centred near a prefectural capital.
  private func fixture() throws -> RegionDictionary {
    let url = try #require(
      Bundle.module.url(forResource: "sample", withExtension: "hnr", subdirectory: "Fixtures"))
    return try #require(RegionDictionary(contentsOf: url))
  }

  /// Looks up a point given in microdegrees relative to the fixture origin.
  private func region(
    _ x: Int, _ y: Int, accuracy: Double? = 10, reduced: Bool = false
  ) throws -> RegionMatch? {
    try fixture().region(
      latitude: 38.26 + Double(y) / 1e6, longitude: 140.87 + Double(x) / 1e6,
      horizontalAccuracy: accuracy, reduced: reduced)
  }

  /// Preserves chome spelling and the identity of a disconnected shell.
  @Test func townAndExclave() throws {
    let town = try #require(try region(500, 500))
    #expect(town.level == .town)
    #expect(town.label == "青葉一丁目")
    #expect(town.originalName == "青葉一丁目")
    #expect(town.areaCode == "04001000001")
    #expect(town.datasetYear == 2020)
    #expect(town.dictionaryVersion == "2")
    #expect(try region(4500, 500) == town)
  }

  /// Chooses a stable group for points on or close to a shared chome edge.
  @Test func groupsAcrossChomeIncludingTheSeam() throws {
    for x in [950, 1000, 1050] {
      let match = try #require(try region(x, 500))
      #expect(match.level == .groupedTown)
      #expect(match.label == "青葉")
      #expect(match.areaCode == "04001000001")
      #expect(match.originalName == (x <= 1000 ? "青葉一丁目" : "青葉二丁目"))
    }
  }

  /// Returns only the municipality when the whole circle fits and town precision cannot be used.
  @Test func fallsBackAtTownBoundaryAndForReducedOrCoarseAccuracy() throws {
    for match in try [
      region(1950, 500), region(7000, 5000, accuracy: 101), region(500, 500, reduced: true),
    ] {
      #expect(match?.level == .municipality)
      #expect(match?.label == "見本市")
      #expect(match?.areaCode == "04001")
    }
    #expect(try region(7000, 5000, accuracy: 100)?.level == .town)
    #expect(try region(50, 500, reduced: true) == nil)
  }

  /// Names the measured point's own side next to another municipality, water or the coast.
  @Test func namesTheCenterBesideAnotherMunicipalityWaterAndTheCoast() throws {
    let border = try #require(try region(2980, 500))
    #expect(border.municipalityCode == "04001")
    #expect(try region(3020, 500)?.label == "県境")
    #expect(try region(50, 500)?.label == "青葉一丁目")
    #expect(try region(2230, 500)?.municipalityCode == "04001")
    #expect(try region(1600, 1200)?.label == "池の町")
    #expect(try region(1600, 1200, reduced: true) == nil)
    // A circle too coarse for a town still needs to fit inside its municipality.
    #expect(try region(2980, 500, accuracy: 101) == nil)
    #expect(try region(2980, 500, reduced: true) == nil)
  }

  /// Treats uncovered, water and contradictory geometry as unsuitable for any name.
  @Test func rejectsHolesWaterAndOverlaps() throws {
    for (x, y) in [(2500, 500), (500, -500), (1950, 1200), (2600, 1200)] {
      #expect(try region(x, y) == nil)
    }
    #expect(try region(3250, 500)?.label == "県境")
    #expect(try fixture().region(latitude: 51.5, longitude: -0.12, horizontalAccuracy: 10) == nil)
  }

  /// Uses the municipality when the circle covers a valid area with an unknown town name.
  @Test func unnamedTownUsesMunicipality() throws {
    #expect(try region(500, 1200)?.areaCode == "04001")
    #expect(try region(500, 1200)?.level == .municipality)
    #expect(try region(830, 1200)?.level == .municipality)
    #expect(try region(230, 1200)?.level == .municipality)
  }

  /// Keeps a self-touching ring usable up to and beside its contact.
  @Test func repeatedVertexStaysLocal() throws {
    #expect(try region(2600, 3100)?.label == "双葉")
    #expect(try region(3350, 3850)?.label == "双葉")
    #expect(try region(2980, 3480)?.label == "双葉")
  }

  /// Rejects absent or nonsensical measurements without inventing an accuracy.
  @Test func rejectsUnknownAndInvalidMeasurements() throws {
    for accuracy: Double? in [nil, -.infinity, .nan, -1, .greatestFiniteMagnitude] {
      #expect(try region(500, 500, accuracy: accuracy) == nil)
    }
    #expect(try fixture().region(latitude: .nan, longitude: 140.87, horizontalAccuracy: 10) == nil)
  }

  /// Rejects a damaged directory and fails closed for a damaged block.
  @Test func corruptDictionaryFailsClosed() throws {
    let url = try #require(
      Bundle.module.url(forResource: "sample", withExtension: "hnr", subdirectory: "Fixtures"))
    let bytes = try Data(contentsOf: url)
    #expect(RegionDictionary(data: bytes.dropLast()) == nil)
    var damagedDirectory = bytes
    damagedDirectory[16] ^= 1
    #expect(RegionDictionary(data: damagedDirectory) == nil)
    var damagedBlock = bytes
    damagedBlock[damagedBlock.count - 1] ^= 1
    let partial = try #require(RegionDictionary(data: damagedBlock))
    #expect(partial.region(latitude: 38.2605, longitude: 140.87325, horizontalAccuracy: 10) == nil)
  }

  /// Supports development builds without the bundled dictionary.
  @Test func noBundledDictionaryIsAnEmptyLookup() {
    #expect(RegionDictionary.bundled(in: .module) == nil)
  }
}
