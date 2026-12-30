import Foundation
import Testing

@testable import IOSCommon

private struct Locked: Error {}
private struct LockedStore: SecretStore {
  func read(_ key: String) async throws -> Data? { throw Locked() }
  func write(_ value: Data, for key: String) async throws { throw Locked() }
  func delete(_ key: String) async throws { throw Locked() }
}

@Suite struct MovedSecretStoreTests {
  let old = Data("old".utf8)
  let new = Data("new".utf8)

  @Test func anEarlierSecretIsReadUntilThereIsANewOne() async throws {
    let (before, now) = (MemorySecretStore(["key": old]), MemorySecretStore())
    let store = MovedSecretStore(now, earlier: [MemorySecretStore(), before])
    #expect(try await store.read("key") == old)
    #expect(try await store.read("other") == nil)
    try await store.write(new, for: "key")
    #expect(try await store.read("key") == new)
    #expect(await now.read("key") == new)
  }

  @Test func aDeletedSecretDoesNotComeBack() async throws {
    let (before, now) = (MemorySecretStore(["key": old]), MemorySecretStore(["key": new]))
    let store = MovedSecretStore(now, earlier: [before])
    try await store.delete("key")
    #expect(try await store.read("key") == nil)
    #expect(await before.read("key") == nil)
  }

  @Test func aStoreThatCannotAnswerIsNotEmpty() async throws {
    let now = MemorySecretStore(["key": new])
    await #expect(throws: Locked.self) {
      try await MovedSecretStore(MemorySecretStore(), earlier: [LockedStore()]).read("key")
    }
    await #expect(throws: Locked.self) {
      try await MovedSecretStore(now, earlier: [LockedStore()]).delete("key")
    }
    #expect(await now.read("key") == new)
  }
}

#if canImport(Security)
  import Security

  @Suite struct KeychainStoreTests {
    /// Without a host app the system can refuse a test the keychain.
    static let works =
      SecItemCopyMatching(KeychainStore(service: "probe").item("probe") as CFDictionary, nil)
      != errSecMissingEntitlement

    @Test func onlyAGroupThatWasGivenIsAskedFor() {
      #expect(KeychainStore(service: "one").item("key")[kSecAttrAccessGroup] == nil)
      let item = KeychainStore(service: "one", accessGroup: "group").item("key")
      #expect(item[kSecAttrAccessGroup] as? String == "group")
      #expect(item[kSecAttrService] as? String == "one")
      #expect(item[kSecAttrAccount] as? String == "key")
    }

    @Test func aLockedDeviceIsToldApart() {
      #expect(KeychainError(status: errSecInteractionNotAllowed).isLocked)
      #expect(!KeychainError(status: errSecMissingEntitlement).isLocked)
    }

    @Test(.enabled(if: works, "needs a host app")) func thereAndBack() async throws {
      let store = KeychainStore(service: "test.\(UUID())")
      #expect(try await store.read("key") == nil)
      try await store.write(Data("one".utf8), for: "key")
      try await store.write(Data("two".utf8), for: "key")
      #expect(try await store.read("key") == Data("two".utf8))
      try await store.delete("key")
      try await store.delete("key")
      #expect(try await store.read("key") == nil)
    }

    /// Stored with the fewest attributes an app can have used.
    @Test(.enabled(if: works, "needs a host app")) func aPlainOlderItemIsRead() async throws {
      let service = "test.\(UUID())"
      let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "key",
        kSecValueData: Data("old".utf8),
      ]
      #expect(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
      let store = KeychainStore(service: service)
      #expect(try await store.read("key") == Data("old".utf8))
      try await store.write(Data("new".utf8), for: "key")
      #expect(try await store.read("key") == Data("new".utf8))
      try await store.delete("key")
      #expect(try await store.read("key") == nil)
    }
  }
#endif
