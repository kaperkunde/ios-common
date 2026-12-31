import Foundation

/// Sends reports, and keeps those that could not be sent, each as a file in a folder.
actor ReportOutbox {
  private let folder: URL
  private let sender: @Sendable (ProblemReport) async throws -> String?
  private var sending: Set<UUID> = []

  init(folder: URL, sender: @escaping @Sendable (ProblemReport) async throws -> String?) {
    self.folder = folder
    self.sender = sender
  }

  /// Returns what the sender wants the person to know. After an error the report is among
  /// `unsent()`, unless it could not be stored.
  func send(_ report: ProblemReport) async throws -> String? {
    // Before it is sent, so that it is not lost if the app ends meanwhile. A full disk is no
    // reason not to send it.
    try? keep(report)
    sending.insert(report.id)
    defer { sending.remove(report.id) }
    let answer = try await sender(report)
    discard(report.id)
    return answer
  }

  /// The oldest first, without those on their way.
  func unsent() -> [ProblemReport] {
    let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    return (files ?? [])
      .compactMap { try? JSONDecoder().decode(ProblemReport.self, from: Data(contentsOf: $0)) }
      .filter { !sending.contains($0.id) }
      .sorted { $0.date < $1.date }
  }

  func discard(_ id: UUID) {
    try? FileManager.default.removeItem(at: file(id))
  }

  func discardAll() {
    try? FileManager.default.removeItem(at: folder)
  }

  private func file(_ id: UUID) -> URL {
    folder.appending(path: "\(id.uuidString).json")
  }

  private func keep(_ report: ProblemReport) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var options: Data.WritingOptions = .atomic
    #if os(iOS)
      options.insert(.completeFileProtection)
      var folder = folder
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try folder.setResourceValues(values)
    #endif
    try JSONEncoder().encode(report).write(to: file(report.id), options: options)
  }
}
