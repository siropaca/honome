#if INTERNAL
  import CryptoKit
  import GRDB
  @_spi(RecordDiagnostics) import HONOMEStore
  import ImageIO
  import PhotosUI
  import SwiftUI
  import UniformTypeIdentifiers

  private let photoTrialTime = Date.FormatStyle.dateTime.hour().minute().second()

  struct PickedPhotoTrial: View {
    let storage: @MainActor () async -> RecordStorage?
    @Environment(\.scenePhase) private var phase
    @State private var trial = PhotoTrialRun()

    var body: some View {
      ScrollViewReader { scroll in
        List {
          if let summary = trial.summary {
            Section {
              Text(.Development.photoResult)
                .id("photo-trial-result")
              countRow(.Development.photoReturned, summary.count)
                .accessibilityIdentifier("photo-trial-result-count")
              labelRow(.Development.photoSameOrder, summary.sameOrder)
              countRow(.Development.photoAdded, summary.added)
              countRow(.Development.photoRemoved, summary.removed)
              if let samePick = summary.samePick {
                labelRow(.Development.photoSamePick, samePick)
              }
            }
          }
          Section {
            open(.Development.photoPick, mode: .fresh)
              .accessibilityIdentifier("photo-trial-pick")
            open(.Development.photoReopen, mode: .reopen)
              .accessibilityIdentifier("photo-trial-reopen")
            open(.Development.photoPickOne, mode: .one)
              .accessibilityIdentifier("photo-trial-one")
            LabeledContent {
              Text(verbatim: access)
            } label: {
              Text(.Development.photoAccess)
            }
          }
          if trial.summary?.count != 0 {
            ForEach(trial.photos) { photo in
              PhotoTrialRow(photo: photo, storage: storage) { trial.retry(photo) }
            }
          }
          if !trial.events.isEmpty {
            Section {
              ForEach(trial.events.sorted { $0.date < $1.date }) { event in
                LabeledContent {
                  Text(event.date, format: photoTrialTime)
                } label: {
                  HStack {
                    if let number = event.number { Text(number, format: .number) }
                    Text(event.label)
                  }
                }
              }
            } header: {
              Text(.Development.photoTimeline)
            }
          }
        }
        .onChange(of: trial.summary?.id) { scroll.scrollTo("photo-trial-result", anchor: .top) }
      }
      .navigationTitle(Text(.Development.photoTrial))
      .navigationBarTitleDisplayMode(.inline)
      .sheet(item: $trial.request) { request in
        PhotoTrialPicker(request: request) { results in
          trial.receive(results, for: request)
        }
        .interactiveDismissDisabled()
      }
      .onChange(of: phase) { trial.sceneChanged(phase) }
      .task {
        while !Task.isCancelled {
          do { try await Task.sleep(for: .seconds(1)) } catch { return }
          trial.updateReceipts()
        }
      }
      .onDisappear { trial.stopReceipts() }
    }

    private func open(_ label: LocalizedStringResource, mode: PhotoTrialPicker.Mode) -> some View {
      Button {
        trial.open(mode)
      } label: {
        Text(label)
      }
    }

    private var access: String {
      switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
      case .notDetermined: "notDetermined"
      case .restricted: "restricted"
      case .denied: "denied"
      case .authorized: "authorized"
      case .limited: "limited"
      @unknown default: "unknown"
      }
    }
  }

  private struct PhotoTrialRow: View {
    let photo: PhotoTrialPhoto
    let storage: @MainActor () async -> RecordStorage?
    let retry: () -> Void
    @State private var matches: PhotoTrialMatches?

    var body: some View {
      Section {
        presenceRow(.Development.photoID, photo.assetID != nil)
        presenceRow(.Development.photoPayload, photo.hasPayload)
          .accessibilityIdentifier("photo-trial-payload-\(photo.number)")
        if !photo.hasPayload, photo.state != .noPayload {
          Text(.Development.photoPreviousReceipt)
        }
        labelRow(.Development.photoReceipt, photo.state.label)
        if let indeterminate = photo.indeterminate {
          labelRow(
            .Development.photoProgress,
            indeterminate ? .Development.photoIndeterminate : .Development.photoMeasurable)
          countRow(.Development.photoProgressChanges, photo.changes)
          if let lastChange = photo.lastChange {
            LabeledContent {
              Text(lastChange, format: photoTrialTime)
            } label: {
              Text(.Development.photoLastProgress)
            }
          }
          LabeledContent {
            Text(photo.elapsed, format: .number.precision(.fractionLength(2)))
          } label: {
            Text(.Development.photoElapsed)
          }
          countRow(.Development.photoAttempt, photo.attempt)
        }
        if photo.canRetry {
          Button(action: retry) { Text(.Development.photoRetry) }
        }
        if let facts = photo.facts {
          factRow(.Development.photoDate, facts.hasDate)
          factRow(.Development.photoOffset, facts.hasOffset)
          factRow(.Development.photoPlace, facts.hasPlace)
          factRow(.Development.photoAccuracy, facts.hasAccuracy)
          factRow(.Development.photoFormat, facts.hasFormat)
          factRow(.Development.photoSize, facts.hasSize)
          if photo.hasPayload, let previous = photo.previous {
            labelRow(.Development.photoSameBytes, matchLabel(facts.digest == previous.digest))
            labelRow(.Development.photoPlaceChange, facts.placeChange(from: previous))
          }
        }
        labelRow(.Development.photoRollMatch, matches?.id ?? .Development.photoUnconfirmed)
        labelRow(.Development.photoDigestMatch, matches?.bytes ?? .Development.photoUnconfirmed)
      } header: {
        HStack {
          Text(.Development.photoNumber)
          Text(photo.number, format: .number)
        }
      }
      .task(id: photo.facts?.digest) {
        let result = await PhotoTrialMatches.read(
          storage: await storage(), assetID: photo.assetID, digest: photo.facts?.digest)
        if !Task.isCancelled { matches = result }
      }
    }

    private func factRow(_ title: LocalizedStringResource, _ found: Bool) -> some View {
      labelRow(title, found ? .Development.photoRead : .Development.photoMissing)
    }

    private func presenceRow(_ title: LocalizedStringResource, _ found: Bool) -> some View {
      labelRow(title, found ? .Development.photoPresent : .Development.photoAbsent)
    }
  }

  private func labelRow(_ title: LocalizedStringResource, _ value: LocalizedStringResource)
    -> some View
  {
    LabeledContent {
      Text(value)
    } label: {
      Text(title)
    }
  }

  private func countRow(_ title: LocalizedStringResource, _ value: Int?) -> some View {
    LabeledContent {
      if let value {
        Text(value, format: .number)
      } else {
        Text(.Development.photoUnconfirmed)
      }
    } label: {
      Text(title)
    }
  }

  nonisolated private func matchLabel(_ matches: Bool) -> LocalizedStringResource {
    matches ? .Development.photoMatches : .Development.photoDiffers
  }

  private struct PhotoTrialPicker: UIViewControllerRepresentable {
    enum Mode { case fresh, reopen, one }

    struct Request: Identifiable {
      let id = UUID()
      let mode: Mode
      let preselected: [String]
    }

    let request: Request
    let onResults: @MainActor ([PHPickerResult]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onResults: onResults) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
      var configuration = PHPickerConfiguration(photoLibrary: .shared())
      configuration.preferredAssetRepresentationMode = .current
      configuration.filter = .images
      configuration.selection = .ordered
      configuration.selectionLimit = request.mode == .one ? 1 : 0
      configuration.preselectedAssetIdentifiers = request.preselected
      let controller = PHPickerViewController(configuration: configuration)
      controller.delegate = context.coordinator
      return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
      let onResults: @MainActor ([PHPickerResult]) -> Void

      init(onResults: @escaping @MainActor ([PHPickerResult]) -> Void) {
        self.onResults = onResults
      }

      func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        onResults(results)
      }
    }
  }

  private struct PhotoTrialSummary: Identifiable {
    let id = UUID()
    let count: Int
    let sameOrder: LocalizedStringResource
    let added: Int?
    let removed: Int?
    let samePick: LocalizedStringResource?

    init(previous: [String?], current: [String?], samePick: LocalizedStringResource?) {
      count = current.count
      self.samePick = samePick
      if previous.isEmpty || current.isEmpty {
        sameOrder = matchLabel(previous.count == current.count)
        added = current.count
        removed = previous.count
      } else if previous.contains(nil) || current.contains(nil) {
        sameOrder =
          previous.count == current.count ? .Development.photoUnconfirmed : matchLabel(false)
        added = nil
        removed = nil
      } else {
        sameOrder = matchLabel(previous == current)
        let difference = current.difference(from: previous).inferringMoves()
        added = difference.insertions.count { change in
          if case .insert(_, _, nil) = change { return true }
          return false
        }
        removed = difference.removals.count { change in
          if case .remove(_, _, nil) = change { return true }
          return false
        }
      }
    }
  }

  @MainActor @Observable
  private final class PhotoTrialRun {
    private static let receiptLimit = 4
    private static let idleLimit = Duration.seconds(30)
    private static let rememberedKey = "picked-photo-trial.reference-digest"

    var request: PhotoTrialPicker.Request?
    private(set) var summary: PhotoTrialSummary?
    private(set) var photos: [PhotoTrialPhoto] = []
    private(set) var events: [PhotoTrialEvent] = []
    private var selection: [String?] = []
    private var previousFacts: [String: PhotoTrialFacts] = [:]
    private var backgroundAt: ContinuousClock.Instant?

    func open(_ mode: PhotoTrialPicker.Mode) {
      request = .init(
        mode: mode, preselected: mode == .reopen ? selection.compactMap { $0 } : [])
    }

    func receive(_ results: [PHPickerResult], for request: PhotoTrialPicker.Request) {
      guard self.request?.id == request.id else { return }
      self.request = nil
      let ids = results.map(\.assetIdentifier)
      let samePick = request.mode == .one ? compareSinglePick(ids) : nil
      summary = .init(previous: selection, current: ids, samePick: samePick)
      // A zero-result callback still counts as a result, but keeps the setup for another trial.
      guard !results.isEmpty else { return }

      let baseline = request.mode == .reopen ? previousFacts : [:]
      var reusable =
        request.mode == .reopen
        ? Dictionary(
          photos.compactMap { photo in photo.assetID.map { ($0, photo) } },
          uniquingKeysWith: { first, _ in first }) : [:]
      if request.mode != .one {
        selection = ids
        let currentIDs = Set(ids.compactMap { $0 })
        previousFacts = baseline.filter { currentIDs.contains($0.key) }
        if let first = ids.first ?? nil {
          UserDefaults.standard.set(Self.referenceDigest(first), forKey: Self.rememberedKey)
        }
      }
      let returned = results.enumerated().map { index, result in
        let entry = PhotoTrialPhoto(
          number: index + 1, result: result,
          previous: result.assetIdentifier.flatMap { baseline[$0] })
        if !entry.hasPayload,
          let assetID = result.assetIdentifier, let photo = reusable.removeValue(forKey: assetID)
        {
          photo.number = index + 1
          photo.hasPayload = false
          return photo
        }
        return entry
      }
      stopReceipts(except: Set(returned.map(\.id)))
      photos = returned
      startWaiting()
    }

    private func compareSinglePick(_ ids: [String?]) -> LocalizedStringResource {
      guard let assetID = ids.first ?? nil else { return .Development.photoUnconfirmed }
      let digest = Self.referenceDigest(assetID)
      if let previous = UserDefaults.standard.data(forKey: Self.rememberedKey) {
        return matchLabel(digest == previous)
      }
      UserDefaults.standard.set(digest, forKey: Self.rememberedKey)
      return .Development.photoNoReference
    }

    private static func referenceDigest(_ assetID: String) -> Data {
      Data(SHA256.hash(data: Data(assetID.utf8)))
    }

    private func startWaiting() {
      guard backgroundAt == nil else { return }
      let available = Self.receiptLimit - photos.count { $0.state == .receiving }
      for photo in photos.lazy.filter({ $0.state == .waiting }).prefix(available) {
        start(photo)
      }
    }

    private func start(_ photo: PhotoTrialPhoto) {
      photo.attempt += 1
      let attempt = photo.attempt
      let started = ContinuousClock.now
      photo.started = started
      photo.lastMovement = started
      photo.elapsed = 0
      photo.changes = 0
      photo.lastChange = nil
      photo.idle = false
      photo.state = .receiving
      events.append(.init(label: photo.state.label, number: photo.number))

      let progress = photo.provider.loadFileRepresentation(
        forTypeIdentifier: UTType.image.identifier
      ) {
        [weak self, weak photo] url, error in
        let receivedAt = Date.now
        let elapsed = started.duration(to: .now)
        // The file is only valid inside this callback.
        let facts = error == nil ? url.flatMap { try? PhotoTrialFacts(file: $0) } : nil
        DispatchQueue.main.async {
          guard let self, let photo, photo.attempt == attempt, photo.state == .receiving
          else { return }
          if let assetID = photo.assetID, let facts, self.selection.contains(assetID) {
            self.previousFacts[assetID] = facts
          }
          photo.facts = facts
          self.finish(
            photo, as: facts == nil ? .failed : .received, date: receivedAt, elapsed: elapsed)
        }
      }
      photo.progress = progress
      photo.indeterminate = progress.isIndeterminate
      photo.observations = [
        progress.observe(\.fractionCompleted, options: [.old, .new]) { [weak photo] _, change in
          guard let old = change.oldValue, let new = change.newValue, old != new else { return }
          let changedAt = ContinuousClock.now
          let changedOn = Date.now
          DispatchQueue.main.async {
            guard let photo, photo.attempt == attempt, photo.state == .receiving else { return }
            photo.changes += 1
            photo.lastChange = max(photo.lastChange ?? changedOn, changedOn)
            photo.lastMovement = max(photo.lastMovement, changedAt)
            photo.idle = false
          }
        },
        progress.observe(\.isIndeterminate, options: [.initial, .new]) { [weak photo] _, change in
          guard let value = change.newValue else { return }
          DispatchQueue.main.async {
            guard let photo, photo.attempt == attempt, photo.state == .receiving else { return }
            photo.indeterminate = value
          }
        },
      ]
    }

    private func finish(
      _ photo: PhotoTrialPhoto, as state: PhotoTrialPhoto.State, date: Date, elapsed: Duration
    ) {
      photo.state = state
      photo.elapsed = Self.seconds(elapsed)
      photo.observations = []
      if state == .stopped { photo.progress?.cancel() }
      photo.progress = nil
      events.append(.init(date: date, label: state.label, number: photo.number))
      startWaiting()
    }

    func retry(_ photo: PhotoTrialPhoto) {
      guard photo.canRetry else { return }
      photo.state = .waiting
      photo.idle = false
      photo.observations = []
      photo.progress?.cancel()
      photo.progress = nil
      startWaiting()
    }

    func stopReceipts(except kept: Set<UUID> = []) {
      for photo in photos where !kept.contains(photo.id) {
        guard photo.state == .receiving || photo.state == .waiting else { continue }
        photo.state = .stopped
        photo.observations = []
        photo.progress?.cancel()
        photo.progress = nil
      }
    }

    func sceneChanged(_ phase: ScenePhase) {
      switch phase {
      case .background where backgroundAt == nil:
        backgroundAt = .now
        events.append(.init(label: .Development.photoBackground))
      case .active:
        guard let pausedAt = backgroundAt else { return }
        let resumedAt = ContinuousClock.now
        backgroundAt = nil
        for photo in photos where photo.state == .receiving {
          let inactiveSince = max(pausedAt, photo.lastMovement)
          photo.lastMovement = photo.lastMovement.advanced(
            by: inactiveSince.duration(to: resumedAt))
        }
        events.append(.init(label: .Development.photoForeground))
        startWaiting()
      default:
        break
      }
    }

    func updateReceipts() {
      guard backgroundAt == nil else { return }
      let now = ContinuousClock.now
      for photo in photos where photo.state == .receiving {
        let elapsed = photo.started.duration(to: now)
        photo.elapsed = Self.seconds(elapsed)
        guard photo.lastMovement.duration(to: now) >= Self.idleLimit else { continue }
        if photo.indeterminate == false, photo.changes > 0 {
          finish(photo, as: .stopped, date: .now, elapsed: elapsed)
        } else {
          photo.idle = true
        }
      }
    }

    private static func seconds(_ duration: Duration) -> Double {
      let (seconds, attoseconds) = duration.components
      return Double(seconds) + Double(attoseconds) / 1e18
    }
  }

  @MainActor @Observable
  private final class PhotoTrialPhoto: Identifiable {
    enum State {
      case noPayload, waiting, receiving, received, failed, stopped

      var label: LocalizedStringResource {
        switch self {
        case .noPayload: .Development.photoAbsent
        case .waiting: .Development.photoWaiting
        case .receiving: .Development.photoReceiving
        case .received: .Development.photoReceived
        case .failed: .Development.photoFailed
        case .stopped: .Development.photoStopped
        }
      }
    }

    let id = UUID()
    var number: Int
    let assetID: String?
    let provider: NSItemProvider
    var hasPayload: Bool
    let previous: PhotoTrialFacts?
    var state: State
    var facts: PhotoTrialFacts?
    var attempt = 0
    var indeterminate: Bool?
    var changes = 0
    var lastChange: Date?
    var elapsed: Double = 0
    var idle = false
    @ObservationIgnored var started = ContinuousClock.now
    @ObservationIgnored var lastMovement = ContinuousClock.now
    @ObservationIgnored var progress: Progress?
    @ObservationIgnored var observations: [NSKeyValueObservation] = []

    var canRetry: Bool { state == .failed || state == .stopped || idle }

    init(number: Int, result: PHPickerResult, previous: PhotoTrialFacts?) {
      self.number = number
      assetID = result.assetIdentifier
      provider = result.itemProvider
      let hasPayload = !result.itemProvider.registeredTypeIdentifiers.isEmpty
      self.hasPayload = hasPayload
      self.previous = previous
      state = hasPayload ? .waiting : .noPayload
    }
  }

  private struct PhotoTrialEvent: Identifiable {
    let id = UUID()
    var date = Date.now
    let label: LocalizedStringResource
    var number: Int?
  }

  nonisolated private struct PhotoTrialFacts: Sendable {
    let digest: String
    let hasDate: Bool
    let hasOffset: Bool
    let hasPlace: Bool
    let hasAccuracy: Bool
    let hasFormat: Bool
    let hasSize: Bool

    init(file: URL) throws {
      guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
        CGImageSourceGetCount(source) > 0
      else { throw CocoaError(.fileReadCorruptFile) }
      let index = CGImageSourceGetPrimaryImageIndex(source)
      let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
      let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
      let gps = properties?[kCGImagePropertyGPSDictionary] as? [CFString: Any]
      hasDate = exif?[kCGImagePropertyExifDateTimeOriginal] != nil
      hasOffset = exif?[kCGImagePropertyExifOffsetTimeOriginal] != nil
      hasPlace =
        gps?[kCGImagePropertyGPSLatitude] != nil && gps?[kCGImagePropertyGPSLongitude] != nil
      hasAccuracy = gps?[kCGImagePropertyGPSHPositioningError] != nil
      hasFormat = CGImageSourceGetType(source) != nil
      hasSize =
        properties?[kCGImagePropertyPixelWidth] != nil
        && properties?[kCGImagePropertyPixelHeight] != nil

      let handle = try FileHandle(forReadingFrom: file)
      defer { try? handle.close() }
      var hash = SHA256()
      while let bytes = try handle.read(upToCount: 512 << 10), !bytes.isEmpty {
        hash.update(data: bytes)
      }
      digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func placeChange(from previous: Self) -> LocalizedStringResource {
      switch (previous.hasPlace, hasPlace) {
      case (false, true): .Development.photoPlaceAdded
      case (true, false): .Development.photoPlaceRemoved
      default: .Development.photoUnchanged
      }
    }
  }

  private struct PhotoTrialMatches: Sendable {
    let id: LocalizedStringResource
    let bytes: LocalizedStringResource

    static func read(storage: RecordStorage?, assetID: String?, digest: String?) async -> Self {
      guard let storage,
        let matches = try? await storage.readForDiagnostics({ db, owner in
          let idMatch = try assetID.map { id in
            try Bool.fetchOne(
              db,
              sql: """
                SELECT EXISTS (
                  SELECT 1 FROM roll_jobs
                  WHERE account_id = ? AND install_id = (SELECT install_id FROM install WHERE id = 1)
                    AND local_id = ?
                )
                """,
              arguments: [owner, id]) == true
          }
          let digestMatch = try digest.map { sha in
            try Bool.fetchOne(
              db, sql: "SELECT EXISTS (SELECT 1 FROM photos WHERE account_id = ? AND sha256 = ?)",
              arguments: [owner, sha]) == true
          }
          return Self(
            id: idMatch.map(matchLabel) ?? .Development.photoDiffers,
            bytes: digestMatch.map(matchLabel) ?? .Development.photoUnconfirmed)
        })
      else { return .init(id: .Development.photoNoDatabase, bytes: .Development.photoNoDatabase) }
      return matches
    }
  }
#endif
