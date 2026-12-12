import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:omnivo_core/omnivo_core.dart';

/// [CredentialStore] backed by iOS Keychain / Android Keystore-encrypted
/// storage via flutter_secure_storage. Values never leave the device.
final class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              // Readable after first unlock (reconnect in background),
              // never migrated to other devices via backup.
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Android needs a WifiManager.MulticastLock to receive SSDP replies on many
/// devices. No-op on other platforms. Implemented in MainActivity.kt.
class MulticastLock {
  static const _channel = MethodChannel('com.omnivo/network');

  Future<bool> acquire() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('acquireMulticastLock') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> release() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('releaseMulticastLock');
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // ignore
    }
  }
}
