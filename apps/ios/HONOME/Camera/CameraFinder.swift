import CoreImage
import HONOMECamera
import HONOMEDesign
import MetalKit
import SwiftUI

/// Displays one source with a live or frozen camera frame and a shaded extension outside it.
struct CameraFinder: UIViewRepresentable {
  let layout: CameraLayout
  let model: CameraModel
  let still: CIImage?
  var matchesMockCrop = false

  /// Connects the Metal surface to the rotation coordinator.
  func makeUIView(context: Context) -> CameraMetalView {
    let view = CameraMetalView(matchesMockCrop: matchesMockCrop)
    model.attachLayer(view.layer)
    return view
  }

  /// Tracks layout, session frames and the displayed source independently.
  func updateUIView(_ view: CameraMetalView, context: Context) {
    view.layout = layout
    view.model = model
    view.still = still
    view.matchesMockCrop = matchesMockCrop
    model.updatePreviewSize(view.drawableSize)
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
  var matchesMockCrop = false
  var still: CIImage?
  private let renderer: CIContext?
  private let commands: (any MTLCommandQueue)?
  private let space = CGColorSpace(name: CGColorSpace.sRGB)
  private let ground = UIColor(resource: .cameraShade)

  /// Uses a single Core Image context and command queue for the surface's lifetime.
  init(matchesMockCrop: Bool) {
    let gpu = MTLCreateSystemDefaultDevice()
    var options: [CIContextOption: Any] = [.cacheIntermediates: false]
    if matchesMockCrop, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) {
      // The web shade blends in display sRGB. Keep the camera’s working color space separate.
      options[.workingColorSpace] = sRGB
    }
    renderer = gpu.map { CIContext(mtlDevice: $0, options: options) }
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

  /// Invalidates paused previews after a fold or orientation transition changes pixel dimensions.
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
    model?.updatePreviewSize(size)
    if isPaused { setNeedsDisplay() }
  }

  /// Draws the latest frame without queuing old frames or decoding another original.
  func draw(in view: MTKView) {
    guard let layout, let model, let renderer, let commands,
      let space, let drawable = currentDrawable, let command = commands.makeCommandBuffer(),
      bounds.width > 0, bounds.height > 0
    else { return }
    let size = CGSize(width: drawable.texture.width, height: drawable.texture.height)
    let canvas = CGRect(origin: .zero, size: size)
    let paper = UIColor(resource: .paper).resolvedColor(with: traitCollection)
    let surface = UIColor(resource: .surface).resolvedColor(with: traitCollection)
    let inner = layout.posture == .innerUpright || layout.posture == .innerSideways
    let base = CIImage(color: CIColor(color: inner ? paper : surface)).cropped(to: canvas)
    let image = still ?? model.frames?.latest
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
      let angle =
        !matchesMockCrop && model.sourceIsFixed && sourcePosture == .innerUpright
        ? 90 : model.imageAngle
      let source = image.transformed(by: CGAffineTransform(rotationAngle: -angle * .pi / 180))
      let fill =
        layout.posture == .outer
        && sourcePosture == .outer
        && (!model.frozen || abs(source.extent.width / source.extent.height - 0.75) < 0.01)
      let mockCoversCanvas = matchesMockCrop && !inner
      let placement = CameraLayout.imageRect(
        size: source.extent.size, in: mockCoversCanvas ? canvas : rect,
        fill: matchesMockCrop || fill)
      let scale = placement.width / source.extent.width
      let positioned =
        source
        .transformed(
          by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY)
        )
        .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        .transformed(by: CGAffineTransform(translationX: placement.minX, y: placement.minY))
      if layout.posture == .phone {
        let extensionImage =
          mockCoversCanvas
          ? positioned.cropped(to: canvas)
          : softenedEdges(of: positioned, canvas: canvas, scale: sy)
        let darkness = CIColor(color: ground.withAlphaComponent(Tokens.Opacity.finderShade))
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

  /// Reflects a strip of the image above and below the frame before applying the dark wash.
  private func softenedEdges(of image: CIImage, canvas: CGRect, scale: CGFloat) -> CIImage {
    let extent = image.extent
    let above = image.transformed(
      by: CGAffineTransform(
        a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * extent.maxY))
    let below = image.transformed(
      by: CGAffineTransform(
        a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * extent.minY))
    let mirrored = above.composited(over: below).composited(over: image)
    let smaller = CGAffineTransform(scaleX: 0.25, y: 0.25)
    let blurWidth = 22 * scale
    let blurred = mirrored.transformed(by: smaller)
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurWidth * 0.25])
      .transformed(by: smaller.inverted())
    let aboveMask = edgeBlend(from: extent.maxY, to: extent.maxY + blurWidth)
    let belowMask = edgeBlend(from: extent.minY, to: extent.minY - blurWidth)
    let mask = aboveMask.applyingFilter(
      "CIMaximumCompositing",
      parameters: [
        kCIInputBackgroundImageKey: belowMask
      ]
    ).cropped(to: canvas)
    return blurred.applyingFilter(
      "CIBlendWithMask",
      parameters: [
        kCIInputBackgroundImageKey: mirrored, kCIInputMaskImageKey: mask,
      ]
    ).cropped(to: canvas)
  }

  /// Starts the wash from matching pixels at the frame and reaches full blur in the extension.
  private func edgeBlend(from edge: CGFloat, to blurred: CGFloat) -> CIImage {
    CIFilter(
      name: "CISmoothLinearGradient",
      parameters: [
        "inputPoint0": CIVector(x: 0, y: edge), "inputPoint1": CIVector(x: 0, y: blurred),
        "inputColor0": CIColor.black, "inputColor1": CIColor.white,
      ])?.outputImage ?? CIImage(color: .white)
  }

}
