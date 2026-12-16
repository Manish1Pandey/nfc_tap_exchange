import CoreNFC
import CryptoKit
import Foundation

/// Reads an Android phone over NFC. An iPhone app can only be the reader, and
/// Apple requires its own sheet and a tap from the person first.
final class TouchReader: NSObject, NFCTagReaderSessionDelegate {
  private static let ok: (UInt8, UInt8) = (0x90, 0x00)

  private let aid: Data
  private let own = TouchIdentity(port: 0)
  private let onTouched: (LinkKeys, _ peerPort: UInt8) -> Void
  private let onFailed: (String?) -> Void
  private var session: NFCTagReaderSession?
  private var finished = false

  init(
    serviceId: String, onTouched: @escaping (LinkKeys, UInt8) -> Void,
    onFailed: @escaping (String?) -> Void
  ) {
    aid = Self.aid(for: serviceId)
    self.onTouched = onTouched
    self.onFailed = onFailed
  }

  static func aid(for serviceId: String) -> Data {
    Data([0xF0]) + SHA256.hash(data: Data(serviceId.utf8)).prefix(15)
  }

  /// Apple only finds services listed in the app's Info.plist.
  static func isListed(_ serviceId: String) -> Bool {
    let key = "com.apple.developer.nfc.readersession.iso7816.select-identifiers"
    let listed = Bundle.main.object(forInfoDictionaryKey: key) as? [String] ?? []
    let wanted = hex(aid(for: serviceId))
    return listed.contains { $0.uppercased() == wanted }
  }

  static func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined() }

  func start() {
    guard let session = NFCTagReaderSession(pollingOption: .iso14443, delegate: self, queue: .main) else {
      return fail("NFC is not available")
    }
    session.alertMessage = "Hold the top of your iPhone against the back of the other phone."
    self.session = session
    session.begin()
  }

  func stop() {
    finished = true
    session?.invalidate()
  }

  private func fail(_ reason: String?) {
    guard !finished else { return }
    finished = true
    onFailed(reason)
  }

  func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

  func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
    let code = (error as? NFCReaderError)?.code
    let cancelled = code == .readerSessionInvalidationErrorUserCanceled
    fail(cancelled ? nil : error.localizedDescription)
  }

  func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
    guard let tag = tags.first, case .iso7816(let phone) = tag else { return session.restartPolling() }
    Task { @MainActor in
      do {
        try await session.connect(to: tag)
        _ = try await ask(phone, [0x00, 0xA4, 0x04, 0x00, UInt8(aid.count)] + aid + [0x00])
        let hello = try await ask(
          phone, [0x80, 0x10, 0x01, 0x00, UInt8(own.hello.count)] + own.hello + [0x00])
        let keys = try own.linkKeys(peerHello: hello, wasReader: true)
        _ = try await ask(phone, [0x80, 0x20, 0x01, 0x00])
        guard !finished else { return }
        finished = true
        session.alertMessage = "Connected"
        session.invalidate()
        onTouched(keys, hello[hello.startIndex])
      } catch {
        // Moved apart too soon, or the other phone was switching roles.
        if !finished { session.restartPolling() }
      }
    }
  }

  private func ask(_ phone: NFCISO7816Tag, _ bytes: [UInt8]) async throws -> Data {
    guard let command = NFCISO7816APDU(data: Data(bytes)) else { throw LinkError.message("bad command") }
    let (body, first, second) = try await phone.sendCommand(apdu: command)
    guard (first, second) == Self.ok else { throw LinkError.message("refused") }
    return body
  }
}
