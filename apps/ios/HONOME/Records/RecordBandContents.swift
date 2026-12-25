import Foundation
import HONOMEDesign
import HONOMEDomain
import HONOMEStore
import SwiftUI

/// Live data for the native tab accessory, within its fixed height.
struct RecordBandContents: View {
  let model: RecordBandModel
  let records: RecordSnapshot?
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    GeometryReader { geometry in
      HStack(spacing: 10) {
        let message =
          model.notice == .removed || model.notice == .removedInRoll
          || model.notice == .rollFailed
        if let meal = records?.meal, !textSize.isAccessibilitySize, !message {
          prints(meal, width: geometry.size.width)
        }
        VStack(alignment: .leading, spacing: 0) {
          if let notice = model.notice, message {
            RecordStripMessage(
              resource: notice.resource,
              detail: notice == .removedInRoll ? .stripRemovedInRoll : nil)
          } else if model.notice == .kept, let meal = records?.meal {
            RecordStripName(text: Text(.stripKept))
            let whereKept =
              model.keptPlaceChanged || meal.items.count == 1
              ? RecordWords.place(meal.place) : ""
            let count =
              model.keptPlaceChanged && meal.items.count > 1
              ? String(meal.items.count) + String(localized: .mealDishes) : ""
            let unsent = meal.showsUnsent ? String(localized: .mealUnsent) : ""
            let detail = [whereKept, count, unsent].filter { !$0.isEmpty }.joined(separator: " · ")
            if !detail.isEmpty { RecordStripCaption(value: detail) }
          } else if let records, let meal = records.meal {
            let time = RecordWords.detail(meal, in: records)
            RecordStripCaption(
              value: meal.showsUnsent
                ? time + " · " + String(localized: .mealUnsent) : time)
            RecordStripName(
              text: Text(verbatim: RecordWords.place(meal.place)),
              muted: meal.place.joiningSelection == .noPlace || meal.place == .unknown)
          } else {
            RecordStripEmpty(restoring: records == nil)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("record.band")
        .onTapGesture { model.clearNotice() }
      }
      .frame(maxHeight: .infinity)
      .onGeometryChange(for: CGRect.self) { geometry in
        let frame = geometry.frame(in: .global)
        return CGRect(x: frame.minX, y: frame.midY - 16, width: 32, height: 32)
      } action: {
        model.printFrame = $0
      }
    }
  }

  /// Stacks the newest prints first and supplies the leading print's landing rectangle.
  private func prints(_ meal: RecordMealView, width: CGFloat) -> some View {
    let name = RecordWords.place(meal.place)
    let room = width - CGFloat(name.count) * 12
    let count = min(meal.items.count, max(1, min(3, Int((room - 32) / 10) + 1)))
    let visible = meal.items.filter { item in
      guard let photo = item.photoID else { return true }
      return !model.inFlight.contains(photo)
    }
    return ZStack(alignment: .leading) {
      ForEach(Array(visible.prefix(count).enumerated().reversed()), id: \.element.id) {
        index, item in
        RecordPrint(storage: model.storage, item: item)
          .offset(x: CGFloat(index) * 10)
      }
    }
    .frame(width: 32 + CGFloat(max(0, count - 1)) * 10, alignment: .leading)
    .onGeometryChange(for: CGRect.self) { geometry in
      let frame = geometry.frame(in: .global)
      return CGRect(x: frame.minX, y: frame.midY - 16, width: 32, height: 32)
    } action: {
      model.printFrame = $0
    }
    .accessibilityHidden(true)
  }
}

private struct RecordPrint: View {
  let storage: RecordStorage
  let item: RecordItemView
  @State private var pixels: CGImage?

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 5).fill(.surface)
      if let pixels {
        Image(decorative: pixels, scale: 1).resizable().scaledToFill()
          .frame(width: 29, height: 29).clipShape(.rect(cornerRadius: 3.5))
      }
    }
    .frame(width: 32, height: 32)
    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.paper, lineWidth: 1.5) }
    .task(id: item.photoID) {
      guard let photo = item.photoID,
        let url = try? await storage.recordPhotoURL(itemID: item.id, photoID: photo)
      else { return }
      pixels = await RecordImages.thumbnail(url, maxPixels: 256)
    }
  }
}

enum RecordWords {
  /// Formats the meal's first capture time without deriving the membership of the meal.
  static func detail(_ meal: RecordMealView, in snapshot: RecordSnapshot) -> String {
    let title = String(localized: snapshot.band == .current ? .mealNow : .mealEarlier)
    guard let first = meal.items.last, let offset = first.offsetMinutes else { return title }
    let shifted = Date(timeIntervalSince1970: Double(first.atMs) / 1000 + Double(offset * 60))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let parts = calendar.dateComponents([.hour, .minute], from: shifted)
    let clock = "\(parts.hour ?? 0):" + String(format: "%02d", parts.minute ?? 0)
    guard let day = dayOf(atMs: first.atMs, offsetMinutes: offset), day != snapshot.today
    else { return title + " · " + clock }
    let label: String
    if let today = snapshot.today,
      let todayDate = calendar.date(
        from: DateComponents(year: today.y, month: today.m, day: today.d)),
      let prior = calendar.date(byAdding: .day, value: -1, to: todayDate),
      let dayDate = calendar.date(from: DateComponents(year: day.y, month: day.m, day: day.d)),
      prior == dayDate
    {
      label = String(localized: .mealYesterday)
    } else {
      label = "\(day.m)" + String(localized: .mealMonth) + "\(day.d)" + String(localized: .mealDay)
    }
    return title + " · " + label + " " + clock
  }

  /// Formats the captured day and time for a preview restored from disk.
  static func takenAt(_ capture: CaptureContext) -> String {
    var calendar = Calendar(identifier: .gregorian)
    let offset = capture.offsetMinutes ?? 0
    calendar.timeZone = TimeZone(secondsFromGMT: offset * 60) ?? .gmt
    let date = Date(timeIntervalSince1970: Double(capture.atMs) / 1000)
    let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
    let day: String
    if calendar.isDateInToday(date) {
      day = String(localized: .mealToday)
    } else if calendar.isDateInYesterday(date) {
      day = String(localized: .mealYesterday)
    } else {
      day =
        String(parts.month ?? 0) + String(localized: .mealMonth)
        + String(parts.day ?? 0) + String(localized: .mealDay)
    }
    let time = "\(parts.hour ?? 0):" + String(format: "%02d", parts.minute ?? 0)
    return day + " " + time + " " + String(localized: .previewTakenAt)
  }

  /// Converts projected place values to the common labels.
  static func place(_ place: RecordMealPlace) -> String {
    switch place {
    case .locating: String(localized: .placeLocating)
    case .unknown: String(localized: .placeNone)
    case .decided(let decision, let shop):
      switch decision.kind {
      case .home: String(localized: .placeHome)
      case .none: String(localized: .placeNone)
      case .shop: shop?.name ?? String(localized: .placeNone)
      case .region: decision.region?.label ?? String(localized: .placeNone)
      }
    }
  }
}

/// The secondary caption in the fixed-height accessory.
struct RecordStripCaption: View {
  let value: String

  var body: some View {
    Text(verbatim: value)
      .textStyle(Tokens.Typography.caption, placeCap: Tokens.Typography.stripTextCap, leading: 1.22)
      .foregroundStyle(.inkSecondary).lineLimit(1)
  }
}

/// Messages use the same footnote on both lines.
struct RecordStripMessage: View {
  let resource: LocalizedStringResource
  var detail: LocalizedStringResource?

  var body: some View {
    let sentenceEnd = Character(Unicode.Scalar(UInt16(0x3002)) ?? ".")
    let text = String(localized: resource)
    let lines =
      detail.map { text + "\n" + String(localized: $0) }
      ?? (resource == .stripRollFailed
        ? text.split(separator: sentenceEnd).map { String($0) + String(sentenceEnd) }
          .joined(separator: "\n") : text)
    Text(verbatim: lines)
      .textStyle(Tokens.Typography.footnote, placeCap: Tokens.Typography.stripTextCap, leading: 1.3)
      .lineLimit(2)
      .minimumScaleFactor(0.8)
  }
}

/// The empty strip uses the activity indicator only during its initial read.
struct RecordStripEmpty: View {
  let restoring: Bool
  var staticFixture = false

  var body: some View {
    HStack(spacing: 10) {
      if restoring { RecordSpinner(staticFixture: staticFixture) }
      Text(restoring ? .stripRestoring : .stripEmpty)
        .textStyle(
          Tokens.Typography.footnote, placeCap: Tokens.Typography.stripTextCap, leading: 1.3
        )
        .foregroundStyle(.inkSecondary).lineLimit(2)
    }
  }
}
