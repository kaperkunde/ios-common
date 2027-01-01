import Foundation

/// Tells a deliberate shake, back and forth a few times, from the phone being picked up, put down,
/// carried or knocked on.
///
/// It looks at how far each axis goes up and down, so it does not matter how the phone is held: what
/// gravity adds is the same at both ends of a swing.
struct ShakeDetector {
  /// From one end of a swing to the other, in g. Walking stays well below it.
  private static let force = 2.2
  /// Twice back and forth.
  private static let swings = 4
  /// Swings further apart belong to different movements.
  private static let pause = 0.4
  /// Each sample counts as the average of this many seconds: a knock is over before that.
  private static let blur = 0.05

  private struct Axis {
    private var low = Double.infinity
    private var high = -Double.infinity
    private var isRising: Bool?
    private var count = 0
    private var last = -Double.infinity

    /// Whether this completes the last swing that it takes.
    mutating func feel(_ value: Double, at time: TimeInterval) -> Bool {
      low = min(low, value)
      high = max(high, value)
      if isRising != true, value - low >= force {
        isRising = true
        high = value
      } else if isRising != false, high - value >= force {
        isRising = false
        low = value
      } else {
        return false
      }
      count = time - last <= pause ? count + 1 : 1
      last = time
      return count >= swings
    }
  }

  private var recent: [(force: SIMD3<Double>, time: TimeInterval)] = []
  private var axes = [Axis(), Axis(), Axis()]

  /// Takes what the accelerometer says, in g and with gravity, and its time in seconds. Returns
  /// whether the phone has now been shaken.
  mutating func feel(_ force: SIMD3<Double>, at time: TimeInterval) -> Bool {
    recent.removeAll { $0.time <= time - Self.blur }
    recent.append((force, time))
    let average = recent.reduce(SIMD3<Double>.zero) { $0 + $1.force } / Double(recent.count)
    var isShaken = false
    for index in axes.indices where axes[index].feel(average[index], at: time) { isShaken = true }
    return isShaken
  }
}
