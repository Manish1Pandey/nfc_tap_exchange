import CoreBluetooth
import Foundation

/// The encrypted Bluetooth LE connection between two phones. Everything runs on
/// the main queue.
final class BluetoothLink: NSObject {
  enum Role {
    /// Finds the phone that was touched and connects to it.
    case touched(LinkKeys, peerPort: UInt8)
    /// Connects to the phone whose code was scanned.
    case scanned(ConnectCode, own: TouchIdentity)
    /// Shows a code and waits for the phone that scans it.
    case showing
  }

  private static let connectSeconds = 15.0
  private static let codeSeconds = 300.0
  private static let verifySeconds = 4.0

  private let role: Role
  private let onConnected: (LinkKeys, _ wasReader: Bool) -> Void
  private let onMessage: (Data) -> Void
  private let onClosed: (String?) -> Void

  private var central: CBCentralManager?
  private var peripheral: CBPeripheral?
  private var host: CBPeripheralManager?
  private var published: CBL2CAPPSM?
  private var channel: CBL2CAPChannel?

  private var ownIdentity: TouchIdentity?
  private var code: ConnectCode?
  private var codeReady: ((Result<String, Error>) -> Void)?

  private var frames: SecureFrames?
  private var incoming = Data()
  private var outgoing: [(data: Data, sent: Int, done: (Error?) -> Void)] = []
  private var verified = false
  private var closed = false
  private var deadline: Timer?
  private var verifyDeadline: Timer?

  init(
    role: Role, onConnected: @escaping (LinkKeys, Bool) -> Void,
    onMessage: @escaping (Data) -> Void, onClosed: @escaping (String?) -> Void
  ) {
    self.role = role
    self.onConnected = onConnected
    self.onMessage = onMessage
    self.onClosed = onClosed
  }

  /// `codeReady` is called once, only when showing a code.
  func open(codeReady: ((Result<String, Error>) -> Void)? = nil) {
    self.codeReady = codeReady
    var limit = Self.connectSeconds
    if case .showing = role {
      limit = Self.codeSeconds
      host = CBPeripheralManager(delegate: self, queue: .main)
    } else {
      central = CBCentralManager(delegate: self, queue: .main)
    }
    deadline = .scheduledTimer(withTimeInterval: limit, repeats: false) { [weak self] _ in
      self?.finish("the other phone did not connect")
    }
  }

  func send(_ message: Data, done: @escaping (Error?) -> Void) {
    guard !closed, verified else { return done(LinkError.message("not connected")) }
    do {
      write(try frames!.seal(message), done: done)
    } catch {
      done(error)
    }
  }

  /// Closes after messages already handed to `send` have gone out.
  func close() {
    guard !closed else { return }
    if verified {
      closed = true
      deadline?.invalidate()
      onClosed(nil)
      closeWhenSent(tries: 50)
    } else {
      finish(nil)
    }
  }

  private func closeWhenSent(tries: Int) {
    // Closing at once can drop bytes Bluetooth has not sent yet.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
      if outgoing.isEmpty || tries == 0 { tearDown() } else { closeWhenSent(tries: tries - 1) }
    }
  }

  private func finish(_ error: String?) {
    guard !closed else { return }
    closed = true
    tearDown()
    codeReady?(.failure(LinkError.message(error ?? "cancelled")))
    codeReady = nil
    onClosed(error)
  }

  private func tearDown() {
    deadline?.invalidate()
    dropChannel()
    if let central {
      if central.state == .poweredOn { central.stopScan() }
      if let peripheral { central.cancelPeripheralConnection(peripheral) }
    }
    if let host, host.state == .poweredOn {
      host.stopAdvertising()
      if let published { host.unpublishL2CAPChannel(published) }
    }
    central = nil
    host = nil
  }

  private func dropChannel() {
    verifyDeadline?.invalidate()
    for stream in [channel?.inputStream, channel?.outputStream] as [Stream?] {
      stream?.delegate = nil
      stream?.close()
      stream?.remove(from: .main, forMode: .common)
    }
    channel = nil
    frames = nil
    incoming = Data()
    let unsent = outgoing
    outgoing = []
    unsent.forEach { $0.done(LinkError.message("the phones disconnected")) }
  }

  // MARK: Channel

  private func use(_ opened: CBL2CAPChannel) {
    channel = opened
    for stream in [opened.inputStream, opened.outputStream] as [Stream?] {
      stream?.delegate = self
      stream?.schedule(in: .main, forMode: .common)
      stream?.open()
    }
    // A silent stranger must not block the link.
    verifyDeadline = .scheduledTimer(withTimeInterval: Self.verifySeconds, repeats: false) { [weak self] _ in
      self?.channelFailed("the other phone did not answer")
    }
    do {
      switch role {
      case .touched(let keys, _):
        try begin(keys)
      case .scanned(let code, let own):
        write(own.hello) { _ in }
        try begin(own.linkKeys(peerHello: code.hello, wasReader: true, codeSecret: code.secret))
      case .showing:
        break  // The other phone speaks first.
      }
    } catch {
      channelFailed(error.localizedDescription)
    }
  }

  /// Proves to the other phone that this one holds the keys.
  private func begin(_ keys: LinkKeys) throws {
    frames = SecureFrames(keys: keys)
    write(try frames!.seal(SecureFrames.ready)) { _ in }
  }

  private func channelFailed(_ reason: String) {
    // Showing a code: whoever that was, keep waiting for the right phone.
    if case .showing = role, !verified { return dropChannel() }
    finish(reason)
  }

  private func handleIncoming() {
    do {
      if case .showing = role, frames == nil {
        guard incoming.count >= TouchIdentity.helloSize else { return }
        let hello = Data(incoming.prefix(TouchIdentity.helloSize))
        incoming = Data(incoming.dropFirst(TouchIdentity.helloSize))
        try begin(ownIdentity!.linkKeys(peerHello: hello, wasReader: false, codeSecret: code!.secret))
      }
      while !closed, let message = try frames?.open(&incoming) {
        if verified {
          onMessage(message)
        } else {
          guard message == SecureFrames.ready else { throw LinkError.message("wrong phone") }
          verified = true
          verifyDeadline?.invalidate()
          deadline?.invalidate()
          central?.stopScan()
          host?.stopAdvertising()
          if case .showing = role { onConnected(frames!.keys, false) } else { onConnected(frames!.keys, true) }
        }
      }
    } catch {
      channelFailed("a message failed its security check")
    }
  }

  private func write(_ data: Data, done: @escaping (Error?) -> Void) {
    outgoing.append((data, 0, done))
    flush()
  }

  private func flush() {
    guard let stream = channel?.outputStream else { return }
    while stream.hasSpaceAvailable, let first = outgoing.first {
      let count = first.data.withUnsafeBytes { raw in
        stream.write(
          raw.bindMemory(to: UInt8.self).baseAddress! + first.sent,
          maxLength: first.data.count - first.sent)
      }
      guard count > 0 else { return }
      if first.sent + count == first.data.count {
        outgoing.removeFirst()
        first.done(nil)
      } else {
        outgoing[0].sent += count
      }
    }
  }
}

extension BluetoothLink: StreamDelegate {
  func stream(_ stream: Stream, handle event: Stream.Event) {
    switch event {
    case .hasBytesAvailable:
      guard let input = stream as? InputStream else { return }
      var chunk = [UInt8](repeating: 0, count: 16 * 1024)
      while input.hasBytesAvailable {
        let count = input.read(&chunk, maxLength: chunk.count)
        if count <= 0 { break }
        incoming.append(contentsOf: chunk[0..<count])
      }
      handleIncoming()
    case .hasSpaceAvailable:
      flush()
    case .endEncountered, .errorOccurred:
      channelFailed(verified ? "the other phone disconnected" : "the connection was lost")
    default:
      break
    }
  }
}

extension BluetoothLink: CBCentralManagerDelegate, CBPeripheralDelegate {
  private var target: (id: UUID, port: UInt8)? {
    switch role {
    case .touched(let keys, let port): return (keys.bluetoothId, port)
    case .scanned(let code, _): return (code.bluetoothId, code.hello[0])
    case .showing: return nil
    }
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    switch central.state {
    case .poweredOn:
      guard let target else { return }
      guard target.port != 0 else { return finish("Bluetooth is off on the other phone") }
      central.scanForPeripherals(withServices: [CBUUID(nsuuid: target.id)])
    case .unknown, .resetting: break
    default: finish("Bluetooth is off or not allowed")
    }
  }

  func centralManager(
    _ central: CBCentralManager, didDiscover found: CBPeripheral,
    advertisementData: [String: Any], rssi: NSNumber
  ) {
    guard peripheral == nil else { return }
    peripheral = found
    found.delegate = self
    central.stopScan()
    central.connect(found)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    peripheral.openL2CAPChannel(CBL2CAPPSM(target!.port))
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    finish(error?.localizedDescription ?? "could not connect")
  }

  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    finish("the other phone disconnected")
  }

  func peripheral(_ peripheral: CBPeripheral, didOpen channel: CBL2CAPChannel?, error: Error?) {
    guard !closed else { return }
    guard let channel else { return finish(error?.localizedDescription ?? "could not open a channel") }
    use(channel)
  }
}

extension BluetoothLink: CBPeripheralManagerDelegate {
  func peripheralManagerDidUpdateState(_ host: CBPeripheralManager) {
    switch host.state {
    case .poweredOn: host.publishL2CAPChannel(withEncryption: false)  // We encrypt ourselves.
    case .unknown, .resetting: break
    default: finish("Bluetooth is off or not allowed")
    }
  }

  func peripheralManager(_ host: CBPeripheralManager, didPublishL2CAPChannel port: CBL2CAPPSM, error: Error?) {
    guard error == nil, let small = UInt8(exactly: port) else {
      return finish(error?.localizedDescription ?? "no Bluetooth port")
    }
    published = port
    let identity = TouchIdentity(port: small)
    let code = ConnectCode(hello: identity.hello)
    ownIdentity = identity
    self.code = code
    host.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [CBUUID(nsuuid: code.bluetoothId)]])
  }

  func peripheralManagerDidStartAdvertising(_ host: CBPeripheralManager, error: Error?) {
    if let error { return finish(error.localizedDescription) }
    codeReady?(.success(code!.text))
    codeReady = nil
  }

  func peripheralManager(_ host: CBPeripheralManager, didOpen channel: CBL2CAPChannel?, error: Error?) {
    guard !closed, self.channel == nil, let channel else { return }
    use(channel)
  }
}
