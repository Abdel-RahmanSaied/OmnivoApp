/// Android TV / Google TV Remote Protocol v2 adapter for Omnivo. Isolated:
/// depends only on omnivo_core, omnivo_discovery, dart:io and pointycastle.
library;

export 'src/adapter.dart' show AndroidTvAdapter, AndroidTvConnection, AndroidTvMdnsDiscoveryProvider;
export 'src/channel.dart' show MessageChannel;
export 'src/credentials.dart';
export 'src/keys.dart';
export 'src/messages.dart';
export 'src/pairing_secret.dart';
export 'src/protobuf.dart';
export 'src/transport.dart';
export 'src/x509.dart'
    show
        TlsIdentity,
        PeerCertificateInfo,
        generateSelfSignedIdentity,
        parseCertificate,
        parseCertificatePem,
        parseAndroidTvSubject,
        normalizeMac,
        sha256Hex,
        unsignedBytes,
        pemEncode,
        pemDecode,
        maxCertificateDerBytes;
