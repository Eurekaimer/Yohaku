import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'local_import_options.dart';
import 'performance_preferences.dart';
import 'haptic_preferences.dart';
import 'app_palette.dart';
import 'reading_activity.dart';

final backupPreferenceKeys = <String>{
  'theme',
  AppPalettePreferences.key,
  'appLanguage',
  'readerFontSize',
  'readerLineHeight',
  'reduceMotion',
  HapticPreferences.preferenceKey,
  'glassBlur',
  'glassOpacity',
  'readerKeepScreenOn',
  'forcePortrait',
  'readerPreferences',
  'checkAppUpdates',
  'appTypeface',
  'appCustomFont',
  'readerTypeface',
  'shelfSort',
  'shelfFilter',
  'shelfSourceFilter',
  'shelfLayout',
  'shelfGridDensity',
  'shelfPreferences',
  'shelfContent',
  'discoveryLayout',
  'discoveryGridDensity',
  'discoveryShelfPreferences',
  'discoveryShelfContent',
  'discoveryShelfQuery',
  'localShelfContent',
  'adaptWhenOffline',
  'localReaderMode',
  'directReading',
  'openRecentOnLaunch',
  'startPage',
  'directReadingPages',
  'combinedShelf',
  'localTxtEncoding',
  LocalImportOptions.preferenceKey,
  PerformancePreferences.modeKey,
  ...PerformanceEffect.values.map((effect) => effect.preferenceKey),
};
const _listKeys = {
  'shelf',
  'reading_history_hidden',
  'recentSearches',
  'local_shelf_hidden',
  'directReadingPages',
};
const restoreJournalKey = 'library_restore_journal';
final _recordKey = RegExp(
  r'^(chapter|shelf_added|novel_meta|reading_position|reader_bookmarks|book_merge|illustration_layout|reader_style)_([1-9][0-9]{0,9})$',
);

bool isLibraryRecordKey(String key) =>
    key == legacyReadingActivityKey ||
    backupPreferenceKeys.contains(key) ||
    _listKeys.contains(key) ||
    (_recordKey.hasMatch(key) &&
        int.parse(_recordKey.firstMatch(key)![2]!) <= 0x7fffffff);

const maxLibraryJournalBytes = 8 * 1024 * 1024;

Future<void> writeLibraryPreference(
  SharedPreferences prefs,
  String key,
  Object? value,
) async {
  try {
    final success = switch (value) {
      null => await prefs.remove(key),
      bool v => await prefs.setBool(key, v),
      int v => await prefs.setInt(key, v),
      double v => await prefs.setDouble(key, v),
      String v => await prefs.setString(key, v),
      List<String> v => await prefs.setStringList(key, v),
      _ => throw const FormatException('Unsupported preference value'),
    };
    if (!success) throw StateError('Local preference did not commit');
  } catch (_) {
    // The legacy plugin updates its in-memory cache before returning a failed
    // platform write. Reload prevents a failed hide/favorite from surviving a
    // new LibraryState instance in the same process.
    await prefs.reload();
    rethrow;
  }
}

/// An interrupted multi-key merge is rolled back before LibraryState is loaded.
/// The journal contains only allowlisted library keys, never session/API data.
Future<void> recoverLibraryRestore(SharedPreferences prefs) async {
  final raw = prefs.get(restoreJournalKey);
  if (raw == null) return;
  if (raw is! String || raw.length > maxLibraryJournalBytes) {
    throw const FormatException('本地恢复日志格式有误');
  }
  final journal = jsonDecode(raw);
  if (journal is! Map || journal.length > 50000) {
    throw const FormatException('本地恢复日志格式有误');
  }
  for (final entry in journal.entries) {
    if (entry.key is! String || !isLibraryRecordKey(entry.key)) {
      throw const FormatException('本地恢复日志包含未知记录');
    }
    final value = entry.value;
    if (value != null &&
        value is! String &&
        value is! bool &&
        value is! int &&
        value is! double &&
        !(value is List && value.every((item) => item is String))) {
      throw const FormatException('本地恢复日志格式有误');
    }
  }
  for (final entry in journal.entries) {
    await writeLibraryPreference(
      prefs,
      entry.key,
      entry.value is List ? List<String>.from(entry.value) : entry.value,
    );
  }
  await writeLibraryPreference(prefs, restoreJournalKey, null);
}
