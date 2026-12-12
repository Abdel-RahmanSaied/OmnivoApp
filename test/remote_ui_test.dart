import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omnivo_app/l10n/gen/app_localizations.dart';
import 'package:omnivo_app/main.dart';
import 'package:omnivo_app/src/diagnostics_controller.dart';
import 'package:omnivo_app/src/ui/remote_widgets.dart';
import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';

DiagnosticsController _controller({CredentialStore? prefs}) => DiagnosticsController(
  adapters: const [],
  manualAdapterId: FakeDeviceAdapter.id,
  simulated: FakeDeviceAdapter(
    capabilities: {for (final c in DeviceCapability.values) c: SupportStatus.supported},
    apps: const [NamedItem('netflix', 'Netflix'), NamedItem('youtube', 'YouTube')],
  ),
  log: DiagnosticLog(),
  preferences: prefs,
);

Future<void> _phone(WidgetTester t) async {
  t.view.physicalSize = const Size(1320, 2868); // iPhone 16 Pro Max
  t.view.devicePixelRatio = 3;
  // Looping ambient animations honour "Reduce Motion"; enable it so
  // pumpAndSettle can settle.
  t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

void main() {
  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets('no TV: connect hero renders without overflow (${locale.languageCode})', (t) async {
      await _phone(t);
      await t.pumpWidget(OmnivoApp(controller: _controller(), initialLocale: locale));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('chooseTvButton')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('demo TV: pair, then the full remote works (${locale.languageCode})', (t) async {
      await _phone(t);
      final c = _controller();
      await t.pumpWidget(OmnivoApp(controller: c, initialLocale: locale));
      await t.runAsync(() => c.select(FakeDeviceAdapter.simulatedTv));
      await t.pumpAndSettle();
      // Unpaired: remote dimmed and keys disabled, pairing card shown.
      expect(find.byKey(const Key('pairButton')), findsOneWidget);
      await t.tap(find.byKey(const Key('volUpKey')));
      expect(c.results, isEmpty, reason: 'keys are disabled before pairing');

      await t.runAsync(() => c.pair());
      await t.pumpAndSettle();
      expect(find.byKey(const Key('pairButton')), findsNothing);
      await t.drag(find.byType(ListView).first, const Offset(0, -1200));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('app-netflix')), findsOneWidget);
      await t.drag(find.byType(ListView).first, const Offset(0, 1200));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const Key('volUpKey')));
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(find.byKey(const Key('navOk')));
      await t.pumpAndSettle();
      expect(c.results.map((r) => r.commandName), containsAll(['volume.up', 'nav.ok']));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('D-pad keeps physical left/right in Arabic', (t) async {
    await _phone(t);
    final c = _controller();
    await t.pumpWidget(OmnivoApp(controller: c, initialLocale: const Locale('ar')));
    await t.runAsync(() async {
      await c.select(FakeDeviceAdapter.simulatedTv);
      await c.pair();
    });
    await t.pumpAndSettle();
    expect(
      t.getCenter(find.byKey(const Key('navLeft'))).dx,
      lessThan(t.getCenter(find.byKey(const Key('navRight'))).dx),
    );
  });

  testWidgets('remembers the last real TV host for the next launch', (t) async {
    final prefs = InMemoryCredentialStore();
    // Real LG adapter for the manual-IP path, with a socket factory that
    // refuses immediately: nothing reaches the network.
    final lg = LgWebOsAdapter(
      credentials: InMemoryCredentialStore(),
      socketFactory: (_, _, _) async => throw const DeviceException(NotConnectedFailure()),
    );
    final c = DiagnosticsController(
      adapters: [lg],
      manualAdapterId: lg.adapterId,
      log: DiagnosticLog(),
      preferences: prefs,
    );
    // Nothing answers → typed "not found", nothing remembered.
    expect(await t.runAsync(() => c.connectManual('192.168.1.226')), ManualConnectResult.notFound);
    expect(await t.runAsync(c.lastHost), isNull);
    // Picking a real device remembers adapter + host for the next launch…
    await t.runAsync(() => c.select(lg.descriptorForManualHost('192.168.1.226')!));
    expect(await t.runAsync(c.lastHost), '192.168.1.226');
    expect(
      await t.runAsync(() => prefs.read(DiagnosticsController.lastHostKey)),
      'lg-webos|192.168.1.226|host-192.168.1.226',
    );
    // A discovered TV is remembered with its stable id (pairing + favourites).
    final stable = DeviceDescriptor(
      id: DeviceId('lg-webos', 'uuid-abc'),
      adapterId: 'lg-webos',
      type: DeviceType.tv,
      name: 'TV',
      transport: const ConnectionTransport(kind: TransportKind.lan, host: '192.168.1.226', port: 3001),
    );
    await t.runAsync(() => c.select(stable));
    // …and a fresh controller restores it through that adapter without probing.
    final c2 = DiagnosticsController(
      adapters: [lg],
      manualAdapterId: lg.adapterId,
      log: DiagnosticLog(),
      preferences: prefs,
    );
    expect(await t.runAsync(c2.restoreLastDevice), isTrue);
    expect(c2.connection?.device.id, DeviceId('lg-webos', 'uuid-abc'));
    c.dispose();
    c2.dispose();
  });

  testWidgets('manual connect: invalid, public and pre-Phase-02 remembered values', (t) async {
    final prefs = InMemoryCredentialStore();
    final lg = LgWebOsAdapter(
      credentials: InMemoryCredentialStore(),
      socketFactory: (_, _, _) async => throw const DeviceException(NotConnectedFailure()),
    );
    final c = DiagnosticsController(
      adapters: [lg],
      manualAdapterId: lg.adapterId,
      log: DiagnosticLog(),
      preferences: prefs,
    );
    expect(await t.runAsync(() => c.connectManual('not a host!')), ManualConnectResult.invalid);
    expect(await t.runAsync(() => c.connectManual('8.8.8.8')), ManualConnectResult.notLocal);
    // A bare host written by Phase 01 builds still restores via the manual adapter.
    await t.runAsync(() => prefs.write(DiagnosticsController.lastHostKey, '192.168.1.226'));
    expect(await t.runAsync(c.restoreLastDevice), isTrue);
    expect(c.connection?.device.adapterId, 'lg-webos');
    c.dispose();
  });

  testWidgets('PIN pairing: the dialog asks for the TV code and pairs', (t) async {
    await _phone(t);
    final c = DiagnosticsController(
      adapters: const [],
      manualAdapterId: FakeDeviceAdapter.id,
      simulated: FakeDeviceAdapter(pairingScript: FakePairingScript.pin, pairingPin: 'A1B2C3'),
      log: DiagnosticLog(),
    );
    await t.pumpWidget(OmnivoApp(controller: c));
    await t.runAsync(() => c.select(FakeDeviceAdapter.simulatedTv));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pairButton')));
    // A busy spinner runs while the TV waits for the code: pump frames.
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('pinField')), findsOneWidget);
    // Malformed code is rejected locally.
    await t.enterText(find.byKey(const Key('pinField')), '12');
    await t.tap(find.byKey(const Key('pinSubmit')));
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('pinField')), findsOneWidget);
    await t.enterText(find.byKey(const Key('pinField')), 'A1B2C3');
    await t.tap(find.byKey(const Key('pinSubmit')));
    await t.pumpAndSettle();
    expect(c.connection!.state.pairing, PairingStatus.paired);
    expect(find.byKey(const Key('pairButton')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('toggle-only TV without pairing (Roku/Samsung-like): keys follow declared capabilities', (t) async {
    await _phone(t);
    final c = DiagnosticsController(
      adapters: const [],
      manualAdapterId: FakeDeviceAdapter.id,
      simulated: FakeDeviceAdapter(
        requiresPairing: false,
        capabilities: const {
          DeviceCapability.powerOff: SupportStatus.unsupported,
          DeviceCapability.powerToggle: SupportStatus.supported,
          // `mute` omitted → unknown (Android TV before the TV reports mute
          // state): the supported toggle must win.
          DeviceCapability.muteToggle: SupportStatus.supported,
          DeviceCapability.volumeStep: SupportStatus.supported,
          DeviceCapability.navigation: SupportStatus.supported,
          DeviceCapability.mediaPlayback: SupportStatus.supported,
        },
        constraints: {
          DeviceCapability.mediaPlayback: [
            OptionsConstraint(const ['playPause', 'rewind', 'fastForward']),
          ],
        },
      ),
      log: DiagnosticLog(),
    );
    await t.pumpWidget(OmnivoApp(controller: c));
    await t.runAsync(() => c.select(FakeDeviceAdapter.simulatedTv));
    await t.pumpAndSettle();
    // No pairing step: no pair button, keys live.
    expect(find.byKey(const Key('pairButton')), findsNothing);
    await t.tap(find.byKey(const Key('volUpKey')));
    await t.pumpAndSettle();
    expect(c.results.first.commandName, 'volume.up');
    // Mute falls back to the toggle.
    await t.tap(find.byKey(const Key('muteKey')));
    await t.pumpAndSettle();
    expect(c.results.first.commandName, 'mute.toggle');
    // Sleep timer needs explicit power-off; a toggle could turn the TV on.
    final sleep = t.widget<RemoteKey>(find.byKey(const Key('sleepKey')));
    expect(sleep.onPressed, isNull);
    // Media row renders only the declared keys.
    await t.ensureVisible(find.byKey(const Key('media-playPause')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('media-play')), findsNothing);
    expect(find.byKey(const Key('media-pause')), findsNothing);
    await t.tap(find.byKey(const Key('media-playPause')));
    await t.pumpAndSettle();
    expect(c.results.first.commandName, 'media.playPause');
    // Power uses the toggle.
    await t.ensureVisible(find.byKey(const Key('powerKey')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('powerKey')));
    await t.pumpAndSettle();
    expect(c.results.first.commandName, 'power.toggle');
    expect(t.takeException(), isNull);
  });

  for (final level in DeliveryLevel.values) {
    testWidgets('power-on from an unreachable TV reports ${level.name} honestly', (t) async {
      await _phone(t);
      final c = DiagnosticsController(
        adapters: const [],
        manualAdapterId: FakeDeviceAdapter.id,
        simulated: FakeDeviceAdapter(failConnect: true, offlineWake: level),
        log: DiagnosticLog(),
      );
      await t.pumpWidget(OmnivoApp(controller: c));
      await t.runAsync(() => c.select(FakeDeviceAdapter.simulatedTv));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('powerKey')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byKey(Key('wake-${level.name}')), findsOneWidget);
      final l = lookupAppLocalizations(const Locale('en'));
      final expected = switch (level) {
        DeliveryLevel.sent => l.wakeSent,
        DeliveryLevel.acknowledged => l.wakeReachable,
        DeliveryLevel.confirmed => l.wakeReportedOn,
      };
      expect(find.text(expected), findsOneWidget);
      // Never claims the screen is on unless the device reported power on.
      if (level != DeliveryLevel.confirmed) expect(find.text(l.wakeReportedOn), findsNothing);
      // Let the post-wake reconnect delay elapse.
      await t.pump(const Duration(seconds: 11));
      await t.pumpAndSettle();
    });
  }

  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets('PIN pairing: wrong code re-prompts, cancel fails cleanly (${locale.languageCode})', (t) async {
      await _phone(t);
      final l = lookupAppLocalizations(locale);
      final c = DiagnosticsController(
        adapters: const [],
        manualAdapterId: FakeDeviceAdapter.id,
        simulated: FakeDeviceAdapter(pairingScript: FakePairingScript.pin, pairingPin: 'A1B2C3'),
        log: DiagnosticLog(),
      );
      await t.pumpWidget(OmnivoApp(controller: c, initialLocale: locale));
      await t.runAsync(() => c.select(FakeDeviceAdapter.simulatedTv));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('pairButton')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      // Well-formed but wrong: the TV "rejects" it and the dialog asks again.
      await t.enterText(find.byKey(const Key('pinField')), 'FFFFFF');
      await t.tap(find.byKey(const Key('pinSubmit')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('pinField')), findsOneWidget);
      expect(find.text(l.pinWrong), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'no overflow in ${locale.languageCode}');
      // Cancel: pairing fails, the pair button is offered again.
      await t.tap(find.byKey(const Key('pinCancel')));
      await t.pumpAndSettle();
      expect(c.connection!.state.pairing, PairingStatus.failed);
      expect(find.byKey(const Key('pairButton')), findsOneWidget);
    });
  }

  Future<DiagnosticsController> pairedDemo(WidgetTester t, {CredentialStore? prefs}) async {
    final c = _controller(prefs: prefs);
    await t.pumpWidget(OmnivoApp(controller: c));
    await t.runAsync(() async {
      await c.select(FakeDeviceAdapter.simulatedTv);
      await c.pair();
    });
    await t.pumpAndSettle();
    return c;
  }

  testWidgets('animations running (Reduce Motion off): frames render without errors', (t) async {
    t.view.physicalSize = const Size(1320, 2868);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final c = _controller();
    await t.pumpWidget(OmnivoApp(controller: c));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.runAsync(() async {
      await c.select(FakeDeviceAdapter.simulatedTv);
      await c.pair();
    });
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('nowPlaying')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('See all opens a searchable apps grid', (t) async {
    await _phone(t);
    final c = await pairedDemo(t);
    await t.drag(find.byType(ListView).first, const Offset(0, -1500));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('seeAllApps')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('appSearch')), 'you');
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byType(GridView), matching: find.byKey(const Key('app-youtube'))), findsOneWidget);
    expect(find.descendant(of: find.byType(GridView), matching: find.byKey(const Key('app-netflix'))), findsNothing);
    await t.tap(find.descendant(of: find.byType(GridView), matching: find.byKey(const Key('app-youtube'))));
    await t.pumpAndSettle();
    expect(c.results.first.commandName, contains('app'));
  });

  testWidgets('volume chip opens slider; releasing sends one SetVolume', (t) async {
    await _phone(t);
    final c = await pairedDemo(t);
    await t.tap(find.byKey(const Key('volumeChip')));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const Key('volumeSlider')), const Offset(120, 0));
    await t.pumpAndSettle();
    final sets = c.results.where((r) => r.commandName.contains('volume.set'));
    expect(sets, hasLength(1));
  });

  testWidgets('long-press pins an app to Favorites, persisted per TV', (t) async {
    await _phone(t);
    final prefs = InMemoryCredentialStore();
    final c = await pairedDemo(t, prefs: prefs);
    expect(find.byKey(const Key('favoritesEmpty')), findsOneWidget);

    await t.drag(find.byType(ListView).first, const Offset(0, -1500));
    await t.pumpAndSettle();
    await t.longPress(find.byKey(const Key('app-youtube')));
    await t.pumpAndSettle();
    expect(c.favorites, ['youtube']);
    expect(c.results, isEmpty, reason: 'long-press pins; it does not launch');
    final key = DiagnosticsController.favoritesKey(FakeDeviceAdapter.simulatedTv.id);
    expect(await t.runAsync(() => prefs.read(key)), '["youtube"]');

    await t.drag(find.byType(ListView).first, const Offset(0, 1500));
    await t.pumpAndSettle();
    final row = find.byKey(const Key('favoritesRow'));
    expect(row, findsOneWidget);
    await t.tap(find.descendant(of: row, matching: find.byKey(const Key('app-youtube'))));
    await t.pumpAndSettle();
    expect(c.results.first.commandName, contains('app'));

    // A fresh controller (next launch) restores the pins for that TV.
    final c2 = _controller(prefs: prefs);
    await t.runAsync(() => c2.select(FakeDeviceAdapter.simulatedTv));
    expect(c2.favorites, ['youtube']);

    // Long-press in the row unpins.
    await t.longPress(find.descendant(of: row, matching: find.byKey(const Key('app-youtube'))));
    await t.pumpAndSettle();
    expect(c.favorites, isEmpty);
    expect(find.byKey(const Key('favoritesEmpty')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('sleep timer counts down and powers the TV off', (t) async {
    await _phone(t);
    final c = await pairedDemo(t);
    await t.tap(find.byKey(const Key('sleepKey')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sleep-15')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('sleepChip')), findsOneWidget);
    expect(c.results, isEmpty);

    await t.pump(const Duration(minutes: 14));
    expect(c.results, isEmpty, reason: 'not yet');
    await t.pump(const Duration(minutes: 1, seconds: 1));
    await t.pumpAndSettle();
    expect(c.results.map((r) => r.commandName), contains('powerOff'));
    expect(find.byKey(const Key('sleepChip')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('sleep timer can be cancelled', (t) async {
    await _phone(t);
    final c = await pairedDemo(t);
    await t.tap(find.byKey(const Key('sleepKey')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sleep-30')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sleepChip')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sleepOff')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('sleepChip')), findsNothing);
    await t.pump(const Duration(minutes: 31));
    expect(c.results, isEmpty);
  });
}
