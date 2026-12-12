# Samsung Tizen remote-control API — protocol notes

Licence note: samsungtvws is LGPL-3.0. It was consulted for protocol facts only; Omnivo's implementation is written independently and does not translate or port its source structure or code. Where possible, facts are also cited from Home Assistant's documentation and code (Apache-2.0).

Status: **implemented against a mock TV only. Nothing here has been physically verified.** We have no Samsung TV. Every fact below comes from one of the sources listed, and the Evidence column says which kind of evidence backs it:

- **SOURCE**: stated in a maintained open-source implementation or in Samsung or Home Assistant documentation.
- **MOCK**: exercised end-to-end against the loopback mock in `test/support/mock_samsung_tv.dart`. The mock follows the sources, so a MOCK test proves Omnivo's behaviour, not the TV's.

## Sources

| # | Source | Licence | Used for |
|---|---|---|---|
| S1 | samsungtvws: [`remote.py`](https://github.com/xchwarze/samsung-tv-ws-api/blob/master/samsungtvws/remote.py), [`connection.py`](https://github.com/xchwarze/samsung-tv-ws-api/blob/master/samsungtvws/connection.py), [`command.py`](https://github.com/xchwarze/samsung-tv-ws-api/blob/master/samsungtvws/command.py), [`event.py`](https://github.com/xchwarze/samsung-tv-ws-api/blob/master/samsungtvws/event.py), [`rest.py`](https://github.com/xchwarze/samsung-tv-ws-api/blob/master/samsungtvws/rest.py), [`shortcuts.py`](https://github.com/xchwarze/samsung-tv-ws-api/blob/master/samsungtvws/shortcuts.py), [`helper.py`](https://github.com/xchwarze/samsung-tv-ws-api/blob/master/samsungtvws/helper.py) | LGPL-3.0 (facts only, no code copied) | URL layout, `{method, params}` envelope, key-click params, event names, token in `data.token`, `ed.installedApp.get`, `ed.apps.launch`, SendInputString/SendInputEnd, base64 `name` |
| S2 | Home Assistant `samsungtv`: [`bridge.py`](https://github.com/home-assistant/core/blob/dev/homeassistant/components/samsungtv/bridge.py), [`const.py`](https://github.com/home-assistant/core/blob/dev/homeassistant/components/samsungtv/const.py), [`media_player.py`](https://github.com/home-assistant/core/blob/dev/homeassistant/components/samsungtv/media_player.py), [`manifest.json`](https://github.com/home-assistant/core/blob/dev/homeassistant/components/samsungtv/manifest.json) | Apache-2.0 | Ports 8001/8002/8000/55000; `PowerState == "on"`; H/J detection (`modelName[4] in ("H","J")`); `ms.channel.timeOut` means the TV is asleep; `KEY_MUTE` is a toggle; volume set goes through UPnP DMR (not this API); KEY_TV/KEY_HDMI sources; Frame TV power-off quirk; SSDP ST; pairing timeout 31 s |
| S3 | Home Assistant test fixtures: [`tests/components/samsungtv/fixtures`](https://github.com/home-assistant/core/tree/dev/tests/components/samsungtv/fixtures) | Apache-2.0 (copied into `test/fixtures`, see NOTICE) | Shape of the REST device info (2016 KU, 2017 Frame with TokenAuthSupport, 2015 JU) and of the installed-app event; SSDP RemoteControlReceiver reply |
| S4 | [Home Assistant Samsung Smart TV docs](https://www.home-assistant.io/integrations/samsungtv/) | — | Key list (KEY_PLAY/PAUSE/STOP/REWIND/FF, KEY_HDMI, KEY_SOURCE); "KEY_POWEROFF is KEY_POWER on 2016+"; WoL must be enabled on the TV; H/J encrypted pairing; Allow prompt and the "Access notification" setting |
| S5 | [Samsung developer forum: "Check TV Status / Ambient Mode or Normal Mode"](https://forum.developer.samsung.com/t/check-tv-status-ambient-mode-or-normal-mode/9699) | — | REST `PowerState` values `"on"` / `"standby"` (one user report, weak) |
| S6 | [samsungtvws README](https://github.com/xchwarze/samsung-tv-ws-api) | LGPL-3.0 | Generation scope: Tizen 2016+, H/J (2014–2015) encrypted, pre-2014 legacy on port 55000 |

## Wire format (as implemented)

- **REST device info** (unauthenticated): `GET http://<tv>:8001/api/v2/`. JSON with a `device` object containing `duid` / `id` (`uuid:…`), `modelName`, `model` (`17_KANTM_UHD`, where the prefix is the model year), `name`, `TokenAuthSupport` (`"true"`), `FrameTVSupport`, `OS`, `wifiMac`, and on newer firmware `PowerState`. [S2, S3, S5]
  - Omnivo caps the body at 32 KiB, does not follow redirects, and enforces a whole-request deadline.
  - It requires `type` to contain "Samsung" and a valid id.
  - It **never** connects to the `uri` field in the reply.
- **Channel**: `ws://<tv>:8001/api/v2/channels/samsung.remote.control?name=<base64(name)>` on 2016–2017 sets, or `wss://<tv>:8002/…&token=<token>` on 2018+ (TokenAuthSupport). The token is attached **only** to wss. [S1]
- **Handshake**: the TV sends events. Omnivo ignores every event that is not a handshake outcome (bounded by the handshake timeout and the channel's frame/flood limits) until one of these arrives:
  - `ms.channel.connect`, with the token in `data.token`;
  - `ms.channel.unauthorized`, meaning the user denied the prompt;
  - `ms.channel.timeOut`, meaning the TV is asleep (S2). This is **not** a pairing timeout.
  - [S1, S2]
- **Envelope**: `{"method": "...", "params": {...}}`. [S1]
- **Key**: `{"method":"ms.remote.control","params":{"Cmd":"Click","DataOfCmd":"KEY_…","Option":"false","TypeOfRemote":"SendRemoteKey"}}`. [S1]
  - Note: `Option` is the **string** `"false"` in samsungtvws. The brief described it as a boolean; Omnivo follows the source.
- **App list**:
  - Request: `ms.channel.emit` with `{"event":"ed.installedApp.get","to":"host"}`.
  - Reply: event `ed.installedApp.get`, with the list in `data.data[]` (`appId`, `name`, `app_type`, `icon`).
  - [S1, S3]
- **App launch**: `ms.channel.emit` with `{"event":"ed.apps.launch","to":"host","data":{"action_type":…,"appId":…,"metaTag":""}}`. [S1]
  - `action_type` is always `DEEP_LINK`, the form Home Assistant uses for every app. (An earlier per-`app_type` rule taken from a samsungtvws code comment was removed after the provenance audit; whether some apps need `NATIVE_LAUNCH` is unverified until hardware testing.)
- **Text**: `{"Cmd":<base64 UTF-8>,"DataOfCmd":"base64","TypeOfRemote":"SendInputString"}` and `{"TypeOfRemote":"SendInputEnd"}`. These only have an effect while the TV keyboard is open; the TV signals this with the `ms.remote.imeStart` / `ms.remote.imeEnd` events. [S1]
- **Errors**: `ms.error` with `data.message`. The message `"unrecognized method value : ms.remote.control"` means the TV needs encrypted (H/J) pairing. [S2]

## Firmware generations

| Generation | Detection | Transport | Pairing | Omnivo |
|---|---|---|---|---|
| Pre-2014 (C/D/E/F) | no REST `/api/v2/` | legacy TCP 55000 | — | **Unsupported**. Never probed, because there is no port scanning. `probeHost` returns null. [S6, S2] |
| 2014–2015 H/J (encrypted) | REST answers, no TokenAuthSupport, `modelName[4]` is H or J [S2] (fixture `UE48JU6400`), or `ms.error` "unrecognized method value" | port 8000, PIN pairing with encryption | PIN | **Explicitly unsupported**, with typed results: `identify()` returns `SamsungUnsupportedGeneration`, `probeHost()` returns null, `connect()` fails with `ProtocolFailure`, and discovery reports it through `onError`. [MOCK] |
| 2016–2017 Tizen | REST answers, no TokenAuthSupport | `ws://:8001` (plaintext) | "Allow" prompt; no token | Supported (`SamsungGeneration.tizenPlain`). [SOURCE + MOCK] |
| 2018+ Tizen (and some 2017 sets, e.g. the `17_` UE43LS003 fixture) | `TokenAuthSupport: "true"` | `wss://:8002`, self-signed cert | "Allow" prompt, then a token | Supported (`SamsungGeneration.tizenToken`). The transport choice comes from TokenAuthSupport, **never** from the model year. [SOURCE + MOCK] |

K-series (2016) models may need the encrypted method only as a fallback (S2 `model_may_require_encryption`). Omnivo does not attempt that fallback.

## Capability matrix (paired TV)

| Capability | Status | How | Evidence |
|---|---|---|---|
| volumeStep | supported | KEY_VOLUP / KEY_VOLDOWN | SOURCE S1, S2 + MOCK |
| volumeSet | **unsupported** | HA sets volume through a separate UPnP DMR device (S2 `media_player.py`, `self._dmr.async_set_volume_level`), not this API; out of scope | SOURCE S2 |
| mute (explicit on/off) | **unsupported** | Only a toggle key exists (HA ignores the `mute` argument) | SOURCE S2 |
| muteToggle | supported | KEY_MUTE | SOURCE S1, S2 + MOCK |
| channelStep | supported | KEY_CHUP / KEY_CHDOWN | SOURCE S1 + MOCK |
| navigation | supported, `OptionsConstraint` {up, down, left, right, ok, back, home, menu} | KEY_UP/DOWN/LEFT/RIGHT, KEY_ENTER, KEY_RETURN, KEY_HOME, KEY_MENU | SOURCE S1 (`shortcuts.py`) + MOCK |
| mediaPlayback | supported, `OptionsConstraint` {play, pause, stop, rewind, fastForward} | KEY_PLAY/PAUSE/STOP/REWIND/FF. **No play/pause toggle** is sourced, so `playPause` returns `CommandFailed(InvalidInputFailure)` and is not sent | SOURCE S4, S2 + MOCK |
| powerToggle | supported | KEY_POWER. On Frame TVs a short press may only toggle Art Mode (S2) | SOURCE S1, S2, S4 + MOCK |
| powerOff (explicit) | **unsupported** | Only the toggle exists on 2016+ ("KEY_POWEROFF is KEY_POWER on newer TVs") | SOURCE S4 |
| powerOn / wakeOnLan | supported only with a valid `wifiMac` (otherwise unknown) | Wake-on-LAN magic packet. Reported `confirmed` only when the **same duid** answers REST and reports `PowerState: on`; `acknowledged` when it answers without a PowerState field (reachable ≠ screen on); otherwise `sent` | SOURCE S4 (WoL) + MOCK |
| appList | **unknown** until the TV answers, then supported (observedResponse) | `ed.installedApp.get` | SOURCE S1, S3 + MOCK |
| appLaunch | supported | `ed.apps.launch` (DEEP_LINK) | SOURCE S1 + MOCK |
| inputSwitch | supported, `OptionsConstraint` {TV, HDMI} | KEY_TV / KEY_HDMI source keys. There is no explicit input selection; other ids return `InvalidInputFailure` | SOURCE S2 (`SOURCES`) + MOCK |
| inputList | **unsupported** | The API does not list inputs | SOURCE (absence in S1/S2) |
| textInput | `temporarilyUnavailable` until `ms.remote.imeStart`, `supported` (observedResponse) while the keyboard is open; `MaxLengthConstraint(256)` | SendInputString; SendEnter is sent as SendInputEnd | SOURCE S1 + MOCK |
| textDelete | **unsupported** | No sourced command | — |
| pointer | **unsupported** | `ProcessMouseDevice` Move exists in S1, but click is not sourced, so pointer is not implemented | — |
| deviceInfo | supported (observedResponse) | REST `/api/v2/` | SOURCE S2, S3 + MOCK |
| stateSubscription | **unsupported** | No push state in this API | — |

**Delivery honesty.** Keys, app launch and text are fire-and-forget, so they always report `DeliveryLevel.sent`. RefreshState reports `acknowledged`. Power-on reports `confirmed` only when REST re-identification also reports `PowerState: on`.

**Power state.** `PowerState` "on" maps to `PowerState.on` and "standby" to `PowerState.standby`. Anything else, or a missing value, gives `null` (unknown, never a default).

## Security controls

- **Local-only destinations.** Every connection, probe and Wake-on-LAN goes through `resolveLocalDestination`.
  - Public IP literals are refused synchronously in `descriptorForManualHost`.
  - Every connect uses the resolved address, which guards against DNS rebinding.
- **Per-connection TOFU pin, no global TLS bypass.**
  - `SecurityContext(withTrustedRoots: false)`, so every certificate goes through the pin callback; a publicly valid certificate cannot bypass the pin.
  - Only the exact host:port is eligible.
  - The pin is the full leaf DER, so no hash dependency is needed. That the callback receives the **leaf** (not the CA) for a CA-signed chain was checked against a test-time CA + leaf chain [MOCK, one-off probe]; two TVs under one CA therefore get different pins.
  - On a mismatch, the TLS handshake fails **before** the HTTP upgrade, so the token (which sits in the upgrade URL) is never sent. The result is a `TrustFailure`, and the stored pairing is kept rather than silently re-paired.
- **Token binding.**
  - The record is stored under `omnivo.samsung-tizen.<duid>`, and the duid comes from REST.
  - The repository ignores a record whose embedded id differs from the key.
  - The token is sent only over wss and only with that record's pin. A host spoofing TV A's duid without A's certificate never receives A's token (tested).
- **No downgrade.** A TV paired over TLS that later reports no TokenAuthSupport is refused with `TrustFailure`; Omnivo never tries plaintext.
- **Secrets.**
  - The token never appears in logs, error messages or events. Transport errors use fixed strings because dart:io messages may echo the URL; a test asserts this.
  - The MAC never appears in diagnostics.
  - `DiagnosticLog` additionally redacts `token=`.
- **Bounded input.**
  - Frames are limited to 256 KiB (configurable `maxFrameLength`).
  - Parsing is strict: a JSON object with a validated `event`.
  - After 20 malformed frames the session closes.
  - More than 200 frames per second is treated as a flood and closes the session (count-based and configurable).
  - Lists are capped at 300 apps.
  - WebSocket compression is off, which prevents inflate bombs.
- **Timeouts and cancellation.** Connect, REST, the stored-pairing handshake (5 s), pairing (30 s) and requests (5 s) all time out. Probe, connect and pair accept `CancellationToken`.
- **No retries.** Commands and pairing are never retried. Loss of connection gives `disconnected`, and reconnection is manual.
- **Session-generation token** against lifecycle races, as in the LG adapter.

## Residual risks

1. **No physical validation.** Key names, the handshake and the app-launch types rest only on S1–S4.
2. **2016–2017 sets use plaintext ws on 8001.** The LAN can observe key presses, and anyone on the LAN can spoof the TV. No secret is at stake because no token exists.
3. **TOFU limits.**
   - The first pairing trusts whatever certificate is presented.
   - Samsung TV certificates may be shared across models (unknown); if so, the pin proves "same certificate", and device identity relies on the REST duid, which is fetched over plaintext.
   - A firmware update that rotates the certificate forces re-pairing.
4. **`PowerState: "standby"`** is supported by a single forum post (S5). Some TVs omit PowerState; power is then unknown.
5. **Wake-on-LAN.**
   - It uses `wifiMac`, which may not wake TVs on a wired connection.
   - It needs the TV's network-standby / "Power On with Mobile" setting.
   - The directed broadcast assumes a /24 subnet.
6. **Frame TVs.** `KEY_POWER` may only toggle Art Mode. HA uses a ~4 s long press, which Omnivo does not implement.
7. **The Allow prompt may reappear on every connection** when the TV's "Access notification" is set to "every time" (S4). A reconnect then fails after 5 s with `AuthorizationFailure` and the user must pair again.
8. **Subnets/VLANs.** S4 reports that the TV refuses WebSocket connections across subnets.
9. **Text input** relies on `ms.remote.imeStart`. Firmware that does not emit it leaves text input unavailable.
10. **Frame size.** dart:io buffers a whole frame before Omnivo can check its size. The limit protects parsing and memory growth after receipt, not the receive buffer itself.
11. **K-series encrypted fallback** (S2) is not attempted.

## Changes after the Phase 02 independent reviews

- `ms.channel.unauthorized` **during** a session (protocol review): the session fails with `AuthorizationFailure`, the stored token and host alias are deleted, capabilities are cleared and pairing becomes `unpaired`. Test asserts the store is empty afterwards.
- `appList` starts `unknown` (protocol review).
- Wake-on-LAN without a PowerState field reports `acknowledged`, not `confirmed` (self-review).
- Every `HttpClient` uses `findProxy = DIRECT` (security review L2).
- Open (OPEN-ISSUES): message size checked after buffering (C-15); app launch type sourced from a commented-out upstream line (C-17); Frame TV power (C-18); clean-room position for counsel (C-3).
