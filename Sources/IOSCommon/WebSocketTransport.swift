import Foundation

public protocol WebSocketTransport: Sendable {
  /// `protocols` are the subprotocols to offer, best first.
  func connect(to url: URL, headers: [String: String], protocols: [String]) async throws
    -> any WebSocketConnection
}

extension WebSocketTransport {
  public func connect(to url: URL, headers: [String: String] = [:]) async throws -> any WebSocketConnection {
    try await connect(to: url, headers: headers, protocols: [])
  }

  public func connect(to url: URL, protocols: [String]) async throws -> any WebSocketConnection {
    try await connect(to: url, headers: [:], protocols: protocols)
  }
}

public protocol WebSocketConnection: Sendable {
  func send(_ text: String) async throws
  /// The next message, or nil once either side has closed the connection. Throws when it broke.
  func receive() async throws -> String?
  func close() async
}
