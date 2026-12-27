import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool _registered = false;

/// Registers Yohaku (GPL-3.0-or-later), bundled OFL 1.1 fonts, and retained
/// third-party runtime libraries into Flutter's license registry.
void registerAppLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Yohaku · GNU GPL-3.0-or-later',
    ], await rootBundle.loadString('assets/licenses/GPL-3.0.txt'));
    for (final entry in const {
      'Kalam': 'Kalam · Indian Type Foundry (SIL OFL 1.1)',
      'Monaspace': 'Monaspace Xenon · GitHub Next (SIL OFL 1.1)',
      'LXGWWenKaiScreen':
          'Yohaku WenKai · LXGW WenKai GB Screen subset (LXGW / Klee Project, SIL OFL 1.1)',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.value,
      ], await rootBundle.loadString('assets/fonts/OFL-${entry.key}.txt'));
    }
    for (final item in const {
      'libmobi · Bartek Fabiszewski (LGPL-3.0-or-later)': 'libmobi',
      'OpenJDK desugaring · Oracle / Google (GPL-2.0 with Classpath Exception)':
          'desugar-jdk',
      'OpenCC dictionaries · BYVoid and contributors (Apache-2.0)': 'opencc',
      'juniversalchardet · Mozilla / Kohei Taketa / Alberto Fernández (MPL 1.1)':
          'juniversalchardet',
      'Dart Jieba and bundled segmentation dictionary (MIT)': 'dart-jieba',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        item.key,
      ], await rootBundle.loadString('assets/licenses/${item.value}.txt'));
    }
  });
}
