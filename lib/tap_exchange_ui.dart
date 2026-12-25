/// Ready-made screens for `tap_exchange`: status and code buttons, the
/// exchange with approval, and what arrived, with saving.
///
/// ```dart
/// import 'package:tap_exchange/tap_exchange_ui.dart';
///
/// TapShareHost(
///   tap: TapExchange(serviceId: 'com.example.cards'),
///   share: () => [myCard],
///   child: const TapStatus(),
/// )
/// ```
library;

export 'src/ui/show_code_page.dart';
export 'src/ui/exchange_page.dart';
export 'src/ui/garden.dart' show Butterfly, TapGarden;
export 'src/ui/host.dart';
export 'src/ui/received.dart';
export 'src/ui/texts.dart';
export 'tap_exchange.dart';
