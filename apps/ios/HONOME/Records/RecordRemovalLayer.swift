import HONOMEDesign
import HONOMEDomain
import HONOMEStore
import Observation
import SwiftUI

extension RecordRemovalFlow {
  /// Builds the photo and text-only previews for the exact removal confirmation.
  func prints(_ shown: Confirmation) -> [RecordRemoveMealSheet.Print] {
    typealias Entry = (time: Int64, itemID: UUID, print: RecordRemoveMealSheet.Print)
    let photos: [Entry] = shown.orderedPhotos.map { item, photo in
      (
        photo.atMs, photo.itemID,
        .init(
          photo: .init(
            itemID: item.id, photoID: photo.id, band: band, name: item.name ?? "",
            printID: photo.id,
            sourceItemID: photo.itemID),
          inRoll: photo.isInCameraRoll, sourceItemID: photo.itemID)
      )
    }
    let withoutLinks: [Entry] = shown.value.items.filter(\.photos.isEmpty).map { item in
      (
        item.atMs, item.id,
        .init(
          photo: .init(
            id: item.id, photoAbsent: item.isWrittenWithoutPhoto,
            photoWait: item.isWrittenWithoutPhoto ? nil : .waiting, name: item.name ?? ""),
          inRoll: false, hasPhotoLink: false)
      )
    }
    guard !withoutLinks.isEmpty else { return photos.map(\.print) }
    return (photos + withoutLinks).sorted {
      ($0.time, $0.itemID.uuidString) < ($1.time, $1.itemID.uuidString)
    }.map(\.print)
  }
}

struct RecordRemovalLayer: ViewModifier {
  let flow: RecordRemovalFlow
  let online: Bool
  var submit: ((RecordRemovalFlow.Confirmation) -> Void)?

  /// Presents the appropriate confirmation or failure for the current removal.
  func body(content: Content) -> some View {
    content
      .overlay {
        if let shown = flow.confirmation {
          switch shown.value.target {
          case .meal:
            RecordRemoveMealSheet(
              prints: flow.prints(shown), itemCount: shown.value.items.count,
              canRemove: shown.value.canRemove, committing: flow.committing,
              close: { flow.cancel(shown.id) },
              remove: { dismiss in flow.commit(shown, online: online, beforeApplying: dismiss) }
            )
            .id(shown.id)
            .task(id: shown.value) { await flow.watchConfirmation(shown, online: online) }
          case .item:
            Color.clear.allowsHitTesting(false)
              .confirmAlert(
                Text(.mealRemoveAsk),
                isPresented: Binding(
                  get: { flow.confirmation?.id == shown.id },
                  set: { if !$0 { flow.cancel(shown.id) } }),
                message: Text(
                  verbatim: shown.value.canRemove
                    ? shown.note : String(localized: .mealChangedNote)),
                cancelID: "record.removeItem.cancel",
                confirmTitle: Text(.mealRemoveYes), confirmID: "record.removeItem.confirm",
                destructive: true, canConfirm: shown.value.canRemove
              ) {
                commit(shown)
              }
              .id(shown.id)
              .task(id: shown.value) { await flow.watchConfirmation(shown, online: online) }
          }
        }
      }
      .noticeAlert(
        Text(flow.problem?.title ?? .mealRemoveFailed),
        isPresented: Binding(
          get: { flow.problem != nil }, set: { if !$0 { flow.cancel() } }),
        presenting: flow.problem.map { (problem: $0, target: flow.target) },
        message: { Text($0.problem.note) },
        dismissID: "record.remove.failure.dismiss",
        retry: { failure in
          failure.target.map { target in
            AlertRetry(id: "record.remove.retry") {
              Task { await flow.prepare(target) }
            }
          }
        })
  }

  /// Commits through the originating meal when it supplied a submit action.
  private func commit(_ shown: RecordRemovalFlow.Confirmation) {
    if let submit { submit(shown) } else { flow.commit(shown, online: online) }
  }
}

/// Keeps a native menu's removal confirmation scoped to the meal it came from.
@MainActor @Observable
final class RecordReviewRemoval {
  fileprivate var flow: RecordRemovalFlow?
  var presenting: Bool { flow?.presenting == true }

  /// Prepares the removal of a meal selected in review.
  func removeMeal(_ meal: DaysMeal, band: RecordBandModel) {
    guard let id = UUID(uuidString: meal.id) else { return }
    prepare(.meal(id), mealID: id, band: band)
  }

  /// Prepares the removal of a dish from its displayed meal.
  func removeDish(_ dish: DaysDish, in meal: DaysMeal, band: RecordBandModel) {
    guard let mealID = UUID(uuidString: meal.id), let id = UUID(uuidString: dish.id)
    else { return }
    prepare(.item(id), mealID: mealID, band: band)
  }

  /// Releases the review window’s removal state.
  func clear() { flow = nil }

  /// Starts a single confirmation and keeps it tied to its originating meal.
  private func prepare(_ target: RecordRemovalTarget, mealID: UUID, band: RecordBandModel) {
    guard !presenting else { return }
    let flow = RecordRemovalFlow(mealID: mealID, band: band)
    self.flow = flow
    Task { await flow.prepare(target) }
  }
}

struct RecordReviewRemovalLayer: View {
  let state: RecordReviewRemoval
  let band: RecordBandModel
  let online: Bool

  var body: some View {
    if let flow = state.flow, flow.band === band {
      Color.clear.allowsHitTesting(false)
        .modifier(RecordRemovalLayer(flow: flow, online: online))
    }
  }
}
