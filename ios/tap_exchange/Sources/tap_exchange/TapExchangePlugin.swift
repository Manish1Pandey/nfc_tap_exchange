import Contacts
import ContactsUI
import CoreBluetooth
import CoreNFC
import Flutter
import UIKit

public class TapExchangePlugin: NSObject, FlutterPlugin, TapExchangeHostApi {
  private let events: TapExchangeFlutterApi
  private let queue: AsyncStream<() async throws -> Void>.Continuation
  private var radio: CBCentralManager?
  private var radioWaiters: [CheckedContinuation<Void, Never>] = []
  private var reader: TouchReader?
  private var link: BluetoothLink?
  private var fileSaved: CheckedContinuation<Bool, Never>?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = TapExchangePlugin(messenger: registrar.messenger())
    TapExchangeHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: instance)
  }

  init(messenger: FlutterBinaryMessenger) {
    events = TapExchangeFlutterApi(binaryMessenger: messenger)
    // One at a time, so Dart sees events in the order they happened.
    let (stream, continuation) = AsyncStream<() async throws -> Void>.makeStream()
    queue = continuation
    super.init()
    Task { @MainActor in
      for await event in stream {
        do { try await event() } catch { NSLog("tap_exchange: event not delivered: \(error)") }
      }
    }
  }

  deinit { queue.finish() }

  func getNfcState() throws -> NfcStateMessage {
    NFCTagReaderSession.readingAvailable ? .onRequest : .unsupported
  }

  func isBluetoothOn() throws -> Bool { radio?.state == .poweredOn }

  /// Creating the manager is what makes iOS ask for permission.
  func requestPermissions() async throws -> Bool {
    if radio == nil {
      radio = CBCentralManager(
        delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }
    if radio?.state == .unknown || radio?.state == .resetting {
      await withCheckedContinuation { radioWaiters.append($0) }
    }
    return CBCentralManager.authorization == .allowedAlways
  }

  func start(serviceId: String) throws {
    guard TouchReader.isListed(serviceId) else {
      let aid = TouchReader.hex(TouchReader.aid(for: serviceId))
      throw PigeonError(
        code: "not_configured", message: "Add \(aid) to the NFC identifiers in Info.plist", details: nil)
    }
    try stop()
    let reader = TouchReader(serviceId: serviceId) { [weak self] keys, port in
      guard let self else { return }
      self.reader = nil
      self.touched(keys, wasReader: true)
      self.open(.touched(keys, peerPort: port)) { _, _ in }
    } onFailed: { [weak self] reason in
      self?.reader = nil
      self?.disconnected(reason)
    }
    self.reader = reader
    reader.start()
  }

  func stop() throws {
    reader?.stop()
    reader = nil
    link?.close()
  }

  func setLink(url: String?, whenClosed: Bool) throws {
    if url != nil {
      throw PigeonError(
        code: "not_supported", message: "an iPhone app cannot offer a link by touch", details: nil)
    }
  }

  func createCode() async throws -> String {
    try prepareForCode()
    return try await withCheckedThrowingContinuation { done in
      open(.showing, codeReady: { done.resume(with: $0) }) { [weak self] keys, wasReader in
        self?.touched(keys, wasReader: wasReader)
      }
    }
  }

  func connectWithCode(code: String) throws {
    guard let scanned = ConnectCode(text: code) else {
      throw PigeonError(code: "bad_code", message: "this is not a Tap Exchange code", details: nil)
    }
    try prepareForCode()
    open(.scanned(scanned, own: TouchIdentity(port: 0))) { [weak self] keys, wasReader in
      self?.touched(keys, wasReader: wasReader)
    }
  }

  private func prepareForCode() throws {
    guard CBCentralManager.authorization == .allowedAlways else {
      throw PigeonError(code: "no_permission", message: "Bluetooth permission is missing", details: nil)
    }
    guard try isBluetoothOn() else {
      throw PigeonError(code: "bluetooth_off", message: "Bluetooth is off", details: nil)
    }
    try stop()
  }

  private func open(
    _ role: BluetoothLink.Role, codeReady: ((Result<String, Error>) -> Void)? = nil,
    connected: @escaping (LinkKeys, Bool) -> Void
  ) {
    var opened: BluetoothLink?
    let new = BluetoothLink(
      role: role,
      onConnected: { [weak self] keys, wasReader in
        guard let self else { return }
        connected(keys, wasReader)
        self.emit { try await $0.onConnected() }
      },
      onMessage: { [weak self] message in
        self?.emit { try await $0.onMessage(message: FlutterStandardTypedData(bytes: message)) }
      },
      onClosed: { [weak self] error in
        if self?.link === opened { self?.link = nil }
        opened = nil
        self?.disconnected(error)
      })
    opened = new
    link = new
    new.open(codeReady: codeReady)
  }

  private func touched(_ keys: LinkKeys, wasReader: Bool) {
    emit {
      try await $0.onTouched(
        sessionId: FlutterStandardTypedData(bytes: keys.sessionId), wasReader: wasReader)
    }
  }

  private func disconnected(_ reason: String?) {
    emit { try await $0.onDisconnected(error: reason) }
  }

  private func emit(_ call: @escaping (TapExchangeFlutterApi) async throws -> Void) {
    let events = events
    queue.yield { try await call(events) }
  }

  func send(message: FlutterStandardTypedData) async throws {
    guard let link else {
      throw PigeonError(code: "not_connected", message: "no phone is connected", details: nil)
    }
    let error = await withCheckedContinuation { done in link.send(message.data) { done.resume(returning: $0) } }
    if let error {
      throw PigeonError(code: "send_failed", message: error.localizedDescription, details: nil)
    }
  }

  func disconnect() throws { link?.close() }

  // MARK: Saving

  private func present(_ controller: UIViewController) throws {
    let window = UIApplication.shared.connectedScenes
      .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    guard var top = window?.rootViewController else {
      throw PigeonError(code: "no_screen", message: "the app must be on screen", details: nil)
    }
    while let next = top.presentedViewController { top = next }
    top.present(controller, animated: true)
  }

  func saveContact(
    name: String, phones: [String], emails: [String], company: String?, website: String?,
    photo: FlutterStandardTypedData?
  ) throws {
    let contact = CNMutableContact()
    if let parts = PersonNameComponentsFormatter().personNameComponents(from: name) {
      contact.givenName = [parts.givenName, parts.middleName].compactMap { $0 }.joined(separator: " ")
      contact.familyName = parts.familyName ?? ""
    }
    if contact.givenName.isEmpty && contact.familyName.isEmpty { contact.givenName = name }
    contact.phoneNumbers = phones.map {
      CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0))
    }
    contact.emailAddresses = emails.map { CNLabeledValue(label: CNLabelHome, value: $0 as NSString) }
    contact.organizationName = company ?? ""
    if let website {
      contact.urlAddresses = [CNLabeledValue(label: CNLabelURLAddressHomePage, value: website as NSString)]
    }
    contact.imageData = photo?.data
    let screen = CNContactViewController(forNewContact: contact)
    screen.contactStore = CNContactStore()
    screen.delegate = self
    try present(UINavigationController(rootViewController: screen))
  }

  func saveFile(path: String, name: String) async throws -> Bool {
    // The save screen uses the file's name on disk.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent(name)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: file)
    fileSaved?.resume(returning: false)
    fileSaved = nil
    let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
    picker.delegate = self
    try present(picker)
    return await withCheckedContinuation { fileSaved = $0 }
  }

  /// Joining networks needs an Apple entitlement that apps must request.
  func saveWifi(ssid: String, password: String?) throws -> Bool { false }
}

extension TapExchangePlugin: CBCentralManagerDelegate {
  public func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard central.state != .unknown, central.state != .resetting else { return }
    let waiting = radioWaiters
    radioWaiters = []
    waiting.forEach { $0.resume() }
  }
}

extension TapExchangePlugin: CNContactViewControllerDelegate {
  public func contactViewController(
    _ controller: CNContactViewController, didCompleteWith contact: CNContact?
  ) {
    controller.dismiss(animated: true)
  }
}

extension TapExchangePlugin: UIDocumentPickerDelegate {
  public func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    fileSaved?.resume(returning: true)
    fileSaved = nil
  }

  public func documentPickerWasCancelled(_ picker: UIDocumentPickerViewController) {
    fileSaved?.resume(returning: false)
    fileSaved = nil
  }
}
