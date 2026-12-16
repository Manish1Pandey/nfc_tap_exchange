# tap_exchange

Touch two phones together, or scan a code, to swap contacts, links, Wi-Fi
details, files or your app's own data. Both people approve first, and everything
travels over an encrypted Bluetooth link. No server, no account, no internet.

> Early version, and the API may change. Offering a contact link from Android to
> an iPhone has been tried on real phones. The two-way exchange is covered by
> automated tests only so far, so try it on your own devices before you rely on it.

## What works where

| Phones | Touch | Code |
|---|---|---|
| Android and Android | Yes | Yes |
| Android and iPhone | Yes, after a tap on the iPhone | Yes |
| iPhone and iPhone | No | Yes |

Android 10 or later, iOS 15 or later. Touch needs NFC.

## Use it

```dart
final tap = TapExchange(serviceId: 'com.example.cards');

tap.connections.listen((connection) async {
  final offer = await connection.peerOffer; // What they want to share.
  // Show it, ask the person, then:
  final received = await connection.exchange(share: [myCard]);
  // Or connection.exchange() to only receive, or connection.decline().
  for (final item in received) {
    if (item is TapContact) await tap.saveContact(item);
  }
  connection.close();
});

if (await tap.requestPermissions() &&
    await tap.availability() == TapAvailability.ready) {
  await tap.start();
}
```

`peerOffer` completes when the other person chooses, so show your Share and
Receive buttons without waiting for it.

On iPhone `availability()` returns `readyOnRequest`: call `start()` from a button,
and Apple's NFC sheet appears.

**Without NFC:** show `await tap.createCode()` as a QR code on one phone, and pass
the scanned text to `tap.connectWithCode(code)` on the other.

**Your own data:** share `TapData(type: 'game-invite', bytes: ...)`. After the
exchange, `connection.send` and `connection.messages` stay open for live use.

**People without your app:** on Android, `tap.setLink(contactLink(page, card))`
lets any phone that touches yours open a web page with the card. Add
`whenClosed: true` to keep offering it while your app is closed and the phone is
unlocked. Host
`contact_page/index.html` yourself over https. There is no approval step, so only
turn it on when the person asks. The details stay in the link after the `#`,
which browsers do not send to the website.

## Set up

**Android:** set `minSdk = 29`. Permissions are added for you.

**iPhone:** add to `Info.plist`:

- `NSBluetoothAlwaysUsageDescription`
- `NSContactsUsageDescription`, if you call `saveContact`
- For touch: `NFCReaderUsageDescription`, and your service's identifier under
  `com.apple.developer.nfc.readersession.iso7816.select-identifiers`. If it is
  missing, `start()` fails with the exact value to add.

Touch on iPhone also needs the *Near Field Communication Tag Reading* capability,
which Apple gives only to paid developer accounts. Codes work without it.

## Security

- Each connection uses new P-256 keys, swapped by touch or through the code.
- Messages use AES-256-GCM. Changed, repeated or reordered ones are refused.
- Nothing is shared until both people have chosen.
- Received files go to the temporary folder under a cleaned-up name.
- Treat received content as untrusted: check links before opening them.

This design has not been independently reviewed.

## Limits

- Files travel over Bluetooth, so large ones are slow.
- Two-way exchange needs the app open on both phones.
- `saveWifi` works on Android 11 and later. It returns false on iPhone.
