import CoreImage
import HONOMECamera
import MetalKit
import SwiftUI

/// Displays one source with a live or frozen camera frame and a shaded extension outside it.
struct CameraFinder: UIViewRepresentable {
  let layout: CameraLayout
  let model: CameraModel

  /// Connects the Metal surface to the rotation coordinator.
  func makeUIView(context: Context) -> CameraMetalView {
    let view = CameraMetalView()
    model.attachLayer(view.layer)
    return view
  }

  /// Tracks layout, session frames and the displayed source independently.
  func updateUIView(_ view: CameraMetalView, context: Context) {
    view.layout = layout
    view.model = model
    let moving = model.phase == .loading || (model.phase == .ready && !model.sourceIsFixed)
    view.enableSetNeedsDisplay = !moving
    view.isPaused = !moving
    if !moving { view.setNeedsDisplay() }
  }
}

/// Draws the native image at the recording scale, then extends its edge pixels in the shade.
@MainActor
final class CameraMetalView: MTKView, MTKViewDelegate {
  var layout: CameraLayout?
  weak var model: CameraModel?
  private let renderer: CIContext?
  private let commands: (any MTLCommandQueue)?
  private let space = CGColorSpace(name: CGColorSpace.sRGB)
  private let ground = UIColor(resource: .cameraShade)

  /// Uses a single Core Image context and command queue for the surface's lifetime.
  init() {
    let gpu = MTLCreateSystemDefaultDevice()
    renderer = gpu.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
    commands = gpu?.makeCommandQueue()
    super.init(frame: .zero, device: gpu)
    framebufferOnly = false
    preferredFramesPerSecond = 30
    isOpaque = true
    autoResizeDrawable = true
    delegate = self
  }

  /// This view is created in code.
  required init(coder: NSCoder) { fatalError("CameraMetalView is created in code") }

  /// The draw call reads the drawable size after each display transition.
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

  /// Draws the latest frame without queuing old frames or decoding another original.
  func draw(in view: MTKView) {
    guard let layout, let model, let renderer, let commands,
      let space, let drawable = currentDrawable, let command = commands.makeCommandBuffer(),
      bounds.width > 0, bounds.height > 0
    else { return }
    let size = CGSize(width: drawable.texture.width, height: drawable.texture.height)
    let canvas = CGRect(origin: .zero, size: size)
    let base = CIImage(color: CIColor(color: ground)).cropped(to: canvas)
    let image = model.still ?? model.frames?.latest
    let visible = [.loading, .ready, .taking, .protecting, .protectionFailed, .finished].contains(
      model.phase)
    var composed = base
    if visible, let image {
      let sx = size.width / bounds.width
      let sy = size.height / bounds.height
      let rect = CGRect(
        x: layout.frame.minX * sx, y: size.height - layout.frame.maxY * sy,
        width: layout.frame.width * sx, height: layout.frame.height * sy)
      let sourcePosture = model.shotPosture ?? layout.posture
      let angle = model.sourceIsFixed && sourcePosture == .innerUpright ? 90 : model.imageAngle
      let source = image.transformed(by: CGAffineTransform(rotationAngle: -angle * .pi / 180))
      let fill =
        layout.posture == .outer
        && sourcePosture == .outer
        && (!model.frozen || abs(source.extent.width / source.extent.height - 0.75) < 0.01)
      let placement = CameraLayout.imageRect(size: source.extent.size, in: rect, fill: fill)
      let scale = placement.width / source.extent.width
      let positioned =
        source
        .transformed(
          by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY)
        )
        .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        .transformed(by: CGAffineTransform(translationX: placement.minX, y: placement.minY))
      if layout.posture == .phone {
        let smaller = CGAffineTransform(scaleX: 0.25, y: 0.25)
        let extensionImage = positioned.clampedToExtent().transformed(by: smaller)
          .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 6])
          .transformed(by: smaller.inverted()).cropped(to: canvas)
        let darkness = CIColor(color: ground.withAlphaComponent(0.86))
        composed = CIImage(color: darkness).cropped(to: canvas).composited(over: extensionImage)
      }
      composed = positioned.cropped(to: rect.intersection(placement)).composited(over: composed)
    }
    renderer.render(
      composed, to: drawable.texture, commandBuffer: command, bounds: canvas, colorSpace: space)
    command.present(drawable)
    command.commit()
    if visible && image != nil { model.didDrawFrame() }
  }
}
