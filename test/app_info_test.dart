import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yohaku/app/app_info.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('release version and build match pubspec.yaml exactly', () {
    final versionLine = File(
      'pubspec.yaml',
    ).readAsLinesSync().singleWhere((line) => line.startsWith('version:'));
    expect(
      versionLine.substring('version:'.length).trim(),
      '${YohakuAppInfo.version}+${YohakuAppInfo.buildNumber}',
    );
  });

  test('without an installed package, use the release metadata', () async {
    expect(await YohakuAppInfo.resolveInstalled(), (
      version: YohakuAppInfo.version,
      buildNumber: YohakuAppInfo.buildNumber,
    ));
  });
}
