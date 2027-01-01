import Foundation
import Testing

@testable import IOSCommon

/// Whether two seconds of a movement along `axis` are a shake, for a phone that lies on its back.
private func isShake(
  along axis: SIMD3<Double> = [1, 0, 0], every interval: Double = 0.01, _ movement: (Double) -> Double
) -> Bool {
  var detector = ShakeDetector()
  let length = (axis * axis).sum().squareRoot()
  return stride(from: 0, to: 2, by: interval).contains { time in
    detector.feel([0, 0, -1] + axis / length * movement(time), at: 1000 + time)
  }
}

/// A blow at `start`, and how the phone rings after it.
private func blow(_ start: Double, _ time: Double, _ force: Double) -> Double {
  time < start ? 0 : force * exp((start - time) / 0.015) * cos((time - start) * 400)
}

struct ShakeDetectorTests {
  @Test(arguments: [2.5, 3, 4, 5, 6], [SIMD3<Double>(1, 0, 0), [0, 1, 0], [0, 0, 1], [1, 1, 0]])
  func feelsADeliberateShake(perSecond: Double, axis: SIMD3<Double>) {
    for start in [0, 0.25, 0.5, 0.75] {
      #expect(isShake(along: axis) { 2.2 * sin(($0 * perSecond + start) * 2 * .pi) })
      // A device may give fewer samples than it is asked for.
      #expect(isShake(along: axis, every: 0.02) { 2.2 * sin(($0 * perSecond + start) * 2 * .pi) })
    }
  }

  @Test func aSecondOfShakingIsEnough() {
    #expect(isShake { $0 < 1 ? 2.2 * sin($0 * 3 * 2 * .pi) : 0 })
  }

  @Test func oneMoveBackAndForthIsNoShake() {
    #expect(!isShake { $0 < 0.3 ? 3 * sin($0 / 0.3 * 2 * .pi) : 0 })
    // The same again, after a pause.
    #expect(!isShake { $0.truncatingRemainder(dividingBy: 1) < 0.3 ? 3 * sin($0 / 0.3 * 2 * .pi) : 0 })
  }

  @Test func pickingUpAndPuttingDownIsNoShake() {
    // Lifted in a second, and back on the table with a bump that bounces.
    #expect(
      !isShake(along: [0, 0, 1]) { time in
        (time < 1 ? 0.8 * sin(time * 2 * .pi) : 0) + blow(1.2, time, 6) + blow(1.3, time, 3) + blow(1.36, time, 1.5)
      })
  }

  @Test func walkingIsNoShake() {
    #expect(
      !isShake(along: [0, 0, 1]) { time in
        0.6 * sin(time * 2 * 2 * .pi) + (0..<4).reduce(0) { $0 + blow(Double($1) * 0.5, time, 1) }
      })
  }

  @Test(arguments: [0.1, 0.15, 0.2, 0.3, 0.5]) func knockingIsNoShake(apart: Double) {
    #expect(
      !isShake(along: [0, 0, 1]) { time in
        (0..<20).reduce(0) { $0 + blow(Double($1) * apart, time, 6) }
      })
  }

  @Test func aLightShakeIsNone() {
    #expect(!isShake { 1 * sin($0 * 4 * 2 * .pi) })
  }
}
