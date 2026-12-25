import 'dart:convert';

const legacyReadingActivityKey = 'reading_activity_v1';

/// The old ledger summed milliseconds across installations before truncating
/// each calendar day to seconds. Never rewrite it or invent reading sessions.
int legacyReadingSeconds(Object? value) {
  if (value is! String) return 0;
  try {
    final raw = jsonDecode(value);
    if (raw is! Map<String, dynamic> || raw['version'] != 1) {
      throw const FormatException('阅读活动记录格式有误');
    }
    final source = raw['sourceId'], start = raw['startedAt'];
    final data = raw['sources'];
    if (!_validSource(source) ||
        data is! Map<String, dynamic> ||
        (start != null &&
            (start is! int || start < 0 || start > 8640000000000000))) {
      throw const FormatException('阅读活动记录格式有误');
    }
    final totals = <String, int>{};
    for (final entry in data.entries) {
      if (!_validSource(entry.key) || entry.value is! Map<String, dynamic>) {
        throw const FormatException('阅读活动来源格式有误');
      }
      for (final day in (entry.value as Map<String, dynamic>).entries) {
        final parsed = DateTime.tryParse(day.key);
        final counter = day.value;
        if (parsed == null ||
            _dateKey(parsed) != day.key ||
            counter is! Map<String, dynamic>) {
          throw const FormatException('阅读活动日期格式有误');
        }
        final milliseconds = counter['milliseconds'], books = counter['books'];
        if (milliseconds is! int ||
            milliseconds <= 0 ||
            milliseconds > 9007199254740991 ||
            books is! List ||
            books.isEmpty ||
            books.any((id) => id is! int || id <= 0 || id > 9999999999)) {
          throw const FormatException('阅读活动时长或书籍格式有误');
        }
        final perBook = counter['bookMilliseconds'];
        if (perBook != null) {
          if (perBook is! Map<String, dynamic>) {
            throw const FormatException('单书阅读时长格式有误');
          }
          for (final entry in perBook.entries) {
            final id = int.tryParse(entry.key), time = entry.value;
            if (id == null ||
                !books.contains(id) ||
                time is! int ||
                time <= 0 ||
                time > milliseconds) {
              throw const FormatException('单书阅读时长格式有误');
            }
          }
        }
        totals.update(
          day.key,
          (time) => time + milliseconds,
          ifAbsent: () => milliseconds,
        );
      }
    }
    if (totals.isNotEmpty && start == null) return 0;
    return totals.values.fold<int>(0, (sum, ms) => sum + ms ~/ 1000);
  } on FormatException {
    return 0;
  }
}

bool _validSource(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(value);

String _dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
