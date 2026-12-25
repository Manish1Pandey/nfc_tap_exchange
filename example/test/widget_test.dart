import 'package:flutter_test/flutter_test.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:tap_exchange_example/my_card.dart';

void main() {
  testWidgets('a card needs a name', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: EditCardPage()));
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Enter your name'), findsOneWidget);
  });
}
