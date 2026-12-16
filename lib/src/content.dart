import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Something one phone shares with the other.
@immutable
sealed class TapContent {
  const TapContent();
}

/// A person's contact card.
class TapContact extends TapContent {
  const TapContact({
    required this.name,
    this.phones = const [],
    this.emails = const [],
    this.company,
    this.website,
    this.photo,
  });

  final String name;
  final List<String> phones;
  final List<String> emails;
  final String? company;

  /// For example `example.com`.
  final String? website;

  /// A small JPEG or PNG.
  final Uint8List? photo;
}

/// Plain text.
class TapText extends TapContent {
  const TapText(this.text);
  final String text;
}

/// A web or app link. Check the scheme before opening a received one.
class TapLink extends TapContent {
  const TapLink(this.uri);
  final Uri uri;
}

/// A Wi-Fi network the other person may join.
class TapWifi extends TapContent {
  const TapWifi({required this.ssid, this.password});
  final String ssid;
  final String? password;
}

/// A photo, video or any other file. Received files are in the temporary
/// folder: move the ones you want to keep.
class TapFile extends TapContent {
  const TapFile(this.file, {this.name, this.mimeType});
  final File file;

  /// The name to show. Defaults to the file's own name.
  final String? name;
  final String? mimeType;
}

/// Your app's own data. [type] tells your app what it is, such as `game-invite`.
class TapData extends TapContent {
  const TapData({required this.type, required this.bytes});
  final String type;
  final Uint8List bytes;
}

/// A link to [page] that carries [contact], without its photo, after the `#`.
/// Browsers do not send that part to the website, so the page needs no server.
/// A ready-made page is in this package's `contact_page` folder.
Uri contactLink(Uri page, TapContact contact) => page.replace(
  fragment: base64Url
      .encode(
        _json({
          'n': contact.name,
          if (contact.phones.isNotEmpty) 'p': contact.phones,
          if (contact.emails.isNotEmpty) 'e': contact.emails,
          'c': ?contact.company,
          'w': ?contact.website,
        }),
      )
      .replaceAll('=', ''),
);

/// Turns everything except files into bytes and back.
@internal
Uint8List encodeContent(TapContent content) => switch (content) {
  TapContact c => _json({
    'name': c.name,
    'phones': c.phones,
    'emails': c.emails,
    'company': ?c.company,
    'website': ?c.website,
    if (c.photo case final photo?) 'photo': base64Encode(photo),
  }),
  TapText c => utf8.encode(c.text),
  TapLink c => utf8.encode(c.uri.toString()),
  TapWifi c => _json({'ssid': c.ssid, 'password': ?c.password}),
  TapData c => c.bytes,
  TapFile() => throw ArgumentError('files are streamed'),
};

/// Throws a [FormatException] if [bytes] are not valid for [kind].
@internal
TapContent decodeContent(String kind, String name, Uint8List bytes) {
  try {
    switch (kind) {
      case 'contact':
        final map = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        final photo = map['photo'] as String?;
        return TapContact(
          name: map['name'] as String,
          phones: (map['phones'] as List).cast<String>().toList(),
          emails: (map['emails'] as List).cast<String>().toList(),
          company: map['company'] as String?,
          website: map['website'] as String?,
          photo: photo == null ? null : base64Decode(photo),
        );
      case 'text':
        return TapText(utf8.decode(bytes));
      case 'link':
        return TapLink(Uri.parse(utf8.decode(bytes)));
      case 'wifi':
        final map = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        return TapWifi(
          ssid: map['ssid'] as String,
          password: map['password'] as String?,
        );
      case 'data':
        return TapData(type: name, bytes: bytes);
    }
  } on TypeError {
    throw FormatException('broken $kind');
  }
  throw FormatException('unknown kind $kind');
}

Uint8List _json(Object value) => utf8.encode(jsonEncode(value));
