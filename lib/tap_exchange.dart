/// Touch two phones together to swap contacts, links, Wi-Fi passwords, files or
/// your app's own data, with approval on both sides.
library;

export 'src/connection.dart' show OfferedItem, TapConnection, TapException;
export 'src/content.dart' hide decodeContent, encodeContent;
export 'src/exchange.dart';
