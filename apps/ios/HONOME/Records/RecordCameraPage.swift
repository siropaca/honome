import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// Connects the fixed camera geometry to the values currently drawn from storage.
struct RecordCameraPage: View {
  let flow: RecordFlow
  let model: CameraModel
  var borrowed = false
  @State private var acceptsPreview = false

  var body: some View {
    CameraScreen(
      model: model, close: borrowed && model.frozen ? finishPreview : flow.closeFinder,
      preview: { layout, menuCenter in AnyView(actions(layout, menuCenter: menuCenter)) },
      extra: { AnyView(placeOverlay($0)) },
      frameChanged: flow.updateOrigin,
      retakeGesture: retake,
      showsPreviewClose: borrowed,
      canInteract: !model.frozen || acceptsPreview,
      showsFirstShotNote: flow.locationIsUndetermined && !model.frozen
    ) {
      mealSwitch
    } place: {
      placeButton
    }
    .onChange(of: model.phase, initial: true) { _, phase in flow.cameraChanged(phase) }
    .task(id: hasPreview) {
      acceptsPreview = false
      guard hasPreview else { return }
      acceptsPreview = await RecordPreviewPressDelay.wait()
    }
  }

  private var hasPreview: Bool { model.frozen && model.phase != .taking }

  /// Sends the explicit meal choice while retaining the drawn candidate.
  private var mealSwitch: some View {
    let join = flow.displayedProjection?.joinOption
    return RecordMealControl(
      title: join?.earlier == true ? .mealEarlier : .mealNow, count: join?.count,
      joins: flow.displayedProjection?.preview?.action == .add
    ) { new in
      if flow.canChangeMeal { flow.selectMeal(new: new) }
    }
    .allowsHitTesting(flow.canChangeMeal)
  }

  /// Shows only the projected place; suggestions belong in the change panel.
  @ViewBuilder
  private var placeButton: some View {
    if flow.locationIsUndetermined && !model.frozen {
      RecordFirstShot(fresh: !flow.hasOpenedBefore)
    } else {
      Button {
        guard !flow.blocked else { return }
        flow.showingPlace = true
      } label: {
        RecordPlaceLabel(
          name: flow.shownPlace.name, locating: flow.shownPlace.kind == .locating,
          empty: flow.shownPlace.kind == .none)
      }
      .buttonStyle(PressStyle.words)
      .accessibilityIdentifier("record.place")
      .allowsHitTesting(!flow.blocked)
    }
  }

  /// Draws the preview answers and notices without changing the camera's frame.
  @ViewBuilder
  private func actions(_ layout: CameraLayout, menuCenter: CGPoint?) -> some View {
    if model.phase == .protectionFailed {
      RecordProtectionFailure(
        layout: layout, paused: flow.blocked, retake: retake, retry: flow.retryProtection)
    } else if model.phase == .finished || model.phase == .protecting {
      let shown = flow.shownForSave
      RecordShotAnswers(
        layout: layout, canRetake: model.phase == .finished,
        answerDisabled: shown == nil && !flow.blocked,
        paused: flow.blocked || flow.showingPlace, retake: retake
      ) {
        if let shown { flow.save(shown: shown) }
      }
      if let menuCenter {
        Menu {
          MenuRow(title: .previewDownload, icon: .download, id: "record.download") {
            if !flow.blocked { flow.download() }
          }
        } label: {
          RoundGlassFace(icon: .more, ground: .photo)
        }
        .position(menuCenter)
        .accessibilityIdentifier("record.more")
        .disabled(flow.draft == nil && !flow.blocked)
        .allowsHitTesting(!flow.blocked)
      }
      if flow.saveFailed {
        RecordTroubleCard(title: .previewKeepFailed, note: .previewKeepFailedNote, layout: layout)
      } else if !flow.changeFailed, let title = noticeTitle {
        RecordPhotoNotice(
          title: title,
          detail: flow.resumed && flow.libraryNotice == nil
            ? flow.draft.flatMap { RecordWords.takenAt($0.capture.context) } : nil,
          action: flow.libraryNotice == .denied
            ? .cameraOpenSettings
            : flow.libraryNotice == .failed ? .previewRetry : nil
        ) {
          if flow.libraryNotice == .denied {
            if let url = URL(string: UIApplication.openSettingsURLString) {
              UIApplication.shared.open(url)
            }
          } else {
            flow.download()
          }
        }
        .recordNoticePosition(in: layout)
      }
    }
  }

  /// Keeps the location editor above the photo and the rest of the capture UI inert.
  @ViewBuilder
  private func placeOverlay(_ layout: CameraLayout) -> some View {
    if flow.changeFailed, !flow.saveFailed {
      RecordPhotoNotice(title: .previewChangeFailed)
        .recordNoticePosition(in: layout)
    }
    if flow.showingPlace {
      RecordPlacePanel(
        state: cameraPlacePicker, layout: layout, close: { flow.showingPlace = false },
        select: selectCameraPlace, openSettings: CLLocationPermission.openSettings)
    }
  }

  /// Chooses the title of the visible photo notice.
  private var noticeTitle: LocalizedStringResource? {
    if flow.saveFailed { return .previewKeepFailed }
    if flow.changeFailed { return .previewChangeFailed }
    if let libraryNotice = flow.libraryNotice {
      switch libraryNotice {
      case .downloaded: return .previewDownloaded
      case .denied: return .previewDownloadDenied
      case .failed: return .previewDownloadFailed
      }
    }
    return flow.resumed ? .previewResumed : nil
  }

  private var canRetake: Bool {
    !flow.blocked
      && (model.phase == .finished || model.phase == .protectionFailed)
  }

  private var retake: (() -> Void)? {
    guard !borrowed else { return nil }
    return finishPreview
  }

  /// Applies the press delay to the action without changing either button's appearance.
  private func finishPreview() {
    guard acceptsPreview, canRetake else { return }
    flow.retake(discardingOnClose: borrowed)
  }
  private var cameraPlacePicker: RecordPlacePanel.State {
    var state = RecordPlacePanel.State(
      selected: flow.projection?.preview?.place, area: flow.areaOption,
      locating: flow.areaIsLocating, settings: flow.locationIsDenied, catalog: flow.shopCatalog)
    if flow.locationIsDenied {
      state.note = flow.draft == nil ? .placeNotAllowed : .placeNoPosition
    } else if case .unavailable? = flow.locationState {
      state.note = flow.draft == nil ? .placeNotFound : .placeNoPosition
    } else if case .located(_, nil)? = flow.locationState {
      state.note = .placeUnnamed
    }
    if flow.intent.mode != .new, let join = flow.projection?.joinOption,
      let place = flow.projection?.meal?.place
    {
      state.effect = .init(join: join, place: place)
    }
    return state
  }

  private func selectCameraPlace(_ selection: RecordPlacePanel.Selection) {
    switch selection {
    case .place(let place): flow.selectPlace(place)
    case .newShop(let name): flow.selectPlace(.newShop(id: RecordClock.id(), name: name))
    }
  }

}

/// Keeps retry in the primary action slot while an unprotected photo is still visible.
struct RecordProtectionFailure: View {
  let layout: CameraLayout
  var paused = false
  let retake: (() -> Void)?
  let retry: () -> Void

  var body: some View {
    RecordTroubleCard(title: .previewUnwritten, note: .previewUnwrittenNote, layout: layout)
    RecordShotAnswers(
      layout: layout, answerTitle: .previewRetry, answerID: "camera.retry",
      paused: paused, retake: retake, answer: retry)
  }
}

/// Shares the preview answers between the live flow and the screenshot patterns.
struct RecordShotAnswers: View {
  let layout: CameraLayout
  var answerTitle: LocalizedStringResource = .previewSave
  var answerID = "record.save"
  var canRetake = true
  var answerDisabled = false
  /// The same answers stay visible while a save or a place change owns the taps.
  var paused = false
  let retake: (() -> Void)?
  let answer: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  @ViewBuilder
  var body: some View {
    let height = WideButton.singleLineHeight(at: textSize)
    let center = layout.saveCenter.y + (Tokens.Touch.buttonHeight - height) / 2
    let gap = Tokens.Space.scaled(Tokens.Layout.buttonStackGap, at: textSize)
    if let retake, layout.posture != .innerSideways {
      HStack(spacing: gap) {
        retakeButton(retake)
        primaryButton
      }
      .frame(width: layout.recordActionWidth)
      .position(x: layout.saveCenter.x, y: center)
    } else {
      primaryButton
        .frame(width: layout.recordActionWidth)
        .position(x: layout.saveCenter.x, y: center)
      if let retake {
        retakeButton(retake)
          .frame(width: layout.recordActionWidth)
          .position(x: layout.saveCenter.x, y: center + height + gap)
      }
    }
  }

  /// Places the retake action on glass and keeps it inert while a write is in progress.
  private func retakeButton(_ action: @escaping () -> Void) -> some View {
    WideButton(title: Text(.previewRetake), kind: .photo, tight: true, singleLine: true) {
      if canRetake && !paused { action() }
    }
    .allowsHitTesting(canRetake && !paused)
    .accessibilityIdentifier("record.retake")
  }

  private var primaryButton: some View {
    WideButton(title: Text(answerTitle), tight: true, singleLine: true) {
      if !paused { answer() }
    }
    .disabled(answerDisabled)
    .allowsHitTesting(!paused)
    .accessibilityIdentifier(answerID)
  }
}

/// Keeps a storage error just above the place control with separate title and explanation.
struct RecordTroubleCard: View {
  let title: LocalizedStringResource
  let note: LocalizedStringResource
  let layout: CameraLayout
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let top = max(
      layout.frame.minY, layout.closeCenter.y + Tokens.Touch.touchLeast / 2 + Tokens.Space.space1)
    let foot =
      layout.posture == .innerUpright
        || (layout.posture == .phone && layout.placeCenter.y >= layout.frame.maxY)
      ? layout.frame.maxY : layout.placeCenter.y - Tokens.Touch.touchLeast / 2
    let bottom = max(top, foot - Tokens.Space.space3)
    let room = bottom - top
    ViewThatFits(in: .vertical) {
      words.fixedSize(horizontal: false, vertical: true)
      ScrollView { words }.scrollIndicators(.hidden)
    }
    .frame(
      maxWidth: min(
        max(0, layout.frame.width - 2 * Tokens.Space.space3), Tokens.Layout.controlMaxWidth),
      alignment: .leading
    )
    .modifier(GlassPanel(ground: .photoNotice))
    .frame(height: room, alignment: .bottom)
    .position(x: layout.frame.midX, y: bottom - room / 2)
  }

  private var words: some View {
    VStack(alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space1, at: textSize)) {
      Text(title).textStyle(Tokens.Typography.subheadStrong)
      Text(note).textStyle(Tokens.Typography.footnote)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, Tokens.Space.scaled(Tokens.Space.space4, at: textSize))
    .padding(.vertical, Tokens.Space.scaled(Tokens.Space.space3, at: textSize))
  }
}

extension CameraLayout {
  /// Keeps the primary action under the photo or on the right rail in book posture.
  var recordActionWidth: CGFloat {
    switch posture {
    case .innerSideways: max(96, (saveCenter.x - frame.maxX) * 2 - 2 * Tokens.Layout.screenMargin)
    default:
      min(max(0, frame.width - 2 * Tokens.Layout.screenMargin), Tokens.Layout.controlMaxWidth)
    }
  }
}

extension View {
  /// Anchors short notices under the controls, even when a second line grows.
  func recordNoticePosition(in layout: CameraLayout) -> some View {
    let top =
      layout.closeCenter.y + Tokens.Touch.touchLeast / 2 + Tokens.Space.space1
      + Tokens.Layout.screenMargin
    let room = max(0, layout.placeCenter.y - 34 - top)
    return frame(
      maxWidth: min(
        max(0, layout.frame.width - 2 * Tokens.Layout.screenMargin), Tokens.Layout.controlMaxWidth)
    )
    .fixedSize(horizontal: false, vertical: true)
    .frame(height: room, alignment: .top)
    .position(x: layout.frame.midX, y: top + room / 2)
  }

}
