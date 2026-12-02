// Identity helpers for a. A previous implementation credited William Casarin.
// This implementation uses the project's NIP-19 codec and secp256k1 library.
/*
 nsec1c6ccyshx0etgyzgxe29d0q08r6e0rg5epfdgj2et4sl5mt3k9p8s63na24(63)privHex
 c6b18242e67e56820906ca8ad781e71eb2f1a2990a5a892b2bac3f4dae36284f(64)privBech

 npub19fm9h69lna6wrejzs4k0pqmssug8pt3z37c5l3jqny9ghu3t4rzq7l3fwq(63)pubKey
 2a765be8bf9f74e1e642856cf08370871070ae228fb14fc640990a8bf22ba8c4
 */

import Foundation
import secp256k1

struct Keypair {
  let pubkey: String
  let privkey: String?
  let pubkey_bech32: String
  let privkey_bech32: String?

  init(pubkey: String, privkey: String?) {
    self.pubkey = pubkey
    self.privkey = privkey
    pubkey_bech32 = bech32_pubkey(pubkey) ?? pubkey
    privkey_bech32 = privkey.flatMap(bech32_privkey)
  }
}

enum Bech32Key {
  case pub(String)
  case sec(String)
}

private enum IdentityEncoding {
  static func encode(_ hex: String, entity: NIP19Entity) -> String? {
    guard let bytes = hex_decode(hex) else { return nil }
    return try? NIP19Codec.encode(entity, bytes: bytes)
  }

  static func publicHex(_ signingKey: secp256k1.Signing.PrivateKey) -> String {
    hex_encode(Data(signingKey.publicKey.xonly.bytes))
  }
}

private enum PublicEncodingCache {
  static let storage: NSCache<NSString, NSString> = {
    let cache = NSCache<NSString, NSString>()
    cache.countLimit = 1_024
    cache.totalCostLimit = 256 * 1_024
    return cache
  }()
}

func removeCachedPublicKeyEncodings() {
  PublicEncodingCache.storage.removeAllObjects()
}

func generate_new_keypair() -> Keypair {
  do {
    let key = try secp256k1.Signing.PrivateKey()
    return Keypair(pubkey: IdentityEncoding.publicHex(key), privkey: hex_encode(key.rawRepresentation))
  } catch {
    assertionFailure("Unable to generate secp256k1 private key")
    return Keypair(pubkey: "", privkey: nil)
  }
}

func decode_bech32_key(_ value: String) -> Bech32Key? {
  guard let payload = try? NIP19Codec.decode(value) else { return nil }
  switch payload.entity {
  case .publicKey: return .pub(hex_encode(payload.data))
  case .privateKey: return .sec(hex_encode(payload.data))
  default: return nil
  }
}

func bech32_privkey(_ value: String) -> String? {
  IdentityEncoding.encode(value, entity: .privateKey)
}

func bech32_pubkey(_ value: String) -> String? {
  let normalized = value.lowercased()
  let cache = PublicEncodingCache.storage
  if let cached = cache.object(forKey: normalized as NSString) { return cached as String }
  guard let encoded = IdentityEncoding.encode(normalized, entity: .publicKey) else { return nil }
  cache.setObject(encoded as NSString, forKey: normalized as NSString, cost: encoded.utf8.count)
  return encoded
}

func privkey_to_pubkey(privkey: String) -> String? {
  guard let bytes = hex_decode(privkey),
    let key = try? secp256k1.Signing.PrivateKey(rawRepresentation: bytes)
  else { return nil }
  return IdentityEncoding.publicHex(key)
}

enum PublicKeyIdentity {
  static func publicKeyHex(from input: String) -> String? {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let decoded = decode_bech32_key(trimmed) {
      switch decoded {
      case .pub(let key): return key
      case .sec(let key): return privkey_to_pubkey(privkey: key)
      }
    }
    let lower = trimmed.lowercased()
    let bytes = lower.utf8
    guard bytes.count == 64,
      bytes.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
    else { return nil }
    return lower
  }

  static func avatarKey(from input: String) -> String {
    let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return publicKeyHex(from: normalized) ?? normalized
  }
}
