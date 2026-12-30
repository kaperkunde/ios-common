import Foundation

/// A safe place for small secrets, each under a key.
public protocol SecretStore: Sendable {
  /// Nil only when there is none. A secret that cannot be read now is an error.
  func read(_ key: String) async throws -> Data?
  func write(_ value: Data, for key: String) async throws
  /// Deleting what is not there is no error.
  func delete(_ key: String) async throws
}

/// Secrets in memory, for tests, previews and what need not outlive the app.
public actor MemorySecretStore: SecretStore {
  private var values: [String: Data]

  public init(_ values: [String: Data] = [:]) { self.values = values }

  public func read(_ key: String) -> Data? { values[key] }
  public func write(_ value: Data, for key: String) { values[key] = value }
  public func delete(_ key: String) { values[key] = nil }
}

/// A store that took the place of earlier ones, such as a keychain with another service name or
/// access group. What only an earlier store holds can still be read.
public struct MovedSecretStore: SecretStore {
  private let current: any SecretStore
  private let earlier: [any SecretStore]

  /// `earlier` is in the order to look in.
  public init(_ current: any SecretStore, earlier: [any SecretStore]) {
    self.current = current
    self.earlier = earlier
  }

  public func read(_ key: String) async throws -> Data? {
    for store in [current] + earlier {
      if let value = try await store.read(key) { return value }
    }
    return nil
  }

  /// Leaves the earlier copy, which is no longer read. It may not be removed here: a keychain
  /// without an access group reaches every group of the app, so also what was just written.
  public func write(_ value: Data, for key: String) async throws {
    try await current.write(value, for: key)
  }

  public func delete(_ key: String) async throws {
    // The current one last: if an earlier one fails, its old secret does not come back into use.
    for store in earlier + [current] { try await store.delete(key) }
  }
}
