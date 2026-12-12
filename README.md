<img src="ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png" alt="Omnivo app icon" width="96">

# Omnivo

A smart TV remote for iOS and Android, built with Flutter. It talks to the TV directly over your home Wi-Fi: no account, no backend, no analytics or telemetry.

> **Status: early development (0.1.0).** Only one LG TV has been tested with real hardware. See [TV support](#tv-support) before you rely on it.

## Features

- Directional pad, touchpad, volume, channel and media controls
- App launcher with search and per-TV favorites
- Input switching and typing on the TV from your phone
- Power off, sleep timer and Wake-on-LAN power on (best effort)
- TV discovery on the local network, with manual IP entry as a fallback
- English and Arabic interface
- Built-in diagnostics screen and a simulated TV, so you can try the app without hardware

What works on a given TV depends on its platform. The app asks each adapter which capabilities it supports.

## TV support

| Platform | Package | Tested on a real TV? | Notes |
|---|---|---|---|
| LG webOS | `omnivo_lg_webos` | **Yes, one model:** LG OLED B4 (2024) | Text input is sent, but its on-screen result is unconfirmed |
| Samsung Tizen (2016 and later) | `omnivo_samsung_tizen` | No, mock TV only | Volume is step-only; power and mute are toggles |
| Android TV / Google TV | `omnivo_android_tv` | No, mock TV only | Power is toggle-only; no app list or Wake-on-LAN |

### Known limits

- **Finding TVs on iOS:** automatic search finds LG TVs only. Other platforms need the TV's IP address, because iOS restricts multicast without an Apple entitlement.
- **Turning a TV on:** this needs the TV's network standby setting (on LG, "Turn on via Wi-Fi"). It may fail shortly after the TV was switched off.

## Getting started

You need Flutter 3.50 or later (Dart 3.14), plus Xcode for iOS or the Android SDK for Android.

```sh
git clone https://github.com/Abdel-RahmanSaied/OmnivoApp.git
cd OmnivoApp
flutter pub get
flutter run
```

To connect a TV:

1. Put your phone and TV on the same Wi-Fi network.
2. Tap **Choose TV**, then search or enter the TV's IP address.
3. Tap **Pair** and accept the request on the TV. Android TV shows a code to type instead.

**Building for a device**

- **iOS** (15.0 or later): select your own signing team in Xcode.
- **Android:** release builds currently use the debug signing key. Add your own signing config before distributing one.

## Project structure

The repository is a Dart pub workspace. The Flutter app is at the root, and each TV platform is a separate pure Dart package.

```text
lib/                          Flutter app: remote UI, diagnostics, platform services
packages/
  omnivo_core/                Device model, capabilities, commands, adapter interfaces
  omnivo_discovery/           SSDP, mDNS and UPnP discovery, host validation
  omnivo_lg_webos/            LG webOS adapter
  omnivo_samsung_tizen/       Samsung Tizen adapter
  omnivo_android_tv/          Android TV / Google TV adapter
  omnivo_device_contract/     Shared test suite that every adapter must pass
```

`omnivo_core` has no Flutter or network code. Adapters depend on `omnivo_core` and `omnivo_discovery`, never on each other. `lib/main.dart` is the only place that decides which adapters the app uses.

### Adding a TV platform

1. Create a package in `packages/`, and add it to the `workspace` list in `pubspec.yaml`.
2. Implement `DeviceAdapter` and `DeviceConnection` from [`interfaces.dart`](packages/omnivo_core/lib/src/interfaces.dart).
3. Run `deviceConnectionContract` from `omnivo_device_contract` against a mock of the device.
4. Add the package to the app's dependencies and register the adapter in `lib/main.dart`.

The [Samsung](packages/omnivo_samsung_tizen/PROTOCOL-NOTES.md) and [Android TV](packages/omnivo_android_tv/PROTOCOL-NOTES.md) protocol notes show what an adapter has to cover.

## Testing

Run the app checks from the root:

```sh
flutter analyze
flutter test
```

Run each package's tests from its own folder:

```sh
cd packages/omnivo_lg_webos
dart test
```

These tests use mock TVs, so no hardware is needed. The Samsung tests need `openssl` on your `PATH`.

An opt-in suite controls a real LG TV. It is skipped unless you configure it; the variables are described at the top of [`physical_lg_tv_test.dart`](packages/omnivo_lg_webos/test/physical/physical_lg_tv_test.dart).

## Security

- Pairing keys are kept in the iOS Keychain or through Android Keystore-backed storage, and are redacted from logs.
- On encrypted connections, the TV's certificate is pinned the first time you pair. The app refuses to send keys if it later changes.
- The app connects only to local network addresses.
- Samsung TVs from 2016–17 support only an unencrypted connection. The app never sends a pairing token over it.

One limit to know about: the first pairing trusts whichever device answers at the address you chose, so pair on a network you trust.

## Contributing

Bug reports, TV test results and pull requests are welcome.

**Test on your TV.** This is the most useful help right now, because only one LG model has been tested. [Open an issue](https://github.com/Abdel-RahmanSaied/OmnivoApp/issues) with the TV's model and software version, your phone's OS, and what worked or failed. You can copy logs from the app's Diagnostics screen. Pairing keys are redacted, but remove your TV's IP address and device ID before posting.

**Send a change**

1. For anything larger than a small fix, open an issue first so we can agree on the approach. The project has no license yet, so ask there if you're unsure how your contribution could be used.
2. Fork the repository and create a branch.
3. Add or update tests for any behavior you change.
4. Run the checks below, plus `dart test` in each package you changed.
5. Open a pull request that explains what changed and which TV you tested on, if any.

```sh
dart format lib test packages
flutter analyze
flutter test
```

**Project rules**

- Add new interface text in both English and Arabic, in `lib/l10n/app_en.arb` and `lib/l10n/app_ar.arb`.
- Never log pairing keys, PINs or text the user types.
- Use made-up IP addresses and device IDs in tests, never those of your own devices.
- Don't copy code from other projects. If you learned a protocol detail from one, credit it in the package's `NOTICE` file.

## License

No license has been chosen yet, so all rights are reserved. Third-party attributions are in the `NOTICE` files of the [LG](packages/omnivo_lg_webos/NOTICE), [Samsung](packages/omnivo_samsung_tizen/NOTICE) and [Android TV](packages/omnivo_android_tv/NOTICE) packages.

## Disclaimer

Omnivo is not affiliated with or endorsed by LG Electronics, Samsung or Google. Product names are trademarks of their owners and are used only to describe compatibility.
