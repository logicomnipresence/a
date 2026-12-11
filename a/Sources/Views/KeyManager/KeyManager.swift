// a

import Combine
import KeychainSwift
/// Keychain Swift Library for safe key storage
import SwiftUI

// MARK: - Key Manager Module

class KeyManager: ObservableObject {

  private static let storedKeysIndexKey = "keys"
  private static let selectedKeychainKey = "selectedKey"

  /// Data structure for key in keychain
  let objectWillChange = ObservableObjectPublisher()

  private(set) var storedKeys: [String] = []
  private(set) var selectedKey: String = ""
  private(set) var pendingKeypair: Keypair = generate_new_keypair()
  private var cachedSelectedPrivateKeyHex: String?
  private(set) var selectedPublicKeyHex: String?

  /// Initialize KeychainSwift instance
  private let keychain = KeychainSwift()

  init() {
    loadKeys()
  }

  /// Check if a String is a valid bech 32 encoded key
  func isValidBech32EncodedKey(_ key: String) -> Bool {
    normalizedKey(key) != nil
  }

  /// Delete all keys from keychain and update de list
  func deleteAllKeys() {
    let previousSelectedKey = selectedKey
    for key in storedKeys {
      keychain.delete(key)
    }
    keychain.delete(Self.storedKeysIndexKey)
    keychain.delete(Self.selectedKeychainKey)

    objectWillChange.send()
    storedKeys = []
    pendingKeypair = generate_new_keypair()
    setSelectedKey("")
    logStateChange(action: "delete-all", previousSelectedKey: previousSelectedKey)
  }

  /// Delete a key from the keychain and the storedKeys published object array
  func deleteKey(_ key: String) {
    let previousSelectedKey = selectedKey
    let updatedKeys = storedKeys.filter { $0 != key }
    let updatedSelectedKey = selectedKey == key ? updatedKeys.first ?? "" : selectedKey

    /// Remove the key from the keychain
    keychain.delete(key)
    /// Update the storedKeys array in the keychain
    persistStoredKeysIndex(updatedKeys)

    if updatedSelectedKey.isEmpty {
      keychain.delete(Self.selectedKeychainKey)
    } else {
      keychain.set(updatedSelectedKey, forKey: Self.selectedKeychainKey)
    }

    objectWillChange.send()
    storedKeys = updatedKeys
    if updatedKeys.isEmpty {
      pendingKeypair = generate_new_keypair()
    }
    setSelectedKey(updatedSelectedKey)
    logStateChange(action: "delete", previousSelectedKey: previousSelectedKey)
  }

  /// Load stored keys
  func loadKeys() {
    let previousSelectedKey = selectedKey
    let loadedKeys: [String]
    if let serializedKeys = keychain.get(Self.storedKeysIndexKey), !serializedKeys.isEmpty {
      loadedKeys = serializedKeys
        .split(separator: ",")
        .map(String.init)
        .filter { normalizedKey($0) != nil }
    } else {
      loadedKeys = keychain.allKeys
        .filter { $0 != Self.storedKeysIndexKey && $0 != Self.selectedKeychainKey }
        .filter { normalizedKey($0) != nil }
    }

    persistStoredKeysIndex(loadedKeys)

    let loadedSelectedKey: String
    if let selectedKey = keychain.get(Self.selectedKeychainKey),
      loadedKeys.contains(selectedKey)
    {
      loadedSelectedKey = selectedKey
    } else {
      loadedSelectedKey = loadedKeys.first ?? ""
      if loadedSelectedKey.isEmpty {
        keychain.delete(Self.selectedKeychainKey)
      } else {
        keychain.set(loadedSelectedKey, forKey: Self.selectedKeychainKey)
      }
    }

    guard storedKeys != loadedKeys || selectedKey != loadedSelectedKey else {
      logStateChange(action: "load-no-change", previousSelectedKey: previousSelectedKey)
      return
    }

    objectWillChange.send()
    storedKeys = loadedKeys
    setSelectedKey(loadedSelectedKey)
    logStateChange(action: "load", previousSelectedKey: previousSelectedKey)
  }

  /// Store keys in keychain as a single string
  @discardableResult
  func saveKey(_ key: String) -> Bool {
    /// Delete empty spaces, and lowercase the string
    guard let newKey = normalizedKey(key) else {
      print("Invalid key")
      return false
    }

    let previousSelectedKey = selectedKey
    var updatedKeys = storedKeys

    /// Check to avoid duplication
    if !updatedKeys.contains(where: { $0 == newKey }) {
      /// Append new key to the keys array
      updatedKeys.append(newKey)
      /// Saves the new key as a value under its own keychain key
      keychain.set(newKey, forKey: newKey)
    } else {
      /// Duplicated public key
      print("Key already exist")
    }

    persistStoredKeysIndex(updatedKeys)
    keychain.set(newKey, forKey: Self.selectedKeychainKey)

    objectWillChange.send()
    storedKeys = updatedKeys
    setSelectedKey(newKey)
    logStateChange(action: "save", previousSelectedKey: previousSelectedKey)
    return true
  }

  func selectKey(_ key: String) {
    let previousSelectedKey = selectedKey
    guard !key.isEmpty else {
      keychain.delete(Self.selectedKeychainKey)
      guard !selectedKey.isEmpty else {
        logStateChange(action: "select-empty-no-change", previousSelectedKey: previousSelectedKey)
        return
      }
      objectWillChange.send()
      setSelectedKey("")
      logStateChange(action: "select-empty", previousSelectedKey: previousSelectedKey)
      return
    }

    guard storedKeys.contains(key) else { return }
    guard selectedKey != key else {
      logStateChange(action: "select-no-change", previousSelectedKey: previousSelectedKey)
      return
    }
    keychain.set(key, forKey: Self.selectedKeychainKey)
    objectWillChange.send()
    setSelectedKey(key)
    logStateChange(action: "select", previousSelectedKey: previousSelectedKey)
  }

  func normalizedKey(_ key: String) -> String? {
    let normalized = key
      .components(separatedBy: .whitespacesAndNewlines)
      .joined()
      .lowercased()
    guard normalized.count == 63, let decoded = decode_bech32_key(normalized) else {
      return nil
    }

    if case .sec(let privKeyHex) = decoded,
      privkey_to_pubkey(privkey: privKeyHex) == nil
    {
      return nil
    }

    return normalized
  }

  func isStored(_ key: String) -> Bool {
    guard let normalized = normalizedKey(key) else { return false }
    return storedKeys.contains(normalized)
  }

  func privateKeyHex(for key: String) -> String? {
    guard let normalized = normalizedKey(key),
      let decoded = decode_bech32_key(normalized)
    else {
      return nil
    }

    if case .sec(let privateKeyHex) = decoded {
      return privateKeyHex
    }

    return nil
  }

  var selectedPrivateKeyHex: String? {
    cachedSelectedPrivateKeyHex
  }

  /// The active identity is known by its public key only: it can read, not sign.
  var isReadOnlyIdentity: Bool {
    selectedPublicKeyHex != nil && cachedSelectedPrivateKeyHex == nil
  }

  static let readOnlyMessage = "This account is read-only. To interact, add its private key in Keys."

  /// What the key sheet offers when the person opens it: a read-only identity
  /// adds its own private key; only a device without any identity creates a
  /// new key pair.
  var keyCreationModeForSigning: KeyCreationMode {
    isReadOnlyIdentity ? .importExisting : .generate
  }

  /// An action needs to sign and there is no private key. A read-only identity
  /// is told so in a passing message instead of being sent to create another
  /// key pair; without any identity, `presentKeySheet` offers to create one.
  /// Buttons that explicitly add a key open the sheet directly.
  func requestSigningKey(presentKeySheet: () -> Void) {
    if isReadOnlyIdentity {
      EfimerousManager.shared.showMessage(Self.readOnlyMessage)
    } else {
      presentKeySheet()
    }
  }

  /// The public key of every key stored on this device.
  var storedPublicKeyHexes: [String] {
    storedKeys.compactMap { publicKeyHex(for: $0) }
  }

  func publicKeyHex(for key: String) -> String? {
    if key == selectedKey {
      return selectedPublicKeyHex
    }
    return PublicKeyIdentity.publicKeyHex(from: key)
  }

  private func setSelectedKey(_ key: String) {
    selectedKey = key

    guard let decoded = decode_bech32_key(key) else {
      cachedSelectedPrivateKeyHex = nil
      selectedPublicKeyHex = nil
      return
    }

    switch decoded {
    case .pub(let publicKeyHex):
      cachedSelectedPrivateKeyHex = nil
      selectedPublicKeyHex = publicKeyHex
    case .sec(let privateKeyHex):
      cachedSelectedPrivateKeyHex = privateKeyHex
      selectedPublicKeyHex = privkey_to_pubkey(privkey: privateKeyHex)
    }
  }

  func regeneratePendingKeypair() {
    objectWillChange.send()
    pendingKeypair = generate_new_keypair()
    #if DEBUG
      print("[KeyManager] action=rotate-pending-key")
    #endif
  }

  var pendingPublicKey: String {
    pendingKeypair.pubkey_bech32
  }

  func publicKey(for key: String) -> String? {
    guard let publicKeyHex = publicKeyHex(for: key) else { return nil }
    return bech32_pubkey(publicKeyHex) ?? publicKeyHex
  }

  func keyKindDescription(for key: String) -> String {
    guard let normalized = normalizedKey(key),
      let decoded = decode_bech32_key(normalized)
    else {
      return "Invalid key"
    }

    switch decoded {
    case .pub:
      return "Public Key"
    case .sec:
      return "Private Key"
    }
  }

  /// What a stored key lets the person do, for lists that already show a name
  /// next to it: a private key signs, a public key only reads.
  func keyAccessDescription(for key: String) -> String {
    guard let normalized = normalizedKey(key),
      let decoded = decode_bech32_key(normalized)
    else {
      return "Invalid key"
    }

    switch decoded {
    case .pub:
      return "Read-only"
    case .sec:
      return "Private Key"
    }
  }

  private func persistStoredKeysIndex(_ keys: [String]? = nil) {
    keychain.set((keys ?? storedKeys).joined(separator: ","), forKey: Self.storedKeysIndexKey)
  }

  private func logStateChange(action: String, previousSelectedKey: String) {
    #if DEBUG
      print(
        "[KeyManager] action=\(action) stored=\(storedKeys.count) selection=\(selectionKind(selectedKey)) changed=\(previousSelectedKey != selectedKey)"
      )
    #endif
  }

  private func selectionKind(_ key: String) -> String {
    guard !key.isEmpty else { return "none" }
    guard let decoded = decode_bech32_key(key) else { return "invalid" }
    switch decoded {
    case .pub: return "public"
    case .sec: return "private"
    }
  }
}
