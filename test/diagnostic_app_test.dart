import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omnivo_app/main.dart';
import 'package:omnivo_app/src/diagnostics_controller.dart';
import 'package:omnivo_app/src/services/platform_services.dart';
import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';

DiagnosticsController makeController() {
  final log = DiagnosticLog();
  // Real LG adapter (manual-entry path) but no scan is triggered → no network.
  final lg = LgWebOsAdapter(credentials: InMemoryCredentialStore(), log: log);
  return DiagnosticsController(adapters: [lg], manualAdapterId: lg.adapterId, simulated: FakeDeviceAdapter(), log: log);
}

Future<DiagnosticsController> pumpApp(WidgetTester tester, {Locale? locale}) async {
  tester.view.physicalSize = const Size(1200, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final c = makeController();
  await tester.pumpWidget(OmnivoApp(controller: c, initialLocale: locale, diagnosticsHome: true));
  await tester.pumpAndSettle();
  return c;
}

Future<void> openSimulatedDevice(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('simulatedToggle')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('device-${FakeDeviceAdapter.simulatedTv.id}')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders English by default with diagnostic banner', (tester) async {
    await pumpApp(tester, locale: const Locale('en'));
    expect(find.text('Omnivo Diagnostics'), findsOneWidget);
    expect(find.textContaining('not the product UI'), findsOneWidget);
    expect(Directionality.of(tester.element(find.byType(Scaffold).first)), TextDirection.ltr);
  });

  testWidgets('switches to Arabic with RTL layout', (tester) async {
    await pumpApp(tester, locale: const Locale('en'));
    await tester.tap(find.byKey(const Key('toggleLocale')));
    await tester.pumpAndSettle();
    expect(find.text('تشخيص أومنيفو'), findsOneWidget);
    expect(find.text('فحص الشبكة'), findsOneWidget);
    expect(Directionality.of(tester.element(find.byType(Scaffold).first)), TextDirection.rtl);
    // Scan button sits on the right edge in RTL.
    final scan = tester.getRect(find.byKey(const Key('scanButton')));
    expect(scan.right, greaterThan(1200 / 2));
  });

  testWidgets('manual host validation rejects junk without connecting', (tester) async {
    final c = await pumpApp(tester, locale: const Locale('en'));
    await tester.enterText(find.byKey(const Key('manualHostField')), 'not a host!');
    await tester.tap(find.byKey(const Key('manualConnect')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid IPv4/IPv6 address or hostname'), findsOneWidget);
    expect(c.connection, isNull);
  });

  testWidgets('simulated device is labelled, capability-driven, and results are tagged', (tester) async {
    final c = await pumpApp(tester, locale: const Locale('en'));
    await openSimulatedDevice(tester);
    expect(find.text('SIMULATED'), findsWidgets);
    // Before pairing: capabilities unknown → controls disabled.
    final volUp = find.byKey(const Key('volUp'));
    expect(tester.widget<OutlinedButton>(volUp).onPressed, isNull);
    await tester.tap(find.byKey(const Key('pairButton')));
    await tester.pumpAndSettle();
    expect(c.connection!.pairing!.pairingStatus, PairingStatus.paired);
    expect(tester.widget<OutlinedButton>(volUp).onPressed, isNotNull);
    await tester.tap(volUp);
    await tester.pumpAndSettle();
    expect(find.textContaining('[SIMULATED]'), findsOneWidget);
    expect(c.results.single.simulated, isTrue);
    // Fake device declares channelStep unsupported → its buttons are disabled.
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Ch +')).onPressed, isNull);
    expect(find.byKey(const Key('cap-channelStep')), findsOneWidget);
  });

  testWidgets('disruptive commands require confirmation', (tester) async {
    final c = await pumpApp(tester, locale: const Locale('en'));
    await openSimulatedDevice(tester);
    await tester.tap(find.byKey(const Key('pairButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('powerOff')));
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(c.results, isEmpty);
    await tester.tap(find.byKey(const Key('powerOff')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmYes')));
    await tester.pumpAndSettle();
    expect(c.results.single.commandName, 'powerOff');
  });

  testWidgets('D-pad keeps physical left/right in Arabic (RTL)', (tester) async {
    await pumpApp(tester, locale: const Locale('ar'));
    await openSimulatedDevice(tester);
    final left = tester.getCenter(find.byKey(const Key('navLeft')));
    final right = tester.getCenter(find.byKey(const Key('navRight')));
    expect(left.dx, lessThan(right.dx));
  });

  testWidgets('logs tab shows sanitized entries', (tester) async {
    final c = await pumpApp(tester, locale: const Locale('en'));
    c.log.info('test', '{"client-key":"0123456789abcdef0123456789abcdef"} hello');
    await tester.tap(find.text('Logs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('hello'), findsOneWidget);
    expect(find.textContaining('0123456789abcdef'), findsNothing);
  });

  test('SecureCredentialStore round-trips via flutter_secure_storage', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    final s = SecureCredentialStore();
    await s.write('k', 'v');
    expect(await s.read('k'), 'v');
    await s.delete('k');
    expect(await s.read('k'), isNull);
  });
}
