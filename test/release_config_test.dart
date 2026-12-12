// Release-configuration guards. These fail the build if an integration that
// is excluded from the commercial release is wired back into the app by
// accident. Changing them requires an explicit owner decision (see
// docs/engineering/phase02/RELEASE-HANDOVER.md).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Roku (legal hold) is not a dependency of the app', () {
    final pubspec = File('pubspec.yaml').readAsStringSync().replaceAll('\r\n', '\n');
    // Every section that can pull a package into the app build.
    for (final section in ['dependencies', 'dev_dependencies', 'dependency_overrides']) {
      final block = RegExp('^$section:\\n((?:[ \\t].*\\n|\\n)*)', multiLine: true).firstMatch('$pubspec\n');
      if (section == 'dependencies') {
        expect(block, isNotNull, reason: 'pubspec.yaml must have a dependencies block');
        expect(block!.group(1), contains('omnivo_core'), reason: 'parsed the real dependencies block');
      }
      expect(
        block?.group(1) ?? '',
        isNot(contains('omnivo_roku')),
        reason: 'Roku ECP terms forbid third-party mobile apps (OPEN-ISSUES C-1); found in $section',
      );
    }
  });

  test('no app source imports the Roku package', () {
    final offenders = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && f.readAsStringSync().contains('package:omnivo_roku/')) f.path,
    ];
    expect(offenders, isEmpty);
  });
}
