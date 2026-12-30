import Foundation

/// What an app keeps of one sign-in: at least a token and when it ends, and whatever its server
/// needs for a new one.
///
/// It is stored as JSON by `JSONEncoder` as it comes, so a type with the property names of what
/// an app stored before reads that too.
public protocol SignIn: Codable, Sendable {
  var accessToken: String { get }
  var expiresAt: Date { get }
}

public enum SignInError: Error, Sendable, Hashable {
  /// There is no sign-in, or the server ended it. The refresh throws this for the latter.
  case signedOut
  /// The store did not take the new sign-in. It is kept in memory, and the next call tries again.
  case notStored
}

/// Holds a sign-in and renews its token.
///
/// However many ask at once, there is one refresh at a time, and nobody gets a new token before
/// it is stored: a refresh token often works only once, so losing the new one is a sign-out.
public actor SignInHolder<Held: SignIn> {
  private enum State {
    case unread
    case signedOut
    case signedIn(Held, stored: Bool)
  }

  private let key: String
  private let secrets: any SecretStore
  private let margin: TimeInterval
  private let now: @Sendable () -> Date
  private let refresh: @Sendable (Held) async throws -> Held

  private var state = State.unread
  /// Another number means another sign-in or token, so what was begun before no longer counts.
  private var version = 0
  private var refreshing: (number: Int, task: Task<Held, any Error>)?
  private var refreshes = 0
  private var lastStep: Task<Void, any Error>?

  /// - Parameters:
  ///   - key: What the sign-in is stored under.
  ///   - margin: A token with no more than this left is renewed before it is given out.
  ///   - refresh: Asks the server for the next sign-in. Throws `SignInError.signedOut` when the
  ///     server says that this one is over, which forgets it. After any other error it is kept.
  ///     It must not ask this holder for a token.
  public init(
    key: String, secrets: any SecretStore, margin: Duration = .seconds(60),
    now: @escaping @Sendable () -> Date = { Date() },
    refresh: @escaping @Sendable (Held) async throws -> Held
  ) {
    self.key = key
    self.secrets = secrets
    self.margin = margin / .seconds(1)
    self.now = now
    self.refresh = refresh
  }

  /// The sign-in as it is, without a refresh; nil when signed out. Throws when the store cannot
  /// be read now, which is not the same as signed out.
  public func current() async throws -> Held? {
    try await load()
    guard case .signedIn(let held, _) = state else { return nil }
    return held
  }

  /// Takes a new sign-in in place of the one there is.
  public func adopt(_ new: Held) async throws {
    replace(with: .signedIn(new, stored: false))
    _ = try await storedSignIn()
  }

  /// A token that works. When a refresh fails for another reason than a sign-out, that is the
  /// old one for as long as it lasts, and then the refresh's own error.
  public func accessToken() async throws -> String {
    let held = try await storedSignIn()
    let left = held.expiresAt.timeIntervalSince(now())
    if left > margin { return held.accessToken }
    do {
      return try await renewed(held).accessToken
    } catch where !(error is SignInError) && held.expiresAt > now() {
      return held.accessToken
    }
  }

  /// A token for another try, after the server did not take `rejected`.
  public func accessToken(replacing rejected: String) async throws -> String {
    let held = try await storedSignIn()
    // Somebody else was first.
    if held.accessToken != rejected { return try await accessToken() }
    return try await renewed(held).accessToken
  }

  /// Forgets the sign-in, and returns it so that the app can end it on the server too.
  @discardableResult
  public func signOut() async -> Held? {
    let held = try? await current()
    await forget()
    return held
  }

  private func replace(with new: State) {
    version += 1
    refreshing = nil
    state = new
  }

  private func forget() async {
    replace(with: .signedOut)
    try? await inOrder { [secrets, key] in try await secrets.delete(key) }
  }

  private func load() async throws {
    guard case .unread = state else { return }
    let data = try await secrets.read(key)
    // Something may have happened during the read.
    guard case .unread = state else { return }
    let held = data.flatMap { try? JSONDecoder().decode(Held.self, from: $0) }
    state = held.map { .signedIn($0, stored: true) } ?? .signedOut
  }

  private func storedSignIn() async throws -> Held {
    try await load()
    while case .signedIn(let held, stored: false) = state {
      let began = version
      do {
        let data = try JSONEncoder().encode(held)
        try await inOrder { [secrets, key] in try await secrets.write(data, for: key) }
      } catch {
        // If it was replaced meanwhile, what matters is whether the new one can be stored.
        if version == began { throw SignInError.notStored }
      }
      if version == began { state = .signedIn(held, stored: true) }
    }
    guard case .signedIn(let held, _) = state else { throw SignInError.signedOut }
    return held
  }

  /// One change of the store after another, so that a slow write cannot undo a later sign-out.
  private func inOrder(_ step: @escaping @Sendable () async throws -> Void) async throws {
    let before = lastStep
    let task = Task {
      _ = await before?.result
      try await step()
    }
    lastStep = task
    try await task.value
  }

  private func renewed(_ held: Held) async throws -> Held {
    if let refreshing { return try await refreshing.task.value }
    refreshes += 1
    let (number, began) = (refreshes, version)
    // A task of its own: the server's answer is not lost when the one who asked is cancelled.
    let task = Task {
      defer { if refreshing?.number == number { refreshing = nil } }
      return try await renew(held, began)
    }
    refreshing = (number, task)
    return try await task.value
  }

  private func renew(_ held: Held, _ began: Int) async throws -> Held {
    let result: Result<Held, any Error>
    do { result = .success(try await refresh(held)) } catch { result = .failure(error) }
    // Signed out or in again meanwhile: this answer is about a sign-in that is gone.
    guard version == began else { return try await storedSignIn() }
    switch result {
    case .success(let new):
      version += 1
      state = .signedIn(new, stored: false)
      return try await storedSignIn()
    case .failure(let error):
      if case SignInError.signedOut = error { await forget() }
      throw error
    }
  }
}
