import Foundation
import Synchronization
import Testing

@testable import IOSCommon

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Answers in place of a server, by the address's path. No request leaves the machine.
private final class StandIn: URLProtocol {
  static let stopped = Mutex<Set<String>>([])

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() { Self.stopped.withLock { _ = $0.insert(request.url!.path) } }

  override func startLoading() {
    let url = request.url!
    func head(_ status: Int, _ headers: [String: String] = [:]) {
      let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }
    switch url.path {
    case "/echo":
      head(404, ["X-Method": request.httpMethod ?? "", "X-Token": request.value(forHTTPHeaderField: "Token") ?? ""])
      client?.urlProtocol(self, didLoad: Data("not ".utf8))
      client?.urlProtocol(self, didLoad: Data("here".utf8))
      client?.urlProtocolDidFinishLoading(self)
    case "/open":
      // Without a type Apple's system holds the first bytes back to guess one, as it does for a server.
      head(200, ["Content-Type": "text/event-stream"])
      client?.urlProtocol(self, didLoad: Data("first".utf8))
    case "/silent": break
    default: client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
    }
  }

  static var http: URLSessionHTTP {
    let settings = URLSessionConfiguration.forgetful
    settings.protocolClasses = [StandIn.self]
    return URLSessionHTTP(settings)
  }
}

@Suite(.timeLimit(.minutes(1))) struct URLSessionHTTPTests {
  @Test func anErrorStatusIsAnAnswer() async throws {
    let answer = try await StandIn.http.send(
      HTTPRequest(URL(string: "https://test.example/echo")!, method: "PUT", headers: ["Token": "t"]))
    #expect(answer.status == 404)
    #expect(answer.headers["x-method"] == "PUT")
    #expect(answer.headers["x-token"] == "t")
    #expect(answer.body == Data("not here".utf8))
  }

  @Test func noAnswerIsAnError() async {
    await #expect(throws: URLError.self) {
      try await StandIn.http.send(HTTPRequest(URL(string: "https://test.example/nobody")!))
    }
  }

  @Test(arguments: ["http://test.example/echo", "file:///echo", "https:/echo", "wss://test.example/echo"])
  func onlyHTTPS(_ address: String) async {
    await #expect(throws: TransportError.insecureAddress) {
      try await StandIn.http.send(HTTPRequest(URL(string: address)!))
    }
  }

  @Test func piecesArriveWhileTheAnswerIsOpenAndLettingGoEndsIt() async throws {
    let http = StandIn.http
    let reader = Task {
      for try await piece in try await http.stream(HTTPRequest(URL(string: "https://test.example/open")!)).body {
        return piece
      }
      return Data()
    }
    #expect(try await reader.value == Data("first".utf8))
    while !StandIn.stopped.withLock({ $0.contains("/open") }) { try await Task.sleep(for: .milliseconds(5)) }
  }

  @Test func aCancelledRequestEnds() async throws {
    let http = StandIn.http
    let asker = Task { try await http.send(HTTPRequest(URL(string: "https://test.example/silent")!)) }
    try await Task.sleep(for: .milliseconds(50))
    asker.cancel()
    await #expect(throws: CancellationError.self) { try await asker.value }
  }

  @Test func aRedirectIsNotFollowed() async {
    let url = URL(string: "https://test.example/")!
    let session = URLSession(configuration: .forgetful)
    let next = await withCheckedContinuation { next in
      Answers().urlSession(
        session, task: session.dataTask(with: url),
        willPerformHTTPRedirection: HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!,
        newRequest: URLRequest(url: url), completionHandler: { next.resume(returning: $0) })
    }
    #expect(next == nil)
  }
}

@Test func aStandInThatAnswersWholeCanBeStreamed() async throws {
  struct Whole: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
      HTTPResponse(status: 201, headers: ["a": "b"], body: Data("all".utf8))
    }
  }
  let answer = try await Whole().stream(HTTPRequest(URL(string: "https://test.example")!))
  #expect(answer.status == 201 && answer.headers == ["a": "b"])
  #expect(try await answer.body.reduce(Data(), +) == Data("all".utf8))
}

#if canImport(Darwin)
  @Test(arguments: ["ws://test.example", "https://test.example"])
  func onlySecureWebSockets(_ address: String) async {
    await #expect(throws: TransportError.insecureAddress) {
      _ = try await URLSessionWebSocket().connect(to: URL(string: address)!)
    }
  }
#endif
