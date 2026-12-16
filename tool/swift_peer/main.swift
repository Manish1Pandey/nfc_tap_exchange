// Runs the iPhone link code on a Mac so the Android tests can talk to it.
// Usage: peer scan <code> | peer show
import Foundation

let input = FileHandle.standardInput, output = FileHandle.standardOutput
var buffer = Data()

func fill(_ count: Int) {
  while buffer.count < count {
    let more = input.availableData
    if more.isEmpty { exit(0) }
    buffer.append(more)
  }
}

let keys: LinkKeys
if CommandLine.arguments[1] == "scan" {
  guard let code = ConnectCode(text: CommandLine.arguments[2]) else { exit(2) }
  let own = TouchIdentity(port: 0)
  output.write(own.hello)
  keys = try own.linkKeys(peerHello: code.hello, wasReader: true, codeSecret: code.secret)
} else {
  let own = TouchIdentity(port: 0x81)
  let code = ConnectCode(hello: own.hello)
  output.write(Data((code.text + "\n" + code.bluetoothId.uuidString + "\n").utf8))
  fill(TouchIdentity.helloSize)
  let hello = Data(buffer.prefix(TouchIdentity.helloSize))
  buffer = Data(buffer.dropFirst(TouchIdentity.helloSize))
  keys = try own.linkKeys(peerHello: hello, wasReader: false, codeSecret: code.secret)
}

var frames = SecureFrames(keys: keys)
output.write(try frames.seal(SecureFrames.ready))
var verified = false
while true {
  while let message = try frames.open(&buffer) {
    if verified {
      output.write(try frames.seal(Data(message.reversed())))
    } else {
      guard message == SecureFrames.ready else { exit(3) }
      verified = true
      output.write(try frames.seal(keys.sessionId))
    }
  }
  fill(buffer.count + 1)
}
