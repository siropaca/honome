#if INTERNAL
  import HONOMEDesign
  import ImageIO
  import Photos
  import PhotosUI
  import SwiftUI

  /// Shows which facts a picked photo carries while photo library access is never requested.
  /// The screen shows only whether a place was present, never the place itself.
  struct PickedPhotoTrial: View {
    @State private var picked: [PhotosPickerItem] = []
    @State private var facts: [PickedPhotoFacts] = []

    var body: some View {
      List {
        Section {
          PhotosPicker(
            selection: $picked, matching: .images, preferredItemEncoding: .current,
            photoLibrary: .shared()
          ) {
            Text(.recordPick)
          }
          LabeledContent {
            Text(verbatim: access)
          } label: {
            Text(.Development.photoAccess)
          }
        }
        ForEach(facts) { fact in
          Section {
            row(.Development.photoDate, fact.hasDate)
            row(.Development.photoOffset, fact.hasOffset)
            row(.Development.photoPlace, fact.hasPlace)
            row(.Development.photoID, fact.hasID)
          }
        }
      }
      .navigationTitle(Text(.Development.photoTrial))
      .navigationBarTitleDisplayMode(.inline)
      .task(id: picked) {
        facts = []
        for (index, item) in picked.enumerated() {
          let data = try? await item.loadTransferable(type: Data.self)
          guard !Task.isCancelled else { return }
          facts.append(.init(id: index, data: data, hasID: item.itemIdentifier != nil))
        }
      }
    }

    private var access: String {
      switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
      case .notDetermined: "notDetermined"
      case .restricted: "restricted"
      case .denied: "denied"
      case .authorized: "authorized"
      case .limited: "limited"
      @unknown default: "unknown"
      }
    }

    private func row(_ label: LocalizedStringResource, _ found: Bool) -> some View {
      LabeledContent {
        Text(found ? .Development.photoRead : .Development.photoMissing)
      } label: {
        Text(label)
      }
    }
  }

  /// The presence of each fact in one picked photo.
  struct PickedPhotoFacts: Identifiable {
    let id: Int
    let hasDate: Bool
    let hasOffset: Bool
    let hasPlace: Bool
    let hasID: Bool

    /// - Parameters:
    ///   - id: The position in the selection.
    ///   - data: The original bytes, or nil when they could not be loaded.
    ///   - hasID: Whether the picker gave the photo's library identifier.
    init(id: Int, data: Data?, hasID: Bool) {
      let source = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
      let properties = source.flatMap {
        CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any]
      }
      let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
      let gps = properties?[kCGImagePropertyGPSDictionary] as? [CFString: Any]
      self.id = id
      hasDate = exif?[kCGImagePropertyExifDateTimeOriginal] != nil
      hasOffset = exif?[kCGImagePropertyExifOffsetTimeOriginal] != nil
      hasPlace = gps?[kCGImagePropertyGPSLatitude] != nil
      self.hasID = hasID
    }
  }
#endif
