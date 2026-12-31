import Foundation
import Synchronization

/// The last lines an app wrote about what it does, to go along with a report of a problem.
///
/// They are in memory only, so they end with the app. Passwords, tokens, keys, addresses and the
/// queries of URLs are taken out before a line is kept. That works by how they look or what they
/// are called, so it is a net and no promise: do not write a secret to it.
public final class LogCollector: Sendable {
  private struct Line {
    var date: Date
    var text: String
    var bytes: Int
  }
  private struct Held {
    var lines: [Line] = []
    var bytes = 0
  }

  private let maxBytes: Int
  private let maxAge: TimeInterval
  private let now: @Sendable () -> Date
  private let held = Mutex(Held())

  /// The oldest lines go when there are more than `maxBytes`, in UTF-8, or they are older than
  /// `maxAge`. `maxBytes` is at most what a report can carry, which is 1 MiB.
  public init(
    maxBytes: Int = 256 * 1024, maxAge: Duration = .seconds(60 * 60),
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.maxBytes = min(maxBytes, ProblemReport.maxLogBytes)
    self.maxAge = maxAge / .seconds(1)
    self.now = now
  }

  /// Can be called from anywhere. A line of more than 8,000 characters is cut.
  public func write(_ message: String) {
    let date = now()
    let time = date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    let text = "\(time) \(Redaction.clean(message))\n"
    let line = Line(date: date, text: text, bytes: text.utf8.count)
    held.withLock {
      $0.lines.append(line)
      $0.bytes += line.bytes
      trim(&$0, at: date)
    }
  }

  /// All lines, the oldest first, each with its time in UTC.
  public var text: String {
    let date = now()
    return held.withLock {
      trim(&$0, at: date)
      return $0.lines.map(\.text).joined()
    }
  }

  /// Forgets all lines, for example when a person signs out.
  public func clear() {
    held.withLock { $0 = Held() }
  }

  private func trim(_ held: inout Held, at date: Date) {
    var old = 0
    for line in held.lines {
      guard held.bytes > maxBytes || date.timeIntervalSince(line.date) > maxAge else { break }
      held.bytes -= line.bytes
      old += 1
    }
    held.lines.removeFirst(old)
  }
}
