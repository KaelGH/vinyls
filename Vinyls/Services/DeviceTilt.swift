import CoreMotion
import Observation

/// Left / right tilt of the phone held in portrait, from gravity: -1 (tilted left) … 1 (tilted right),
/// smoothed so the discs drift rather than jitter. No permission is needed for device motion.
@Observable
final class DeviceTilt {
    private(set) var value: Double = 0

    @ObservationIgnored private let manager = CMMotionManager()
    /// Low-pass factor per update (30 Hz): ~0.3 s to settle.
    private static let smoothing = 0.12
    /// Smallest change worth a redraw (well under a pixel of roll).
    private static let threshold = 0.0005

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity.x else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                let target = max(-1, min(1, gravity / 0.5)) // full effect at ~30°
                let step = (target - self.value) * Self.smoothing
                // Once settled, tiny changes would only redraw the discs for nothing.
                guard abs(step) > Self.threshold else { return }
                self.value += step
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
