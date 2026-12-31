import HONOMEDesign
import HONOMEDomain
import HONOMEStore
import Observation
import SwiftUI

extension RecordRemovalFlow {
  func prints(_ shown: Confirmation) -> [RecordRemoveMealSheet.Print] {
    shown.value.items.flatMap { item -> [RecordRemoveMealSheet.Print] in
      if item.photos.isEmpty {
        return [
          .init(
            photo: .init(id: item.id, time: "", photoAbsent: true, name: item.name ?? ""),
            inRoll: false)
        ]
      }
      return item.photos.map { photo in
        .init(
          photo: .init(
            itemID: item.id, photoID: photo.id, band: band, name: item.name ?? "", printID: photo.id
          ),
          inRoll: photo.isInCameraRoll)

      }
    }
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
              canRemove: shown.value.canRemove,
              close: { flow.cancel(shown.id) }, remove: { commit(shown) }
            )
            .id(shown.id)
            .task { await flow.watchConfirmation(shown, online: online) }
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
                Text(shown.value.canRemove ? shown.note : .mealChangedNote)
              }
              .id(shown.id)
              .task { await flow.watchConfirmation(shown, online: online) }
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

/// Holds the review's menu anchor and the exact meal it belongs to.
@MainActor @Observable
final class RecordReviewRemoval {
  fileprivate struct Menu {
    let mealID: UUID
    let place: String
    let anchor: CGRect
  }

  fileprivate var menu: Menu?
  fileprivate var flow: RecordRemovalFlow?
  var presenting: Bool { menu != nil || flow?.presenting == true }

  func showMenu(_ meal: DaysMeal, anchor: CGRect, band: RecordBandModel) {
    guard !presenting, let id = UUID(uuidString: meal.id) else { return }
    flow = RecordRemovalFlow(mealID: id, band: band)
    menu = Menu(mealID: id, place: meal.place, anchor: anchor)
  }

  func removeDish(_ dish: DaysDish, in meal: DaysMeal, band: RecordBandModel) {
    guard !presenting, let mealID = UUID(uuidString: meal.id), let id = UUID(uuidString: dish.id)
    else { return }
    let flow = RecordRemovalFlow(mealID: mealID, band: band)
    self.flow = flow
    Task { await flow.prepare(.item(id)) }
  }

  func clear() {
    menu = nil
    flow = nil
  }

  fileprivate func removeMeal() {
    guard let menu, let flow else { return }
    self.menu = nil
    Task { await flow.prepare(.meal(menu.mealID)) }
  }
}

struct RecordReviewRemovalLayer: View {
  let state: RecordReviewRemoval
  let band: RecordBandModel
  let online: Bool

  var body: some View {
    if let flow = state.flow, flow.band === band {
      GeometryReader { geometry in
        if let menu = state.menu {
          let global = geometry.frame(in: .global)
          let anchor = menu.anchor.offsetBy(dx: -global.minX, dy: -global.minY)
          ZStack(alignment: .topTrailing) {
            Color.clear.contentShape(.rect).onTapGesture { state.clear() }
            RecordRemovalMenu(heading: menu.place, remove: state.removeMeal, wholeMeal: true)
              .frame(width: min(264, geometry.size.width - 2 * Tokens.Layout.screenMargin))
              .padding(.top, max(0, anchor.maxY + 4))
              .padding(.trailing, max(0, geometry.size.width - anchor.maxX))
          }
        }
        Color.clear.allowsHitTesting(false)
          .onChange(of: geometry.size) {
            if state.menu != nil { state.clear() }
          }
      }
      .allowsHitTesting(state.menu != nil)
      .modifier(RecordRemovalLayer(flow: flow, online: online))
    }
  }
}
