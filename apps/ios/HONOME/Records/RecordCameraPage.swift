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
  @AccessibilityFocusState private var placeFocused: Bool

  var body: some View {
    CameraScreen(
      model: model, close: close,
      preview: { AnyView(actions($0)) },
      extra: { AnyView(placeOverlay($0)) },
      frameChanged: flow.updateOrigin,
      retakeGesture: retake,
      magic: {
        if model.frozen, let shown = flow.shownForSave, acceptsPreview {
          flow.save(shown: shown)
        } else if !model.frozen {
          model.take()
        }
      },
      canInteract: !model.frozen || acceptsPreview,
      showsFirstShotNote: flow.locationIsUndetermined && !model.frozen
    ) {
      mealSwitch
    } place: {
      placeButton
    }
    .onChange(of: model.phase, initial: true) { _, phase in flow.cameraChanged(phase) }
    .onChange(of: flow.showingPlace) { _, open in
      if !open { placeFocused = true }
    }
    .onChange(of: flow.placeLabel) { before, after in
      if before != after, !flow.showingPlace {
        AccessibilityNotification.Announcement(after).post()
      }
    }
    .onChange(of: announcement != nil) { _, hasNotice in
      if hasNotice, let resource = announcement {
        AccessibilityNotification.Announcement(String(localized: resource)).post()
      }
    }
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
      .accessibilityHint(Text(.placeChange))
      .accessibilityIdentifier("record.place")
      .accessibilityFocused($placeFocused)
      .disabled(flow.blocked)
    }
  }

  /// Draws the save button and notices without changing the camera's frame.
  @ViewBuilder
  private func actions(_ layout: CameraLayout) -> some View {
    if model.phase == .protectionFailed {
      RecordProtectionFailure(layout: layout, retry: flow.retryProtection)
    } else if model.phase == .finished || model.phase == .protecting {
      let shown = flow.shownForSave
      Button {
        if let shown { flow.save(shown: shown) }
      } label: {
        RecordPrimaryLabel(title: .previewSave)
      }
      .buttonStyle(.plain)
      .recordPrimaryPosition(in: layout)
      .disabled(shown == nil || flow.blocked || flow.showingPlace)
      .opacity(shown == nil || flow.blocked ? 0.45 : 1)
      .accessibilitySortPriority(7)
      .accessibilityIdentifier("record.save")
      Menu {
        Button(action: flow.download) {
          Label(.previewDownload, systemImage: "square.and.arrow.down")
        }
        .accessibilityIdentifier("record.download")
      } label: {
        RecordMoreGlyph()
      }
      .position(layout.flashCenter)
      .accessibilityLabel(Text(.previewMore))
      .accessibilitySortPriority(1)
      .accessibilityIdentifier("record.more")
      .disabled(flow.draft == nil || flow.blocked)
      if flow.saveFailed {
        RecordTroubleCard(title: .previewKeepFailed, note: .previewKeepFailedNote, layout: layout)
      } else if !flow.changeFailed, let title = announcement {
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

  /// Chooses the first line to announce without moving VoiceOver focus.
  private var announcement: LocalizedStringResource? {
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

  /// Closes a live finder and retakes an exposed photo.
  private func close() {
    if model.frozen { retake() } else { flow.closeFinder() }
  }

  /// Rejects accidental presses just after switching from capture to preview.
  private func retake() {
    if acceptsPreview && (model.phase == .finished || model.phase == .protectionFailed) {
      flow.retake(discardingOnClose: borrowed)
    }
  }
}

/// Keeps retry in the primary action slot while an unprotected photo is still visible.
struct RecordProtectionFailure: View {
  let layout: CameraLayout
  let retry: () -> Void

  var body: some View {
    RecordTroubleCard(title: .previewUnwritten, note: .previewUnwrittenNote, layout: layout)
    Button(action: retry) {
      RecordPrimaryLabel(title: .previewRetry)
    }
    .buttonStyle(.plain)
    .recordPrimaryPosition(in: layout)
    .accessibilityIdentifier("camera.retry")
    .accessibilitySortPriority(7)
  }
}

/// Draws the same filled button for saving or retrying a protected photo.
struct RecordPrimaryLabel: View {
  let title: LocalizedStringResource
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Text(title).textStyle(Tokens.Typography.body).fontWeight(.semibold)
      .foregroundStyle(.paper)
      .frame(maxWidth: .infinity)
      .frame(height: Self.height(at: textSize))
      .background(.ink, in: .rect(cornerRadius: 26))
  }

  /// Fits the scaled line and the mock’s two 12 pt insets above the 52 pt minimum.
  static func height(at size: DynamicTypeSize) -> CGFloat {
    let token = Tokens.Typography.body
    return max(52, token.lineHeight * token.scale(at: size) + 24)
  }
}

/// Places the action by its lower edge while its lettering grows.
private struct RecordPrimaryPosition: ViewModifier {
  let layout: CameraLayout
  @Environment(\.dynamicTypeSize) private var textSize

  func body(content: Content) -> some View {
    let height = RecordPrimaryLabel.height(at: textSize)
    return content.frame(width: layout.recordActionWidth)
      .position(x: layout.saveCenter.x, y: layout.saveCenter.y + (52 - height) / 2)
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
  /// Positions the shared primary action in the finder’s save slot.
  func recordPrimaryPosition(in layout: CameraLayout) -> some View {
    modifier(RecordPrimaryPosition(layout: layout))
  }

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
