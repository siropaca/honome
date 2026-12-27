import SwiftUI
import UIKit

struct DishCardPlace: Equatable {
  let label: String
  var muted = false
  var selection: String?
}

struct DishCardDraft: Equatable {
  var name = ""
  var memo = ""
  var feeling: DishFeeling?
  var place: DishCardPlace?

  var words: String { [name, memo].filter { !$0.isEmpty }.joined(separator: "\n") }
}

enum DishCardProblem {
  case discard, failed, gone, tooLong
}

enum DishCardSave {
  case saved, failed, gone, tooLong
}

struct DishCardRequest: Identifiable {
  enum Field { case name, memo }

  let id: UUID
  let photo: RecordMealPrint
  let when: String
  let initial: DishCardDraft
  let observedPlace: DishCardPlace
  var original: DishCardDraft?
  var focus: Field?
  var scrollToEnd = false
  var problem: DishCardProblem?
  var staticFixture = false
  var freezesCaret = false
  var startsAtPlace = false
  var shown: () -> Void = {}
  var placePicker:
    ((DishCardPlace, @escaping (DishCardPlace) -> Void, @escaping () -> Void) -> AnyView)?
  var draftChanged: (DishCardDraft) -> Void = { _ in }
  let save: (DishCardDraft) async -> DishCardSave
  let discard: () async -> Void
  let closed: () -> Void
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

  final class Presenter: UIViewController {
    private var request: DishCardRequest?
    private var environment: DishCardEnvironment?
    private weak var card: DishCardController?

    override func loadView() {
      view = UIView()
      view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      show()
    }

    func update(_ request: DishCardRequest?, environment: DishCardEnvironment) {
      self.request = request
      self.environment = environment
      if let request, card?.request.id == request.id {
        card?.update(request, environment: environment)
      }
      Task { @MainActor [weak self] in self?.show() }
    }

    private func show() {
      guard let request, let environment, card == nil,
        let window = viewIfLoaded?.window,
        let root = environment.accountWindow?.window?.rootViewController
          ?? window.rootViewController
      else { return }
      var presenter = root
      while let next = presenter.presentedViewController { presenter = next }
      guard !presenter.isBeingDismissed, !presenter.isBeingPresented else { return }
      let card = DishCardController(request: request, environment: environment)
      self.card = card
      card.modalPresentationStyle = .overFullScreen
      card.modalPresentationCapturesStatusBarAppearance = true
      presenter.present(card, animated: false)
    }
  }
}
