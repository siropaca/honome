import SwiftUI

/// The print flies above the tabs while the native accessory remains tappable.
struct RecordFlightLayer: View {
  let flow: RecordFlow

  var body: some View {
    GeometryReader { geometry in
      let origin = geometry.frame(in: .global).origin
      ForEach(flow.flightImages.values.sorted { $0.id.uuidString < $1.id.uuidString }) { flight in
        FlyingRecordPrint(flight: flight, screenOrigin: origin)
      }
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

private struct FlyingRecordPrint: View {
  let flight: RecordFlow.FlightImage
  let screenOrigin: CGPoint
  @State private var arrived = false

  var body: some View {
    let frame = arrived ? flight.to : flight.from
    Image(uiImage: UIImage(ciImage: flight.image))
      .resizable().scaledToFill()
      .frame(width: frame.width, height: frame.height)
      .clipShape(.rect(cornerRadius: arrived ? 5 : 0))
      .overlay {
        RoundedRectangle(cornerRadius: 5).strokeBorder(.paper, lineWidth: arrived ? 1.5 : 0)
      }
      .position(x: frame.midX - screenOrigin.x, y: frame.midY - screenOrigin.y)
      .task {
        await Task.yield()
        withAnimation(.easeInOut(duration: 0.5)) { arrived = true }
      }
  }
}
