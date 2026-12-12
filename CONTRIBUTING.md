# Contributing to Omnivo

Bug reports, TV test results and pull requests are welcome.

## Test on your TV

This is the most useful help right now, because only one LG model has been [tested](README.md#tv-support). [Open an issue](https://github.com/Abdel-RahmanSaied/OmnivoApp/issues) with the TV's model and software version, your phone's OS, and what worked or failed. You can copy logs from the app's Diagnostics screen. Pairing keys are redacted, but remove your TV's IP address and device ID before posting.

## Send a change

1. For anything larger than a small fix, open an issue first so we can agree on the approach.
2. Fork the repository and create a branch.
3. Add or update tests for any behavior you change.
4. Run the checks below, plus `dart test` in each package you changed. The README explains [testing](README.md#testing).
5. Open a pull request that explains what changed and which TV you tested on, if any.

```sh
dart format lib test packages
flutter analyze
flutter test
```

## Project rules

- Add new interface text in both English and Arabic, in `lib/l10n/app_en.arb` and `lib/l10n/app_ar.arb`.
- Never log pairing keys, PINs or text the user types.
- Use made-up IP addresses and device IDs in tests, never those of your own devices.
- Don't copy code from other projects. If you learned a protocol detail from one, credit it in the package's `NOTICE` file.

To support a new kind of TV, follow [Adding a TV platform](README.md#adding-a-tv-platform).

## License of contributions

Omnivo uses the [MIT License](LICENSE). By contributing, you agree that your contribution is released under the same license.
