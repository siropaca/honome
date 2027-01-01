import HONOMEDesign
import SwiftUI

struct MealMemoCardContent {
  let title: String
  let place: String
  let placeKind: DaysMeal.PlaceKind
  let photos: [DaysDish]
  var image: DaysImage?
  var load: DaysPhotoLoader?
}

struct MealMemoPhotoGrid: View {
  let meal: MealMemoCardContent

  struct Layout {
    let columns: Int
    let rows: Int
    let side: CGFloat
    let gap = Tokens.DaysLayout.memoPhotoGap

    /// Fits up to three rows of square prints within the memo's allotted height.
    init(count: Int, width: CGFloat) {
      rows = count == 0 ? 0 : count <= 3 ? 1 : count <= 10 ? 2 : 3
      columns = rows == 0 ? 0 : (count + rows - 1) / rows
      side = max(
        1,
        min(
          (width - CGFloat(max(0, columns - 1)) * gap) / CGFloat(max(1, columns)),
          (Tokens.DaysLayout.memoPhotos - CGFloat(max(0, rows - 1)) * gap)
            / CGFloat(max(1, rows))))
    }

    var height: CGFloat { side * CGFloat(rows) + gap * CGFloat(max(0, rows - 1)) }
  }

  var body: some View {
    GeometryReader { geometry in
      let grid = Layout(count: meal.photos.count, width: geometry.size.width)
      if grid.columns > 0 {
        LazyVGrid(
          columns: Array(
            repeating: GridItem(.fixed(grid.side), spacing: grid.gap), count: grid.columns),
          spacing: grid.gap
        ) {
          ForEach(meal.photos) { dish in
            Print(dish: dish, image: meal.image, load: meal.load)
              .frame(width: grid.side, height: grid.side)
              .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
          }
        }
        .frame(maxWidth: .infinity)
      }
    }
  }

  private struct Print: View {
    let dish: DaysDish
    let image: DaysImage?
    let load: DaysPhotoLoader?
    @State private var bitmap: CGImage?
    @State private var memoryWarnings = 0

    private struct PhotoRequest: Equatable {
      let photo: DaysPhoto
      let warnings: Int
    }

    var body: some View {
      GeometryReader { geometry in
        let size = geometry.size
        ZStack {
          if let bitmap {
            Image(decorative: bitmap, scale: 1).resizable().scaledToFill()
          } else if let fixture = image?(dish.photo, true) {
            Image(uiImage: fixture).resizable().scaledToFill()
          } else if dish.photo.state == .none {
            Color.surface
            Text(verbatim: dish.name ?? "")
              .textStyle(Tokens.Typography.caption)
              .lineLimit(2)
          } else {
            DaysWaitingPhoto()
          }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
      }
      .onReceive(
        NotificationCenter.default.publisher(
          for: UIApplication.didReceiveMemoryWarningNotification
        )
      ) { _ in memoryWarnings += 1 }
      .task(id: PhotoRequest(photo: dish.photo, warnings: memoryWarnings)) {
        if let next = await load?(dish.photo, .tray), !Task.isCancelled {
          bitmap = next.image
        }
      }
    }
  }
}
