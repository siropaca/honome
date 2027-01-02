import HONOMEDesign
import HONOMEStore
import SwiftUI
import UIKit

enum DishCardProblem {
  case discard, discardFailed, failed, gone, tooLong, busy, draftUnreadable
}

enum DishCardSave {
  case saved, failed, gone, tooLong, busy
}

@MainActor
final class DishCardHandle {
  weak var controller: DishCardController?
}

struct DishCardRequest: Identifiable {
  let id = UUID()
  var photo: RecordMealPrint?
  var mealMemo: MealMemoCardContent?
  let initial: DishCardDraft
  var original: DishCardDraft?
  var scrollToEnd = false
  var problem: DishCardProblem?
  var staticFixture = false
  var freezesMotion = false
  var itemGone = false
  var handle: DishCardHandle?
  var photoChosen: (UUID?) -> Void = { _ in }
  /// Opens the choice of a photo, for a dish recorded without one. Nil where none can be given.
  var choosePhoto: (() -> Void)?
  /// `photo` was chosen on this card. It is the dish's from ✓, and until then can be another.
  var photoPicked = false
  /// The photo chosen is not here. The card stays as it was before, and can try again.
  var photoChoiceWait: DishCardPhotoChoice.Wait?
  var readPhotoAgain: () -> Void = {}
  /// Over the top of the card, as when the photo chosen is a dish already.
  var notice: AppNotice?
  var dismissNotice: () -> Void = {}
  var shown: () -> Void = {}
  var draftChanged: @MainActor (DishCardDraft) async -> Void = { _ in }
  var park: ((DishCardDraft) async -> Bool)?
  let save: (DishCardDraft, Int64) async -> DishCardSave
  let discard: () async throws -> Void
  let closed: (UUID, _ keepsDraft: Bool) -> Void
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

  /// Carries the presentation environment into each hosted SwiftUI surface.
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

  /// Creates a presenter attached to the requesting window.
  func makeUIViewController(context: Context) -> Presenter { Presenter() }

  /// Supplies the latest card request and presentation environment.
  func updateUIViewController(_ presenter: Presenter, context: Context) {
    presenter.update(
      request,
      environment: DishCardEnvironment(
        scenePhase: scenePhase, accountWindow: accountWindow, grain: grain, reduced: reduced,
        textSize: textSize, horizontal: horizontal, vertical: vertical, colorScheme: colorScheme))
  }

  /// Lets the presented card close when its SwiftUI host is removed.
  static func dismantleUIViewController(_ presenter: Presenter, coordinator: ()) {
    presenter.closeCard()
  }

  final class Presenter: UIViewController {
    private var pending: [DishCardRequest] = []
    private var environment: DishCardEnvironment?
    private weak var card: DishCardController?
    private var retry: Task<Void, Never>?
    private var lastDismissed: UUID?

    /// Installs a non-interactive anchor for UIKit presentation.
    override func loadView() {
      view = UIView()
      view.isUserInteractionEnabled = false
    }

    /// Retries a queued presentation once the window is visible.
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      show()
    }

    /// Updates the visible card or queues a request under its original identity.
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

    /// Clears queued requests and lets the current card handle its own close.
    func closeCard() {
      pending.removeAll()
      retry?.cancel()
      retry = nil
      card?.closeFromOutside()
    }

    /// Releases the completed presentation and advances the queue.
    private func didDismiss(_ id: UUID) {
      lastDismissed = id
      card = nil
      show()
    }

    /// Presents only after the current window's UIKit transition has settled.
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
