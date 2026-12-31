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
      preview: { AnyView(actions($0)) },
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
      joins: flow.displayedProjection?.preview?.action == .add, select: flow.selectMeal(new:)
    ).disabled(!flow.canChangeMeal)
  }

  /// Shows only the projected place; suggestions belong in the change panel.
  @ViewBuilder
  private var placeButton: some View {
    if flow.locationIsUndetermined && !model.frozen {
      RecordFirstShot(fresh: !flow.hasOpenedBefore)
    } else {
      Button {
        flow.showingPlace = true
      } label: {
        RecordPlaceLabel(
          name: flow.placeLabel,
          locating: flow.placeLabel == String(localized: .placeLocating),
          empty: flow.projection?.preview?.place == nil
            || flow.projection?.preview?.place == .noPlace)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("record.place")
      .disabled(flow.blocked)
    }
  }

  /// Draws the preview answers and notices without changing the camera's frame.
  @ViewBuilder
  private func actions(_ layout: CameraLayout) -> some View {
    if model.phase == .protectionFailed {
      RecordProtectionFailure(
        layout: layout, canRetake: canRetake, retake: retake, retry: flow.retryProtection)
    } else if model.phase == .finished || model.phase == .protecting {
      let shown = flow.shownForSave
      RecordShotAnswers(
        layout: layout, canRetake: canRetake,
        answerDisabled: shown == nil || flow.blocked || flow.showingPlace,
        answerMuted: shown == nil || flow.blocked, retake: retake
      ) {
        if let shown { flow.save(shown: shown) }
      }
      Menu {
        Button(action: flow.download) {
          Label(.previewDownload, systemImage: "square.and.arrow.down")
        }
        .menuSymbolMatchesWords()
        .accessibilityIdentifier("record.download")
      } label: {
        RecordMoreGlyph()
      }
      .position(layout.flashCenter)
      .accessibilityIdentifier("record.more")
      .disabled(flow.draft == nil || flow.blocked)
      if flow.saveFailed {
        RecordTroubleCard(title: .previewKeepFailed, note: .previewKeepFailedNote, layout: layout)
      } else if !flow.changeFailed, let title = noticeTitle {
        RecordPhotoNotice(
          title: title,
          detail: flow.resumed && flow.libraryNotice == nil
            ? flow.draft.map { RecordWords.takenAt($0.capture.context) } : nil,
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
      RecordPlacePanel(flow: flow, layout: layout)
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
}

/// Keeps retry in the primary action slot while an unprotected photo is still visible.
struct RecordProtectionFailure: View {
  let layout: CameraLayout
  var canRetake = true
  let retake: (() -> Void)?
  let retry: () -> Void

  var body: some View {
    RecordTroubleCard(title: .previewUnwritten, note: .previewUnwrittenNote, layout: layout)
    RecordShotAnswers(
      layout: layout, answerTitle: .previewRetry, answerID: "camera.retry",
      canRetake: canRetake, retake: retake, answer: retry)
  }
}

/// Shares the preview answers between the live flow and the screenshot patterns.
struct RecordShotAnswers: View {
  let layout: CameraLayout
  var answerTitle: LocalizedStringResource = .previewSave
  var answerID = "record.save"
  var canRetake = true
  var answerDisabled = false
  var answerMuted = false
  let retake: (() -> Void)?
  let answer: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  @ViewBuilder
  var body: some View {
    let center = layout.saveCenter.y + (Self.minimumHeight - height) / 2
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

  private static let minimumHeight: CGFloat = 52

  /// Fits the scaled line and the mock's two 12 pt insets above the 52 pt minimum.
  private var height: CGFloat {
    let token = Tokens.Typography.body
    return max(Self.minimumHeight, token.lineHeight * token.scale(at: textSize) + 24)
  }

  private func retakeButton(_ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      label(.previewRetake, weight: .medium)
        .recordGlass(radius: Self.minimumHeight / 2)
    }
    .buttonStyle(.plain)
    .disabled(!canRetake)
    .accessibilityIdentifier("record.retake")
  }

  private var primaryButton: some View {
    Button(action: answer) {
      label(answerTitle, weight: .semibold)
        .foregroundStyle(.paper)
        .background(.ink, in: .rect(cornerRadius: Self.minimumHeight / 2))
    }
    .buttonStyle(.plain)
    .disabled(answerDisabled)
    .opacity(answerMuted ? 0.45 : 1)
    .accessibilityIdentifier(answerID)
  }

  /// Both controls share the same tight, single-line label and touch area.
  private func label(_ title: LocalizedStringResource, weight: Font.Weight) -> some View {
    Text(title).textStyle(Tokens.Typography.body).fontWeight(weight)
      .lineLimit(1).minimumScaleFactor(0.75)
      .padding(.horizontal, Tokens.Space.space2)
      .frame(maxWidth: .infinity)
      .frame(height: height)
      .contentShape(.rect)
  }
}

/// Keeps a storage error just above the place control with separate title and explanation.
struct RecordTroubleCard: View {
  let title: LocalizedStringResource
  let note: LocalizedStringResource
  let layout: CameraLayout
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let top = max(layout.frame.minY, layout.closeCenter.y + 26)
    let foot =
      layout.posture == .innerUpright
        || (layout.posture == .phone && layout.placeCenter.y >= layout.frame.maxY)
      ? layout.frame.maxY : layout.placeCenter.y - 22
    let bottom = max(top, foot - Tokens.Space.space3)
    let room = bottom - top
    ViewThatFits(in: .vertical) {
      words.fixedSize(horizontal: false, vertical: true)
      ScrollView { words }.scrollIndicators(.hidden)
    }
    .frame(
      maxWidth: min(max(0, layout.frame.width - 2 * Tokens.Space.space3), 480), alignment: .leading
    )
    .recordGlass(opacity: 0.82)
    .frame(height: room, alignment: .bottom)
    .position(x: layout.frame.midX, y: bottom - room / 2)
  }

  private var words: some View {
    VStack(alignment: .leading, spacing: Tokens.Space.scaled(Tokens.Space.space1, at: textSize)) {
      Text(title).textStyle(Tokens.Typography.subhead).fontWeight(.semibold)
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
    default: min(max(0, frame.width - 2 * Tokens.Layout.screenMargin), 480)
    }
  }
}

extension View {
  /// The dark capsule shared by the controls on the photo.
  func recordGlass(radius: CGFloat = 22, tint: Color = .paper, opacity: Double = 0.62)
    -> some View
  {
    let shape = RoundedRectangle(cornerRadius: radius)
    return background(tint.opacity(opacity), in: shape)
      .glassEffect(.clear, in: shape)
      .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
  }

  /// Anchors short notices under the controls, even when a second line grows.
  func recordNoticePosition(in layout: CameraLayout) -> some View {
    let top = layout.closeCenter.y + 26 + Tokens.Layout.screenMargin
    let room = max(0, layout.placeCenter.y - 34 - top)
    return frame(maxWidth: min(max(0, layout.frame.width - 2 * Tokens.Layout.screenMargin), 480))
      .fixedSize(horizontal: false, vertical: true)
      .frame(height: room, alignment: .top)
      .position(x: layout.frame.midX, y: top + room / 2)
  }
}
