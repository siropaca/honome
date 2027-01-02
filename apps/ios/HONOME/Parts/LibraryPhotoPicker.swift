import HONOMEStore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct LibraryPhotoPicker: UIViewControllerRepresentable {
  enum Request {
    case selection(preselectedLibraryIDs: [String])
    case retry
    case attach
  }

  let request: Request
  let onResults: @MainActor ([PickedPhotoSelection.Result]) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(onResults: onResults) }

  func makeUIViewController(context: Context) -> PHPickerViewController {
    var configuration = PHPickerConfiguration(photoLibrary: .shared())
    configuration.filter = .images
    configuration.preferredAssetRepresentationMode = .current
    switch request {
    case .selection(let preselectedLibraryIDs):
      configuration.selectionLimit = 0
      configuration.selection = .ordered
      configuration.preselectedAssetIdentifiers = preselectedLibraryIDs
    case .retry, .attach:
      configuration.selectionLimit = 1
    }
    let controller = PHPickerViewController(configuration: configuration)
    controller.delegate = context.coordinator
    return controller
  }

  func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

  final class Coordinator: NSObject, PHPickerViewControllerDelegate {
    private let onResults: @MainActor ([PickedPhotoSelection.Result]) -> Void

    init(onResults: @escaping @MainActor ([PickedPhotoSelection.Result]) -> Void) {
      self.onResults = onResults
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
      onResults(
        results.map { result in
          let provider = result.itemProvider
          let source =
            provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
            ? PickedPhotoSource(provider) : nil
          return .init(libraryID: result.assetIdentifier, source: source)
        })
    }
  }
}
