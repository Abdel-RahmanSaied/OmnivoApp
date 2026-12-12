/// LG webOS (SSAP) adapter for Omnivo. Isolated: depends only on
/// omnivo_core, omnivo_discovery, dart:io and package:crypto.
library;

export 'src/credentials.dart';
export 'src/endpoints.dart';
export 'src/lg_adapter.dart';
export 'src/manifest.dart';
export 'src/pointer.dart' show validatePointerSocketPath, buttonFrame, moveFrame, scrollFrame, clickFrame;
export 'src/registration.dart';
export 'src/ssap_client.dart';
export 'src/ssap_message.dart';
export 'src/tls_trust.dart';
export 'src/transport.dart';
export 'src/wake_on_lan.dart';
