import Foundation
import Synchronization
import Testing

@testable import IOSCommon

private struct Pass: SignIn, Equatable {
  var accessToken: String
  var expiresAt: Date
  var renewal: String
}

private let start = Date(timeIntervalSinceReferenceDate: 0)

private func pass(_ number: Int, lasts seconds: TimeInterval) -> Pass {
  Pass(accessToken: "token\(number)", expiresAt: start + seconds, renewal: "renewal\(number)")
}

private struct NoNetwork: Error, Equatable {}
private struct Full: Error {}

/// Can refuse writes, and hold one back until it is let go.
private actor StubbornStore: SecretStore {
  private(set) var values: [String: Data] = [:]
  private var refuses = false
  private var holds = false
  private var held: CheckedContinuation<Void, Never>?

  func refuse(_ on: Bool) { refuses = on }
  func holdNextWrite() { holds = true }
  func waitUntilHeld() async { while held == nil { await Task.yield() } }
  func letGo() {
    held?.resume()
    held = nil
  }

  func read(_ key: String) throws -> Data? {
    if refuses { throw Full() }
    return values[key]
  }
  func write(_ value: Data, for key: String) async throws {
    if refuses { throw Full() }
    if holds {
      holds = false
      await withCheckedContinuation { held = $0 }
    }
    values[key] = value
  }
  func delete(_ key: String) { values[key] = nil }
}

/// The server's side: counts what it is asked, and answers when told to.
private final class Server: Sendable {
  private let state: Mutex<(asked: [String], open: Bool)>
  private let answer: @Sendable (Int) throws -> Pass

  init(open: Bool = true, _ answer: @escaping @Sendable (Int) throws -> Pass) {
    state = Mutex((asked: [], open: open))
    self.answer = answer
  }

  var asked: [String] { state.withLock { $0.asked } }
  func open() { state.withLock { $0.open = true } }
  func waitUntilAsked() async { while asked.isEmpty { await Task.yield() } }

  func renew(_ held: Pass) async throws -> Pass {
    let count = state.withLock { state in
      state.asked.append(held.renewal)
      return state.asked.count
    }
    while !state.withLock({ $0.open }) { await Task.yield() }
    return try answer(count)
  }
}

private func holder(
  _ store: any SecretStore, _ server: Server, at seconds: TimeInterval = 0
) -> SignInHolder<Pass> {
  SignInHolder(key: "sign-in", secrets: store, now: { start + seconds }, refresh: server.renew)
}

@Suite(.timeLimit(.minutes(1))) struct SignInHolderTests {
  @Test func aTokenWithTimeLeftIsGivenAsItIs() async throws {
    let server = Server { _ in throw NoNetwork() }
    let holder = holder(MemorySecretStore(), server)
    try await holder.adopt(pass(1, lasts: 61))
    #expect(try await holder.accessToken() == "token1")
    #expect(server.asked.isEmpty)
  }

  @Test func manyAskersShareOneRefresh() async throws {
    let server = Server(open: false) { _ in pass(2, lasts: 3600) }
    let holder = holder(MemorySecretStore(), server)
    try await holder.adopt(pass(1, lasts: 60))
    let askers = (0..<20).map { _ in Task { try await holder.accessToken() } }
    await server.waitUntilAsked()
    server.open()
    for asker in askers { #expect(try await asker.value == "token2") }
    #expect(server.asked == ["renewal1"])
  }

  @Test func aCancelledAskerDoesNotLoseTheAnswer() async throws {
    let store = MemorySecretStore()
    let server = Server(open: false) { _ in pass(2, lasts: 3600) }
    let holder = holder(store, server)
    try await holder.adopt(pass(1, lasts: 10))
    let asker = Task { try await holder.accessToken() }
    await server.waitUntilAsked()
    asker.cancel()
    server.open()
    _ = await asker.result
    #expect(try await holder.accessToken() == "token2")
    #expect(server.asked.count == 1)
  }

  @Test func aNewTokenIsStoredBeforeItIsGiven() async throws {
    let store = StubbornStore()
    let server = Server { _ in pass(2, lasts: 3600) }
    let holder = holder(store, server)
    try await holder.adopt(pass(1, lasts: 10))
    await store.refuse(true)
    await #expect(throws: SignInError.notStored) { try await holder.accessToken() }
    await #expect(throws: SignInError.notStored) { try await holder.accessToken() }
    await store.refuse(false)
    #expect(try await holder.accessToken() == "token2")
    #expect(server.asked.count == 1)
    let kept = try #require(await store.values["sign-in"])
    #expect(try JSONDecoder().decode(Pass.self, from: kept) == pass(2, lasts: 3600))
  }

  @Test func theServerEndsASignIn() async throws {
    let store = MemorySecretStore()
    let server = Server { _ in throw SignInError.signedOut }
    let holder = holder(store, server)
    try await holder.adopt(pass(1, lasts: 30))
    for _ in 0..<2 { await #expect(throws: SignInError.signedOut) { try await holder.accessToken() } }
    #expect(server.asked.count == 1)
    #expect(await store.read("sign-in") == nil)
  }

  @Test(arguments: [(29.0, true), (31.0, false)])
  func withoutTheServerTheOldTokenServesUntilItEnds(at seconds: Double, works: Bool) async throws {
    let store = MemorySecretStore()
    let holder = holder(store, Server { _ in throw NoNetwork() }, at: seconds)
    try await holder.adopt(pass(1, lasts: 30))
    if works {
      #expect(try await holder.accessToken() == "token1")
    } else {
      await #expect(throws: NoNetwork()) { try await holder.accessToken() }
    }
    #expect(await store.read("sign-in") != nil)
  }

  @Test func aRejectedTokenIsReplacedOnce() async throws {
    let server = Server { _ in pass(2, lasts: 3600) }
    let holder = holder(MemorySecretStore(), server)
    try await holder.adopt(pass(1, lasts: 3600))
    #expect(try await holder.accessToken(replacing: "token1") == "token2")
    #expect(try await holder.accessToken(replacing: "token1") == "token2")
    #expect(server.asked.count == 1)
  }

  @Test func whatWasStoredEarlierIsReadAgain() async throws {
    let json = #"{"accessToken":"token7","expiresAt":3600,"renewal":"renewal7"}"#
    let store = MemorySecretStore(["sign-in": Data(json.utf8)])
    let holder = holder(store, Server { _ in throw NoNetwork() })
    #expect(try await holder.current() == pass(7, lasts: 3600))
    #expect(try await holder.accessToken() == "token7")
  }

  @Test func aStoreThatCannotBeReadIsNotASignOut() async throws {
    let store = StubbornStore()
    let server = Server { _ in throw NoNetwork() }
    try await holder(store, server).adopt(pass(1, lasts: 3600))
    let again = holder(store, server)
    await store.refuse(true)
    await #expect(throws: Full.self) { try await again.current() }
    await #expect(throws: Full.self) { try await again.accessToken() }
    await store.refuse(false)
    #expect(try await again.accessToken() == "token1")
  }

  @Test func aSignOutDuringARefreshStands() async throws {
    let store = MemorySecretStore()
    let server = Server(open: false) { _ in pass(2, lasts: 3600) }
    let holder = holder(store, server)
    try await holder.adopt(pass(1, lasts: 10))
    let asker = Task { try await holder.accessToken() }
    await server.waitUntilAsked()
    #expect(await holder.signOut() == pass(1, lasts: 10))
    server.open()
    await #expect(throws: SignInError.signedOut) { try await asker.value }
    #expect(try await holder.current() == nil)
    #expect(await store.read("sign-in") == nil)
  }

  @Test func aNewSignInDuringARefreshStands() async throws {
    // The old sign-in's end must not end the new one.
    let server = Server(open: false) { _ in throw SignInError.signedOut }
    let holder = holder(MemorySecretStore(), server)
    try await holder.adopt(pass(1, lasts: 10))
    let asker = Task { try await holder.accessToken() }
    await server.waitUntilAsked()
    try await holder.adopt(pass(5, lasts: 3600))
    server.open()
    #expect(try await asker.value == "token5")
    #expect(try await holder.accessToken() == "token5")
  }

  @Test func aSlowWriteDoesNotUndoASignOut() async throws {
    let store = StubbornStore()
    let holder = holder(store, Server { _ in throw NoNetwork() })
    await store.holdNextWrite()
    let signIn = Task { try await holder.adopt(pass(1, lasts: 3600)) }
    await store.waitUntilHeld()
    let signOut = Task { await holder.signOut() }
    while try await holder.current() != nil { await Task.yield() }
    await store.letGo()
    _ = await signOut.value
    await #expect(throws: SignInError.signedOut) { try await signIn.value }
    #expect(await store.values.isEmpty)
  }
}
