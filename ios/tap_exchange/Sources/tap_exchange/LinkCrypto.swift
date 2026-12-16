import CryptoKit
import Foundation

enum LinkError: LocalizedError {
  case message(String)
  var errorDescription: String? {
    switch self { case .message(let text): return text }
  }
}

/// Keys for one link, worked out separately but identically by both phones.
struct LinkKeys {
  let sessionId: Data
  let sendKey: SymmetricKey
  let receiveKey: SymmetricKey
  let bluetoothId: UUID
}

private func hmac(_ key: Data, _ data: Data) -> Data {
  Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
}

private func uuid(_ bytes: Data) -> UUID {
  let b = [UInt8](bytes)
  return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                     b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
}

/// This phone's one-time key pair. `hello` is what the other phone gets: the
/// Bluetooth port (1 byte, 0 if none) and an uncompressed P-256 public key.
struct TouchIdentity {
  static let helloSize = 66
  private let key: P256.KeyAgreement.PrivateKey
  let hello: Data

  init(port: UInt8, key: P256.KeyAgreement.PrivateKey = .init()) {
    self.key = key
    hello = Data([port]) + key.publicKey.x963Representation
  }

  /// `codeSecret` is the secret from a scanned code, empty after a touch.
  func linkKeys(peerHello: Data, wasReader: Bool, codeSecret: Data = Data()) throws -> LinkKeys {
    let peer = Data(peerHello)
    guard peer.count == Self.helloSize else { throw LinkError.message("bad key") }
    // Also checks that the key is a real point on the curve.
    let publicKey = try P256.KeyAgreement.PublicKey(x963Representation: peer.dropFirst())
    let secret = try key.sharedSecretFromKeyAgreement(with: publicKey).withUnsafeBytes { Data($0) }
    let ownFirst = !peer.lexicographicallyPrecedes(hello)
    let sessionId = Data(SHA256.hash(data: ownFirst ? hello + peer : peer + hello))
    let master = hmac(sessionId, secret + codeSecret)
    func derive(_ purpose: String) -> Data { hmac(master, Data("tap_exchange v1 \(purpose)".utf8) + [1]) }
    let fromReader = SymmetricKey(data: derive("reader"))
    let fromCard = SymmetricKey(data: derive("card"))
    return LinkKeys(
      sessionId: sessionId,
      sendKey: wasReader ? fromReader : fromCard,
      receiveKey: wasReader ? fromCard : fromReader,
      bluetoothId: uuid(derive("bluetooth")))
  }
}

/// What a QR code carries: the showing phone's hello and a one-time secret.
struct ConnectCode {
  private static let prefix = "TAPX1:"
  private static let secretSize = 16
  let hello: Data
  let secret: Data

  init(hello: Data) {
    self.hello = hello
    secret = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
  }

  /// Nil if `text` is some other QR code.
  init?(text: String) {
    guard text.hasPrefix(Self.prefix) else { return nil }
    var base64 = text.dropFirst(Self.prefix.count)
      .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
    guard let bytes = Data(base64Encoded: base64),
      bytes.count == TouchIdentity.helloSize + Self.secretSize
    else { return nil }
    hello = Data(bytes.prefix(TouchIdentity.helloSize))
    secret = Data(bytes.suffix(Self.secretSize))
  }

  var bluetoothId: UUID { uuid(hmac(secret, Data("tap_exchange v1 code".utf8) + hello)) }

  var text: String {
    Self.prefix + (hello + secret).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}

/// Encrypted messages: a 4-byte length, then AES-256-GCM. Each direction counts
/// its messages, so a changed, repeated, dropped or reordered one is refused.
struct SecureFrames {
  static let maxMessage = 64 * 1024
  static let ready = Data("ready".utf8)
  private static let tagSize = 16
  let keys: LinkKeys
  private var sent: UInt64 = 0
  private var received: UInt64 = 0

  init(keys: LinkKeys) { self.keys = keys }

  private static func nonce(_ count: UInt64) throws -> AES.GCM.Nonce {
    try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: count.bigEndian) { Data($0) })
  }

  mutating func seal(_ message: Data) throws -> Data {
    guard message.count <= Self.maxMessage else { throw LinkError.message("message is too large") }
    let box = try AES.GCM.seal(message, using: keys.sendKey, nonce: Self.nonce(sent))
    sent += 1
    let sealed = box.ciphertext + box.tag
    return withUnsafeBytes(of: UInt32(sealed.count).bigEndian) { Data($0) } + sealed
  }

  /// Takes one whole message off the front of `buffer`, or nil if there is none yet.
  mutating func open(_ buffer: inout Data) throws -> Data? {
    guard buffer.count >= 4 else { return nil }
    let size = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    guard (Self.tagSize...Self.maxMessage + Self.tagSize).contains(size) else {
      throw LinkError.message("bad message size")
    }
    guard buffer.count >= 4 + size else { return nil }
    let sealed = buffer.dropFirst(4).prefix(size)
    let box = try AES.GCM.SealedBox(
      nonce: Self.nonce(received), ciphertext: sealed.dropLast(Self.tagSize),
      tag: sealed.suffix(Self.tagSize))
    let message = try AES.GCM.open(box, using: keys.receiveKey)
    received += 1
    buffer = Data(buffer.dropFirst(4 + size))
    return message
  }
}
