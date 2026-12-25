import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../connection.dart';
import '../content.dart';
import '../exchange.dart';
import 'texts.dart';

/// One received item, with a button to save or copy it.
class TapReceivedTile extends StatelessWidget {
  /// Creates the row for [item].
  const TapReceivedTile({
    super.key,
    required this.tap,
    required this.item,
    this.texts = const TapTexts(),
  });

  /// Saves contacts, files and Wi-Fi details.
  final TapExchange tap;

  /// What arrived.
  final TapContent item;

  /// Texts to show.
  final TapTexts texts;

  @override
  Widget build(BuildContext context) {
    final t = texts;
    final (icon, title, detail, label, action) = switch (item) {
      TapContact c => (
        Icons.person_outline,
        c.name,
        [...c.phones, ...c.emails, ?c.company, ?c.website].join('\n'),
        t.save,
        () => tap.saveContact(c).then((_) => null),
      ),
      TapWifi w => (
        Icons.wifi,
        w.ssid,
        t.wifiNetwork,
        t.save,
        () async => await tap.saveWifi(w) ? null : t.cannotSaveWifi,
      ),
      TapFile f => (
        Icons.insert_drive_file_outlined,
        f.name ?? f.file.uri.pathSegments.last,
        describeSize(f.file.lengthSync()),
        t.save,
        () async => await tap.saveFile(f) ? t.saved : null,
      ),
      TapLink l => (
        Icons.link,
        '${l.uri}',
        t.link,
        t.copy,
        () => _copy('${l.uri}'),
      ),
      TapText x => (Icons.notes, x.text, t.text, t.copy, () => _copy(x.text)),
      TapData d => (
        Icons.data_object,
        d.type,
        describeSize(d.bytes.length),
        t.copy,
        () => _copy(d.type),
      ),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(detail),
      trailing: TextButton(
        onPressed: () => unawaited(_run(context, action)),
        child: Text(label),
      ),
    );
  }

  Future<String?> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    return texts.copied;
  }

  static Future<void> _run(
    BuildContext context,
    Future<String?> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    String? message;
    try {
      message = await action();
    } on TapException catch (e) {
      message = e.message;
    } on PlatformException catch (e) {
      message = e.message ?? e.code;
    }
    if (message != null) {
      messenger?.showSnackBar(SnackBar(content: Text(message)));
    }
  }
}
