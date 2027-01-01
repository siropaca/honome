import SwiftUI

/// Shows the next local recovery notice only in an unobstructed foreground Days window.
struct RecordDamagedPhotoAlert: View {
  let windows: RecordWindowFlows
  let recorder: RecordFlow
  let eligible: Bool

  private struct Opportunity: Equatable {
    let eligible: Bool
    let pending: UUID?
    let canClaim: Bool
  }

  var body: some View {
    let photo = windows.damagedPhoto(for: recorder)
    Color.clear.allowsHitTesting(false)
      .task(
        id: Opportunity(
          eligible: eligible, pending: windows.nextDamagedPhoto,
          canClaim: windows.canClaimDamagedPhoto)
      ) {
        if eligible {
          windows.claimDamagedPhoto(for: recorder)
        } else {
          windows.releaseDamagedPhoto(for: recorder)
        }
      }
      .onDisappear { windows.releaseDamagedPhoto(for: recorder) }
      .noticeAlert(
        Text(.syncUnsavedLostTitle),
        isPresented: Binding(
          get: { eligible && photo != nil },
          set: { _ in }
        ),
        message: Text(.syncUnsavedLostNote),
        dismissID: "record.recovery.damagedPhoto.dismiss"
      ) {
        guard let photo else { return }
        Task { await windows.acknowledgeDamagedPhoto(photo, for: recorder) }
      }
  }
}
