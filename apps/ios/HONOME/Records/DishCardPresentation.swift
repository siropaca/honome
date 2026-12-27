import HONOMEStore
import SwiftUI
import UIKit

struct DishCardPlace: Equatable {
  var label: String
  var muted = false
  var selection: RecordEditPlaceSelection?
}

struct DishCardDraft: Equatable {
  var name = ""
  var memo = ""
  var feeling: DishFeeling?
  var feelingAnsweredAt: Int64?
  var place: DishCardPlace?
  var focus: RecordEditDraftPayload.Focus?

  var words: String { [name, memo].filter { !$0.isEmpty }.joined(separator: "\n") }

  func hasEdits(comparedTo original: Self) -> Bool {
    !sameWords(as: original) || feeling != original.feeling
      || place?.selection != original.place?.selection
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.sameWords(as: rhs) && lhs.feeling == rhs.feeling
      && lhs.feelingAnsweredAt == rhs.feelingAnsweredAt
      && lhs.place == rhs.place && lhs.focus == rhs.focus
  }

  private func sameWords(as other: Self) -> Bool {
    name.utf8.elementsEqual(other.name.utf8) && memo.utf8.elementsEqual(other.memo.utf8)
  }
}

enum DishCardProblem {
  case discard, discardFailed, placeUnavailable, failed, gone, tooLong, busy
}

enum DishCardSave {
  case saved, placeSelectionRequired, failed, gone, tooLong, busy
}

@MainActor
final class DishCardHandle {
  weak var controller: DishCardController?
}

struct DishCardRequest: Identifiable {
  typealias PlacePicker =
    (DishCardPlace, @escaping (DishCardPlace?) -> Void, @escaping () -> Void) -> AnyView
  let id = UUID()
  var photo: RecordMealPrint
  let when: String
  let initial: DishCardDraft
  var observedPlace: DishCardPlace
  var original: DishCardDraft?
  var scrollToEnd = false
  var problem: DishCardProblem?
  var staticFixture = false
  var freezesMotion = false
  var startsAtPlace = false
  var itemGone = false
  var handle: DishCardHandle?
  var shown: () -> Void = {}
  var placePicker: PlacePicker?
  var draftChanged: (DishCardDraft) async -> Void = { _ in }
  var park: ((DishCardDraft) async -> Bool)?
  let save: (DishCardDraft, Int64) async -> DishCardSave
  let discard: () async throws -> Void
  let closed: (UUID) -> Void
}

struct DishCardEnvironment {
  let scenePhase: ScenePhase
  let accountWindow: AccountWindow?
  let grain: Bool
  let reduced: Bool
  let textSize: DynamicTypeSize
  let horizontal: UserInterfaceSizeClass?
  let vertical: UserInterfaceSizeClass?
  let colorScheme: ColorScheme

  func apply<V: View>(_ view: V) -> AnyView {
    AnyView(
      view.environment(\.scenePhase, scenePhase)
        .environment(\.accountWindow, accountWindow)
        .environment(\.showsPaperGrain, grain)
        .environment(\.dynamicTypeSize, textSize)
        .environment(\.colorScheme, colorScheme))
  }
}

/// Presents from the current window so the card can control the status bar.
struct DishCardPresentation: UIViewControllerRepresentable {
  let request: DishCardRequest?
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.accountWindow) private var accountWindow
  @Environment(\.showsPaperGrain) private var grain
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @Environment(\.colorScheme) private var colorScheme

  func makeUIViewController(context: Context) -> Presenter { Presenter() }

  func updateUIViewController(_ presenter: Presenter, context: Context) {
    presenter.update(
      request,
      environment: DishCardEnvironment(
        scenePhase: scenePhase, accountWindow: accountWindow, grain: grain, reduced: reduced,
        textSize: textSize, horizontal: horizontal, vertical: vertical, colorScheme: colorScheme))
  }

  static func dismantleUIViewController(_ presenter: Presenter, coordinator: ()) {
    presenter.closeCard()
  }

  final class Presenter: UIViewController {
    private var pending: [DishCardRequest] = []
    private var environment: DishCardEnvironment?
    private weak var card: DishCardController?
    private var retry: Task<Void, Never>?
    private var lastDismissed: UUID?

    override func loadView() {
      view = UIView()
      view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      show()
    }

    func update(_ request: DishCardRequest?, environment: DishCardEnvironment) {
      guard let request else {
        closeCard()
        return
      }
      guard request.id != lastDismissed else { return }
      self.environment = environment
      if let card, card.request.id == request.id {
        if !card.isClosing { card.update(request, environment: environment) }
      } else {
        if let index = pending.firstIndex(where: { $0.id == request.id }) {
          pending[index] = request
        } else {
          pending.append(request)
        }
        Task { @MainActor [weak self] in self?.show() }
      }
    }

    func closeCard() {
      pending.removeAll()
      retry?.cancel()
      retry = nil
      card?.closeFromOutside()
    }

    private func didDismiss(_ id: UUID) {
      lastDismissed = id
      card = nil
      show()
    }

    private func show() {
      guard let request = pending.first, let environment, card == nil,
        let window = viewIfLoaded?.window,
        let root = environment.accountWindow?.window?.rootViewController
          ?? window.rootViewController
      else { return }
      var presenter = root
      while let next = presenter.presentedViewController { presenter = next }
      guard !presenter.isBeingDismissed, !presenter.isBeingPresented,
        presenter.transitionCoordinator == nil, presenter.viewIfLoaded?.window != nil
      else {
        guard retry == nil else { return }
        retry = Task { @MainActor [weak self] in
          do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
          self?.retry = nil
          self?.show()
        }
        return
      }
      retry?.cancel()
      retry = nil
      pending.removeFirst()
      let card = DishCardController(request: request, environment: environment) { [weak self] id in
        self?.didDismiss(id)
      }
      request.handle?.controller = card
      self.card = card
      card.modalPresentationStyle = .overFullScreen
      card.modalPresentationCapturesStatusBarAppearance = true
      presenter.present(card, animated: false)
    }
  }
}
