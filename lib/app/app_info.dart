import '../engine/local_platform.dart';

abstract final class YohakuAppInfo {
  // Guarded against pubspec.yaml by app_info_test.dart and release.sh.
  static const String version = '1.3.1';
  static const int buildNumber = 6;
  static const String shortVersion = 'v$version';
  static const String displayVersion = '$shortVersion ($buildNumber)';

  static Future<({String version, int buildNumber})> resolveInstalled() async =>
      await LocalPlatform.getAppVersion() ??
      (version: version, buildNumber: buildNumber);
}
