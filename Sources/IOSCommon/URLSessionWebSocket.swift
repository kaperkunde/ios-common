// Apple only: not every Linux build of Foundation can open a WebSocket.
#if canImport(Darwin)
  import Foundation

  /// WebSockets over TLS with `URLSession`. Make one and keep it.
  public struct URLSessionWebSocket: WebSocketTransport {
    private let session: URLSession
    private let largestMessage: Int

    /// A message over `largestMessage` bytes ends the connection with an error.
    public init(largestMessage: Int = 16 << 20) {
      self.largestMessage = largestMessage
      session = URLSession(configuration: .forgetful, delegate: Answers(), delegateQueue: nil)
    }

    /// Does not wait for the server: when it refuses, the first `send` or `receive` throws.
    public func connect(to url: URL, headers: [String: String], protocols: [String]) async throws
      -> any WebSocketConnection
    {
      var request = try URLRequest(url, only: "wss", headers: headers)
      if !protocols.isEmpty {
        request.setValue(protocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
      }
      let task = session.webSocketTask(with: request)
      task.maximumMessageSize = largestMessage
      task.resume()
      return Connection(task: task)
    }

    private struct Connection: WebSocketConnection {
      let task: URLSessionWebSocketTask

      func send(_ text: String) async throws {
        do { try await task.send(.string(text)) } catch { throw reason(for: error) }
      }

      func receive() async throws -> String? {
        do {
          // The task's own `receive` does not end when its caller is cancelled.
          let message = try await withTaskCancellationHandler {
            try await task.receive()
          } onCancel: {
            task.cancel(with: .goingAway, reason: nil)
          }
          return switch message {
          case .string(let text): text
          case .data(let data): String(decoding: data, as: UTF8.self)
          @unknown default: ""
          }
        } catch {
          try Task.checkCancellation()
          let reason = reason(for: error)
          // There is a close code only after a closing message, whoever sent it.
          if !(reason is TransportError), task.closeCode != .invalid { return nil }
          throw reason
        }
      }

      func close() async { task.cancel(with: .normalClosure, reason: nil) }

      /// The server's refusal, when that is why `error` came.
      private func reason(for error: any Error) -> any Error {
        guard let answer = task.response as? HTTPURLResponse, answer.statusCode != 101 else { return error }
        return TransportError.refused(status: answer.statusCode)
      }
    }
  }
#endif
