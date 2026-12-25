#if INTERNAL
  import CoreImage
  import HONOMECamera
  import ImageIO
  import SwiftUI

  /// The development-only camera tests the handoff in memory.
  struct DeveloperCamera: View {
    @State private var model: CameraModel

    /// Selects a stable local source on simulators and the back camera on phones.
    init() {
      #if targetEnvironment(simulator)
        _model = State(initialValue: CameraModel(protector: ProbeSink(), fixed: Self.fixture()))
      #else
        let arguments = ProcessInfo.processInfo.arguments
        _model = State(
          initialValue: CameraModel(
            protector: ProbeSink(), physicalWide: arguments.contains("-s2-camera-physical"),
            balanced: arguments.contains("-s2-camera-balanced")))
      #endif
    }

    var body: some View {
      CameraScreen(model: model) {
        Text(.mealFresh)
          .padding(.horizontal, 14).frame(height: 36)
          .background(.black.opacity(0.7), in: Capsule())
      } place: {
        Label(.placeNone, systemImage: "location")
          .padding(.horizontal, 14).frame(height: 44)
          .background(.black.opacity(0.7), in: Capsule())
      }
    }

    /// Reads the bytes at the integration boundary without writing a user record.
    private struct ProbeSink: CaptureProtecting {
      func protect(_ photo: CapturedPhoto) async throws {
        guard let source = CGImageSourceCreateWithData(photo.bytes as CFData, nil),
          CGImageSourceGetCount(source) == 1
        else { throw CameraSession.Failure.noData }
      }
    }

    #if targetEnvironment(simulator)
      /// Builds a repeatable 3:4 still from the bundled film, with a calibration fallback for CI.
      private static func fixture() -> CapturedPhoto {
        let target = CGSize(width: 720, height: 960)
        let renderer = UIGraphicsImageRenderer(size: target, format: fixtureFormat())
        let data = renderer.jpegData(withCompressionQuality: 0.95) { context in
          if let photo = WelcomeFilmAssets.still(0) {
            photo.draw(
              in: CameraLayout.imageRect(
                size: photo.size, in: CGRect(origin: .zero, size: target), fill: true))
          } else {
            let image = context.cgContext
            let colors: [UIColor] = [
              .systemRed, .systemYellow, .systemGreen, .systemBlue, .systemOrange, .systemPurple,
            ]
            for row in 0..<4 {
              for column in 0..<3 {
                image.setFillColor(colors[(row * 3 + column) % colors.count].cgColor)
                image.fill(CGRect(x: column * 240, y: row * 240, width: 240, height: 240))
              }
            }
          }
        }
        return CapturedPhoto(
          bytes: data, uniqueID: 1, stamp: ShutterStamp(), format: .jpeg,
          dimensions: .init(width: Int(target.width), height: Int(target.height)), rotationAngle: 0)
      }

      /// Produces fixed pixels regardless of the simulator's screen scale.
      private static func fixtureFormat() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return format
      }
    #endif
  }
#endif
