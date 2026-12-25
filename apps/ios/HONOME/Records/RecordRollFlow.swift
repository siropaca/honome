import Foundation
import HONOMEAccount
import HONOMEStore
import Observation

/// The account's durable Photos jobs, independent of when the UI can ask permission.
protocol RecordRollManaging: Sendable {
  /// Enqueues or replays the job for this photo.
  func add(photoID: UUID, intent: RecordRollIntent) async throws -> RecordRollOutcome
  /// Resumes persisted additions.
  func resume() async throws -> [UUID: RecordRollOutcome]
  /// Requests the system's add-only authorization.
  func requestPermission() async -> RecordRollAuthorization
}

extension RecordCameraRoll: RecordRollManaging {}

/// Coordinates Photos for the capture preview and the strip.
@MainActor @Observable
final class RecordRollFlow {
  enum Notice: Equatable { case downloaded, denied, failed }

  private let band: RecordBandModel
  private let library: any RecordPhotoLibrary
  private let failureDelay: Duration
  private var roll: (any RecordRollManaging)?
  private var foreground = false
  private var cameraPresented = false
  private var needsResume = false
  private var resuming = false
  private var deferredFailure = false
  private var downloads: Set<UUID> = []
  private var noticeOwner: UUID?
  private var expiry: Task<Void, Never>?
  private(set) var askingPermission = false
  private(set) var notice: Notice?

  /// Uses the same account-scoped camera-roll service for every recording surface.
  init(
    band: RecordBandModel, library: any RecordPhotoLibrary, failureDelay: Duration,
    roll: (any RecordRollManaging)? = nil
  ) {
    self.band = band
    self.library = library
    self.failureDelay = failureDelay
    self.roll = roll
  }

  /// Prepares persisted additions without asking the OS for authorization.
  func prepare(_ storage: RecordStorage) async {
    roll = try? await RecordCameraRoll.current(storage: storage, library: library) { [weak band] in
      Task { @MainActor [weak band] in band?.recordUsage { await $0.download() } }
    }
    needsResume = roll != nil
  }

  /// The owner supplies visibility and scene activity, without exposing capture state.
  func setContext(foreground: Bool, cameraPresented: Bool) {
    self.foreground = foreground
    self.cameraPresented = cameraPresented
    publishFailureIfPossible()
    resumeIfPossible()
  }

  /// Starts the automatic addition only after the print has reached the strip.
  func savedAndLanded(_ id: UUID) {
    Task {
      let result = await add(id, intent: .automatic)
      if band.notice == .kept { band.expireNotice() }
      if case .failed = result {
        do { try await Task.sleep(for: failureDelay) } catch { return }
        deferredFailure = true
        publishFailureIfPossible()
      } else if result == .permissionNeeded {
        resumeIfPossible()
      }
    }
  }

  /// Associates download results with the most recent photo in the capture preview.
  func download(_ id: UUID) {
    guard downloads.insert(id).inserted else { return }
    clearDownload()
    noticeOwner = id
    Task {
      defer { downloads.remove(id) }
      let result = await add(id, intent: .download)
      guard noticeOwner == id else { return }
      switch result {
      case .written:
        notice = .downloaded
        expiry = Task { [weak self = self] in
          do { try await Task.sleep(for: .seconds(3)) } catch { return }
          self?.clearDownload()
        }
      case .denied: notice = .denied
      case .failed, .unavailable: notice = .failed
      default: break
      }
    }
  }

  /// Clears the notice when the preview or viewer switches to another photo.
  func clearDownload() {
    expiry?.cancel()
    expiry = nil
    noticeOwner = nil
    notice = nil
  }

  /// Defers automatic prompts around any visible camera or outstanding flight.
  private var mayAskAutomatically: Bool { foreground && !cameraPresented && !askingPermission }

  /// Replays pending jobs once the strip is visible and the app can prompt.
  private func resumeIfPossible() {
    guard needsResume, !resuming, mayAskAutomatically, let roll else { return }
    resuming = true
    needsResume = false
    Task {
      defer { resuming = false }
      guard var outcomes = try? await roll.resume() else { return }
      if outcomes.values.contains(.permissionNeeded) {
        guard mayAskAutomatically else {
          needsResume = true
          return
        }
        await requestPermission(roll)
        outcomes = (try? await roll.resume()) ?? [:]
      }
      if outcomes.values.contains(where: { if case .failed = $0 { true } else { false } }) {
        deferredFailure = true
        publishFailureIfPossible()
      }
    }
  }

  /// Enqueues the job first, then asks only when the initiating surface permits it.
  private func add(_ id: UUID, intent: RecordRollIntent) async -> RecordRollOutcome {
    guard let roll else { return .unavailable }
    do {
      let result = try await roll.add(photoID: id, intent: intent)
      guard result == .permissionNeeded else { return result }
      if intent == .automatic, !mayAskAutomatically {
        needsResume = true
        return result
      }
      guard !askingPermission else { return result }
      await requestPermission(roll)
      return try await roll.add(photoID: id, intent: intent)
    } catch {
      return .failed(uncertain: false)
    }
  }

  /// Serializes the system's add-only permission question.
  private func requestPermission(_ roll: any RecordRollManaging) async {
    askingPermission = true
    let answer: UsagePermissionAnswer? =
      switch await roll.requestPermission() {
      case .allowed: .allowed
      case .denied: .denied
      case .restricted: .restricted
      case .notDetermined: nil
      }
    askingPermission = false
    if let answer { band.recordUsage { await $0.permission(.photoLibraryAdd(answer)) } }
  }

  /// Starts the notice lifetime on the visible strip.
  private func publishFailureIfPossible() {
    guard deferredFailure, foreground, !cameraPresented else { return }
    deferredFailure = false
    band.say(.rollFailed)
  }
}
