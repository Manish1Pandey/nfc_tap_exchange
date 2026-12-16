import 'package:pigeon/pigeon.dart';

// Regenerate with: dart run pigeon --input pigeon/messages.dart
@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'tap_exchange',
    dartOut: 'lib/src/messages.g.dart',
    kotlinOut:
        'android/src/main/kotlin/com/tapexchange/tap_exchange/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.tapexchange.tap_exchange'),
    swiftOut: 'ios/tap_exchange/Sources/tap_exchange/Messages.g.swift',
  ),
)
enum NfcStateMessage {
  ready,

  /// iPhone: NFC works, but only after the person asks for it.
  onRequest,
  turnedOff,
  noCardEmulation,
  unsupported,
}

@HostApi()
abstract class TapExchangeHostApi {
  NfcStateMessage getNfcState();
  bool isBluetoothOn();

  /// Asks for the Bluetooth permissions. True if all were granted.
  @async
  bool requestPermissions();
  void start(String serviceId);
  void stop();

  /// Android only: offers [url] to phones without the app. Null stops.
  void setLink(String? url, bool whenClosed);

  /// Waits for another phone to scan the returned text as a QR code.
  @async
  String createCode();

  /// Connects to the phone showing [code].
  void connectWithCode(String code);

  /// Sends one message to the connected phone.
  @async
  void send(Uint8List message);
  void disconnect();

  /// Opens the phone's own "new contact" screen, filled in.
  void saveContact(
    String name,
    List<String> phones,
    List<String> emails,
    String? company,
    String? website,
    Uint8List? photo,
  );

  /// Android: copies to Downloads. iPhone: asks where. False if cancelled.
  @async
  bool saveFile(String path, String name);

  /// Opens the phone's own "save this network" prompt. False if not supported.
  bool saveWifi(String ssid, String? password);
}

@FlutterApi()
abstract class TapExchangeFlutterApi {
  /// [sessionId] is identical on both phones for one touch.
  void onTouched(Uint8List sessionId, bool wasReader);
  void onConnected();

  /// A phone without the app read the link from setLink.
  void onLinkRead();
  void onMessage(Uint8List message);

  /// [error] is null when the link was closed normally.
  void onDisconnected(String? error);
}
