import HONOMECamera
import HONOMEDesign
import SwiftUI

/// Lays out the name, destination and save action from the values supplied by its flow.
struct RecordWritePage: View {
  let state: RecordWritePageState
  let actions: RecordWritePageActions
  var freezesMotion = false
  var slipFrame: ((CGRect) -> Void)?
  @Environment(\.accountWindow) private var accountWindow
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @State private var regions = CameraRegions()
  @State private var markedName: String?
  @State private var placeHeight: CGFloat = 0
  @State private var nameLabelHeight: CGFloat = 0
  @State private var exampleHeight: CGFloat = 0
  @State private var windowBottom: CGFloat?

  private var focusName: Bool { state.focusName && state.alert == nil && state.picker == nil }
  private var previewName: String? { RecordWritePageState.previewName(markedName ?? state.name) }

  var body: some View {
    GeometryReader { safe in
      GeometryReader { full in
        let size = full.size
        let safeFrame = safe.frame(in: .global)
        let fullFrame = full.frame(in: .global)
        let posture = regions.posture(
          size: size, regular: horizontal == .regular && vertical == .regular)
        let book = posture == .innerSideways
        let rail = book || posture == .outer
        let spread = RecordEditorSpread(size: size, regions: regions, book: book, rail: rail)
        let safeTop = max(0, safeFrame.minY - fullFrame.minY)
        let top = max(safeTop, rail ? RailPlace.pageTop : 0)
        let dockedKeyboard = windowBottom.map { fullFrame.maxY < $0 } ?? focusName
        let bottom =
          dockedKeyboard
          ? Tokens.Space.space2
          : max(Tokens.Layout.bottomEdgeMin, fullFrame.maxY - safeFrame.maxY)
        let paperWidth = spread.rightEdge - spread.rightStart
        let margin = book ? Tokens.Space.space6 : Tokens.Layout.screenMargin
        ZStack(alignment: .topLeading) {
          HStack(alignment: .top, spacing: spread.rightStart - (book ? spread.leftWidth : 0)) {
            if book {
              VStack(spacing: 0) {
                mealControl
                  .padding(.top, top + Tokens.FloatingControl.topInset)
                VStack(alignment: .leading, spacing: Tokens.Space.space5) {
                  placeLine
                  spreadSummary(bindingInset: margin)
                }
                .padding(.top, Tokens.Space.space4)
                .padding(.horizontal, margin)
              }
              .frame(width: spread.leftWidth)
            }

            VStack(spacing: 0) {
              if !book {
                mealControl
                  .frame(maxWidth: .infinity, minHeight: Tokens.Touch.touchLeast)
                  .padding(
                    .horizontal,
                    rail
                      ? 0
                      : max(
                        0, Tokens.Touch.touchLeast + Tokens.FloatingControl.navBarInset - margin)
                  )
                  .padding(.top, top + Tokens.FloatingControl.topInset)
              }
              GeometryReader { content in
                ScrollView {
                  VStack(alignment: .leading, spacing: Tokens.Space.space5) {
                    if !book {
                      placeLine.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) {
                        placeHeight = $0
                      }
                    }
                    let available =
                      content.size.height - (book ? 0 : placeHeight + Tokens.Space.space5)
                    dishEntry(book: book, width: content.size.width, height: available)
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
              }
              .padding(.top, book ? top : Tokens.Space.space4)
              saveFooter
                .padding(.top, Tokens.Space.space1)
                .padding(.bottom, bottom)
            }
            .frame(maxWidth: Tokens.Layout.controlMaxWidth)
            .padding(.horizontal, margin)
            .frame(width: paperWidth)
          }

          if let center = RailPlace.center(
            in: size, placement: rail ? .duo : .page(edge: .trailing, safeTop: safeTop),
            occlusions: regions.occlusions)
          {
            RoundGlassButton(icon: .close, action: actions.close)
              .accessibilityIdentifier("write.close")
              .position(center)
          }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background { CameraRegionReader { regions = $0 }.allowsHitTesting(false) }
      }
      .ignoresSafeArea(.container)
    }
    .background {
      PaperBackground()
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) {
          windowBottom = $0
        }
        .ignoresSafeArea()
    }
    .allowsHitTesting(state.picker == nil)
    .overlay {
      if let picker = state.picker {
        RecordPlacePanel(
          state: picker, freezesCaret: freezesMotion,
          close: actions.closePlace, select: actions.selectPlace,
          openSettings: actions.openLocationSettings, focusChanged: actions.focusShop)
      }
    }
    .task(id: state.alert) {
      if let alert = state.alert { await present(alert) }
    }
  }

  @ViewBuilder private var mealControl: some View {
    switch state.meal {
    case .choose(let join, let joins):
      RecordMealControl(
        title: join?.earlier == true ? .mealEarlier : .mealNow, count: join?.count,
        joins: joins, ground: .page, select: actions.selectNewMeal)
    case .addToCurrent:
      RecordMealControl.fixedTitle(Text(.mealNow), ground: .page)
    case .addToEarlier(let day):
      RecordMealControl.fixedTitle(
        Text(verbatim: day + String(localized: .writeAddTo)), ground: .page)
    }
  }

  private var placeLine: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: Tokens.Space.space4) {
        if state.place.kind == .locating {
          HStack(spacing: Tokens.Layout.iconLabelGap) {
            Spinner(staticFixture: freezesMotion)
            Text(.placeLocating)
              .textStyle(Tokens.Typography.body)
              .foregroundStyle(.inkSecondary)
          }
        } else {
          MealHeading(when: nil, place: state.place.name, muted: state.place.kind.isMuted)
        }
        Spacer(minLength: 0)
        if state.meal.canChangePlace {
          InkTextButton(title: Text(.placeChange), action: actions.changePlace)
            .accessibilityIdentifier("write.place")
        }
      }
      .frame(minHeight: Tokens.Touch.touchLeast)
      if state.meal.canChangePlace, let note = state.placeNote {
        Text(note)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func spreadSummary(bindingInset: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Space.space3) {
      Button {
        actions.focusName(true)
      } label: {
        HStack(spacing: Tokens.Space.space3) {
          slot(width: Tokens.PhotoOverlay.slipSummarySide)
          RecordStripName(
            text: Text(verbatim: previewName ?? String(localized: .dishUnnamed)),
            muted: previewName == nil)
          Spacer(minLength: 0)
        }
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      PaperRule()
    }
    .overlay { SelectionRibbon.rowMarker(bindingInset: bindingInset) }
  }

  private func dishEntry(book: Bool, width: CGFloat, height: CGFloat) -> some View {
    let side = min(Tokens.EmptyPhotoFrame.side, width / 3)
    let layout =
      book
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Space.space4))
      : AnyLayout(HStackLayout(alignment: .top, spacing: Tokens.Space.space4))
    return layout {
      Button {
        actions.focusName(true)
      } label: {
        slot(width: side)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("write.slip")
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        slipFrame?($0)
      }
      nameEntry(maximumHeight: height - (book ? side + Tokens.Space.space4 : 0))
    }
  }

  @ViewBuilder private func slot(width: CGFloat) -> some View {
    if let name = previewName {
      DishSlip(name: name, width: width)
    } else {
      EmptyPhotoFrame(width: width)
    }
  }

  private func nameEntry(maximumHeight: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Space.space1) {
      Text(.writeName)
        .textStyle(Tokens.Typography.footnote)
        .foregroundStyle(.inkSecondary)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { nameLabelHeight = $0 }
      RecordWriteNameInput(
        name: state.name, focused: focusName,
        editable: !state.saving, freezesMotion: freezesMotion,
        maximumHeight: maximumHeight - nameLabelHeight - Tokens.Line.hairline - 2
          * Tokens.Space.space1
          - ((state.focusName || previewName == nil)
            ? exampleHeight + Tokens.Space.space1 : 0),
        change: actions.changeName,
        focusChanged: { focused in
          if state.picker == nil, state.alert == nil, !state.saving { actions.focusName(focused) }
        },
        markedNameChanged: { markedName = $0 }
      )
      .frame(maxWidth: .infinity)
      PaperRule()
      if state.focusName || previewName == nil {
        Text(.writeExample)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { exampleHeight = $0 }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var saveFooter: some View {
    VStack(spacing: Tokens.Space.space2) {
      if previewName == nil {
        Text(.writeNeed)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      WideButton(title: Text(.previewSave), waiting: state.saving, action: actions.save)
        .disabled(previewName == nil)
        .accessibilityIdentifier("write.save")
    }
  }

  /// Uses the window of this draft so a second scene cannot receive its alert.
  private func present(_ alert: RecordWritePageState.Alert) async {
    while !Task.isCancelled {
      if var host = accountWindow?.window?.rootViewController {
        while let next = host.presentedViewController { host = next }
        if !host.isBeingPresented, !host.isBeingDismissed, host.transitionCoordinator == nil,
          !(host is UIAlertController)
        {
          let notice =
            switch alert {
            case .discard:
              KeptWordsAlert.discard(
                title: .writeDiscardAsk, continueTitle: .writeDiscardNo, resume: actions.resume,
                discard: actions.discard)
            case .saveFailed:
              KeptWordsAlert.failed(
                words: state.name, message: .dishFailedNote, retry: actions.retry,
                copyFailed: actions.copyFailed, close: actions.discard)
            case .discardFailed:
              KeptWordsAlert.discardFailed(resume: actions.resume, close: actions.keepDraftAndClose)
            case .tooLong:
              KeptWordsAlert.tooLong(words: state.name, resume: actions.resume)
            }
          host.present(notice, animated: !freezesMotion)
          return
        }
      }
      do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
    }
  }
}
