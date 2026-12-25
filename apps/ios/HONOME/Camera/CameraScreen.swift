import AVKit
import HONOMECamera
import SwiftUI

/// The live camera surface. The caller supplies the meal and place controls and owns the record flow.
struct CameraScreen<Meal: View, Place: View>: View {
  let model: CameraModel
  @ViewBuilder let meal: () -> Meal
  @ViewBuilder let place: () -> Place
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scene
  @Environment(\.horizontalSizeClass) private var horizontal
  @Environment(\.verticalSizeClass) private var vertical
  @State private var regions = CameraRegions()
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
          CameraFinder(layout: layout, model: model)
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
            .gesture(pinch)
          if model.phase != .denied && model.phase != .full {
            meal().frame(height: 44).position(layout.mealCenter)
            place().frame(maxWidth: max(0, layout.placeWidth - 32)).frame(height: 44)
              .position(layout.placeCenter)
          }
          closeButton.position(layout.closeCenter)
          if model.flashAvailable && !model.frozen {
            flashButton.position(layout.flashCenter)
          }
          if model.phase == .ready || model.phase == .loading || model.phase == .interrupted {
            shutter.position(layout.shutterCenter)
          }
          if model.phase == .finished {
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
      model.setActive(phase == .active, keepRunning: phase == .inactive)
    }
    .onDisappear { model.setActive(false) }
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
      dismiss()
    } label: {
      Image(systemName: "xmark")
        .font(.system(size: 18, weight: .semibold))
        .frame(width: 44, height: 44)
        .background(.black.opacity(0.55), in: Circle())
    }
    .accessibilityLabel(Text(.navClose))
    .accessibilityIdentifier("camera.close")
    .disabled(model.phase == .taking || model.phase == .protecting)
  }

  /// Toggles flash mode, announcing the selection without requiring another localized string.
  private var flashButton: some View {
    Button {
      model.toggleFlash()
    } label: {
      Image(systemName: model.flash ? "bolt" : "bolt.slash")
        .font(.system(size: 18, weight: .semibold))
        .frame(width: 44, height: 44)
        .background(.black.opacity(0.55), in: Circle())
    }
    .accessibilityLabel(Text(.cameraFlash))
    .accessibilityAddTraits(model.flash ? .isSelected : [])
    .accessibilityIdentifier("camera.flash")
  }

  /// Draws the shutter with a single accessibility and hardware capture action.
  private var shutter: some View {
    Button {
      model.take()
    } label: {
      Circle().fill(.ink).padding(8)
        .overlay(Circle().strokeBorder(.ink, lineWidth: 3.5))
        .frame(width: 72, height: 72)
        .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(.cameraShutter))
    .accessibilityIdentifier("camera.shutter")
    .disabled(!model.canShoot)
    .opacity(model.phase == .ready ? 1 : 0.4)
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
      notice(.previewUnwritten, note: .previewUnwrittenNote, action: .previewRetry, layout: layout)
      {
        model.retry()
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
    VStack(spacing: 12) {
      Text(title).font(.headline)
      Text(note).font(.subheadline)
      Button(action: perform) { Text(action) }.buttonStyle(.bordered)
    }
    .padding(16)
    .multilineTextAlignment(.center)
    .frame(maxWidth: min(400, layout.frame.width - 32))
    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
    .position(x: layout.frame.midX, y: layout.frame.midY)
  }
}
