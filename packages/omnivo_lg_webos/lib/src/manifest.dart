// Registration manifest for LG webOS SSAP pairing.
//
// ATTRIBUTION: The manifest contents below (permission lists, the LG
// Connect SDK "com.lge.test" signed block and its signature) are LG's
// publicly distributed Connect SDK test manifest, as reproduced in
// aiowebostv 2.0.1 (https://github.com/home-assistant-libs/aiowebostv,
// file aiowebostv/handshake.py), licensed under the Apache License 2.0.
// The JWS header of the signature decodes to keyId "test-signing-cert".
// It is not a secret. See NOTICE in this package.

/// Permissions requested by the unsigned manifest (union of both lists).
List<String> _unsignedPermissions() => ({..._permissions, ..._signedPermissions}.toList()..sort());

const _signature =
    'eyJhbGdvcml0aG0iOiJSU0EtU0hBMjU2Iiwia2V5SWQiOiJ0ZXN0LXNpZ25pbm'
    'ctY2VydCIsInNpZ25hdHVyZVZlcnNpb24iOjF9.hrVRgjCwXVvE2OOSpDZ58hR'
    '+59aFNwYDyjQgKk3auukd7pcegmE2CzPCa0bJ0ZsRAcKkCTJrWo5iDzNhMBWRy'
    'aMOv5zWSrthlf7G128qvIlpMT0YNY+n/FaOHE73uLrS/g7swl3/qH/BGFG2Hu4'
    'RlL48eb3lLKqTt2xKHdCs6Cd4RMfJPYnzgvI4BNrFUKsjkcu+WD4OO2A27Pq1n'
    '50cMchmcaXadJhGrOqH5YmHdOCj5NSHzJYrsW0HPlpuAx/ECMeIZYDh6RMqaFM'
    '2DXzdKX9NmmyqzJ3o/0lkk/N97gfVRLW5hA29yeAwaCViZNCP8iC9aO0q9fQoj'
    'oa7NQnAtw==';

const _permissions = [
  'LAUNCH',
  'LAUNCH_WEBAPP',
  'APP_TO_APP',
  'CLOSE',
  'TEST_OPEN',
  'TEST_PROTECTED',
  'CONTROL_AUDIO',
  'CONTROL_DISPLAY',
  'CONTROL_INPUT_JOYSTICK',
  'CONTROL_INPUT_MEDIA_RECORDING',
  'CONTROL_INPUT_MEDIA_PLAYBACK',
  'CONTROL_INPUT_TV',
  'CONTROL_POWER',
  'CONTROL_TV_SCREEN',
  'READ_APP_STATUS',
  'READ_CURRENT_CHANNEL',
  'READ_INPUT_DEVICE_LIST',
  'READ_NETWORK_STATE',
  'READ_RUNNING_APPS',
  'READ_TV_CHANNEL_LIST',
  'WRITE_NOTIFICATION_TOAST',
  'READ_POWER_STATE',
  'READ_COUNTRY_INFO',
  'CONTROL_INPUT_TEXT',
  'CONTROL_MOUSE_AND_KEYBOARD',
  'READ_INSTALLED_APPS',
  'READ_SETTINGS',
];

const _signedPermissions = [
  'TEST_SECURE',
  'CONTROL_INPUT_TEXT',
  'CONTROL_MOUSE_AND_KEYBOARD',
  'READ_INSTALLED_APPS',
  'READ_LGE_SDX',
  'READ_NOTIFICATIONS',
  'SEARCH',
  'WRITE_SETTINGS',
  'WRITE_NOTIFICATION_ALERT',
  'CONTROL_POWER',
  'READ_CURRENT_CHANNEL',
  'READ_RUNNING_APPS',
  'READ_UPDATE_INFO',
  'UPDATE_FROM_REMOTE_APP',
  'READ_LGE_TV_INPUT_EVENTS',
  'READ_TV_CURRENT_TIME',
];

enum ManifestKind { signed, unsigned }

/// Builds the `manifest` object for a `register` message.
Map<String, Object?> buildManifest(ManifestKind kind) {
  if (kind == ManifestKind.unsigned) {
    return {'appVersion': '1.1', 'manifestVersion': 1, 'permissions': _unsignedPermissions()};
  }
  return {
    'appVersion': '1.1',
    'manifestVersion': 1,
    'permissions': _permissions,
    'signatures': [
      {'signature': _signature, 'signatureVersion': 1},
    ],
    'signed': {
      'appId': 'com.lge.test',
      'created': '20140509',
      'localizedAppNames': {'': 'LG Remote App', 'ko-KR': '리모컨 앱', 'zxx-XX': 'ЛГ Rэмotэ AПП'},
      'localizedVendorNames': {'': 'LG Electronics'},
      'permissions': _signedPermissions,
      'serial': '2f930e2d2cfe083771f68e4fe7bb07',
      'vendorId': 'com.lge',
    },
  };
}
