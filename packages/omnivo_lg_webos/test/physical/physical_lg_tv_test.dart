/// PHYSICAL-DEVICE integration suite. Never runs by default.
///
/// Requires:
///   OMNIVO_TV_HOST=192.168.x.y            target TV (owner-authorized LAN)
///   OMNIVO_SECRETS_FILE=/path/outside/repo  0600 JSON file for the client key
/// Optional:
///   OMNIVO_ALLOW_PAIRING=1                 may raise the pairing prompt
///   OMNIVO_APPROVED=volume,mute,nav,...    owner-approved command groups
///     non-disruptive: info,volume,mute,nav,pointer,media,channel,app,text
///     disruptive:     input,poweroff,wol
///
/// Run: dart test test/physical -t physical
@Tags(['physical'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';
import 'package:test/test.dart';

final env = Platform.environment;
final host = env['OMNIVO_TV_HOST'];
final secretsPath = env['OMNIVO_SECRETS_FILE'];
final approved = (env['OMNIVO_APPROVED'] ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();

/// File-backed store for the physical suite only (0600, outside the repo).
final class FileCredentialStore implements CredentialStore {
  FileCredentialStore(this.path);
  final String path;
  Map<String, String> _load() {
    final f = File(path);
    if (!f.existsSync()) return {};
    return (jsonDecode(f.readAsStringSync()) as Map<String, Object?>).cast<String, String>();
  }

  void _save(Map<String, String> m) {
    final f = File(path)..writeAsStringSync(jsonEncode(m));
    Process.runSync('chmod', ['600', f.path]);
  }

  @override
  Future<String?> read(String key) async => _load()[key];
  @override
  Future<void> write(String key, String value) async => _save(_load()..[key] = value);
  @override
  Future<void> delete(String key) async => _save(_load()..remove(key));
}

void report(String line) => stdout.writeln('[PHYSICAL] $line');

void main() {
  final skip = host == null || secretsPath == null
      ? 'Set OMNIVO_TV_HOST and OMNIVO_SECRETS_FILE to run the physical suite'
      : false;

  test(
    'LG TV physical validation',
    () async {
      final log = DiagnosticLog(capacity: 5000);
      log.addListener((e) => stdout.writeln('  log: $e'));
      final adapter = LgWebOsAdapter(credentials: FileCredentialStore(secretsPath!), log: log);
      final c = adapter.createConnection(adapter.descriptorForManualHost(host!)!);
      final results = <String, String>{};

      await c.connect();
      report('connect: ${c.state.connection.name} pairing=${c.pairingStatus.name} error=${c.state.lastError}');
      report('hello/extra: ${c.state.info.extra}');
      report('tls sha256: ${c.tlsFingerprint}');
      expect(c.state.connection, ConnectionStatus.connected);

      if (c.pairingStatus != PairingStatus.paired) {
        if (env['OMNIVO_ALLOW_PAIRING'] != '1') {
          report('NOT PAIRED and pairing not allowed → stopping (BLOCKED)');
          await c.dispose();
          return;
        }
        report('>>> Pairing prompt should now appear on the TV — please press Accept <<<');
        final sw = Stopwatch()..start();
        final p = await c.pair();
        report(
          'pair: ${p.name} after ${sw.elapsed.inSeconds}s manifest=${c.manifestKind?.name} error=${c.state.lastError}',
        );
        if (p != PairingStatus.paired) {
          await c.dispose();
          fail('pairing outcome: ${p.name}');
        }
      } else {
        report('reconnected with stored credentials (no prompt). manifest=${c.manifestKind?.name}');
      }

      final s = c.state;
      report('info: name=${s.info.name} model=${s.info.model} sw=${s.info.softwareVersion}');
      report('info.extra: ${s.info.extra}');
      report(
        'power=${s.powerState} volume=${s.volume} muted=${s.muted} currentApp=${s.currentAppId} currentInput=${s.currentInputId}',
      );
      report('inputs(${s.inputs?.length}): ${s.inputs?.map((i) => '${i.id}=${i.label}').join(', ')}');
      report('apps: ${s.apps?.length} launch points');
      for (final e in c.capabilities.asMap.entries) {
        report('cap ${e.key.name}: ${e.value}');
      }

      Future<void> run(String group, DeviceCommand cmd) async {
        final r = await c.execute(cmd);
        results[cmd.name] = '$r';
        report('cmd [$group] ${cmd.name} → $r');
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }

      final restoreApp = env['OMNIVO_RESTORE_APP'];
      if (restoreApp != null) await run('restore', LaunchApp(restoreApp));

      final v0 = s.volume;
      final m0 = s.muted;
      if (approved.contains('volume')) {
        await run('volume', const VolumeStep(StepDirection.up));
        await run('volume', const VolumeStep(StepDirection.down));
        if (v0 != null) await run('volume', SetVolume(v0));
        report('volume after: ${c.state.volume} (was $v0)');
      }
      if (approved.contains('mute') && m0 != null) {
        await run('mute', SetMute(!m0));
        report('muted now: ${c.state.muted}');
        await run('mute', SetMute(m0));
        report('muted restored: ${c.state.muted}');
      }
      if (approved.contains('nav')) {
        await run('nav', const Navigate(NavigationKey.right));
        await run('nav', const Navigate(NavigationKey.left));
      }
      if (approved.contains('pointer')) {
        await run('pointer', const PointerMove(10, 0));
        await run('pointer', const PointerMove(-10, 0));
      }
      if (approved.contains('media')) {
        await run('media', const MediaControl(MediaAction.pause));
        await run('media', const MediaControl(MediaAction.play));
      }
      if (approved.contains('channel')) {
        await run('channel', const ChannelStep(StepDirection.up));
        await run('channel', const ChannelStep(StepDirection.down));
      }
      if (approved.contains('app')) {
        final before = c.state.currentAppId;
        await run('app', const LaunchApp('com.webos.app.home'));
        if (before != null) await run('app', LaunchApp(before));
      }
      if (approved.contains('text')) {
        await run('text', const SendText('omnivo'));
      }
      if (approved.contains('input')) {
        final inputs = c.state.inputs ?? const [];
        final cur = c.state.currentInputId;
        final curApp = c.state.currentAppId;
        final other = inputs.where((i) => i.id != cur).firstOrNull;
        if (other != null) {
          await run('input', SwitchInput(other.id));
          // Restore: previous HDMI input, or the previously foreground app.
          if (cur != null) {
            await run('input', SwitchInput(cur));
          } else if (curApp != null) {
            await run('input', LaunchApp(curApp));
          }
        }
      }
      if (approved.contains('poweroff')) {
        await run('poweroff', const PowerOff());
      }
      if (approved.contains('wol')) {
        await c.disconnect();
        await Future<void>.delayed(const Duration(seconds: 10));
        await run('wol', const PowerOn());
        // Observe whether the TV comes back (WoL has no acknowledgement).
        for (var i = 0; i < 6; i++) {
          await Future<void>.delayed(const Duration(seconds: 5));
          await c.connect();
          report(
            'post-WoL connect attempt ${i + 1}: ${c.state.connection.name} power=${c.state.powerState} err=${c.state.lastError}',
          );
          if (c.state.connection == ConnectionStatus.connected) break;
        }
      }

      await c.disconnect();
      // Reconnect test: must not prompt.
      if (!approved.contains('poweroff')) {
        await c.connect();
        report('reconnect: ${c.state.connection.name} pairing=${c.pairingStatus.name}');
        expect(c.pairingStatus, PairingStatus.paired);
      }
      final allLogs = log.entries.join('\n');
      final secrets = File(secretsPath!).readAsStringSync();
      final key = RegExp(r'\\"key\\":\\"([A-Za-z0-9_-]+)').firstMatch(secrets)?.group(1);
      if (key != null) {
        expect(allLogs, isNot(contains(key)), reason: 'client key must never be logged');
        report('redaction check: client key absent from ${log.entries.length} log lines ✓');
      }
      await c.dispose();
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('LG TV physical SSDP discovery (Dart SsdpClient)', () async {
    final adapter = LgWebOsAdapter(credentials: InMemoryCredentialStore());
    final errors = <DeviceError>[];
    final sw = Stopwatch()..start();
    final found = await adapter.discoveryProviders.single
        .discover(timeout: const Duration(seconds: 4), onError: errors.add)
        .toList();
    for (final d in found) {
      report(
        'ssdp: ${d.descriptor.id} name=${d.descriptor.name} model=${d.descriptor.model} host=${d.descriptor.transport.host} after ${sw.elapsedMilliseconds}ms',
      );
    }
    report('ssdp errors: $errors');
    expect(found.map((d) => d.descriptor.transport.host), contains(host));
  }, skip: skip);

  test('LG TV physical discovery via unicast LAN sweep (no multicast)', () async {
    final a = LgWebOsAdapter(credentials: InMemoryCredentialStore());
    final sweep = a.discoveryProviders.firstWhere((p) => p.id == 'lan-sweep');
    final sw = Stopwatch()..start();
    final found = await sweep.discover(timeout: const Duration(seconds: 10)).toList();
    for (final d in found) {
      print(
        '[PHYSICAL] sweep: ${d.descriptor.id} name=${d.descriptor.name} host=${d.descriptor.transport.host} '
        'after ${sw.elapsedMilliseconds}ms',
      );
    }
    expect(found.map((d) => d.descriptor.transport.host), contains(host));
  }, skip: skip);

  test('LG TV app icons load from the TV over pinned TLS', () async {
    final a = LgWebOsAdapter(credentials: FileCredentialStore(secretsPath!));
    final c = a.createConnection(a.descriptorForManualHost(host!)!);
    await c.connect();
    expect(c.state.pairing, PairingStatus.paired);
    final apps = c.state.apps ?? const <NamedItem>[];
    var ok = 0;
    for (final app in apps.take(6)) {
      final bytes = await c.loadItemIcon(app);
      final png = bytes != null && bytes.length > 8 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
      print('[PHYSICAL] icon ${app.label}: ${bytes?.length ?? 0} bytes png=$png');
      if (png) ok++;
    }
    print('[PHYSICAL] name=${c.state.info.name}');
    await c.dispose();
    expect(ok, greaterThan(0));
  }, skip: skip);
}
