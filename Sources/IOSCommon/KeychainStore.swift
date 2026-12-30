#if canImport(Security)
  import Foundation
  import Security

  /// The keychain answered something else than yes or no.
  public struct KeychainError: Error, Sendable, Hashable {
    public var status: OSStatus

    public init(status: OSStatus) { self.status = status }

    /// The device has not been unlocked since it started. The secret is there: try again later.
    public var isLocked: Bool { status == errSecInteractionNotAllowed }
  }

  /// Secrets in the keychain, as generic passwords with the key as the account.
  ///
  /// They can be read from the first unlock on, so also behind a locked screen. They stay on this
  /// device: not synced, and not in a backup that another device can use.
  public struct KeychainStore: SecretStore {
    private let service: String
    private let accessGroup: String?

    /// `accessGroup` is for secrets shared between apps or extensions, and has to be in the app's
    /// entitlements. Without one, a new secret goes to the app's default group, and an existing
    /// one is found in any group that the app may use.
    public init(service: String, accessGroup: String? = nil) {
      self.service = service
      self.accessGroup = accessGroup
    }

    func item(_ key: String) -> [CFString: Any] {
      var item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: service,
        kSecAttrAccount: key,
        kSecAttrSynchronizable: false,
        kSecUseDataProtectionKeychain: true,
      ]
      if let accessGroup { item[kSecAttrAccessGroup] = accessGroup }
      return item
    }

    public func read(_ key: String) async throws -> Data? {
      let query = item(key).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
      var found: CFTypeRef?
      switch SecItemCopyMatching(query as CFDictionary, &found) {
      case errSecSuccess:
        guard let data = found as? Data else { throw KeychainError(status: errSecDecode) }
        return data
      case errSecItemNotFound: return nil
      case let status: throw KeychainError(status: status)
      }
    }

    public func write(_ value: Data, for key: String) async throws {
      let content: [CFString: Any] = [
        kSecValueData: value,
        kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ]
      var status = SecItemUpdate(item(key) as CFDictionary, content as CFDictionary)
      if status == errSecItemNotFound {
        status = SecItemAdd(item(key).merging(content) { $1 } as CFDictionary, nil)
      }
      // Somebody else added it in between.
      if status == errSecDuplicateItem {
        status = SecItemUpdate(item(key) as CFDictionary, content as CFDictionary)
      }
      guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete(_ key: String) async throws {
      let status = SecItemDelete(item(key) as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
  }
#endif
