/// Omnivo local network discovery (SSDP + UPnP description, manual host).
///
/// Phase 02: also mDNS/DNS-SD browsing (behind [MdnsBrowser]) and the shared
/// local-destination policy used by every LAN adapter.
library;

export 'src/aggregator.dart';
export 'src/ssdp.dart';
export 'src/upnp.dart';
export 'src/lan_sweep.dart';
export 'src/local_destination.dart';
export 'src/mdns.dart';
