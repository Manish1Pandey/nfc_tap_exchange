import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tap_exchange/src/connection.dart';
import 'package:tap_exchange/tap_exchange.dart';

/// Two connections joined in memory, delivering in order like the real link.
class Pair {
  Pair(Directory folder) {
    final touch = Touch(sessionId: Uint8List(32), wasReader: true);
    void end(String? error) => scheduleMicrotask(() {
      a.handleClosed(error);
      b.handleClosed(error);
    });
    a = TapConnection(
      touch: touch,
      transmit: (m) async => scheduleMicrotask(() => b.handleMessage(m)),
      disconnect: () => end(null),
      receiveFolder: folder,
    );
    b = TapConnection(
      touch: touch,
      transmit: (m) async => scheduleMicrotask(() => a.handleMessage(m)),
      disconnect: () => end(null),
      receiveFolder: folder,
    );
  }
  late final TapConnection a, b;
}

void main() {
  late Directory folder;
  late Pair pair;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('tap_test_');
    pair = Pair(folder);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  const asha = TapContact(name: 'Asha Rao', phones: ['+91 90000 00001']);
  final ravi = TapContact(
    name: 'रवि',
    emails: const ['ravi@example.com'],
    company: 'Example',
    website: 'example.com',
    photo: Uint8List.fromList([1, 2, 3]),
  );

  test('both people share contacts', () async {
    final [gotByA, gotByB] = await Future.wait([
      pair.a.exchange(share: [asha]),
      pair.b.exchange(share: [ravi]),
    ]);
    final a = gotByA.single as TapContact;
    expect((a.name, a.company, a.website), ('रवि', 'Example', 'example.com'));
    expect(a.emails, ['ravi@example.com']);
    expect(a.photo, [1, 2, 3]);
    expect((gotByB.single as TapContact).phones, ['+91 90000 00001']);
  });

  test('receive only gets the card and gives nothing', () async {
    final [gotByA, gotByB] = await Future.wait([
      pair.a.exchange(share: [asha]),
      pair.b.exchange(),
    ]);
    expect(gotByA, isEmpty);
    expect((gotByB.single as TapContact).name, 'Asha Rao');
  });

  test('nothing is sent before the other person chooses', () async {
    final sent = <int>[];
    final touch = Touch(sessionId: Uint8List(32), wasReader: true);
    final alone = TapConnection(
      touch: touch,
      transmit: (m) async => sent.add(m[0]),
      disconnect: () {},
    );
    unawaited(alone.exchange(share: [asha]).then((_) {}, onError: (_) {}));
    await pumpEventQueue();
    expect(sent, [1], reason: 'only the choice, no content');
    alone.handleClosed(null);
  });

  test('the offer is visible before approving', () async {
    final a = pair.a.exchange(share: [asha]);
    expect((await pair.b.peerOffer).single.kind, 'contact');
    await Future.wait([a, pair.b.exchange()]);
  });

  test('declining tells the other person', () async {
    final a = pair.a.exchange(share: [asha]);
    unawaited(pair.b.decline());
    await expectLater(
      a,
      throwsA(isA<TapException>().having((e) => e.declined, 'declined', true)),
    );
  });

  test('text, link, wifi, data and empty items arrive in order', () async {
    final results = await Future.wait([
      pair.a.exchange(
        share: [
          const TapText(''),
          TapLink(Uri.parse('https://example.com/a?b=c')),
          const TapWifi(ssid: 'Home', password: 'pass:word"1'),
          TapData(type: 'game-invite', bytes: Uint8List.fromList([7])),
          const TapText('नमस्ते'),
        ],
      ),
      pair.b.exchange(),
    ]);
    final [t0, link, wifi, data, t1] = results[1];
    expect((t0 as TapText).text, '');
    expect((link as TapLink).uri.host, 'example.com');
    expect((wifi as TapWifi).password, 'pass:word"1');
    expect((data as TapData).type, 'game-invite');
    expect((t1 as TapText).text, 'नमस्ते');
  });

  test('files go both ways with progress', () async {
    final random = Random(1);
    File make(String name, int size) =>
        File('${folder.path}/$name')
          ..writeAsBytesSync(List.generate(size, (_) => random.nextInt(256)));
    final big = make('photo.jpg', 700 * 1024), empty = make('empty.txt', 0);
    final other = make('clip.mp4', 130 * 1024);
    final progress = <double>[];
    final [gotByA, gotByB] = await Future.wait([
      pair.a.exchange(
        share: [TapFile(big), TapFile(empty)],
        onProgress: progress.add,
      ),
      pair.b.exchange(share: [TapFile(other)]),
    ]);
    expect(
      (gotByB[0] as TapFile).file.readAsBytesSync(),
      big.readAsBytesSync(),
    );
    expect((gotByB[0] as TapFile).name, 'photo.jpg');
    expect((gotByB[1] as TapFile).file.lengthSync(), 0);
    expect(
      (gotByA.single as TapFile).file.readAsBytesSync(),
      other.readAsBytesSync(),
    );
    expect(progress.last, 1.0);
  });

  test('losing the link fails the exchange', () async {
    final a = pair.a.exchange(share: [asha]);
    pair.a.handleClosed('the other phone disconnected');
    await expectLater(a, throwsA(isA<TapException>()));
  });

  test('more data than offered is refused', () async {
    final b = pair.b.exchange();
    pair.b.handleMessage(
      Uint8List.fromList([1, ...'[["text","",2]]'.codeUnits]),
    );
    pair.b.handleMessage(Uint8List.fromList([2, 65, 66, 67]));
    await expectLater(b, throwsA(isA<TapException>()));
  });

  test('broken offers are refused', () async {
    for (final bad in [
      '{}',
      '[[1]]',
      'x',
      '[["text","",-1]]',
      '[["text","",99999999]]',
    ]) {
      final pair = Pair(folder);
      final b = pair.b.exchange();
      pair.b.handleMessage(Uint8List.fromList([1, ...bad.codeUnits]));
      await expectLater(b, throwsA(isA<TapException>()), reason: bad);
    }
  });

  test('live messages work after the exchange', () async {
    await Future.wait([pair.a.exchange(), pair.b.exchange()]);
    await pair.a.send(Uint8List.fromList([42]));
    expect(await pair.b.messages.first, [42]);
  });

  test('a contact link keeps the details after the #', () {
    final link = contactLink(Uri.parse('https://example.com/card/'), ravi);
    expect('${link.removeFragment()}', 'https://example.com/card/');
    final json = utf8.decode(
      base64Url.decode(base64Url.normalize(link.fragment)),
    );
    expect(jsonDecode(json), {
      'n': 'रवि',
      'e': ['ravi@example.com'],
      'c': 'Example',
      'w': 'example.com',
    });
  });

  test('file names cannot escape the folder', () {
    expect(safeFileName('../../etc/passwd'), 'passwd');
    expect(safeFileName(r'..\..\x.txt'), 'x.txt');
    expect(safeFileName('..'), 'file');
    expect(safeFileName('a/.hidden'), 'hidden');
  });

  test('match codes are six digits and equal on both phones', () {
    final id = Uint8List.fromList(List.generate(32, (i) => i));
    final a = Touch(sessionId: id, wasReader: true);
    final b = Touch(sessionId: id, wasReader: false);
    expect(a.matchCode, b.matchCode);
    expect(a.matchCode, matches(RegExp(r'^\d{6}$')));
  });
}
