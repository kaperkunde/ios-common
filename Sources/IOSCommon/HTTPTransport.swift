import Foundation

public struct HTTPRequest: Sendable, Hashable {
  public var method: String
  public var url: URL
  public var headers: [String: String]
  public var body: Data?
  /// How long the server may be silent, not how long the whole answer may take.
  public var timeout: Duration

  public init(
    _ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
    timeout: Duration = .seconds(30)
  ) {
    self.method = method
    self.url = url
    self.headers = headers
    self.body = body
    self.timeout = timeout
  }
}

public struct HTTPResponse: Sendable, Hashable {
  public var status: Int
  /// Names in lower case.
  public var headers: [String: String]
  public var body: Data

  public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
    self.status = status
    self.headers = headers
    self.body = body
  }
}

/// An answer whose body is still coming in.
public struct HTTPStream: Sendable {
  public var status: Int
  /// Names in lower case.
  public var headers: [String: String]
  /// Pieces as they arrive, cut anywhere. Letting go of it ends the request.
  public var body: AsyncThrowingStream<Data, any Error>

  public init(status: Int, headers: [String: String] = [:], body: AsyncThrowingStream<Data, any Error>) {
    self.status = status
    self.headers = headers
    self.body = body
  }
}

/// Throws only when there is no answer: an error status is an answer.
public protocol HTTPTransport: Sendable {
  func send(_ request: HTTPRequest) async throws -> HTTPResponse
  func stream(_ request: HTTPRequest) async throws -> HTTPStream
}

extension HTTPTransport {
  /// For a stand-in that only answers whole: its answer as a stream of one piece.
  public func stream(_ request: HTTPRequest) async throws -> HTTPStream {
    let whole = try await send(request)
    return HTTPStream(
      status: whole.status, headers: whole.headers,
      body: AsyncThrowingStream { continuation in
        if !whole.body.isEmpty { continuation.yield(whole.body) }
        continuation.finish()
      })
  }
}

/// What the transports throw themselves. Anything else comes from the system, such as `URLError`.
public enum TransportError: Error, Sendable, Hashable {
  /// Not an address over TLS with a host. Nothing was sent.
  case insecureAddress
  /// The answer is not HTTP.
  case notHTTP
  /// The server answered a WebSocket's opening request with this HTTP status.
  case refused(status: Int)
}
