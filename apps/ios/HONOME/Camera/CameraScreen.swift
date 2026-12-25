import AVKit
import HONOMECamera
import HONOMEDesign
import SwiftUI

/// The live camera surface. The caller supplies the meal and place controls and owns the record flow.
struct CameraScreen<Meal: View, Place: View>: View {
  let model: CameraModel
  var close: (() -> Void)? = nil
  var preview: ((CameraLayout) -> AnyView)? = nil
  var extra: ((CameraLayout) -> AnyView)? = nil
  var frameChanged: ((CGRect) -> Void)? = nil
  var retakeGesture: (() -> Void)? = nil
  var magic: (() -> Void)? = nil
  var canInteract = true
  var staticFixture = false
  var showsFirstShotNote = false
  @ViewBuilder let meal: () -> Meal
  @ViewBuilder let place: () -> Place
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scene
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @State private var regions = CameraRegions()
  @GestureState private var pull: CGFloat = 0
  @AccessibilityFocusState private var photoFocused: Bool
  @State private var pinchStart: CGFloat?

  var body: some View {
    GeometryReader { safe in
      GeometryReader { bounds in
        let size = bounds.size
        let layout = CameraLayout(
          size: size, top: safe.safeAreaInsets.top, bottom: safe.safeAreaInsets.bottom,
          posture: regions.posture(
            size: size, regular: horizontal == .regular && vertical == .regular),
          reserved: regions.occlusions
        )
        ZStack {
          CameraFinder(
            layout: layout, model: model, still: model.still, matchesMockCrop: staticFixture
          )
          .accessibilityLabel(model.frozen ? Text(.previewPhoto) : Text(.cameraFinder))
          .accessibilityAddTraits(.isImage)
          .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.setMagnification(model.magnification.rounded() + 1)
            case .decrement: model.setMagnification(model.magnification.rounded() - 1)
            @unknown default: break
            }
          }
          .accessibilityValue(
            Text(Double(model.magnification).formatted(.number.precision(.fractionLength(1))))
          )
          .offset(y: pull)
          .accessibilitySortPriority(10)
          .accessibilityFocused($photoFocused)
          .gesture(pinch)
          .simultaneousGesture(pullGesture)
          .onChange(of: layout.frame, initial: true) { _, frame in
            let screen = bounds.frame(in: .global)
            frameChanged?(frame.offsetBy(dx: screen.minX, dy: screen.minY))
          }
          if model.phase != .denied && model.phase != .full {
            placeControl(in: layout).accessibilitySortPriority(8)
          }
          meal().frame(height: 44).position(layout.mealCenter).accessibilitySortPriority(9)
          closeButton.position(layout.closeCenter)
          if !model.frozen
            && (model.flashAvailable || model.phase == .denied || model.phase == .full)
          {
            flashButton.position(layout.flashCenter)
          }
          if model.phase == .ready || model.phase == .loading || model.phase == .interrupted
            || model.phase == .denied || model.phase == .full
          {
            shutter.position(layout.shutterCenter)
          }
          if let preview, model.frozen {
            preview(layout)
          } else if model.phase == .finished {
            Button {
              model.retake()
            } label: {
              Label(.previewRetake, systemImage: "arrow.counterclockwise")
                .padding(12).background(.black.opacity(0.65), in: Capsule())
            }
            .position(layout.shutterCenter)
            .accessibilityIdentifier("camera.retake")
          }
          message(in: layout)
          extra?(layout)
        }
        .accessibilityAction(.magicTap) {
          if let magic { magic() } else { model.take() }
        }
        .allowsHitTesting(canInteract)
        .onChange(of: model.frozen, initial: true) { _, frozen in
          if frozen { photoFocused = true }
        }
        .foregroundStyle(.ink)
        .preferredColorScheme(.dark)
        .background {
          CameraRegionReader { observation in
            if observation != regions { regions = observation }
          }
        }
        .statusBarHidden(layout.hidesStatusBar)
        .onChange(of: layout.posture, initial: true) { _, posture in model.updatePosture(posture) }
        .onCameraCaptureEvent(isEnabled: model.canShoot && !model.sourceIsFixed) {
          if $0.phase == .ended { model.take() }
        }
        #if INTERNAL
          .onChange(of: layout.frame, initial: true) { _, _ in model.logLayout(layout, size: size) }
          .onChange(of: model.previewAngle) { _, _ in model.logLayout(layout, size: size) }
        #endif
      }
      .ignoresSafeArea()
    }
    .ignoresSafeArea(.keyboard)
    .onChange(of: scene, initial: true) { _, phase in
      if !staticFixture { model.setActive(phase == .active, keepRunning: phase == .inactive) }
    }
    .onDisappear { model.setActive(false) }
  }

  /// Anchors the invitation by its lower edge so that large text can add a line above it.
  @ViewBuilder
  private func placeControl(in layout: CameraLayout) -> some View {
    if showsFirstShotNote {
      let noteOverPhoto =
        layout.posture == .innerSideways || (layout.posture == .phone && layout.hidesStatusBar)
      let foot =
        noteOverPhoto
        ? layout.placeCenter.y + 22 : layout.shutterCenter.y - 36 - 10
      let top = layout.closeCenter.y + 26
      let room = max(0, foot - top)
      place()
        .frame(maxWidth: max(0, layout.placeWidth - 24))
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: room, alignment: .bottom)
        .position(x: layout.placeCenter.x, y: foot - room / 2)
    } else {
      place()
        .frame(maxWidth: max(0, layout.placeWidth - 2 * Tokens.Layout.screenMargin))
        .frame(height: 44)
        .position(layout.placeCenter)
    }
  }

  /// Moves the frozen finder with the finger and keeps it for a short pull.
  private var pullGesture: some Gesture {
    DragGesture(minimumDistance: 8)
      .updating($pull) { value, offset, _ in
        if model.frozen && retakeGesture != nil && CameraPull.isDownward(value.translation) {
          offset = value.translation.height
        }
      }
      .onEnded { value in
        if model.frozen && CameraPull.completes(value.translation) { retakeGesture?() }
      }
  }

  /// Uses the initial zoom as the base for the whole gesture.
  private var pinch: some Gesture {
    MagnifyGesture()
      .onChanged { value in
        let start = pinchStart ?? model.magnification
        pinchStart = start
        model.setMagnification(start * value.magnification)
      }
      .onEnded { _ in pinchStart = nil }
  }

  /// Closes the camera without sending an additional capture.
  private var closeButton: some View {
    Button {
      if let close { close() } else { dismiss() }
    } label: {
      roundControl(.cameraCloseGlyph)
    }
    .accessibilityLabel(model.frozen && close != nil ? Text(.previewRetake) : Text(.navClose))
    .accessibilitySortPriority(2)
    .accessibilityIdentifier("camera.close")
    .disabled(model.phase == .taking || model.phase == .protecting)
  }

  /// Toggles flash mode, announcing the selection without requiring another localized string.
  private var flashButton: some View {
    Button {
      model.toggleFlash()
    } label: {
      roundControl(model.flash ? .cameraFlashGlyph : .cameraFlashOffGlyph, highlighted: model.flash)
    }
    .accessibilityLabel(Text(.cameraFlash))
    .accessibilityAddTraits(model.flash ? .isSelected : [])
    .accessibilityIdentifier("camera.flash")
  }

  /// Matches the mock's 44 pt glass control, 20 pt template and half-point rim.
  private func roundControl(_ glyph: ImageResource, highlighted: Bool = false) -> some View {
    Image(glyph)
      .renderingMode(.template)
      .resizable()
      .frame(width: 20, height: 20)
      .foregroundStyle(highlighted ? Color.gold : Color.ink)
      .frame(width: 44, height: 44)
      .background(.paper.opacity(0.62), in: Circle())
      .glassEffect(.clear, in: .circle)
      .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
      .contentShape(.circle)
  }

  /// Draws the shutter with a single accessibility and hardware capture action.
  private var shutter: some View {
    Button {
      model.take()
    } label: {
      Circle().frame(width: 72, height: 72).contentShape(.circle)
    }
    .buttonStyle(CameraShutterStyle())
    .accessibilityLabel(Text(.cameraShutter))
    .accessibilityIdentifier("camera.shutter")
    .disabled(!model.canShoot)
    .opacity(model.canShoot ? 1 : 0.3)
  }

  /// Uses the shared camera and protection messages without resizing the finder.
  @ViewBuilder
  private func message(in layout: CameraLayout) -> some View {
    switch model.phase {
    case .denied:
      notice(.cameraDenied, note: .cameraDeniedNote, action: .cameraOpenSettings, layout: layout) {
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
      }
    case .full:
      notice(.cameraFull, note: .cameraFullNote, action: .cameraRetry, layout: layout) {
        model.retry()
      }
    case .protectionFailed:
      if preview == nil {
        notice(
          .previewUnwritten, note: .previewUnwrittenNote, action: .previewRetry, layout: layout
        ) {
          model.retry()
        }
      }
    case .failed:
      Button {
        model.retry()
      } label: {
        Text(.cameraRetry)
      }
      .position(x: layout.frame.midX, y: layout.frame.midY)
    default:
      EmptyView()
    }
  }

  /// Places a message within the frame width.
  private func notice(
    _ title: LocalizedStringResource, note: LocalizedStringResource,
    action: LocalizedStringResource, layout: CameraLayout, perform: @escaping () -> Void
  ) -> some View {
    let top = min(layout.frame.maxY, layout.closeCenter.y + 26)
    let width = max(0, layout.frame.width - 4 * Tokens.Layout.screenMargin)
    return VStack(spacing: Tokens.Space.space3) {
      ViewThatFits(in: .vertical) {
        noticeWords(title, note: note)
        ScrollView { noticeWords(title, note: note) }
          .scrollIndicators(.hidden)
      }
      Button(action: perform) {
        Text(action).textStyle(Tokens.Typography.body).fontWeight(.semibold)
          .foregroundStyle(.paper)
          .padding(.horizontal, Tokens.Space.space6)
          .padding(.vertical, Tokens.Space.space3)
          .frame(minHeight: 52)
          .background(.ink, in: Capsule())
      }
      .accessibilityIdentifier("camera.retry").buttonStyle(.plain)
      .padding(.top, Tokens.Space.space3)
    }
    .multilineTextAlignment(.center)
    .frame(width: width, height: layout.frame.maxY - top)
    .position(x: layout.frame.midX, y: (top + layout.frame.maxY) / 2)
  }

  /// Shares the title and body between the fitted message and its large-type scroll fallback.
  private func noticeWords(_ title: LocalizedStringResource, note: LocalizedStringResource)
    -> some View
  {
    VStack(spacing: Tokens.Space.space3) {
      Text(title).textStyle(Tokens.Typography.title).accessibilityAddTraits(.isHeader)
      Text(note).textStyle(Tokens.Typography.subhead).foregroundStyle(.inkSecondary)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// Paints the mock's 3.5 pt ring, pressed disc and outer shadow.
private struct CameraShutterStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(.clear)
      .background {
        ZStack {
          Circle().strokeBorder(.ink, lineWidth: 3.5)
          Circle().fill(.ink).padding(8).scaleEffect(configuration.isPressed ? 0.86 : 1)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 1)
      }
  }
}
