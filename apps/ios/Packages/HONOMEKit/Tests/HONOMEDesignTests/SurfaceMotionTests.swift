import CoreGraphics
import HONOMEDesign
import Testing

struct SurfaceMotionTests {
  @MainActor @Test func hiddenToastResumesWithTheRemainingTime() {
    let clock = ToastClock()
    let first = clock.resume(at: 10)
    clock.pause(first, at: 12)
    let resumed = clock.resume(at: 50)
    #expect(resumed.remaining == first.remaining - 2)
    clock.pause(first, at: 51)
    clock.pause(resumed, at: 52)
    #expect(clock.resume(at: 100).remaining == first.remaining - 4)
  }
  @Test func downwardDistanceOrMomentumCloses() {
    #expect([-30, -1, 0, 20, 45, 100].map(SurfaceMotion.downwardOffset) == [0, 0, 0, 20, 45, 100])
    #expect(!SurfaceMotion.dismisses(distance: -30, velocity: 800))
    #expect(!SurfaceMotion.dismisses(distance: 40, velocity: 100))
    #expect(SurfaceMotion.dismisses(distance: 91, velocity: 0))
    #expect(SurfaceMotion.dismisses(distance: 24, velocity: 501))
    #expect(SurfaceMotion.departureControl(velocity: 500, distance: 100, duration: 0.25) == 0.25)
    #expect(SurfaceMotion.departureControl(velocity: 2500, distance: 20, duration: 0.25) == 1)
  }

  @Test func fittingPreservesTheAspectAndCentersThePrint() {
    let bounds = CGRect(x: 20, y: 30, width: 160, height: 200)
    #expect(
      SurfaceMotion.fittedPhoto(CGSize(width: 400, height: 300), in: bounds)
        == CGRect(x: 20, y: 70, width: 160, height: 120))
  }

  @Test func pausedTimeDoesNotConsumeTheToast() {
    let remaining = SurfaceMotion.toastRemaining(5, since: 10, now: 12)
    #expect(remaining == 3)
    #expect(SurfaceMotion.toastRemaining(remaining, since: 100, now: 101) == 2)
    #expect(SurfaceMotion.toastRemaining(remaining, since: 100, now: 104) == 0)
  }
}
