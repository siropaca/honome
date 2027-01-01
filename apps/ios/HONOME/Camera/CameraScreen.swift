import AVKit
import HONOMECamera
import HONOMEDesign
import SwiftUI

/// The live camera surface. The caller supplies the meal and place controls and owns the record flow.
struct CameraScreen<Meal: View, Place: View>: View {
  let model: CameraModel
  var close: (() -> Void)? = nil
  var preview: ((CameraLayout, CGPoint?) -> AnyView)? = nil
  var extra: ((CameraLayout) -> AnyView)? = nil
  var frameChanged: ((CGRect) -> Void)? = nil
  var retakeGesture: (() -> Void)? = nil
  var showsPreviewClose = false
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
        let closeCenter = RailPlace.center(
          in: size, preferred: layout.closeCenter, occlusions: regions.occlusions)
        // The outer layout already ends the right control at the reserved region's edge.
        // Additional clearance would push it below the top row and off the meal switch's axis.
        let flashClearance = layout.posture == .outer ? 0 : Tokens.FloatingControl.occlusionGap
        let flashCenter = RailPlace.center(
          in: size, preferred: layout.flashCenter, occlusions: regions.occlusions,
          clearance: flashClearance)
        ZStack {
          CameraFinder(
            layout: layout, model: model, still: model.still, matchesMockCrop: staticFixture
          )
          .offset(y: pull)
          .gesture(pinch)
          .simultaneousGesture(pullGesture)
          .onChange(of: layout.frame, initial: true) { _, frame in
            let screen = bounds.frame(in: .global)
            frameChanged?(frame.offsetBy(dx: screen.minX, dy: screen.minY))
          }
          if model.phase != .denied && model.phase != .full {
            placeControl(in: layout)
          }
          meal().frame(height: Tokens.Touch.touchLeast).position(layout.mealCenter)
          if let closeCenter, preview == nil || !model.frozen || showsPreviewClose {
            closeButton.position(closeCenter)
          }
          if let flashCenter,
            !model.frozen
              && (model.flashAvailable || model.phase == .denied || model.phase == .full)
          {
            flashButton.position(flashCenter)
          }
          if model.phase == .ready || model.phase == .loading || model.phase == .interrupted
            || model.phase == .denied || model.phase == .full
          {
            shutter.position(layout.shutterCenter)
          }
          if let preview, model.frozen {
            preview(layout, flashCenter)
          } else if model.phase == .finished {
            WideButton(title: Text(.previewRetake), kind: .photo, icon: .undo, fitsTitle: true) {
              model.retake()
            }
            .position(layout.shutterCenter)
            .accessibilityIdentifier("camera.retake")
          }
          message(in: layout)
          extra?(layout)
        }
        .allowsHitTesting(canInteract)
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
        ? layout.placeCenter.y + Tokens.Touch.touchLeast / 2
        : layout.shutterCenter.y - Tokens.CameraShutter.diameter / 2 - 10
      let top = layout.closeCenter.y + Tokens.Touch.touchLeast / 2 + Tokens.Space.space1
      let room = max(0, foot - top)
      place()
        .frame(maxWidth: max(0, layout.placeWidth - Tokens.Space.space6))
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: room, alignment: .bottom)
        .position(x: layout.placeCenter.x, y: foot - room / 2)
    } else {
      place()
        .frame(maxWidth: max(0, layout.placeWidth - 2 * Tokens.Layout.screenMargin))
        .frame(height: Tokens.Touch.touchLeast)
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
    RoundGlassButton(icon: .close, ground: .photo) {
      guard model.phase != .taking, model.phase != .protecting else { return }
      if let close { close() } else { dismiss() }
    }
    .accessibilityIdentifier("camera.close")
    .allowsHitTesting(model.phase != .taking && model.phase != .protecting)
  }

  /// Toggles flash mode for the next capture.
  private var flashButton: some View {
    RoundGlassButton(
      icon: model.flash ? .flash : .flashOff, ground: .photo,
      appearance: model.flash ? .on : .normal
    ) {
      model.toggleFlash()
    }
    .accessibilityIdentifier(model.flash ? "camera.flash.on" : "camera.flash")
  }

  /// Draws the shutter for touch and hardware capture.
  private var shutter: some View {
    Button {
      model.take()
    } label: {
      Circle().frame(
        width: Tokens.CameraShutter.diameter, height: Tokens.CameraShutter.diameter
      ).contentShape(.circle)
    }
    .buttonStyle(CameraShutterStyle())
    .accessibilityIdentifier("camera.shutter")
    .disabled(!model.canShoot)
    .opacity(model.canShoot ? 1 : Tokens.Opacity.disabled)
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
      WideButton(title: Text(.cameraRetry), fitsTitle: true) {
        model.retry()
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
    let top = min(
      layout.frame.maxY, layout.closeCenter.y + Tokens.Touch.touchLeast / 2 + Tokens.Space.space1)
    let width = max(0, layout.frame.width - 4 * Tokens.Layout.screenMargin)
    return VStack(spacing: Tokens.Space.space3) {
      ViewThatFits(in: .vertical) {
        noticeWords(title, note: note)
        ScrollView { noticeWords(title, note: note) }
          .scrollIndicators(.hidden)
      }
      WideButton(title: Text(action), fitsTitle: true, action: perform)
        .accessibilityIdentifier("camera.retry")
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
      Text(title).textStyle(Tokens.Typography.title)
      Text(note).textStyle(Tokens.Typography.subhead).foregroundStyle(.inkSecondary)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// Paints the mock's 3.5 pt ring, pressed disc and outer shadow.
private struct CameraShutterStyle: ButtonStyle {
  /// Keeps the outer ring fixed as the filled shutter disc responds to the press.
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(.clear)
      .background {
        ZStack {
          Circle().strokeBorder(.ink, lineWidth: Tokens.CameraShutter.ring)
          Circle().fill(.ink).padding(Tokens.Space.space2)
            .scaleEffect(configuration.isPressed ? Tokens.CameraShutter.pressedScale : 1)
        }
        .compositingGroup()
        .shadow(  // check-literals: allow Finder-only shutter shadow set by a token
          color: .black.opacity(Tokens.SurfaceShadow.CameraShutter.opacity),
          radius: Tokens.SurfaceShadow.CameraShutter.radius, y: Tokens.SurfaceShadow.CameraShutter.y
        )
      }
  }
}
