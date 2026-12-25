import '../../engine/catalog.dart';
import '../../engine/library_state.dart';
import '../storage/local_novel_repository.dart';
import 'reading_session.dart';
import 'reading_session_store.dart';

typedef ReadingLibrary = ({
  LocalNovelRepository repository,
  LibraryState state,
  void Function(Novel) openReader,
});

class ReadingBook {
  const ReadingBook(
    this.id,
    this.title,
    this.coverUrl,
    this.status,
    this.completedDate,
    this.startedDate,
  );

  final String id;
  int? get localId => _localId(id);
  final String title;
  final String? coverUrl;
  final BookReadingStatus status;
  final String? completedDate;
  final String? startedDate;
}

int? _localId(String id) {
  final parsed = int.tryParse(id);
  return parsed != null && parsed > 0 && '$parsed' == id ? parsed : null;
}

/// Keep manual dates authoritative. A later visit to the last page must not
/// move a book to a different month when we know when it was finished.
Map<String, ReadingBook> readingBooks({
  required List<Novel> books,
  required ReadingSessionStore store,
  LibraryState? history,
  double Function(int)? progressOf,
  int Function(int)? lastReadAt,
}) {
  final novels = {for (final book in books) '${book.id}': book};
  final metas = store.bookMetas;
  final latest = <String, DateTime>{};
  final finished = <String, DateTime>{};
  for (final session in store.sessions) {
    if (session.durationSeconds <= 0) continue;
    final id = session.bookId;
    if (latest[id] == null || session.endedAt.isAfter(latest[id]!)) {
      latest[id] = session.endedAt;
    }
    if ((session.progressAfter ?? 0) >= 0.99 &&
        (session.progressBefore ?? 0) < 0.99 &&
        (finished[id] == null || session.endedAt.isAfter(finished[id]!))) {
      finished[id] = session.endedAt;
    }
  }

  final result = <String, ReadingBook>{};
  // A retained last-page position may be the only evidence of completion.
  final retained = <String, Novel>{};
  if (history != null) {
    for (final id in history.visibleReadingIds) {
      if (novels.containsKey('$id')) continue;
      final cached = history.cachedNovel(id);
      if (cached != null) retained['$id'] = cached;
    }
  }
  for (final id in {
    ...novels.keys,
    ...retained.keys,
    ...metas.keys,
    ...latest.keys,
  }) {
    final novel = novels[id];
    final known = novel ?? retained[id];
    final meta = metas[id];
    final progress = known == null || meta?.statusOverride != null
        ? 0.0
        : progressOf?.call(known.id) ?? 0.0;
    final status =
        meta?.statusOverride ??
        (meta?.completedDate != null ||
                finished.containsKey(id) ||
                progress >= 0.99
            ? BookReadingStatus.completed
            : latest.containsKey(id) ||
                  progress > 0 ||
                  meta?.startedDate != null
            ? BookReadingStatus.reading
            : BookReadingStatus.unread);
    String? completedDate;
    if (status == BookReadingStatus.completed) {
      completedDate = meta?.completedDate;
      if (completedDate == null) {
        final stamp = known == null ? 0 : lastReadAt?.call(known.id) ?? 0;
        final date =
            finished[id] ??
            (stamp > 0
                ? DateTime.fromMillisecondsSinceEpoch(stamp)
                : latest[id]);
        if (date != null) completedDate = formatCivilDate(date);
      }
    }
    final custom = id.startsWith('custom:') ? id.substring(7).trim() : '';
    final cachedId = known == null ? _localId(id) : null;
    result[id] = ReadingBook(
      id,
      known?.title ??
          (cachedId == null ? null : history?.cachedNovel(cachedId)?.title) ??
          (custom.isEmpty ? '书籍 #$id' : custom),
      novel?.coverUrl,
      status,
      completedDate,
      meta?.startedDate,
    );
  }
  return result;
}

typedef ReadingShelf = ({
  List<ReadingBook> completed,
  List<ReadingBook> reading,
});

/// Books read during the period, plus dated manual starts and completions.
/// A book finished in March can appear as in progress in February, not March.
ReadingShelf booksForPeriod(
  Map<String, ReadingBook> books,
  String prefix, {
  Set<String> active = const {},
  bool includeReading = true,
}) {
  final completed = <ReadingBook>[];
  final reading = <ReadingBook>[];
  for (final entry in books.entries) {
    final book = entry.value;
    final end = book.completedDate;
    if (end != null && end.startsWith(prefix)) {
      completed.add(book);
    } else if (includeReading &&
        book.status != BookReadingStatus.unread &&
        (end == null
            ? book.status == BookReadingStatus.reading
            : end.compareTo(prefix) > 0) &&
        (active.contains(entry.key) ||
            (book.startedDate?.startsWith(prefix) ?? false))) {
      reading.add(book);
    }
  }
  completed.sort((a, b) => a.completedDate!.compareTo(b.completedDate!));
  reading.sort((a, b) => a.title.compareTo(b.title));
  return (completed: completed, reading: reading);
}
