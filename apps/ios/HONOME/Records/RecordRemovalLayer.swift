import HONOMEDesign
import HONOMEDomain
import HONOMEStore
import Observation
import SwiftUI

extension RecordRemovalFlow {
  func prints(_ shown: Confirmation) -> [RecordRemoveMealSheet.Print] {
    let photos: [RecordRemoveMealSheet.Print] = shown.orderedPhotos.map { item, photo in
      .init(
        photo: .init(
          itemID: item.id, photoID: photo.id, band: band, name: item.name ?? "", printID: photo.id,
          sourceItemID: photo.itemID),
        inRoll: photo.isInCameraRoll, sourceItemID: photo.itemID)
    }
    let textOnly: [RecordRemoveMealSheet.Print] = shown.value.items.filter(\.photos.isEmpty).map {
      .init(
        photo: .init(id: $0.id, time: "", photoAbsent: true, name: $0.name ?? ""), inRoll: false)
    }
    return photos + textOnly
  }
}

struct RecordRemovalLayer: ViewModifier {
  let flow: RecordRemovalFlow
  let online: Bool
  var submit: ((RecordRemovalFlow.Confirmation) -> Void)?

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
              .alert(
                .mealRemoveAsk,
                isPresented: Binding(
                  get: { flow.confirmation?.id == shown.id },
                  set: { if !$0 { flow.cancel(shown.id) } })
              ) {
                Button(.mealRemoveNo, role: .cancel) {}
                  .accessibilityIdentifier("record.removeItem.cancel")
                Button(.mealRemoveYes, role: .destructive) { commit(shown) }
                  .accessibilityIdentifier("record.removeItem.confirm")
                  .disabled(!shown.value.canRemove)
              } message: {
                Text(
                  verbatim: shown.value.canRemove
                    ? shown.note : String(localized: .mealChangedNote))
              }
              .id(shown.id)
              .task(id: shown.value) { await flow.watchConfirmation(shown, online: online) }
          }
        }
      }
      .alert(
        flow.problem?.title ?? .mealRemoveFailed,
        isPresented: Binding(
          get: { flow.problem != nil }, set: { if !$0 { flow.cancel() } }),
        presenting: flow.problem
      ) { _ in
        if let target = flow.target {
          Button(.cameraRetry) {
            Task { await flow.prepare(target) }
          }
          .accessibilityIdentifier("record.remove.retry")
        }
        Button(.mealOk, role: .cancel) {}
      } message: { problem in
        Text(problem.note)
      }
  }

  private func commit(_ shown: RecordRemovalFlow.Confirmation) {
    if let submit { submit(shown) } else { flow.commit(shown, online: online) }
  }
}

/// Keeps a native menu's removal confirmation scoped to the meal it came from.
@MainActor @Observable
final class RecordReviewRemoval {
  fileprivate var flow: RecordRemovalFlow?
  var presenting: Bool { flow?.presenting == true }

  func removeMeal(_ meal: DaysMeal, band: RecordBandModel) {
    guard let id = UUID(uuidString: meal.id) else { return }
    prepare(.meal(id), mealID: id, band: band)
  }

  func removeDish(_ dish: DaysDish, in meal: DaysMeal, band: RecordBandModel) {
    guard let mealID = UUID(uuidString: meal.id), let id = UUID(uuidString: dish.id)
    else { return }
    prepare(.item(id), mealID: mealID, band: band)
  }

  func clear() { flow = nil }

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
