import 'package:flutter/foundation.dart';

/// Every text the ready-made screens show. Pass your own to translate them or
/// change the wording:
///
/// ```dart
/// TapTexts(share: 'Send', receiveOnly: 'Just receive')
/// ```
@immutable
class TapTexts {
  /// English texts. Override any of them.
  const TapTexts({
    this.gettingReady = 'Getting ready…',
    this.turnOnNfc = 'Turn on NFC in Settings',
    this.turnOnBluetooth = 'Turn on Bluetooth to swap with another phone',
    this.allowNearby = 'Allow Nearby devices to swap with another phone',
    this.noNfc = 'No NFC on this phone. Use a code instead',
    this.ready = 'Hold the two phones back to back',
    this.readyOnRequest = 'Touch an Android phone, or use a code',
    this.connectByTouch = 'Connect by touch',
    this.tryAgain = 'Try again',
    this.showCode = 'Show code',
    this.scanCode = 'Scan code',
    this.showCodeHint = 'On the other phone, tap Scan code and point it here',
    this.connecting = 'Connecting…',
    this.connected = 'Connected',
    this.keepNear = 'Keep the phones near each other',
    this.waitingForChoice = 'Waiting for the other person to choose',
    this.theyOnlyReceive = 'They only want to receive',
    this.theyShare = _theyShare,
    this.theyShareItems = _theyShareItems,
    this.matchCode = _matchCode,
    this.couldNotConnect = _couldNotConnect,
    this.kinds = const {
      'contact': 'their card',
      'text': 'a note',
      'link': 'a link',
      'wifi': 'a Wi-Fi network',
      'file': 'a file',
      'data': 'app data',
    },
    this.share = 'Share',
    this.receiveOnly = 'Receive only',
    this.decline = 'Decline',
    this.declined = 'The other person declined',
    this.shared = 'Shared',
    this.received = 'Received',
    this.done = 'Done',
    this.save = 'Save',
    this.copy = 'Copy',
    this.copied = 'Copied',
    this.saved = 'Saved',
    this.wifiNetwork = 'Wi-Fi network',
    this.link = 'Link',
    this.text = 'Text',
    this.cannotSaveWifi = 'This phone cannot save Wi-Fi networks',
  });

  /// Before the phone's state is known.
  final String gettingReady;

  /// NFC is switched off.
  final String turnOnNfc;

  /// Bluetooth is switched off.
  final String turnOnBluetooth;

  /// The Nearby devices permission was refused.
  final String allowNearby;

  /// The phone has no NFC.
  final String noNfc;

  /// Ready for a touch.
  final String ready;

  /// iPhone: ready once the person taps [connectByTouch].
  final String readyOnRequest;

  /// Button that starts one touch on iPhone.
  final String connectByTouch;

  /// Button that checks the phone's state again.
  final String tryAgain;

  /// Button that shows a QR code.
  final String showCode;

  /// Button that scans a QR code.
  final String scanCode;

  /// Under the QR code.
  final String showCodeHint;

  /// While the link is being set up.
  final String connecting;

  /// Once the link is up.
  final String connected;

  /// Under [connecting].
  final String keepNear;

  /// Before the other person has chosen.
  final String waitingForChoice;

  /// The other person shares nothing.
  final String theyOnlyReceive;

  /// The other person shares one item: [what] is from [kinds], or a file name
  /// with its size.
  final String Function(String what) theyShare;

  /// The other person shares [count] items of [size] in all.
  final String Function(int count, String size) theyShareItems;

  /// The six digits both phones show.
  final String Function(String code) matchCode;

  /// A connection failed for [reason].
  final String Function(String reason) couldNotConnect;

  /// Names for each kind of item, used in [theyShare].
  final Map<String, String> kinds;

  /// Button that shares and receives.
  final String share;

  /// Button that only receives.
  final String receiveOnly;

  /// Button that refuses the exchange.
  final String decline;

  /// The other person refused.
  final String declined;

  /// Title after sharing, when nothing came back.
  final String shared;

  /// Title over what arrived.
  final String received;

  /// Button that closes the screen.
  final String done;

  /// Button that keeps a received item.
  final String save;

  /// Button that copies a received item.
  final String copy;

  /// After [copy].
  final String copied;

  /// After [save].
  final String saved;

  /// Under a received Wi-Fi network's name.
  final String wifiNetwork;

  /// Under a received link.
  final String link;

  /// Under received text.
  final String text;

  /// When the phone cannot save Wi-Fi details.
  final String cannotSaveWifi;

  static String _theyShare(String what) => 'They want to share $what';
  static String _theyShareItems(int count, String size) =>
      'They want to share $count items ($size)';
  static String _matchCode(String code) => 'Both phones show $code';
  static String _couldNotConnect(String reason) => 'Could not connect: $reason';
}

/// A size such as "12 KB" or "3.4 MB".
String describeSize(int bytes) => bytes < 1024 * 1024
    ? '${(bytes / 1024).ceil()} KB'
    : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
