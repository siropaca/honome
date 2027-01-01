import Foundation
import HONOMEDesign
import HONOMEDomain
import HONOMEShell
import HONOMEStore
import SwiftUI

/// Live data for the native tab accessory, within its fixed height.
struct RecordBandContents: View {
  let model: RecordBandModel
  let records: RecordSnapshot?
  var openMeal: ((RecordSnapshot) -> Void)?
  var leading: CGFloat = 0
  var trailing: CGFloat = 0
  var historyLoading = false
  var asks = false
  var canPresentMeal: () -> Bool = { true }
  @Environment(\.recordQuestionAccount) private var account
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var swap: Animation {
    .easeOut(duration: reduced ? RecordMotionView.fade : Tokens.Motion.StripMotion.swapMs / 1000)
  }

  private var wordsTransition: AnyTransition {
    let rise = Tokens.Motion.StripMotion.rise
    return reduced
      ? .opacity
      : .asymmetric(
        insertion: .offset(y: rise).combined(with: .opacity),
        removal: .offset(y: -rise).combined(with: .opacity))
  }

  private var waitingForConnection: Bool {
    account?.syncPresentation?.listDelay != nil
      || (account?.isSessionExpired == true
        && (account?.syncScreen.status?.restoring
          ?? (records == nil || model.receivingInitialRecords)))
  }

  private var meaning: String {
    if waitingForConnection && records?.meal == nil { return "waiting" }
    if showingHistoryLoading { return "receiving" }
    guard let meal = records?.meal else {
      return records == nil || model.receivingInitialRecords ? "receiving" : "empty"
    }
    return
      "\(meal.id)-\(records?.band == .current)-\(model.notice == .kept)-\(RecordWords.place(meal.place).name)-\(unsentLabel(meal) ?? "")-\(asks)"
  }
  @Environment(\.dynamicTypeSize) private var textSize
  private var showingHistoryLoading: Bool {
    historyLoading && records?.meal == nil && model.notice != .kept
  }

  var body: some View {
    GeometryReader { geometry in
      let visible = Set(printedItems(width: geometry.size.width).compactMap(\.photoID))
      let canOpen = !showingHistoryLoading && records?.meal != nil && openMeal != nil
      Button {
        guard let records, canOpen, !model.openingQuestion else { return }
        if asks {
          Task {
            if await model.prepareQuestionOpening(records), canPresentMeal() {
              openMeal?(records)
            }
          }
        } else {
          model.discardMealOpening()
          openMeal?(records)
        }
      } label: {
        hitArea(width: geometry.size.width)
      }
      .buttonStyle(.plain)
      .allowsHitTesting(canOpen)
      .accessibilityIdentifier(canOpen ? "record.meal.open" : "record.band")
      .onChange(of: visible, initial: true) { _, photos in model.visiblePhotos = photos }
      .onDisappear { model.visiblePhotos = [] }
      .onGeometryChange(for: CGRect.self) { geometry in
        let frame = geometry.frame(in: .global)
        let edge = RecordStripPrintBudget.edge
        return CGRect(x: frame.minX + leading, y: frame.midY - edge / 2, width: edge, height: edge)
      } action: {
        model.printFrame = $0
      }
    }
  }

  /// Keeps the visual insets inside the button so all of the accessory is tappable.
  private func hitArea(width: CGFloat) -> some View {
    words(width: width)
      .padding(.leading, leading)
      .padding(.trailing, trailing)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(.rect)
  }

  /// Draws the meal or the current notice in the strip.
  private func words(width: CGFloat) -> some View {
    let items = printedItems(width: width)
    return HStack(spacing: items.isEmpty ? 0 : RecordStripPrintBudget.textGap) {
      prints(items)
      ZStack(alignment: .leading) {
        VStack(alignment: .leading, spacing: 0) {
          if model.notice == .kept, let meal = records?.meal {
            RecordStripName(text: Text(.stripKept))
            let detail = keptDetail(meal)
            if !detail.isEmpty { RecordStripCaption(value: detail) }
          } else if showingHistoryLoading {
            RecordStripEmpty(restoring: true, waitingForConnection: waitingForConnection)
          } else if let records, let meal = records.meal {
            if asks {
              let words = questionCaption(meal, in: records)
              RecordStripQuestionWords(place: words.place, suffix: words.suffix)
            } else {
              RecordStripCaption(value: caption(meal, in: records))
              let place = RecordWords.place(meal.place)
              RecordStripName(text: Text(verbatim: place.name), muted: place.kind.isMuted)
            }
          } else {
            RecordStripEmpty(
              restoring: records == nil || model.receivingInitialRecords,
              waitingForConnection: waitingForConnection)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(meaning)
        .transition(wordsTransition)
      }
      .clipped()
      .animation(swap, value: meaning)
      .accessibilityIdentifier("record.band")
    }
  }

  /// Uses the actual layout budget when telling retention which prints are visible.
  private func printedItems(width: CGFloat) -> [RecordItemView] {
    guard !showingHistoryLoading, let records, let meal = records.meal else { return [] }
    if asks {
      let caption = questionCaption(meal, in: records)
      let photos = meal.items.filter { $0.photoID != nil }
      let count = RecordStripPrintLayout.questionCount(
        photos.count, room: width - leading - trailing,
        place: caption.place, suffix: caption.suffix, textSize: textSize)
      return Array(photos.prefix(count))
    }
    let count = RecordStripPrintLayout.count(
      meal.items.count, width: width, name: RecordWords.place(meal.place).name,
      caption: caption(meal, in: records),
      kept: model.notice == .kept ? keptDetail(meal) : nil, textSize: textSize)
    return Array(meal.items.prefix(count))
  }

  /// Builds the question line while keeping space for its time and sync status.
  private func questionCaption(_ meal: RecordMealView, in snapshot: RecordSnapshot)
    -> (place: String, suffix: String)
  {
    let time = RecordWords.timeDetail(meal, in: snapshot)
    let place = RecordWords.place(meal.place)
    let tail = RecordWords.lineSuffix([
      time, meal.showsUnsent ? String(localized: .mealUnsent) : nil,
    ])
    return (
      RecordWords.questionPlace(name: place.name, kind: place.kind),
      tail
    )
  }

  /// Formats the caption without hiding the unsent label.
  private func caption(_ meal: RecordMealView, in snapshot: RecordSnapshot) -> String {
    RecordWords.stripCaption(
      current: snapshot.band == .current, when: RecordWords.timeDetail(meal, in: snapshot),
      status: unsentLabel(meal))
  }

  /// Builds the optional second line shown after a save.
  private func keptDetail(_ meal: RecordMealView) -> String {
    let place =
      model.keptPlaceChanged || meal.items.count == 1 ? RecordWords.place(meal.place).name : ""
    let count =
      model.keptPlaceChanged && meal.items.count > 1
      ? RecordWords.count(meal.items.count, .mealDishes) : ""
    let unsent = unsentLabel(meal) ?? ""
    return RecordWords.line([place, count, unsent])
  }

  /// Reports the sync status for items still relevant to this window.
  private func unsentLabel(_ meal: RecordMealView) -> String? {
    if let account, let sync = account.syncPresentation {
      guard
        !account.syncScreen.visiblePendingItems(in: meal, online: account.syncDisplayOnline)
          .isEmpty
      else { return nil }
      return String(localized: sync.bandStatus(question: asks))
    }
    return meal.showsUnsent ? String(localized: .mealUnsent) : nil
  }

  /// Stacks the newest prints first and leaves its position empty until the photo lands.
  private func prints(_ items: [RecordItemView]) -> some View {
    RecordStripPrintStack(items: items, id: \.id, motion: reduced ? nil : swap) { item, overlaps in
      RecordPrint(storage: model.storage, cache: model.thumbnails, item: item, overlaps: overlaps)
        .opacity(item.photoID.map { model.inFlight.contains($0) } == true ? 0 : 1)
    }
    .animation(swap, value: items.map(\.id))
  }
}

/// Shares the accessory's ordering, seams and footprint with its offline patterns.
struct RecordStripPrintStack<Item, ID: Hashable, Print: View>: View {
  private struct Entry: Identifiable {
    let id: ID
    let index: Int
    let item: Item
  }

  let items: [Item]
  let id: KeyPath<Item, ID>
  var motion: Animation?
  let draw: (Item, Bool) -> Print

  var body: some View {
    let entries = items.enumerated().map { Entry(id: $1[keyPath: id], index: $0, item: $1) }
    let edge = RecordStripPrintBudget.edge
    let step = RecordStripPrintBudget.step
    ZStack(alignment: .leading) {
      ForEach(entries.reversed()) { entry in
        draw(entry.item, entry.index < items.count - 1)
          .offset(x: CGFloat(entry.index) * step)
          .animation(motion, value: entry.index)
          .transition(.opacity)
      }
    }
    .frame(
      width: items.isEmpty ? 0 : edge + CGFloat(items.count - 1) * step, alignment: .leading
    )
  }
}

enum RecordStripPrintLayout {
  /// Matches the mock’s print budget and preserves the full caption before adding any print.
  static func count(
    _ available: Int, width: CGFloat, name: String, caption: String, kept: String?,
    textSize: DynamicTypeSize
  ) -> Int {
    guard textSize != .accessibility5, available > 0 else { return 0 }
    let nameToken = Tokens.Typography.name
    let captionToken = Tokens.Typography.caption
    let cap = Tokens.Typography.stripTextCap
    let namePoints = nameToken.size * nameToken.scale(at: textSize, placeCap: cap)
    let captionPoints = captionToken.size * captionToken.scale(at: textSize, placeCap: cap)
    let over = kept == nil ? emWidth(caption) * captionPoints : 0
    let words = max(
      emWidth(kept == nil ? name : String(localized: .stripKept)) * namePoints,
      kept.map { emWidth($0) * captionPoints } ?? over)
    let room = width - Tokens.Layout.CapsuleInset.regular - 6 - 10 - 36
    return RecordStripPrintBudget.count(
      available: available, room: room, widestLine: words, protectedCaption: over,
      keepsNewest: false)
  }

  /// Budgets room for the fixed part of the question before adding prints.
  static func questionCount(
    _ available: Int, room: CGFloat, place: String, suffix: String, textSize: DynamicTypeSize
  ) -> Int {
    guard textSize != .accessibility5 else { return 0 }
    let cap = Tokens.Typography.stripTextCap
    let caption = Tokens.Typography.caption
    let name = Tokens.Typography.name
    let captionPoints = caption.size * caption.scale(at: textSize, placeCap: cap)
    let namePoints = name.size * name.scale(at: textSize, placeCap: cap)
    let fixed = emWidth(suffix) * captionPoints
    let line = max(
      emWidth(place) * captionPoints + fixed,
      emWidth(String(localized: .dishFeelingAsk)) * namePoints)
    return RecordStripPrintBudget.count(
      available: available, room: room, widestLine: line, protectedCaption: fixed,
      keepsNewest: textSize <= .xxxLarge)
  }

  /// Estimates character widths in em using the same ranges as the web mock.
  private static func emWidth(_ string: String) -> CGFloat {
    string.unicodeScalars.reduce(0) { width, scalar in
      switch scalar.value {
      case 0x2060: width
      case 32: width + 0.3
      case 33...126, 160...591: width + 0.56
      default: width + 1
      }
    }
  }
}

/// Renders the square print and only the paper seam covering the print underneath.
struct RecordStripPrint: View {
  let pixels: CGImage?
  let overlaps: Bool

  var body: some View {
    let edge = RecordStripPrintBudget.edge
    let shape = RoundedRectangle(cornerRadius: Tokens.Radius.radiusPhoto)
    ZStack {
      if overlaps { shape.fill(.paper).offset(x: Tokens.PhotoOverlay.stripPrintSeam) }
      Color.surface.clipShape(shape)
      if let pixels {
        Image(decorative: pixels, scale: 1).resizable().scaledToFill()
          .frame(width: edge, height: edge).clipShape(shape)
      }
    }
    .frame(width: edge, height: edge)
  }
}

private struct RecordPrint: View {
  let storage: RecordStorage
  let cache: RecordThumbnailCache
  let item: RecordItemView
  let overlaps: Bool
  @State private var pixels: CGImage?
  @State private var memoryWarnings = 0
  @State private var displayedPhotoID: UUID?

  private struct PhotoRequest: Equatable {
    let item: RecordItemView
    let warnings: Int
  }

  var body: some View {
    RecordStripPrint(pixels: pixels, overlaps: overlaps)
      .onReceive(
        NotificationCenter.default.publisher(
          for: UIApplication.didReceiveMemoryWarningNotification
        )
      ) { _ in memoryWarnings += 1 }
      .task(id: PhotoRequest(item: item, warnings: memoryWarnings)) {
        guard let photo = item.photoID else {
          pixels = nil
          return
        }
        if displayedPhotoID != photo {
          displayedPhotoID = photo
          pixels = nil
        }
        let changes = await storage.recordPreviewChanges()
        await load(photo)
        if pixels == nil {
          for await changed in changes where changed == photo {
            await load(photo)
            if pixels != nil { return }
          }
        }
      }
  }

  /// Reads the latest thumbnail without replacing a loaded image on cancellation.
  private func load(_ photo: UUID) async {
    let thumbnail = await cache.image(
      photoID: photo, size: .band,
      preview: { try await storage.recordPreviewURL(photoID: photo, visible: true) },
      repairPreview: { try await storage.repairRecordPreview(photoID: photo, failedURL: $0) },
      original: { try await storage.recordPhotoURL(itemID: item.id, photoID: photo) })
    if !Task.isCancelled, let thumbnail { pixels = thumbnail }
  }
}

/// Keeps the time and sync status at their intrinsic width, leaving the place to truncate.
struct RecordStripQuestionWords: View {
  let place: String
  let suffix: String

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        RecordStripCaption(value: place)
          .truncationMode(.tail)
        if !suffix.isEmpty {
          RecordStripCaption(value: suffix)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
      }
      RecordStripName(text: Text(.dishFeelingAsk))
    }
  }
}

/// The secondary caption in the fixed-height accessory.
struct RecordStripCaption: View {
  let value: String
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let token = Tokens.Typography.caption
    let cap = Tokens.Typography.stripTextCap
    let points = token.size * token.scale(at: size, placeCap: cap)
    JapaneseCounter.display(value, pointSize: points)
      .textStyle(token, placeCap: cap, leading: Tokens.Typography.StripLeading.lines)
      .foregroundStyle(.inkSecondary).lineLimit(1)
  }
}

/// The empty strip uses the activity indicator only during its initial read.
struct RecordStripEmpty: View {
  let restoring: Bool
  var staticFixture = false
  var waitingForConnection = false

  var body: some View {
    let reading = restoring && !waitingForConnection
    HStack(spacing: 10) {
      if reading { Spinner(staticFixture: staticFixture) }
      Text(
        reading
          ? .stripRestoring
          : (waitingForConnection ? .stripEmptyAfterRemoval : .stripEmpty)
      )
      .textStyle(
        Tokens.Typography.footnote, placeCap: Tokens.Typography.stripTextCap,
        leading: Tokens.Typography.StripLeading.empty
      )
      .foregroundStyle(.inkSecondary).lineLimit(2)
    }
  }
}
