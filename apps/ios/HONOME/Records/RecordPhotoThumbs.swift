import HONOMEDesign
import HONOMEStore
import SwiftUI

/// The same squares are used over a photo and along the bottom of the viewer.
struct RecordPhotoThumbs: View {
  static let side: CGFloat = 44
  private static let gap: CGFloat = 7
  private static let maximum = 4

  let photos: [RecordMealPrint]
  let selected: UUID?
  var identifierPrefix = "record.photoThumb"
  let select: (Int) -> Void
  var more: ((Int) -> Void)?

  static func width(for count: Int) -> CGFloat {
    let visible = min(count, maximum)
    return CGFloat(visible) * side + CGFloat(max(0, visible - 1)) * gap
  }

  var body: some View {
    let overflow = more != nil && photos.count > Self.maximum
    let shown = overflow ? Self.maximum - 1 : photos.count
    LazyHStack(spacing: Self.gap) {
      ForEach(0..<shown, id: \.self) { index in
        thumb(index, marked: photos[index].id == selected) { select(index) }
          .id(photos[index].id)
      }
      if overflow, let more {
        let current = photos.firstIndex { $0.id == selected } ?? 0
        let index = max(shown, current)
        thumb(index, marked: current >= shown, remaining: photos.count - shown) { more(index) }
      }
    }
    .frame(height: Self.side)
  }

  private func thumb(
    _ index: Int, marked: Bool, remaining: Int? = nil, action: @escaping () -> Void
  ) -> some View {
    var photo = photos[index]
    photo.thumbnail = photo.smallThumbnail ?? photo.thumbnail
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto)
    let identifier =
      remaining != nil
      ? "\(identifierPrefix).more"
      : marked ? "\(identifierPrefix).selected.\(index)" : "\(identifierPrefix).\(index)"
    return Button(action: action) {
      RecordMealImage(print: photo, pixels: 128)
        .frame(width: Self.side, height: Self.side)
        .overlay {
          if let remaining {
            shape.fill(.black.opacity(0.52))
            Text(remaining, format: .number.sign(strategy: .always()))
              .textStyle(Tokens.Typography.subhead, placeCap: 1.2)
              .fontWeight(.semibold)
              .foregroundStyle(.white)
          }
        }
        .clipShape(shape)
        .overlay {
          if marked {
            shape.inset(by: -3).strokeBorder(.black.opacity(0.55), lineWidth: 1.5)
            shape.inset(by: -2).strokeBorder(.white, lineWidth: 2.5)
          } else {
            shape.strokeBorder(.white.opacity(0.65), lineWidth: 1)
          }
        }
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(identifier)
  }
}

extension RecordMealPrint {
  @MainActor static func gallery(for item: RecordItemView, band: RecordBandModel)
    -> [RecordMealPrint]
  {
    guard item.photos.count > 1 else { return [] }
    return item.photos.map { photoPrint(for: $0, in: item, band: band) }
  }

  @MainActor static func photoPrint(
    for photo: RecordItemPhotoView, in item: RecordItemView, band: RecordBandModel
  ) -> RecordMealPrint {
    .init(
      itemID: item.id, photoID: photo.photoID, band: band, name: item.name ?? "",
      originalRevision: photo.originalRevision, printID: photo.photoID,
      hasReadablePhoto: photo.hasReadablePhoto, sourceItemID: photo.itemID)
  }
}
