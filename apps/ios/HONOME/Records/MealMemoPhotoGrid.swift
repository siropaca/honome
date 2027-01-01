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
    @State private var loaded: (id: String, bitmap: CGImage)?
    @State private var memoryWarnings = 0

    private struct PhotoRequest: Equatable {
      let photo: DaysPhoto
      let warnings: Int
    }

    private var displayed: Image? {
      if let loaded, loaded.id == dish.photo.id {
        return Image(decorative: loaded.bitmap, scale: 1)
      }
      if let fixture = image?(dish.photo, true) { return Image(uiImage: fixture) }
      return nil
    }

    var body: some View {
      PhotoPrint(image: displayed, state: dish.photo.state, name: dish.name)
        .onPhotoMemoryWarning { memoryWarnings += 1 }
        .task(id: PhotoRequest(photo: dish.photo, warnings: memoryWarnings)) {
          let photo = dish.photo
          if let next = await load?(photo, .tray), !Task.isCancelled {
            loaded = (photo.id, next.image)
          }
        }
    }
  }
}
