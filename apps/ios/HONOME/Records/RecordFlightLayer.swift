import HONOMEDesign
import SwiftUI

/// The print flies above the tabs while the native accessory remains tappable.
struct RecordFlightLayer: View {
  let flow: RecordFlow

  var body: some View {
    GeometryReader { geometry in
      let origin = geometry.frame(in: .global).origin
      ForEach(flow.flightImages.values.sorted { $0.id.uuidString < $1.id.uuidString }) { flight in
        FlyingRecordPrint(
          flight: flight, liveTarget: flow.band.printFrame, screenOrigin: origin)
      }
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
  }
}

private struct FlyingRecordPrint: View {
  let flight: RecordFlow.FlightImage
  let liveTarget: CGRect
  let screenOrigin: CGPoint
  @State private var arrived = false

  private var remaining: TimeInterval {
    max(0, flight.deadline - ProcessInfo.processInfo.systemUptime)
  }

  var body: some View {
    let frame = arrived ? (liveTarget.isEmpty ? flight.to : liveTarget) : flight.from
    movingContent(in: frame)
      .frame(width: frame.width, height: frame.height)
      .clipShape(.rect(cornerRadius: arrived ? Tokens.Radius.radiusPhoto : 0))
      .position(x: frame.midX - screenOrigin.x, y: frame.midY - screenOrigin.y)
      .animation(.easeOut(duration: remaining), value: liveTarget)
      .task {
        await Task.yield()
        withAnimation(.easeOut(duration: remaining)) { arrived = true }
      }
  }

  @ViewBuilder private func movingContent(in frame: CGRect) -> some View {
    switch flight.content {
    case .photo(let image):
      Image(decorative: image, scale: 1).resizable().scaledToFill()
    case .slip(let name):
      let width = flight.from.width
      DishSlip(name: name, width: width)
        .scaleEffect(frame.width / width)
    }
  }
}
