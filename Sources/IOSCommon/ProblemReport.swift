import Foundation

/// What a person reports about the app, as they agreed to send it.
public struct ProblemReport: Codable, Sendable, Hashable, Identifiable {
  /// A log file.
  public struct Log: Codable, Sendable, Hashable {
    public var name: String
    public var text: String

    public init(name: String, text: String) {
      self.name = name
      self.text = text
    }
  }

  /// What Kaido takes: characters of text as UTF-16 counts them, and bytes of logs in UTF-8.
  static let minText = 10
  static let maxText = 10_000
  /// All logs of a report together.
  static let maxLogBytes = 1024 * 1024
  static let maxLogs = 5

  /// The same for each try, also after a restart. Send it as the `Idempotency-Key`, so that a
  /// report whose answer got lost is not taken twice.
  public let id: UUID
  public let date: Date
  /// In the person's own words.
  public var text: String
  /// The app and its version, the system's version and the model of the device, on one line. Nil
  /// when the person left it out.
  public var about: String?
  /// Those the person turned on. Empty when there are none.
  public var logs: [Log]

  public init(id: UUID = UUID(), date: Date = Date(), text: String, about: String? = nil, logs: [Log] = []) {
    self.id = id
    self.date = date
    self.text = text
    self.about = about
    self.logs = logs
  }

  /// The words with the line about the app below them.
  public var fullText: String {
    guard let about else { return text }
    return "\(text)\n\n\(about)"
  }

  /// JSON with `text`, and `logs` if there are any, as Kaido's intake takes them without a key.
  /// With a key, the app's server adds who reports it.
  public func intakeBody() throws -> Data {
    struct Body: Encodable {
      var text: String
      var logs: [Log]?
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(Body(text: fullText, logs: logs.isEmpty ? nil : logs))
  }
}

/// A log with private text, such as what was said in a call. It has a switch of its own on the
/// report screen, which is off each time the screen opens, and the person can read it first.
public struct PrivateLog: Sendable {
  /// The file's name in the report, such as "conversation.log". At most 100 characters.
  public let name: String
  /// What the switch says, in the person's language, such as "Attach what was said".
  public let title: String
  public let log: LogCollector

  public init(name: String, title: String, log: LogCollector) {
    self.name = name
    self.title = title
    self.log = log
  }
}

/// A report that is being written.
struct ReportDraft {
  enum Problem { case tooShort, tooLong }

  /// A private log as it was when the screen opened, so that what is read is what is sent.
  struct PrivatePart: Identifiable {
    let id: Int
    let title: String
    let log: ProblemReport.Log
    var isIncluded = false
  }

  var text = ""
  /// Whether `log`, the app's own, goes along. Each private log has a switch of its own.
  var includesLogs = false
  /// Whether `about` goes along.
  var includesAbout = true
  let about: String
  let log: String
  /// Without those that are empty.
  var privateParts: [PrivatePart]

  init(about: String, log: String, privateLogs: [PrivateLog] = []) {
    self.about = about
    self.log = log
    privateParts = privateLogs.enumerated().compactMap { index, item in
      let text = item.log.text
      return text.isEmpty ? nil : PrivatePart(id: index, title: item.title, log: .init(name: item.name, text: text))
    }
  }

  private var report: ProblemReport {
    ProblemReport(
      text: text.trimmingCharacters(in: .whitespacesAndNewlines),
      about: includesAbout ? about : nil,
      logs: logs)
  }

  /// Those that go along. If they are too long together, the oldest lines of the later ones are
  /// left out, and the app's own log is the last to get room.
  private var logs: [ProblemReport.Log] {
    var room = ProblemReport.maxLogBytes
    func fitted(_ log: ProblemReport.Log) -> ProblemReport.Log? {
      let text = Self.end(of: log.text, maxBytes: room)
      room -= text.utf8.count
      return text.isEmpty ? nil : .init(name: log.name, text: text)
    }
    let chosen = privateParts.filter(\.isIncluded).compactMap { fitted($0.log) }
    let own = includesLogs ? fitted(.init(name: "app.log", text: log)) : nil
    return (own.map { [$0] } ?? []) + chosen
  }

  /// The last whole lines that fit.
  private static func end(of text: String, maxBytes: Int) -> String {
    let bytes = text.utf8
    guard bytes.count > maxBytes else { return text }
    // From the byte before, as a line may begin right where the room does.
    let tail = bytes.suffix(maxBytes + 1)
    guard let lineBreak = tail.firstIndex(of: UInt8(ascii: "\n")) else { return "" }
    return String(text[bytes.index(after: lineBreak)...])
  }

  /// For the next report: a log is agreed to for one report only.
  mutating func startAgain() {
    text = ""
    includesLogs = false
    for index in privateParts.indices { privateParts[index].isIncluded = false }
  }

  /// Why it cannot be sent as it is.
  var problem: Problem? {
    let report = report
    if report.text.utf16.count < ProblemReport.minText { return .tooShort }
    if report.fullText.utf16.count > ProblemReport.maxText { return .tooLong }
    return nil
  }

  /// A new report each time, or nil while there is a problem.
  func finished() -> ProblemReport? { problem == nil ? report : nil }
}
