import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tap_exchange/tap_exchange_ui.dart';

/// Two connections joined in memory, like the real link.
(TapConnection, TapConnection) _pair(Directory folder) {
  final touch = Touch(sessionId: Uint8List(32), wasReader: true);
  late final TapConnection a, b;
  void end() => scheduleMicrotask(() {
    a.handleClosed(null);
    b.handleClosed(null);
  });
  a = TapConnection(
    touch: touch,
    transmit: (m) async => scheduleMicrotask(() => b.handleMessage(m)),
    disconnect: end,
    receiveFolder: folder,
  );
  b = TapConnection(
    touch: touch,
    transmit: (m) async => scheduleMicrotask(() => a.handleMessage(m)),
    disconnect: end,
    receiveFolder: folder,
  );
  return (a, b);
}

void main() {
  late Directory folder;
  late TapConnection mine, theirs;
  final tap = TapExchange(serviceId: 'com.example.test');
  const card = TapContact(name: 'Manish', phones: ['+91 90000 00001']);

  setUp(() => folder = Directory.systemTemp.createTempSync('tap_ui_'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> show(
    WidgetTester tester, {
    List<TapContent> share = const [],
    TapTexts texts = const TapTexts(),
    ValueChanged<List<TapContent>>? onReceived,
  }) async {
    // Made inside the test, so errors arrive in the test's own zone.
    (mine, theirs) = _pair(folder);
    await tester.pumpWidget(
      MaterialApp(
        home: TapExchangeView(
          tap: tap,
          connection: mine,
          share: share,
          texts: texts,
          header: const SizedBox.shrink(),
          onReceived: onReceived,
        ),
      ),
    );
  }

  // The link delivers on microtasks outside the fake clock.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }

  testWidgets('shows their offer, shares, then lists what arrived', (
    tester,
  ) async {
    List<TapContent>? got;
    await show(tester, share: [card], onReceived: (items) => got = items);
    expect(find.text('Waiting for the other person to choose'), findsOneWidget);
    expect(find.text('Both phones show 000000'), findsOneWidget);

    final theirExchange = theirs.exchange(share: [const TapText('Hello')]);
    await settle(tester);
    expect(find.text('They want to share a note'), findsOneWidget);

    await tester.tap(find.text('Share'));
    await settle(tester);
    expect(find.text('Received'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(got!.single, isA<TapText>());
    final theyGot = await tester.runAsync(() => theirExchange);
    expect((theyGot!.single as TapContact).name, 'Manish');
  });

  testWidgets('without anything to share there is only Receive', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Share'), findsNothing);
    expect(find.text('Receive only'), findsOneWidget);
  });

  testWidgets('declining tells the other phone', (tester) async {
    await show(tester, share: [card]);
    final theirExchange = theirs
        .exchange(share: [card])
        .then<Object?>((_) => null, onError: (Object e) => e);
    await tester.tap(find.text('Decline'));
    await settle(tester);
    final error = await tester.runAsync(() => theirExchange);
    expect(
      error,
      isA<TapException>().having((e) => e.declined, 'declined', true),
    );
  });

  testWidgets('shows when the other person declines', (tester) async {
    await show(tester, share: [card]);
    await tester.runAsync(() => theirs.decline());
    await settle(tester);
    expect(find.text('The other person declined'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('uses your own texts', (tester) async {
    await show(
      tester,
      share: [card],
      texts: TapTexts(share: 'Send', matchCode: (code) => 'Code $code'),
    );
    expect(find.text('Send'), findsOneWidget);
    expect(find.text('Code 000000'), findsOneWidget);
  });

  testWidgets('shows a file offer with its name and size', (tester) async {
    await show(tester);
    final file = File('${folder.path}/photo.jpg')
      ..writeAsBytesSync(List.filled(3000, 7));
    // Fails when the screen closes at the end, which is expected.
    unawaited(
      theirs.exchange(share: [TapFile(file)]).then((_) {}, onError: (_) {}),
    );
    await settle(tester);
    expect(find.text('They want to share photo.jpg (3 KB)'), findsOneWidget);
  });

  testWidgets('received items have save and copy buttons', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              TapReceivedTile(tap: tap, item: card),
              TapReceivedTile(
                tap: tap,
                item: TapLink(Uri.parse('https://example.com')),
              ),
              TapReceivedTile(
                tap: tap,
                item: const TapWifi(ssid: 'Home'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Manish'), findsOneWidget);
    expect(find.text('+91 90000 00001'), findsOneWidget);
    expect(find.text('Save'), findsNWidgets(2));
    expect(find.text('https://example.com'), findsOneWidget);
    expect(find.text('Wi-Fi network'), findsOneWidget);
  });

  testWidgets('the code screen draws the code with your widget', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TapShowCodePage(
          tap: tap,
          code: 'TAPX1:abc',
          codeView: (_, code) => Text('QR $code'),
        ),
      ),
    );
    expect(find.text('QR TAPX1:abc'), findsOneWidget);
    expect(
      find.text('On the other phone, tap Scan code and point it here'),
      findsOneWidget,
    );
  });

  testWidgets('the garden animates and stands still on request', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Center(child: SizedBox.square(dimension: 200, child: TapGarden())),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TapGarden), findsOneWidget);
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Center(
          child: SizedBox.square(dimension: 200, child: TapGarden()),
        ),
      ),
    );
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
