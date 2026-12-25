import HONOMECamera
import HONOMEDesign
import HONOMEStore
import SwiftUI

/// Connects the fixed camera geometry to the values currently drawn from storage.
struct RecordCameraPage: View {
  let flow: RecordFlow
  let model: CameraModel
  @Environment(\.dynamicTypeSize) private var textSize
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
        if model.frozen, let shown = flow.projection?.preview, acceptsPreview {
          flow.save(shown: shown)
        } else if !model.frozen {
          model.take()
        }
      },
      canInteract: !model.frozen || acceptsPreview || model.phase == .protectionFailed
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
    .onChange(of: noticeText != nil) { _, hasNotice in
      if hasNotice, let resource = announcement {
        AccessibilityNotification.Announcement(String(localized: resource)).post()
      }
    }
    .task(id: model.frozen) {
      acceptsPreview = false
      guard model.frozen else { return }
      do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
      acceptsPreview = true
    }
  }

  /// Sends the explicit meal choice while retaining the drawn candidate.
  private var mealSwitch: some View {
    let snapshot = flow.projection
    let shown = snapshot?.preview
    return HStack(spacing: 2) {
      if let join = snapshot?.joinOption {
        let title: LocalizedStringResource = join.earlier ? .mealEarlier : .mealNow
        Button {
          flow.selectMeal(new: false, shown: shown)
        } label: {
          HStack(spacing: 4) {
            Text(title)
            if textSize <= .large {
              Text("\(join.count)\(Text(.mealDishOrder))")
            }
          }
          .padding(.horizontal, 10).frame(height: 30)
          .background(.white.opacity(shown?.action == .add ? 0.18 : 0), in: Capsule())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text("\(join.count)\(Text(.mealDishOrder))"))
        .accessibilityIdentifier("record.meal.join")
        .accessibilityAddTraits(shown?.action == .add ? .isSelected : [])
      }
      Button {
        flow.selectMeal(new: true, shown: shown)
      } label: {
        Text(.mealFresh).padding(.horizontal, 10).frame(height: 30)
          .background(
            .white.opacity(snapshot?.joinOption != nil && shown?.action == .new ? 0.18 : 0),
            in: Capsule())
      }
      .accessibilityIdentifier("record.meal.new")
      .accessibilityAddTraits(shown?.action == .new ? .isSelected : [])
      .disabled(snapshot?.joinOption == nil)
    }
    .buttonStyle(.plain)
    .padding(3)
    .textStyle(Tokens.Typography.caption, placeCap: 1.35)
    .lineLimit(1)
    .recordGlass()
    .disabled(flow.blocked)
  }

  /// Shows only the projected place; suggestions belong in the change panel.
  @ViewBuilder
  private var placeButton: some View {
    if flow.locationIsUndetermined && !model.frozen {
      VStack(spacing: 0) {
        if !flow.hasOpenedBefore {
          Text(.cameraFirst).textStyle(Tokens.Typography.name, placeCap: 1.35)
        }
        Text(.cameraFirstNote).textStyle(Tokens.Typography.caption, placeCap: 1.35)
      }
      .padding(.horizontal, 12).padding(.vertical, 8)
      .multilineTextAlignment(.center).recordGlass()
    } else {
      Button {
        flow.showingPlace = true
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "location").foregroundStyle(.gold)
          Text(verbatim: flow.placeLabel).lineLimit(1)
          Image(systemName: "chevron.down")
        }
        .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .recordGlass()
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text(.placeChange))
      .accessibilityIdentifier("record.place")
      .accessibilityFocused($placeFocused)
      .disabled(flow.blocked || model.phase == .protecting)
    }
  }

  /// Draws the save button and notices without changing the camera's frame.
  @ViewBuilder
  private func actions(_ layout: CameraLayout) -> some View {
    if model.phase == .protectionFailed {
      RecordProtectionFailure(layout: layout, retry: model.retry)
    } else if model.phase == .finished {
      let shown = flow.projection?.preview
      Button {
        if let shown { flow.save(shown: shown) }
      } label: {
        Text(.previewSave)
          .textStyle(Tokens.Typography.body, placeCap: 1.35)
          .foregroundStyle(.paper)
          .frame(maxWidth: .infinity).frame(height: 52)
          .background(.ink, in: Capsule())
      }
      .buttonStyle(.plain)
      .frame(width: layout.recordActionWidth)
      .position(layout.saveCenter)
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
        Image(systemName: "ellipsis").frame(width: 44, height: 44).recordGlass()
      }
      .position(layout.flashCenter)
      .accessibilityLabel(Text(.previewMore))
      .accessibilitySortPriority(1)
      .accessibilityIdentifier("record.more")
      if let notice = noticeText {
        VStack(spacing: 6) {
          notice
          if flow.libraryNotice == .denied {
            Button(.cameraOpenSettings) {
              if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
              }
            }
          } else if flow.libraryNotice == .failed {
            Button(.previewRetry, action: flow.download)
          }
        }
        .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
        .multilineTextAlignment(.center)
        .padding(.vertical, 8).padding(.horizontal, 14).recordGlass()
        .frame(maxWidth: min(layout.frame.width - 32, 460))
        .position(x: layout.frame.midX, y: max(layout.closeCenter.y + 54, layout.frame.minY + 29))
      }
    }
  }

  /// Keeps the location editor above the photo and the rest of the capture UI inert.
  @ViewBuilder
  private func placeOverlay(_ layout: CameraLayout) -> some View {
    if flow.showingPlace {
      RecordPlacePanel(flow: flow, layout: layout)
    }
  }

  /// Provides the separate recovery, storage and camera roll messages.
  private var noticeText: Text? {
    if flow.saveFailed {
      return Text("\(Text(.previewKeepFailed)) \(Text(.previewKeepFailedNote))")
    }
    if let libraryNotice = flow.libraryNotice {
      switch libraryNotice {
      case .downloaded: return Text(.previewDownloaded)
      case .denied: return Text(.previewDownloadDenied)
      case .failed: return Text(.previewDownloadFailed)
      }
    }
    if flow.resumed { return Text(.previewResumed) }
    return nil
  }

  /// Chooses the first line to announce without moving VoiceOver focus.
  private var announcement: LocalizedStringResource? {
    if flow.saveFailed { return .previewKeepFailed }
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
    if (model.phase == .finished && acceptsPreview) || model.phase == .protectionFailed {
      flow.retake()
    }
  }
}

/// Keeps retry in the primary action slot while an unprotected photo is still visible.
struct RecordProtectionFailure: View {
  let layout: CameraLayout
  let retry: () -> Void

  var body: some View {
    let abovePlace = max(layout.frame.minY, layout.placeCenter.y - 22 - 12)
    VStack(alignment: .leading, spacing: Tokens.Space.space2) {
      Text(.previewUnwritten).textStyle(Tokens.Typography.name, placeCap: 1.35)
      Text(.previewUnwrittenNote)
        .textStyle(Tokens.Typography.footnote, placeCap: 1.35)
        .foregroundStyle(.inkSecondary)
    }
    .padding(Tokens.Space.space3)
    .frame(maxWidth: min(layout.frame.width - 32, 480), alignment: .leading)
    .background(.paper.opacity(0.9), in: .rect(cornerRadius: Tokens.Radius.radiusField))
    .frame(height: abovePlace - layout.frame.minY, alignment: .bottom)
    .position(x: layout.frame.midX, y: (abovePlace + layout.frame.minY) / 2)
    Button(action: retry) {
      Text(.previewRetry)
        .textStyle(Tokens.Typography.body, placeCap: 1.35)
        .foregroundStyle(.paper)
        .frame(width: layout.recordActionWidth, height: 52)
        .background(.ink, in: Capsule())
    }
    .buttonStyle(.plain)
    .position(layout.saveCenter)
    .accessibilityIdentifier("camera.retry")
    .accessibilitySortPriority(7)
  }
}

extension CameraLayout {
  /// Keeps the primary action under the photo or on the right rail in book posture.
  var recordActionWidth: CGFloat {
    switch posture {
    case .innerSideways: max(96, (saveCenter.x - frame.maxX) * 2 - 32)
    default: min(frame.width - 32, 480)
    }
  }
}

extension View {
  /// The dark capsule shared by the controls on the photo.
  func recordGlass() -> some View {
    background(.paper.opacity(0.62), in: Capsule())
      .glassEffect(.clear, in: .capsule)
      .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
  }
}
