import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yohaku/features/backup/yohaku_data_portability.dart';
import 'package:yohaku/features/statistics/reading_session.dart';

Uint8List _extractEntryBytes(Archive archive, String path) {
  final entry = archive.findFile(path);
  expect(entry, isNotNull, reason: 'Expected ZIP entry "$path" to exist');
  final output = OutputMemoryStream();
  entry!.writeContent(output);
  return output.getBytes();
}

void main() {
  final exportedAt = DateTime(2026, 6, 15, 20, 0, 0);
  final shaBookA = sha256
      .convert(utf8.encode('book-a-original-epub'))
      .toString();
  final shaBookB = sha256.convert(utf8.encode('book-b-private-txt')).toString();

  final sampleBooks = <YohakuExportBook>[
    YohakuExportBook(
      id: 'book-public',
      title: '雪国',
      author: '川端康成',
      volume: 1,
      format: 'epub',
      status: BookReadingStatus.completed,
      progress: 1.0,
      chapterIndex: 12,
      chapterCount: 12,
      fileName: 'yukiguni.epub',
      fileSizeBytes: 204800,
      fileSha256: shaBookA,
      startedAt: '2026-05-01',
      completedAt: '2026-05-10',
      rereadCount: 1,
      isPublicForBlog: true,
      tags: const <String>['日本文学', '经典'],
      summary: 'PRIVATE_BOOK_SUMMARY_SHOULD_NOT_LEAK',
      addedAt: DateTime(2026, 5, 1, 9, 0, 0),
      updatedAt: DateTime(2026, 5, 10, 22, 0, 0),
      timezoneOffsetMinutes: 480,
    ),
    YohakuExportBook(
      id: 'book-private',
      title: '绝密日记本',
      author: '匿名作者',
      format: 'txt',
      status: BookReadingStatus.reading,
      progress: 0.42,
      chapterIndex: 3,
      chapterCount: 8,
      fileName: 'secret_diary.txt',
      fileSizeBytes: 16384,
      fileSha256: shaBookB,
      startedAt: '2026-06-01',
      isPublicForBlog: false,
      tags: const <String>['私密'],
      summary: 'TOP_SECRET_DIARY_SUMMARY',
      addedAt: DateTime(2026, 6, 1, 8, 0, 0),
      updatedAt: DateTime(2026, 6, 12, 23, 0, 0),
      timezoneOffsetMinutes: 480,
    ),
  ];

  final sampleSessions = <ReadingSession>[
    ReadingSession(
      id: 'sess-pub-1',
      bookId: 'book-public',
      startedAt: DateTime(2026, 5, 1, 21, 0, 0),
      endedAt: DateTime(2026, 5, 1, 21, 45, 0),
      durationSeconds: 2700,
      progressBefore: 0.0,
      progressAfter: 0.5,
      source: ReadingSessionSource.automatic,
      createdAt: DateTime(2026, 5, 1, 21, 0, 0),
      updatedAt: DateTime(2026, 5, 1, 21, 45, 0),
      timezoneOffsetMinutes: 480,
      note: 'PRIVATE_SESSION_NOTE_ALPHA',
    ),
    ReadingSession(
      id: 'sess-pub-2',
      bookId: 'book-public',
      startedAt: DateTime(2026, 5, 2, 20, 0, 0),
      endedAt: DateTime(2026, 5, 2, 20, 30, 0),
      durationSeconds: 1800,
      progressBefore: 0.5,
      progressAfter: 1.0,
      source: ReadingSessionSource.automatic,
      createdAt: DateTime(2026, 5, 2, 20, 0, 0),
      updatedAt: DateTime(2026, 5, 2, 20, 30, 0),
      timezoneOffsetMinutes: 480,
      note: 'PRIVATE_SESSION_NOTE_BETA',
    ),
    ReadingSession(
      id: 'sess-priv-1',
      bookId: 'book-private',
      startedAt: DateTime(2026, 6, 10, 23, 0, 0),
      endedAt: DateTime(2026, 6, 10, 23, 50, 0),
      durationSeconds: 3000,
      progressBefore: 0.1,
      progressAfter: 0.42,
      source: ReadingSessionSource.manual,
      createdAt: DateTime(2026, 6, 10, 23, 0, 0),
      updatedAt: DateTime(2026, 6, 10, 23, 50, 0),
      timezoneOffsetMinutes: 480,
      note: 'PRIVATE_SESSION_NOTE_SECRET',
    ),
  ];

  final sampleBookmarks = <YohakuExportBookmark>[
    YohakuExportBookmark(
      id: 'bm-1',
      bookId: 'book-public',
      chapterIndex: 2,
      chapterTitle: '第二章',
      fraction: 0.35,
      paragraphIndex: 14,
      quote: '国境の長いトンネルを抜けると雪国であった。',
      note: 'PRIVATE_BOOKMARK_NOTE_123',
      style: 'highlight',
      createdAt: DateTime(2026, 5, 1, 21, 15, 0),
      updatedAt: DateTime(2026, 5, 1, 21, 16, 0),
      timezoneOffsetMinutes: 480,
    ),
  ];

  const sampleSettings = YohakuExportSettings(
    themeMode: 'dark',
    readerPaper: 'parchment',
    readerMode: 'paged',
    fontSize: 20.5,
    lineHeight: 1.8,
    letterSpacing: 0.2,
    marginHorizontal: 28.0,
    marginVertical: 12.0,
    paragraphGap: 14.0,
    indent: true,
    justify: true,
    appLanguage: 'simplified',
    readerTypeface: 'LXGWWenKaiScreen',
    keepScreenOn: true,
    volumePaging: true,
    tapPaging: false,
    idleTimeoutMinutes: 10,
  );

  group('Mode 1: Reading Records JSON round-trip & idempotency', () {
    test(
      'encodeReadingRecordsJson -> parseImportJson -> mergePayloads preserves all entities and is idempotent',
      () {
        final jsonText = YohakuDataPortability.encodeReadingRecordsJson(
          books: sampleBooks,
          sessions: sampleSessions,
          bookmarks: sampleBookmarks,
          settings: sampleSettings,
          appVersion: '1.2.3',
          exportedAt: exportedAt,
          timezone: '+08:00',
          statisticsReferenceDate: exportedAt,
        );

        final parsed = YohakuDataPortability.parseImportJson(jsonText);
        expect(parsed.preview.mode, 'records');
        expect(
          parsed.preview.schemaVersion,
          YohakuDataPortability.currentSchemaVersion,
        );
        expect(parsed.preview.bookCount, 2);
        expect(parsed.preview.sessionCount, 3);
        expect(parsed.preview.bookmarkCount, 1);
        expect(parsed.preview.hasFiles, isFalse);

        // First import into empty local state.
        final firstMerge = YohakuDataPortability.mergePayloads(
          existingBooks: const <YohakuExportBook>[],
          existingSessions: const <ReadingSession>[],
          incoming: parsed.payload,
          importSettings: true,
          statisticsReferenceDate: exportedAt,
        );

        expect(firstMerge.addedBooks, 2);
        expect(firstMerge.addedSessions, 3);
        expect(firstMerge.addedBookmarks, 1);
        expect(firstMerge.books.length, 2);
        expect(firstMerge.sessions.length, 3);
        expect(firstMerge.bookmarks.length, 1);
        expect(firstMerge.statistics.totalReadingSeconds, 2700 + 1800 + 3000);
        expect(firstMerge.statistics.readingDays, 3);
        expect(firstMerge.settings, isNotNull);
        expect(firstMerge.settings!.themeMode, 'dark');
        expect(firstMerge.settings!.readerPaper, 'parchment');
        expect(firstMerge.settings!.fontSize, 20.5);
        expect(firstMerge.settings!.idleTimeoutMinutes, 10);

        // Repeating the exact same import must produce 0 additions/updates and identical duration.
        final secondMerge = YohakuDataPortability.mergePayloads(
          existingBooks: firstMerge.books,
          existingSessions: firstMerge.sessions,
          existingBookmarks: firstMerge.bookmarks,
          existingBookMetas: firstMerge.bookMetas,
          existingSettings: firstMerge.settings,
          incoming: parsed.payload,
          importSettings: true,
          statisticsReferenceDate: exportedAt,
        );

        expect(secondMerge.addedBooks, 0);
        expect(secondMerge.updatedBooks, 0);
        expect(secondMerge.skippedDuplicateBooks, 2);
        expect(secondMerge.addedSessions, 0);
        expect(secondMerge.updatedSessions, 0);
        expect(secondMerge.skippedDuplicateSessions, 3);
        expect(secondMerge.addedBookmarks, 0);
        expect(secondMerge.updatedBookmarks, 0);
        expect(secondMerge.skippedDuplicateBookmarks, 1);
        expect(secondMerge.books.length, 2);
        expect(secondMerge.sessions.length, 3);
        expect(secondMerge.bookmarks.length, 1);
        expect(
          secondMerge.statistics.totalReadingSeconds,
          firstMerge.statistics.totalReadingSeconds,
        );
      },
    );
  });

  group('Mode 2: Full Backup ZIP archive integrity', () {
    test(
      'buildFullBackupZipBytes & writeFullBackupZipFile preserve exact structure and byte-for-byte files',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'yohaku_backup_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final originalBookBytes = Uint8List.fromList(
          List<int>.generate(4096, (i) => (i * 31 + 17) & 0xFF),
        );
        final originalCoverBytes = Uint8List.fromList(<int>[
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0x00,
          0x10,
          0x4A,
          0x46,
          0x49,
          0x46,
          0xFF,
          0xD9,
        ]);
        final expectedBookSha = sha256.convert(originalBookBytes).toString();
        final expectedCoverSha = sha256.convert(originalCoverBytes).toString();

        final zipBytes = await YohakuDataPortability.buildFullBackupZipBytes(
          books: sampleBooks,
          sessions: sampleSessions,
          bookmarks: sampleBookmarks,
          settings: sampleSettings,
          bookFileBytes: <String, ({String fileName, Uint8List bytes})>{
            'book-public': (
              fileName: 'yukiguni.epub',
              bytes: originalBookBytes,
            ),
          },
          coverBytes: <String, ({String extension, Uint8List bytes})>{
            'book-public': (extension: 'jpg', bytes: originalCoverBytes),
          },
          exportedAt: exportedAt,
          timezone: '+08:00',
        );

        // Verify raw ZIP layout directly via ZipDecoder.
        final archive = ZipDecoder().decodeBytes(zipBytes);
        final entryNames = archive.files
            .where((f) => f.isFile)
            .map((f) => f.name)
            .toSet();
        expect(
          entryNames,
          containsAll(<String>[
            'reader-export/manifest.json',
            'reader-export/books.json',
            'reader-export/sessions.jsonl',
            'reader-export/bookmarks.json',
            'reader-export/statistics.json',
            'reader-export/settings.json',
            'reader-export/covers/book-public.jpg',
            'reader-export/files/book-public/yukiguni.epub',
          ]),
        );

        // Exact byte-for-byte match against original book & cover bytes.
        final archivedBookBytes = _extractEntryBytes(
          archive,
          'reader-export/files/book-public/yukiguni.epub',
        );
        expect(archivedBookBytes, orderedEquals(originalBookBytes));

        final archivedCoverBytes = _extractEntryBytes(
          archive,
          'reader-export/covers/book-public.jpg',
        );
        expect(archivedCoverBytes, orderedEquals(originalCoverBytes));

        // Also verify writeFullBackupZipFile + parseImportFile round-trip.
        final targetZip = File('${tempDir.path}/yohaku-full-backup.zip');
        final written = await YohakuDataPortability.writeFullBackupZipFile(
          targetFile: targetZip,
          books: sampleBooks,
          sessions: sampleSessions,
          bookmarks: sampleBookmarks,
          settings: sampleSettings,
          bookFileBytes: <String, ({String fileName, Uint8List bytes})>{
            'book-public': (
              fileName: 'yukiguni.epub',
              bytes: originalBookBytes,
            ),
          },
          coverBytes: <String, ({String extension, Uint8List bytes})>{
            'book-public': (extension: 'jpg', bytes: originalCoverBytes),
          },
          exportedAt: exportedAt,
          timezone: '+08:00',
        );

        expect(await written.exists(), isTrue);
        final imported = await YohakuDataPortability.parseImportFile(written);
        expect(imported.preview.mode, 'full_backup');
        expect(imported.preview.hasFiles, isTrue);
        expect(imported.preview.fileCount, 1);
        expect(imported.preview.coverCount, 1);
        expect(imported.payload.books.length, 2);
        expect(imported.payload.sessions.length, 3);
        expect(imported.payload.bookmarks.length, 1);
        expect(
          imported.files['book-public']!.bytes,
          orderedEquals(originalBookBytes),
        );
        expect(imported.files['book-public']!.sha256Hex, expectedBookSha);
        expect(
          imported.covers['book-public']!.bytes,
          orderedEquals(originalCoverBytes),
        );
        expect(imported.covers['book-public']!.sha256Hex, expectedCoverSha);
      },
    );
  });

  group('Mode 3: Astro Blog Data JSON privacy audit', () {
    test(
      'includes only public books and strips all private notes, paths, hashes, bookmarks, and second-level session timestamps',
      () {
        final booksWithPaths = <YohakuExportBook>[
          sampleBooks[0].copyWith(
            coverPath: 'covers/book-public.jpg',
            filePath: 'files/book-public/yukiguni.epub',
          ),
          sampleBooks[1].copyWith(
            coverPath: 'covers/book-private.jpg',
            filePath: 'files/book-private/secret_diary.txt',
          ),
        ];

        final blogJson = YohakuDataPortability.encodeBlogDataJson(
          books: booksWithPaths,
          sessions: sampleSessions,
          exportedAt: exportedAt,
          timezone: '+08:00',
          statisticsReferenceDate: exportedAt,
        );

        final decoded = jsonDecode(blogJson) as Map<String, Object?>;
        expect(decoded['format'], YohakuDataPortability.blogFormatId);
        expect(
          decoded['schema_version'],
          YohakuDataPortability.currentSchemaVersion,
        );

        // Only public books are exported.
        final exportedBooks = decoded['books'] as List<Object?>;
        expect(exportedBooks.length, 1);
        final onlyBook = exportedBooks.single as Map<String, Object?>;
        expect(onlyBook['id'], 'book-public');
        expect(onlyBook['title'], '雪国');
        expect(onlyBook['total_reading_seconds'], 4500);

        // Private book's sessions (3000s on 2026-06-10) are excluded from summary & heatmap.
        final summary = decoded['summary'] as Map<String, Object?>;
        expect(summary['total_seconds'], 4500);
        expect(summary['total_books'], 1);
        expect(summary['completed_books'], 1);
        expect(summary['reading_days'], 2);

        final yearlyHeatmap = decoded['yearly_heatmap'] as Map<String, Object?>;
        final year2026 = yearlyHeatmap['2026'] as Map<String, Object?>;
        expect(year2026, <String, Object?>{
          '2026-05-01': 2700,
          '2026-05-02': 1800,
        });
        expect(year2026.containsKey('2026-06-10'), isFalse);

        // Strict privacy audit against raw serialized JSON string.
        expect(blogJson, isNot(contains('book-private')));
        expect(blogJson, isNot(contains('绝密日记本')));
        expect(blogJson, isNot(contains('PRIVATE_SESSION_NOTE')));
        expect(blogJson, isNot(contains('PRIVATE_BOOKMARK_NOTE')));
        expect(blogJson, isNot(contains('PRIVATE_BOOK_SUMMARY')));
        expect(blogJson, isNot(contains('TOP_SECRET_DIARY_SUMMARY')));
        expect(blogJson, isNot(contains('bookmarks')));
        expect(blogJson, isNot(contains('file_sha256')));
        expect(blogJson, isNot(contains(shaBookA)));
        expect(blogJson, isNot(contains(shaBookB)));
        expect(blogJson, isNot(contains('file_path')));
        expect(blogJson, isNot(contains('cover_path')));
        expect(blogJson, isNot(contains('file_name')));
        expect(blogJson, isNot(contains('yukiguni.epub')));
        expect(blogJson, isNot(contains('secret_diary.txt')));
        expect(blogJson, isNot(contains('sessions')));
        expect(blogJson, isNot(contains('ended_at')));

        // Second-level ISO timestamps may appear ONLY once (for top-level `exported_at`),
        // never for individual reading sessions.
        final isoTimestampMatches = RegExp(
          r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}',
        ).allMatches(blogJson).toList();
        expect(isoTimestampMatches.length, 1);
        expect(onlyBook['started_at'], '2026-05-01');
        expect(onlyBook['completed_at'], '2026-05-10');
      },
    );
  });

  group('Schema validation, conflict resolution & SHA-256 deduplication', () {
    test(
      'future schema_version: 99 throws YohakuUnsupportedSchemaException',
      () {
        final futureJson = jsonEncode(<String, Object?>{
          'schema_version': 99,
          'format': YohakuDataPortability.formatId,
          'exported_at': '2026-06-15T20:00:00+08:00',
          'mode': 'records',
          'books': const <Object?>[],
          'sessions': const <Object?>[],
        });

        expect(
          () => YohakuDataPortability.parseImportJson(futureJson),
          throwsA(
            isA<YohakuUnsupportedSchemaException>()
                .having((e) => e.foundVersion, 'foundVersion', 99)
                .having(
                  (e) => e.supportedVersion,
                  'supportedVersion',
                  YohakuDataPortability.currentSchemaVersion,
                ),
          ),
        );

        final futurePayload = YohakuExportPayload(
          schemaVersion: 99,
          exportedAt: exportedAt,
          timezone: '+08:00',
          mode: 'records',
          books: const <YohakuExportBook>[],
          sessions: const <ReadingSession>[],
        );

        expect(
          () => YohakuDataPortability.mergePayloads(
            existingBooks: const <YohakuExportBook>[],
            existingSessions: const <ReadingSession>[],
            incoming: futurePayload,
          ),
          throwsA(isA<YohakuUnsupportedSchemaException>()),
        );
      },
    );

    test(
      'YohakuConflictPolicy.preferNewer preserves newer local records when incoming updated_at is older',
      () {
        final newerLocalBook = YohakuExportBook(
          id: 'book-1',
          title: '本地最新进度',
          progress: 0.85,
          status: BookReadingStatus.reading,
          updatedAt: DateTime(2026, 6, 20, 12, 0, 0),
        );
        final olderIncomingBook = YohakuExportBook(
          id: 'book-1',
          title: '旧备份进度',
          progress: 0.25,
          status: BookReadingStatus.reading,
          updatedAt: DateTime(2026, 6, 10, 12, 0, 0),
        );

        final newerLocalSession = ReadingSession(
          id: 'sess-conflict',
          bookId: 'book-1',
          startedAt: DateTime(2026, 6, 15, 20, 0, 0),
          endedAt: DateTime(2026, 6, 15, 20, 40, 0),
          durationSeconds: 2400,
          source: ReadingSessionSource.manual,
          createdAt: DateTime(2026, 6, 15, 20, 0, 0),
          updatedAt: DateTime(2026, 6, 20, 12, 0, 0),
          note: 'local-edited',
        );
        final olderIncomingSession = newerLocalSession.copyWith(
          durationSeconds: 1200,
          updatedAt: DateTime(2026, 6, 16, 12, 0, 0),
          note: 'stale-backup',
        );

        final newerLocalBookmark = YohakuExportBookmark(
          id: 'bm-conflict',
          bookId: 'book-1',
          chapterIndex: 5,
          chapterTitle: '第五章',
          fraction: 0.8,
          note: 'newer-local-note',
          updatedAt: DateTime(2026, 6, 20, 12, 0, 0),
        );
        final olderIncomingBookmark = newerLocalBookmark.copyWith(
          note: 'older-backup-note',
          updatedAt: DateTime(2026, 6, 12, 12, 0, 0),
        );

        final result = YohakuDataPortability.mergePayloads(
          existingBooks: <YohakuExportBook>[newerLocalBook],
          existingSessions: <ReadingSession>[newerLocalSession],
          existingBookmarks: <YohakuExportBookmark>[newerLocalBookmark],
          incoming: YohakuExportPayload(
            exportedAt: exportedAt,
            timezone: '+08:00',
            mode: 'records',
            books: <YohakuExportBook>[olderIncomingBook],
            sessions: <ReadingSession>[olderIncomingSession],
            bookmarks: <YohakuExportBookmark>[olderIncomingBookmark],
          ),
          policy: YohakuConflictPolicy.preferNewer,
        );

        expect(result.updatedBooks, 0);
        expect(result.skippedDuplicateBooks, 1);
        expect(result.books.single.title, '本地最新进度');
        expect(result.books.single.progress, closeTo(0.85, 1e-6));

        expect(result.updatedSessions, 0);
        expect(result.skippedDuplicateSessions, 1);
        expect(result.sessions.single.durationSeconds, 2400);
        expect(result.sessions.single.note, 'local-edited');

        expect(result.updatedBookmarks, 0);
        expect(result.skippedDuplicateBookmarks, 1);
        expect(result.bookmarks.single.note, 'newer-local-note');
      },
    );

    test(
      'duplicate books matched by file_sha256 deduplicate cleanly without overwriting reading progress',
      () {
        final sharedSha = sha256
            .convert(utf8.encode('same-epub-content'))
            .toString();

        final localBook = YohakuExportBook(
          id: 'local-book-101',
          title: '人間失格',
          author: '太宰治',
          format: 'epub',
          status: BookReadingStatus.reading,
          progress: 0.72,
          fileSha256: sharedSha,
          updatedAt: DateTime(2026, 6, 18, 21, 0, 0),
        );

        final incomingDuplicateBook = YohakuExportBook(
          id: 'remote-book-999',
          title: '人間失格 (副本)',
          author: '太宰治',
          format: 'epub',
          status: BookReadingStatus.reading,
          progress: 0.15,
          // Uppercase SHA to also verify case-insensitive digest matching.
          fileSha256: sharedSha.toUpperCase(),
          updatedAt: DateTime(2026, 6, 10, 10, 0, 0),
        );

        final incomingSessionForDup = ReadingSession(
          id: 'sess-from-other-device',
          bookId: 'remote-book-999',
          startedAt: DateTime(2026, 6, 9, 20, 0, 0),
          endedAt: DateTime(2026, 6, 9, 20, 25, 0),
          durationSeconds: 1500,
          source: ReadingSessionSource.imported,
          createdAt: DateTime(2026, 6, 9, 20, 0, 0),
          updatedAt: DateTime(2026, 6, 9, 20, 25, 0),
        );

        final incomingBookmarkForDup = YohakuExportBookmark(
          id: 'bm-from-other-device',
          bookId: 'remote-book-999',
          chapterIndex: 1,
          chapterTitle: '第一の手記',
          fraction: 0.15,
          createdAt: DateTime(2026, 6, 9, 20, 20, 0),
          updatedAt: DateTime(2026, 6, 9, 20, 20, 0),
        );

        final result = YohakuDataPortability.mergePayloads(
          existingBooks: <YohakuExportBook>[localBook],
          existingSessions: const <ReadingSession>[],
          incoming: YohakuExportPayload(
            exportedAt: exportedAt,
            timezone: '+08:00',
            mode: 'records',
            books: <YohakuExportBook>[incomingDuplicateBook],
            sessions: <ReadingSession>[incomingSessionForDup],
            bookmarks: <YohakuExportBookmark>[incomingBookmarkForDup],
          ),
          policy: YohakuConflictPolicy.preferNewer,
        );

        // Deduplicated to a single book while preserving local reading progress.
        expect(result.books.length, 1);
        expect(result.addedBooks, 0);
        expect(result.updatedBooks, 0);
        expect(result.skippedDuplicateBooks, 1);
        expect(result.books.single.id, 'local-book-101');
        expect(result.books.single.progress, closeTo(0.72, 1e-6));
        expect(result.bookIdRemap, <String, String>{
          'remote-book-999': 'local-book-101',
        });

        // Dependent session & bookmark are remapped cleanly to the local book ID.
        expect(result.sessions.single.bookId, 'local-book-101');
        expect(result.bookmarks.single.bookId, 'local-book-101');
        expect(result.statistics.perBookSeconds['local-book-101'], 1500);
      },
    );
  });
}
