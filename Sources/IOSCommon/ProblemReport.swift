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
  static let maxLogBytes = 1024 * 1024

  /// The same for each try, also after a restart. Send it as the `Idempotency-Key`, so that a
  /// report whose answer got lost is not taken twice.
  public let id: UUID
  public let date: Date
  /// In the person's own words.
  public var text: String
  /// The app and its version, the system's version and the model of the device, on one line. Nil
  /// when the person left it out.
  public var about: String?
  /// Empty when the person left them out.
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

/// A report that is being written.
struct ReportDraft {
  enum Problem { case tooShort, tooLong }

  var text = ""
  /// Whether `about` and `log` go along.
  var includesLogs = true
  let about: String
  let log: String

  private var report: ProblemReport {
    ProblemReport(
      text: text.trimmingCharacters(in: .whitespacesAndNewlines),
      about: includesLogs ? about : nil,
      logs: includesLogs && !log.isEmpty ? [.init(name: "app.log", text: log)] : [])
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
