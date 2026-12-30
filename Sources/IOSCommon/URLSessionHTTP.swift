import Foundation
import Synchronization

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

extension URLSessionConfiguration {
  /// Keeps nothing between requests: no cookies, cache or passwords.
  static var forgetful: URLSessionConfiguration {
    let settings = URLSessionConfiguration.ephemeral
    settings.httpCookieAcceptPolicy = .never
    settings.httpShouldSetCookies = false
    settings.httpCookieStorage = nil
    settings.urlCache = nil
    settings.urlCredentialStorage = nil
    settings.requestCachePolicy = .reloadIgnoringLocalCacheData
    return settings
  }
}

extension URLRequest {
  /// Refuses an address that is not `scheme` with a host.
  init(_ url: URL, only scheme: String, headers: [String: String]) throws(TransportError) {
    guard url.scheme?.lowercased() == scheme, let host = url.host(), !host.isEmpty else {
      throw .insecureAddress
    }
    self.init(url: url)
    for (name, value) in headers { setValue(value, forHTTPHeaderField: name) }
  }
}

/// HTTPS over `URLSession`. Make one and keep it.
///
/// A redirect is not followed: the 3xx is the answer, so a token in a header goes nowhere else.
///
/// A server that streams has to send a `Content-Type`, such as `text/event-stream`: without one Apple's
/// system can hold back the answer until it has about 512 bytes or the end.
public struct URLSessionHTTP: HTTPTransport {
  private let session: URLSession
  private let answers: Answers

  public init() { self.init(.forgetful) }

  init(_ configuration: URLSessionConfiguration) {
    answers = Answers()
    session = URLSession(configuration: configuration, delegate: answers, delegateQueue: nil)
  }

  public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
    let answer = try await stream(request)
    var body = Data()
    for try await piece in answer.body { body.append(piece) }
    // A stream just ends for a cancelled reader: half a body is no answer.
    try Task.checkCancellation()
    return HTTPResponse(status: answer.status, headers: answer.headers, body: body)
  }

  public func stream(_ request: HTTPRequest) async throws -> HTTPStream {
    var wanted = try URLRequest(request.url, only: "https", headers: request.headers)
    wanted.httpMethod = request.method
    wanted.httpBody = request.body
    wanted.timeoutInterval = request.timeout / .seconds(1)
    try Task.checkCancellation()

    let task = session.dataTask(with: wanted)
    let (body, pieces) = AsyncThrowingStream<Data, any Error>.makeStream()
    pieces.onTermination = { reason in
      if case .cancelled = reason { task.cancel() }
    }
    do {
      let head = try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { head in
          answers.expect(task, head: head, pieces: pieces)
          task.resume()
        }
      } onCancel: {
        task.cancel()
      }
      return HTTPStream(status: head.status, headers: head.headers, body: body)
    } catch {
      try Task.checkCancellation()
      throw error
    }
  }
}

/// Hands what the session reports to whoever waits for it.
final class Answers: NSObject, URLSessionDataDelegate {
  struct Head: Sendable {
    var status: Int
    var headers: [String: String]
  }
  private struct Waiting {
    /// Nil once it has been answered.
    var head: CheckedContinuation<Head, any Error>?
    var pieces: AsyncThrowingStream<Data, any Error>.Continuation
  }
  private let waiting = Mutex<[Int: Waiting]>([:])

  func expect(
    _ task: URLSessionTask, head: CheckedContinuation<Head, any Error>,
    pieces: AsyncThrowingStream<Data, any Error>.Continuation
  ) {
    waiting.withLock { $0[task.taskIdentifier] = Waiting(head: head, pieces: pieces) }
  }

  private func takeHead(_ task: URLSessionTask) -> CheckedContinuation<Head, any Error>? {
    waiting.withLock { waiting in
      defer { waiting[task.taskIdentifier]?.head = nil }
      return waiting[task.taskIdentifier]?.head
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    let head = takeHead(dataTask)
    guard let response = response as? HTTPURLResponse else {
      head?.resume(throwing: TransportError.notHTTP)
      return completionHandler(.cancel)
    }
    var headers: [String: String] = [:]
    for (name, value) in response.allHeaderFields {
      if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
    }
    head?.resume(returning: Head(status: response.statusCode, headers: headers))
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    let pieces = waiting.withLock { $0[dataTask.taskIdentifier]?.pieces }
    pieces?.yield(data)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
    guard let left = waiting.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
    left.head?.resume(throwing: error ?? TransportError.notHTTP)
    left.pieces.finish(throwing: error)
  }
}
