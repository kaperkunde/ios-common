import Foundation
import Synchronization
import Testing

@testable import IOSCommon

private let start = Date(timeIntervalSinceReferenceDate: 0)

private final class Clock: Sendable {
  private let seconds = Mutex(0.0)
  var now: Date { start + seconds.withLock { $0 } }
  func pass(_ more: Double) { seconds.withLock { $0 += more } }
}

@Suite struct RedactionTests {
  @Test(arguments: [
    ("Authorization: Bearer abcdefgh", "abcdefgh"),
    (#"["Authorization": "Basic dXNlcg==", "Accept": "*/*"]"#, "dXNlcg"),
    ("Cookie: a=first; b=second", "second"),
    ("sent Bearer abcdefgh12345678", "abcdefgh"),
    ("jwt eyJhbGciOiJI.eyJzdWIiOiIx.c2lnbmF0dXJl", "c2lnbmF0dXJl"),
    ("key sk-proj-4f9a8b7c6d5e4f3a2b1c", "4f9a8b7c"),
    ("AKIAIOSFODNN7EXAMPLE", "IOSFODNN7"),
    ("DB_PASSWORD=hunter", "hunter"),
    ("password: hunter", "hunter"),
    ("the password is hunter", "hunter"),
    ("password='two words'", "words"),
    (#"{"accessToken":"abcdef"}"#, "abcdef"),
    (#"{"password" : "two \"odd\" words"}"#, "words"),
    (#""{\"password\":\"two words\"}""#, "words"),
    (#"Account(refreshToken: Optional("two words"), id: 1)"#, "words"),
    (#"[AnyHashable("api_key"): "abc def"]"#, "def"),
    ("X-Api-Key: 9f8e7d", "9f8e7d"),
    ("wss://app:s3cret@db.example.org/x", "s3cret"),
    ("myapp://back?code=abc&state=def", "abc"),
    ("myapp://back#id=abc", "abc"),
    ("GET /reset?t=abc 500", "abc"),
    ("url=https://a.example:8080/b:c?abc", "abc"),
    ("https://a.example/https://b.example/#abc", "abc"),
    ("got 3f786850e387550fdab836ed7e6dc881de23001b", "3f786850"),
    ("got q83vEjRWeJCrze8SNFZ4kKvN7xI0VniQq83vEjRWeJA=", "q83vEjRW"),
    ("-----BEGIN RSA PRIVATE KEY-----\nMIIEow\nIBAAK\n-----END RSA PRIVATE KEY-----", "MIIEow"),
    ("-----BEGIN PRIVATE KEY-----\nMIIEow\ncut off", "cut off"),
  ])
  func takesSecretsOut(line: String, secret: String) {
    let clean = Redaction.clean(line)
    #expect(!clean.contains(secret))
    #expect(clean.contains("[secret]") || clean.contains("[removed]"))
  }

  @Test func takesAddressesOut() {
    #expect(Redaction.clean("Mail sam.o'neil+x@mail.example.org now") == "Mail [address] now")
    #expect(Redaction.clean("to=sam%40example.org,b@example.org") == "to=[address],[address]")
    #expect(Redaction.clean("refused by 10.0.0.3:5432") == "refused by [address]:5432")
  }

  @Test(arguments: [
    "Why does it fail at 12:34:56? Is https://a.example/b down?",
    "Playing track 12 of 40, volume 0.8, build 2.3.1 (45)",
    "Room 0D9E1C52-7B1A-4C7E-9B1D-2F6A3C4B5D6E joined\n\tby keyboard: 2 people",
    "A basic understanding of the bearer of bad news",
    "/var/mobile/Containers/Data/Application/0D9E1C52-7B1A-4C7E-9B1D-2F6A3C4B5D6E/Documents/a.json",
    "Café 🎉 geöffnet",
  ])
  func leavesTheRest(line: String) {
    #expect(Redaction.clean(line) == line)
  }

  @Test func cutsALongLineBeforeAWord() {
    let clean = Redaction.clean(String(repeating: "word ", count: 1_599) + "sk-live-abcdefghi123456789")
    #expect(clean.hasSuffix("word [cut]"))
    #expect(!clean.contains("sk-"))
  }

  @Test(arguments: [
    "a", "a-", "http://", "a.", "1:", "token", "?a", "a@", "%40", "Bearer ", "password ", "sk-a", "eyJaaaaa.",
    "-----BEGIN PRIVATE KEY-----", "password=\"", "password=\\\"a", "a1", "a+", "token\": ",
    "a%40", "a://b:", "1.", "é",
  ])
  func staysQuickOnAnything(part: String) {
    // As long as a line can be without being cut.
    let line = String(String(repeating: part, count: 8_000).prefix(Redaction.maxLength))
    let took = ContinuousClock().measure { _ = Redaction.clean(line) }
    #expect(took < .seconds(2))
  }

  @Test func hidesASecretAtTheEndOfTheLongestLine() {
    let filler = String(repeating: "b", count: Redaction.maxLength - 200)
    #expect(!Redaction.clean("password=\"\(filler) hunter\"").contains("hunter"))
  }
}

@Suite struct LogCollectorTests {
  @Test func keepsLinesWithTheirTime() {
    let log = LogCollector(now: { start })
    log.write("started")
    log.write("token=abc")
    #expect(log.text == "2001-01-01T00:00:00.000Z started\n2001-01-01T00:00:00.000Z token=[secret]\n")
    log.clear()
    #expect(log.text == "")
  }

  @Test func dropsTheOldestWhenFull() {
    // Each line is 24 bytes of time, a space, "é1" and a line break.
    let log = LogCollector(maxBytes: 29 * 2, now: { start })
    for number in 1...3 { log.write("é\(number)") }
    #expect(log.text.utf8.count == 58)
    #expect(!log.text.contains("é1"))
    #expect(log.text.contains("é2") && log.text.contains("é3"))
  }

  @Test func dropsWhatIsTooOldWhenRead() {
    let clock = Clock()
    let log = LogCollector(maxAge: .seconds(60), now: { clock.now })
    log.write("first")
    clock.pass(40)
    log.write("second")
    clock.pass(40)
    #expect(!log.text.contains("first") && log.text.contains("second"))
    clock.pass(40)
    #expect(log.text == "")
  }

  @Test func neverHoldsMoreThanAReportCarries() {
    let log = LogCollector(maxBytes: .max, now: { start })
    let line = String(repeating: "word ", count: 1_500)
    for _ in 1...150 { log.write(line) }
    #expect(log.text.utf8.count <= 1024 * 1024)
    #expect(log.text.utf8.count > 1000 * 1024)
  }

  @Test func takesLinesFromEverywhere() async {
    let log = LogCollector()
    await withTaskGroup(of: Void.self) { group in
      for number in 1...100 { group.addTask { log.write("line \(number)") } }
    }
    #expect(log.text.split(separator: "\n").count == 100)
  }
}

@Suite struct ProblemReportTests {
  private func fields(_ report: ProblemReport) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: report.intakeBody()) as? NSDictionary)
  }

  @Test func hasWhatTheIntakeTakes() throws {
    var draft = ReportDraft(about: "App 1.0 (2), iOS 26.1, iPhone17,1", log: "a line\n")
    draft.text = "  Sound stops\n"
    draft.includesLogs = true
    let report = try #require(draft.finished())
    #expect(
      try fields(report) == [
        "text": "Sound stops\n\nApp 1.0 (2), iOS 26.1, iPhone17,1",
        "logs": [["name": "app.log", "text": "a line\n"]],
      ])
  }

  @Test func sendsTheLogOnlyWhenTurnedOn() throws {
    var draft = ReportDraft(about: "App 1.0", log: "a line\n")
    draft.text = "Sound stops"
    #expect(try fields(#require(draft.finished())) == ["text": "Sound stops\n\nApp 1.0"])

    draft.includesLogs = true
    #expect(try #require(draft.finished()).logs == [.init(name: "app.log", text: "a line\n")])

    // Agreed to for one report only.
    draft.startAgain()
    draft.text = "Sound stops again"
    #expect(try fields(#require(draft.finished())) == ["text": "Sound stops again\n\nApp 1.0"])
  }

  @Test func leavesOutTheLineAboutTheAppAlone() throws {
    var draft = ReportDraft(about: "App 1.0", log: "a line\n")
    draft.text = "Sound stops"
    draft.includesAbout = false
    #expect(try fields(#require(draft.finished())) == ["text": "Sound stops"])

    draft.includesLogs = true
    let report = try #require(draft.finished())
    #expect(report.about == nil)
    #expect(report.logs.map(\.name) == ["app.log"])
  }

  @Test func sendsNoEmptyLog() throws {
    var draft = ReportDraft(about: "App 1.0", log: "")
    draft.text = "Sound stops"
    draft.includesLogs = true
    #expect(try #require(draft.finished()).logs.isEmpty)
  }

  private func privateLog(_ line: String, name: String = "said.log", maxBytes: Int = 1024) -> PrivateLog {
    let log = LogCollector(maxBytes: maxBytes, now: { start })
    if !line.isEmpty { log.write(line) }
    return PrivateLog(name: name, title: "Attach what was said", log: log)
  }

  @Test func sendsAPrivateLogOnlyWhenTurnedOn() throws {
    let item = privateLog("hello")
    var draft = ReportDraft(about: "App 1.0", log: "a line\n", privateLogs: [privateLog("", name: "empty.log"), item])
    draft.text = "Sound stops"
    draft.includesLogs = true
    #expect(draft.privateParts.map(\.log.name) == ["said.log"])
    #expect(try #require(draft.finished()).logs.map(\.name) == ["app.log"])

    // What is sent is what could be read, not what was said since.
    item.log.write("later")
    draft.privateParts[0].isIncluded = true
    #expect(
      try #require(draft.finished()).logs == [
        .init(name: "app.log", text: "a line\n"),
        .init(name: "said.log", text: "2001-01-01T00:00:00.000Z hello\n"),
      ])

    // It does not depend on the switch for the other log.
    draft.includesLogs = false
    let report = try #require(draft.finished())
    #expect(report.about == "App 1.0")
    #expect(report.logs.map(\.name) == ["said.log"])

    // Agreed to for one report only.
    draft.startAgain()
    draft.text = "Sound stops again"
    #expect(try #require(draft.finished()).logs.isEmpty)
  }

  @Test func leavesOutOldLinesWhenLogsAreTooLongTogether() throws {
    let item = privateLog("hello")
    let size = item.log.text.utf8.count
    let max = ProblemReport.maxLogBytes
    // Lines of 8 bytes, which fill a report alone.
    let own = (0..<max / 8).map { String($0 + 1_000_000) + "\n" }.joined()
    var draft = ReportDraft(about: "App", log: own, privateLogs: [item])
    draft.text = "Sound stops"
    draft.includesLogs = true
    #expect(try #require(draft.finished()).logs.map(\.text) == [own])

    draft.privateParts[0].isIncluded = true
    let logs = try #require(draft.finished()).logs
    #expect(logs.map(\.name) == ["app.log", "said.log"])
    #expect(logs[1].text == item.log.text)
    #expect(logs[0].text == String(own.suffix((max - size) / 8 * 8)))
  }

  @Test func saysWhatCannotBeSent() {
    var draft = ReportDraft(about: "App", log: "")
    draft.text = " too short "
    #expect(draft.problem == .tooShort)
    #expect(draft.finished() == nil)
    // An emoji counts as two, and the line about the app counts too.
    draft.text = String(repeating: "🎉", count: 4_997) + "a"
    #expect(draft.problem == nil)
    draft.text += "a"
    #expect(draft.problem == .tooLong)
    draft.includesAbout = false
    #expect(draft.problem == nil)
  }
}

private struct Offline: Error {}

private actor Desk {
  private(set) var got: [ProblemReport] = []
  private var isOpen: Bool
  init(isOpen: Bool) { self.isOpen = isOpen }
  func open() { isOpen = true }
  func take(_ report: ProblemReport) throws -> String? {
    got.append(report)
    if !isOpen { throw Offline() }
    return "Thanks"
  }
}

@Suite struct ReportOutboxTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: "outbox-\(UUID())/reports")
  private let report = ProblemReport(text: "Sound stops", about: "App 1.0", logs: [.init(name: "app.log", text: "a")])

  private func outbox(_ desk: Desk) -> ReportOutbox {
    ReportOutbox(folder: folder) { try await desk.take($0) }
  }

  @Test func keepsNothingOfWhatWasSent() async throws {
    let outbox = outbox(Desk(isOpen: true))
    #expect(try await outbox.send(report) == "Thanks")
    #expect(await outbox.unsent().isEmpty)
  }

  @Test func offersAFailedOneAgainAfterARestart() async throws {
    let desk = Desk(isOpen: false)
    await #expect(throws: Offline.self) { try await outbox(desk).send(report) }

    let restarted = outbox(desk)
    let kept = try #require(await restarted.unsent().first)
    #expect(kept == report)
    await desk.open()
    _ = try await restarted.send(kept)
    #expect(await restarted.unsent().isEmpty)
    // With the same id, so that the server can tell.
    #expect(await desk.got.map(\.id) == [report.id, report.id])
  }

  @Test func hidesOneOnItsWay() async throws {
    let (started, start) = AsyncStream<Void>.makeStream()
    let (ended, end) = AsyncStream<Void>.makeStream()
    let outbox = ReportOutbox(folder: folder) { _ in
      start.finish()
      for await _ in ended {}
      throw Offline()
    }
    let sending = Task { try await outbox.send(report) }
    for await _ in started {}
    #expect(await outbox.unsent().isEmpty)
    // But it is stored already, in case the app ends now.
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).count == 1)
    end.finish()
    _ = await sending.result
    #expect(await outbox.unsent() == [report])
  }

  @Test func listsTheOldestFirstAndForgets() async {
    let outbox = outbox(Desk(isOpen: false))
    let reports = [3.0, 1, 2].map { ProblemReport(date: start + $0, text: "Report \($0)") }
    for report in reports { _ = try? await outbox.send(report) }
    #expect(await outbox.unsent() == [reports[1], reports[2], reports[0]])
    await outbox.discard(reports[2].id)
    #expect(await outbox.unsent() == [reports[1], reports[0]])
    await outbox.discardAll()
    #expect(await outbox.unsent().isEmpty)
  }

  @Test func sendsWhatItCannotStore() async throws {
    let blocked = FileManager.default.temporaryDirectory.appending(path: "blocked-\(UUID())")
    try Data().write(to: blocked)
    let desk = Desk(isOpen: true)
    let outbox = ReportOutbox(folder: blocked.appending(path: "reports")) { try await desk.take($0) }
    #expect(try await outbox.send(report) == "Thanks")
    #expect(await desk.got == [report])
  }
}

#if os(iOS)
  import UIKit

  @MainActor @Suite(.serialized) struct ShakesTests {
    private final class Focused: UITextField {
      override var isFirstResponder: Bool { true }
    }

    @Test func tellsOfAShakeButNotWhileTextIsEdited() {
      var shaken: [UIWindow] = []
      Shakes.listen { _ in Issue.record("The last listener alone is told.") }
      Shakes.listen { shaken.append($0) }
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))

      window.motionEnded(.motionShake, with: nil)
      #expect(shaken == [window])
      window.motionEnded(.none, with: nil)
      #expect(shaken.count == 1)

      let field = Focused()
      window.addSubview(field)
      window.motionEnded(.motionShake, with: nil)
      #expect(shaken.count == 1)
      field.removeFromSuperview()
      window.motionEnded(.motionShake, with: nil)
      #expect(shaken.count == 2)
    }
  }
#endif
