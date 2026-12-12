# Android TV / Google TV — Remote Protocol v2 (omnivo_android_tv)

Status: **implemented against sources and a loopback mock only. Never tested on a
physical device.** No Android TV was available; no packet was sent to any LAN host.

## 1. Sources

| # | Source | What it established |
|---|--------|---------------------|
| S1 | androidtvremote2 v0.3.3 (Apache-2.0), commit `387de891bd7d0cacf44ede7841470db153c53009` — https://github.com/tronikos/androidtvremote2 (`pairing.py`, `remote.py`, `base.py`, `androidtv_remote.py`, `certificate_generator.py`) | Ports 6466/6467, varint-length framing, pairing flow, secret formula + local check byte, remote handshake, feature bits, ping/pong, idle timeout (16 s), IME text, app links, volume/power/current-app pushes, cert profile, cert subject name/MAC parsing |
| S2 | `polo.proto` — https://android.googlesource.com/platform/external/google-tv-pairing-protocol/+/refs/heads/master/proto/polo.proto (Apache-2.0, Google) | Pairing message field numbers, status codes, encodings, roles |
| S3 | `remotemessage.proto` — https://github.com/louis49/androidtv-remote (MIT), as shipped in S1 | Remote message field numbers |
| S4 | Home Assistant `androidtv_remote` integration (uses S1) — https://github.com/home-assistant/core/tree/dev/homeassistant/components/androidtv_remote (`config_flow.py`, `media_player.py`, `manifest.json`) | mDNS `_androidtvremote2._tcp.local.`; TXT `bt` = MAC used as unique id, same id as the MAC from the cert CN; turn on/off and mute are emulated with toggle keys guarded by reported state; no set-volume |
| S5 | Home Assistant docs — https://www.home-assistant.io/integrations/androidtv_remote ("Limitations and known issues") | Requires the "Android TV Remote Service" app; Fire TV unsupported; Xiaomi/TCL standby caveats; IME caveat; app-id launch caveat |
| S6 | Protocol write-up referenced by S1 — https://github.com/Aymkdn/assistant-freebox-cloud/wiki/Google-TV-(aka-Android-TV)-Remote-Control-(v2) | Background description of the v2 flow |
| S7 | Android `KeyEvent` — https://developer.android.com/reference/android/view/KeyEvent | Key code values |
| S8 | Android TV Remote Service — https://play.google.com/store/apps/details?id=com.google.android.tv.remote.service | The on-device service that implements the protocol |

Google does **not** publish documentation for this protocol. Everything below comes from S1–S6
(reverse-engineered, widely deployed through Home Assistant) plus S7.

## 2. Discovery and identity

* mDNS/DNS-SD `_androidtvremote2._tcp` (S4 `manifest.json`), SRV port normally 6466; TXT `bt`
  carries a MAC (S4 `config_flow.py`). Browsing goes through the injected `MdnsBrowser`
  (default `MulticastDnsBrowser`). Every record is checked with `isLocalAddress`, port 1–65535,
  name stripped of control characters and cut to 64 chars.
* The pairing port (6467) is not advertised; the reference uses 6467 fixed.
* **Device id** (`android-tv:<localId>`), IP-independent:
  * `mac-<24 hex of SHA-256("omnivo.android-tv.mac:" + mac)>` when a MAC is known — from mDNS
    `bt`, or from the last `/` segment of the TV certificate subject CN
    (`CN=atvremote/darcy/darcy/SHIELD Android TV/XX:XX:…`, S1 `_parse_name_and_mac`). Home
    Assistant uses exactly this MAC as the unique id on both paths, so discovery and manual
    probing deduplicate. The MAC is hashed so it never appears in ids, storage keys or logs.
  * `cert-<24 hex of SHA-256(cert DER)>` when the certificate has no MAC.
  * `mdns-<hash of instance name>` for an mDNS record without a valid `bt` (cannot match a
    probe id; documented risk).
  * `host-<host>` for `descriptorForManualHost` (no network access, like the LG adapter).
* **`probeHost`**: validates the destination (local only), then starts a TLS handshake to the
  pairing port **without a client certificate**. The server certificate is captured in the
  verification callback and the handshake is then refused by us, so no TLS session exists and
  no application byte or credential is sent. Recognised when the cert has an RSA key and its CN
  contains `atvremote` (or it has a dnQualifier, Nexus Player style). Honours `timeout`/`cancel`.

## 3. Transport and trust

* Both ports: TLS, client presents a per-install self-signed RSA-2048 certificate (profile from
  S1 `certificate_generator.py`: CN `atvremote`, SAN DNS `atvremote`, BasicConstraints
  CA:true pathlen 0, SHA256withRSA, 10 years, random 128-bit serial). Generated with
  pointycastle (Fortuna seeded from `Random.secure()`), single-flight, persisted in the
  `CredentialStore` (`omnivo.android-tv.client-identity`, JSON `{v, cert, key}`; the key is a
  SECRET, never logged; `TlsIdentity.toString()` is redacted).
* Per-connection `SecurityContext(withTrustedRoots: false)` + `onBadCertificate` (no global TLS
  override). Pinning: SHA-256 of the leaf DER.
  * pairing port: TOFU at pairing → `pairingPin` (the certificate whose RSA key the pairing
    secret authenticates);
  * remote port: must present the **same** pinned certificate — no second TOFU;
  * any mismatch → `TrustFailure`, nothing else sent, never downgraded. Re-pairing over an
    existing record enforces the old pin too: the user must `forgetPairing()` first.
  * The peer certificate is re-checked after the handshake (defence in depth).
* Per-device record `omnivo.android-tv.device.<localId>` = `{v:1, pair, name}`.
  Client identity is shared per install; pins are per device. `forgetPairing` deletes only the
  device record.
* Destination policy: `resolveLocalDestination` at every entry (connect, pair, probe); the
  socket connects to the validated `InternetAddress`, never re-resolves.

## 4. Framing and codec

* Each message = varint length + protobuf body (S1 `base.py`). Hand-written codec
  (`lib/src/protobuf.dart`): wire types 0/1/2/5, groups rejected, varints max 10 bytes with
  64-bit overflow check, every length bounds-checked, ≤ 256 fields per message, strings cut to
  512 chars.
* **Max message size: 64 KiB** (`maxMessageBytes`). Inbound messages are a few hundred bytes;
  20 KiB voice chunks are only ever client→TV and voice is not requested.
* An oversize/corrupt length prefix closes the session immediately (no resync possible).
  Undecodable bodies are counted; more than 5 per session (`maxMalformedMessages`) closes it.
* Presence is by field number, so empty submessages (`ConfigurationAck`,
  `remote_start{started:false}`) are recognised.

## 5. Message flow

### Pairing (port 6467, `OuterMessage`, always `protocol_version=2`, `status=200`)
```
client → PairingRequest{service_name="atvremote", client_name="Omnivo"}
TV     → PairingRequestAck{server_name}
client → Options{input_encodings=[{HEXADECIMAL, 6}], preferred_role=INPUT}
TV     → Options
client → Configuration{encoding={HEXADECIMAL, 6}, client_role=INPUT}
TV     → ConfigurationAck                 (TV now shows a 6-hex-char code)   → PairingStatus.awaitingPin
client: PinProvider(PinRequest(length: 6, hex: true, attempt: n))
        secret = SHA-256(n_c ‖ e_c ‖ n_s ‖ e_s ‖ bytes(code[2:]))   (minimal big-endian ints)
        secret[0] must equal int(code[0:2],16), else re-prompt (≤ 3 attempts), nothing sent
client → Secret{secret}
TV     → SecretAck                        → pins stored, remote session opened → paired
         (status 402 BAD_SECRET → rejected)
```
`connect()` with no stored record opens the pairing TLS channel only (no polo message, so no code
appears on the TV) and reports `connected` + `unpaired` with all capabilities unknown. Timeouts:
10 s per step (S1 `PAIRING_TIMEOUT`), 2 min for the user to type the code (→ `timedOut`).
Cancellation closes the pairing socket (→ `failed`, `CancelledFailure`). A null PIN →
`failed`. A PIN provider exception → `failed`. The PIN is never logged.

### Remote (port 6466, `RemoteMessage`)
```
TV     → RemoteConfigure{code1=features, device_info{model, vendor, …, app_version}}
client → RemoteConfigure{code1=features ∩ requested, device_info{unknown1=1, unknown2="1",
                          package_name="atvremote", app_version="1.0.0"}}
TV     → RemoteSetActive
client → RemoteSetActive{active=negotiated features}
TV     → RemoteStart{started}                 → session ready (power on / standby)
TV     → RemoteSetVolumeLevel{volume_max(6), volume_level(7), volume_muted(8)}
TV     → RemoteImeKeyInject{app_info{counter(1), app_package(12)}, text_field_status{counter_field(1)}}
TV     → RemotePingRequest{val1}   ⇒ client → RemotePingResponse{val1}   (every ~5 s)
client → RemoteKeyInject{key_code, direction=SHORT(3)}
client → RemoteImeBatchEdit{ime_counter, field_counter, edit_info[{insert=1, {start=end=len, value}}]}
client → RemoteAppLinkLaunchRequest{app_link}
```
Requested features: PING|KEY|IME|POWER|VOLUME|APP_LINK (voice never). Handshake deadline 8 s.
No message in either direction for 16 s (S1 idle; S1 resets on sends too because the TV only
pings while no command is sent) closes the session with `TimeoutFailure`. **No automatic
reconnect**; the caller calls `connect()` again (stored credentials are reused). A TV that no
longer knows our certificate either fails the TLS handshake or closes right after it (TLS 1.3);
both map to `AuthorizationFailure` and pairing status `unpaired`. Closes we initiate ourselves
(cancel, timeout, `disconnect()`) never change the pairing status.

Brief vs. source: the brief names `RemoteImeShowRequest` for the current app; S1 takes the
current app from `RemoteImeKeyInject.app_info.app_package` (ImeShowRequest only carries the
field counter). Implementation follows S1.

## 6. Capability table

Evidence column: **SOURCE** = behaviour taken from S1/S4/S5; **MOCK** = exercised end-to-end
against the loopback mock TV in tests. Nothing is physically verified.

| Capability | Status | Core evidence value | Mechanism | Delivery | Evidence |
|---|---|---|---|---|---|
| navigation | supported if KEY bit | deviceAdvertised; `OptionsConstraint{up,down,left,right,ok,back,home,menu}` | DPAD_UP/DOWN/LEFT/RIGHT 19–22, DPAD_CENTER 23, BACK 4, HOME 3, MENU 82 | sent | SOURCE+MOCK |
| mediaPlayback | supported if KEY | deviceAdvertised; `OptionsConstraint{play,pause,stop,rewind,fastForward,playPause}` | 126,127,86,89,90,85 | sent | SOURCE+MOCK |
| volumeStep | supported if KEY | deviceAdvertised; `RangeConstraint(0, volume_max)` once reported | VOLUME_UP 24 / DOWN 25 | confirmed when, within 1.2 s, the reported level moves the requested way (or sits at the limit) from a known prior level; else sent; unknown prior level → sent without waiting | SOURCE+MOCK |
| muteToggle | supported if KEY | deviceAdvertised | VOLUME_MUTE 164 | confirmed only when `muted` changes from a known prior value; unknown prior → sent | SOURCE+MOCK |
| mute (SetMute) | supported if KEY+VOLUME and mute state reported, else unknown | observedResponse | VOLUME_MUTE only if reported state differs (as S4); no-op if equal | confirmed / sent | SOURCE+MOCK |
| powerToggle | supported if KEY | deviceAdvertised | POWER 26; RemoteStart reports result | confirmed only when the reported power state changes from a known prior value; unknown prior → sent | SOURCE+MOCK |
| channelStep | supported if KEY | deviceAdvertised | CHANNEL_UP 166 / DOWN 167 | sent | SOURCE+MOCK |
| textInput (SendText, SendEnter) | supported if IME bit | deviceAdvertised; `MaxLengthConstraint(256)` | RemoteImeBatchEdit with last seen counters; ENTER 66 | sent | SOURCE+MOCK |
| textDelete | supported if KEY | deviceAdvertised | DEL 67 × count | sent | SOURCE+MOCK |
| appLaunch | supported if APP_LINK bit | deviceAdvertised | RemoteAppLinkLaunchRequest. **Allow-list** (security review M2): package id, `http`/`https` with a host and no userinfo, or `market://launch|details?id=<package>`; everything else refused | sent | SOURCE+MOCK |
| deviceInfo | supported | observedResponse | RemoteConfigure device_info (model, vendor, remote-service version) | RefreshState → acknowledged (state is pushed, no request exists) | SOURCE+MOCK |
| stateSubscription | supported | observedResponse | power / volume / mute / foreground app pushed | — | SOURCE+MOCK |
| volumeSet | unsupported | protocolDefault | S1/S4 never send RemoteSetVolumeLevel; HA has no VOLUME_SET | — | SOURCE |
| powerOn / powerOff | unsupported | protocolDefault | only a toggle exists; use powerToggle | — | SOURCE |
| inputSwitch / inputList | unsupported | protocolDefault | no input request (TV_INPUT 178 only opens a menu) | — | SOURCE |
| appList | unsupported | protocolDefault | no app list | — | SOURCE |
| pointer | unsupported | protocolDefault | no pointer messages | — | SOURCE |
| wakeOnLan | unsupported | protocolDefault | not implemented | — | — |

Missing feature bits produce `unsupported` with evidence `deviceAdvertised` and a reason.
Before pairing every capability is `unknown`. `LaunchApp` accepts a package id
(`com.example.app`) or a URI; `file`, `content`, `javascript`, `data`, `about`, `intent`,
`android-app` schemes, whitespace/control characters and > 1024 chars are refused locally.

## 7. Manufacturer compatibility (never physically verified)

Availability depends on the **Android TV Remote Service** app (S8) being present and recent,
not on the brand (S1 README, S5).

| Device family | Assessment | Basis |
|---|---|---|
| Google TV / Chromecast with Google TV | SOURCE VERIFIED (protocol is the one the Google TV app uses) | S1 README, S5 |
| NVIDIA SHIELD | SOURCE VERIFIED (cert subject example in S1; SHIELD wake caveat in S5) | S1, S5 |
| Nexus Player | SOURCE VERIFIED (dnQualifier subject example in S1) | S1 |
| Sony BRAVIA (Android TV / Google TV) | UNKNOWN — expected to work if Remote Service present | S5 general statement only |
| TCL (Android TV / Google TV) | UNKNOWN — S5: unavailable when off unless "Screenless service" enabled | S5 |
| Philips (Android TV) | UNKNOWN | — |
| Xiaomi (Mi TV / Mi Box) | UNKNOWN — S5: becomes unavailable when off and cannot be turned on | S5 |
| Hisense (Android TV models) | UNKNOWN | — |
| Amazon Fire TV | NOT SUPPORTED (no Remote Service; sideloading fails) | S5 |

## 8. Dependencies

| Package | Version | Licence | Why |
|---|---|---|---|
| pointycastle | ^4.0.0 (resolved 4.0.0; transitive: convert, collection — Dart team, BSD) | MIT | RSA-2048 key generation, SHA-256, PKCS#1 v1.5 signing for the client certificate. `dart:io`/`crypto` cannot generate RSA keys. ASN.1/X.509 DER writing and the bounded reader are hand-written (~250 lines) instead of adding asn1lib/basic_utils. |

`pub get` under workspace resolution adds `pointycastle 4.0.0` to the root `pubspec.lock`.

## 9. Residual risks

1. **Never run against a real TV.** Wire bytes were checked against S2/S3 field numbers by hand
   and against an independent Python-derived secret vector, but TV-side tolerance of our
   certificate (Dart/BoringSSL-generated, our DER encoder) is unverified.
2. Remote-port certificate: we require 6466 to present the certificate pinned on 6467 at
   pairing (the only key the code authenticates). If some TV uses distinct certificates on the
   two ports, pairing succeeds but the remote session fails with `TrustFailure` — an availability
   risk, not a security one. Unverified on hardware.
3. TOFU at pairing: an attacker on the LAN during the first pairing could intercept; the 6-digit
   code binds both public keys (SHA-256 over both moduli), which defeats a man-in-the-middle that
   substitutes either key, as long as the user reads the code from the real TV.
4. IME text depends on counters the TV pushed; S5 reports some manufacturer keyboards show
   "use the keyboard on your mobile device". Delivery is only `sent`.
5. App launch by package id is unreliable on many devices (S5); deep links preferred.
6. Feature bit semantics (S1 `Feature`) are reverse-engineered; `UNKNOWN_1` (bit 4) is never requested.
7. mDNS records without `bt` get a name-hash id that cannot deduplicate with a probe id.
8. Some TVs (Xiaomi, TCL without Screenless service) drop off the network in standby (S5); the
   adapter reports disconnected and does not reconnect by itself.
9. Volume/mute/power commands wait up to `stateConfirmTimeout` (1.2 s) for the TV's state push
   before returning `sent`; UI should not block on them.
10. Contract semantic gap: an unpaired `connect()` is reported `connected` while only the pairing
   TLS channel is open (the TV refuses unpaired clients on 6466).

## 10. Changes after the Phase 02 independent reviews

- App links: deny-list replaced by the allow-list above (security review M2); tests cover `tel:`, `sms:`, `smb:`, vendor schemes, bad `market:` ids and userinfo URLs.
- Delivery: volume/mute/power confirmation tightened (protocol review); regression test "volume stuck".
- `SetMute` emulation via the mute toggle is allowed by the amended ADR-028 (state-guarded only).
- Open (OPEN-ISSUES): IME positions counted in code points (C-16); unpaired `connect()` reports `connected` (C-20).
