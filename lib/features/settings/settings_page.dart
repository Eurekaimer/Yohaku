import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';

import '../../catalog.dart';
import '../../core/storage/book_file_actions.dart';
import '../../core/storage/local_novel_repository.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../font_settings_page.dart';
import '../../library_state.dart';
import '../../local_book_media.dart';
import '../../local_platform.dart';
import '../../reader_preferences.dart';
import '../backup/yohaku_data_portability.dart';
import '../profile/user_profile_store.dart';
import '../statistics/reading_session.dart';
import '../statistics/reading_session_store.dart';

/// Yohaku Settings page.
///
/// Flat grouped stationery list separated by crisp 0.75px hairlines:
/// Appearance, Reading, Library, Data Portability, and About.
class YohakuSettingsPage extends StatefulWidget {
  const YohakuSettingsPage({
    super.key,
    required this.repository,
    required this.libraryState,
    required this.sessionStore,
    required this.onLibraryChanged,
    this.profileStore,
    this.currentLibrarySortLabel = '最近阅读',
    this.onSelectDefaultSort,
  });

  final LocalNovelRepository repository;
  final LibraryState libraryState;
  final ReadingSessionStore sessionStore;
  final UserProfileStore? profileStore;
  final VoidCallback onLibraryChanged;
  final String currentLibrarySortLabel;
  final VoidCallback? onSelectDefaultSort;

  @override
  State<YohakuSettingsPage> createState() => _YohakuSettingsPageState();
}

class _YohakuSettingsPageState extends State<YohakuSettingsPage> {
  static const String _appVersion = '1.0.0';
  static const List<int> _idleTimeoutOptions = <int>[0, 5, 10, 15, 30];

  bool _busy = false;
  String? _busyMessage;
  late Listenable _stateListenable;
  UserProfileStore? _fallbackProfileStore;

  UserProfileStore get _effectiveProfileStore =>
      widget.profileStore ??
      (_fallbackProfileStore ??= UserProfileStore.inMemory());

  @override
  void initState() {
    super.initState();
    _stateListenable = _buildStateListenable();
  }

  @override
  void didUpdateWidget(covariant YohakuSettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryState != widget.libraryState ||
        oldWidget.sessionStore != widget.sessionStore ||
        oldWidget.profileStore != widget.profileStore) {
      _stateListenable = _buildStateListenable();
    }
  }

  @override
  void dispose() {
    _fallbackProfileStore?.dispose();
    super.dispose();
  }

  Listenable _buildStateListenable() => Listenable.merge(<Listenable>[
    widget.libraryState,
    widget.libraryState.appearanceChanges,
    widget.libraryState.settingsChanges,
    widget.libraryState.readerSettingsChanges,
    widget.libraryState.fonts,
    widget.libraryState.organization,
    widget.sessionStore,
    _effectiveProfileStore,
  ]);

  void _showSnackBar(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<T?> _runBusy<T>(String label, Future<T> Function() action) async {
    if (_busy) return null;
    setState(() {
      _busy = true;
      _busyMessage = label;
    });
    try {
      return await action();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyMessage = null;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Export / Import Payload Builder
  // ---------------------------------------------------------------------------

  Future<_ExportBundle> _buildExportPayload({
    bool collectOriginalFiles = false,
  }) async {
    final books = <YohakuExportBook>[];
    final bookmarks = <YohakuExportBookmark>[];
    final bookFiles = <String, File>{};
    final coverFiles = <String, File>{};

    final localStore = widget.repository.local;
    final storeRoot = localStore.directory.path;

    for (final book in widget.repository.books) {
      final bookIdStr = book.id.toString();
      final meta = widget.sessionStore.metaFor(bookIdStr);
      final pos = widget.libraryState.positionFor(book.id);
      final chapterCount = book.chapters.isNotEmpty
          ? book.chapters.length
          : book.chapterCount;
      final chapterIdx =
          pos?.chapter ?? widget.libraryState.chapterFor(book.id);

      double progress;
      if (chapterCount > 0) {
        if (pos == null && chapterIdx <= 0) {
          progress = 0.0;
        } else {
          final clampedChapter = chapterIdx.clamp(0, chapterCount - 1);
          final frac = (pos?.fraction ?? 0.0).clamp(0.0, 1.0);
          progress = ((clampedChapter + frac) / chapterCount).clamp(0.0, 1.0);
        }
      } else {
        progress = (pos?.fraction ?? 0.0).clamp(0.0, 1.0);
      }

      final totalSeconds = widget.sessionStore.totalSecondsForBook(bookIdStr);
      final derivedStatus =
          meta.statusOverride ??
          (progress >= 0.99
              ? BookReadingStatus.completed
              : (progress > 0 || totalSeconds > 0
                    ? BookReadingStatus.reading
                    : BookReadingStatus.unread));

      final fileInfo = await BookFileActions.inspectOriginalFile(
        localStore,
        book.id,
      );
      if (collectOriginalFiles && fileInfo != null) {
        bookFiles[bookIdStr] = File(fileInfo.path);
      }
      if (collectOriginalFiles) {
        final coverFile = await _findLocalCoverFile(storeRoot, book);
        if (coverFile != null) {
          coverFiles[bookIdStr] = coverFile;
        }
      }

      final addedMs = widget.libraryState.addedAt(book.id);
      final addedAt = addedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(addedMs)
          : null;
      final posUpdatedAt = pos != null && pos.updatedAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(pos.updatedAt)
          : null;
      final updatedAt = _latestTime(
        meta.updatedAt,
        _latestTime(posUpdatedAt, addedAt),
      );

      final exportBook = YohakuExportBook(
        id: bookIdStr,
        title: book.title,
        author: book.author,
        volume: meta.volume,
        format: (fileInfo?.format.isNotEmpty == true)
            ? fileInfo!.format
            : 'epub',
        status: derivedStatus,
        progress: progress,
        chapterIndex: pos?.chapter ?? (chapterIdx > 0 ? chapterIdx : null),
        chapterCount: chapterCount > 0 ? chapterCount : null,
        fileName: fileInfo?.fileName,
        fileSizeBytes: fileInfo?.sizeBytes,
        fileSha256: fileInfo?.sha256,
        startedAt: meta.startedDate,
        completedAt: meta.completedDate,
        rereadCount: meta.rereadCount,
        isPublicForBlog: meta.isPublicForBlog,
        tags: meta.tags.isNotEmpty ? meta.tags : book.tags,
        summary: book.summary.trim().isEmpty ? null : book.summary.trim(),
        addedAt: addedAt,
        updatedAt: updatedAt,
        totalReadingSeconds: totalSeconds,
      );
      books.add(exportBook);

      for (final mark in widget.libraryState.bookmarksFor(book.id)) {
        bookmarks.add(
          YohakuExportBookmark(
            id: mark.id,
            bookId: bookIdStr,
            chapterIndex: mark.position.chapter,
            chapterId: mark.position.chapterId,
            chapterTitle: mark.chapterTitle,
            fraction: mark.position.fraction,
            paragraphIndex: mark.position.paragraphIndex,
            textOffset: mark.position.textOffset,
            quote: mark.quote.isEmpty ? null : mark.quote,
            note: mark.note.isEmpty ? null : mark.note,
            category: mark.category.isEmpty ? null : mark.category,
            style: mark.isUnderline ? mark.annotation.style.name : 'bookmark',
            createdAt: mark.createdAt?.toLocal(),
            updatedAt: mark.position.updatedAt > 0
                ? DateTime.fromMillisecondsSinceEpoch(mark.position.updatedAt)
                : mark.createdAt?.toLocal(),
            timezoneOffsetMinutes: mark.createdOffsetMinutes,
          ),
        );
      }
    }

    final prefs = widget.libraryState.readerPreferences;
    final idleMinutes = widget.sessionStore.idleTimeoutMinutes;
    final settings = YohakuExportSettings(
      themeMode: widget.libraryState.theme.name,
      readerPaper: prefs.paper.name,
      readerMode: prefs.mode.name,
      fontSize: widget.libraryState.fontSize,
      lineHeight: widget.libraryState.lineHeight,
      letterSpacing: prefs.letterSpacing,
      marginHorizontal: prefs.bindingMargin,
      marginVertical: prefs.marginTop,
      paragraphGap: prefs.paragraphGap,
      indent: prefs.indent,
      justify: prefs.justify,
      appLanguage: widget.libraryState.language.name,
      readerTypeface: widget.libraryState.readerFontId,
      keepScreenOn: widget.libraryState.keepScreenOn,
      volumePaging: prefs.volumePaging,
      tapPaging: prefs.tapPaging,
      idleTimeoutMinutes: idleMinutes <= 0 ? 1 : idleMinutes,
      extra: idleMinutes == 0
          ? const <String, Object?>{'idle_timeout_disabled': true}
          : const <String, Object?>{},
    );

    return _ExportBundle(
      books: books,
      sessions: widget.sessionStore.sessions,
      bookMetas: widget.sessionStore.bookMetas.values.toList(growable: false),
      bookmarks: bookmarks,
      settings: settings,
      bookFiles: bookFiles,
      coverFiles: coverFiles,
    );
  }

  Future<File?> _findLocalCoverFile(String storeRoot, Novel book) async {
    final coverUrl = book.coverUrl;
    if (coverUrl != null && coverUrl.startsWith('wenku-local://')) {
      final uri = Uri.tryParse(coverUrl);
      if (uri != null && uri.path.length > 1) {
        final candidate = File('$storeRoot/${book.id}${uri.path}');
        if (await candidate.exists()) return candidate;
      }
    }
    for (final ext in const <String>['jpg', 'jpeg', 'png', 'webp']) {
      final candidate = File('$storeRoot/${book.id}/cover.$ext');
      if (await candidate.exists()) return candidate;
    }
    return null;
  }

  DateTime? _latestTime(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return b.isAfter(a) ? b : a;
  }

  Future<Directory> _resolveTempDir() async {
    try {
      return await getTemporaryDirectory();
    } catch (_) {
      return Directory.systemTemp;
    }
  }

  // ---------------------------------------------------------------------------
  // Data Handlers
  // ---------------------------------------------------------------------------

  Future<void> _exportReadingRecords() async {
    await _runBusy('正在导出阅读记录…', () async {
      try {
        final bundle = await _buildExportPayload();
        final now = DateTime.now();
        final fileName = 'yohaku-records-${formatCivilDate(now)}.json';
        final jsonText = YohakuDataPortability.encodeReadingRecordsJson(
          books: bundle.books,
          sessions: bundle.sessions,
          bookMetas: bundle.bookMetas,
          bookmarks: bundle.bookmarks,
          settings: bundle.settings,
          appVersion: _appVersion,
          exportedAt: now,
        );
        final exported = await LocalPlatform.exportBackup(jsonText, fileName);
        if (exported) {
          _showSnackBar('已导出阅读记录：$fileName');
        } else {
          _showSnackBar('已取消导出');
        }
      } on PlatformException catch (error) {
        _showSnackBar(error.message ?? '导出阅读记录失败，请重试');
      } catch (error) {
        _showSnackBar('导出阅读记录失败：$error');
      }
    });
  }

  Future<void> _exportFullBackupZip() async {
    await _runBusy('正在打包完整备份…', () async {
      File? tmpZip;
      try {
        final bundle = await _buildExportPayload(collectOriginalFiles: true);
        final now = DateTime.now();
        final fileName = 'yohaku-backup-${formatCivilDate(now)}.zip';
        final tempDir = await _resolveTempDir();
        tmpZip = File(
          '${tempDir.path}/yohaku-backup-${now.microsecondsSinceEpoch}.zip',
        );
        await YohakuDataPortability.writeFullBackupZipFile(
          targetFile: tmpZip,
          books: bundle.books,
          sessions: bundle.sessions,
          bookMetas: bundle.bookMetas,
          bookmarks: bundle.bookmarks,
          settings: bundle.settings,
          bookFiles: bundle.bookFiles,
          coverFiles: bundle.coverFiles,
          appVersion: _appVersion,
          exportedAt: now,
        );
        final exported = await LocalPlatform.exportFile(
          sourcePath: tmpZip.path,
          fileName: fileName,
          mimeType: 'application/zip',
        );
        if (exported) {
          final fileCount = bundle.bookFiles.length;
          _showSnackBar('已导出完整备份：$fileName（含 $fileCount 本原文件）');
        } else {
          _showSnackBar('已取消备份导出');
        }
      } on PlatformException catch (error) {
        _showSnackBar(error.message ?? '导出完整备份失败，请重试');
      } catch (error) {
        _showSnackBar('导出完整备份失败：$error');
      } finally {
        if (tmpZip != null && await tmpZip.exists()) {
          try {
            await tmpZip.delete();
          } catch (_) {}
        }
      }
    });
  }

  Future<void> _shareReadingRecordsJson() async {
    await _runBusy('正在准备分享 JSON…', () async {
      File? tmpJson;
      try {
        final bundle = await _buildExportPayload();
        final now = DateTime.now();
        final fileName = 'yohaku-records-${formatCivilDate(now)}.json';
        final jsonText = YohakuDataPortability.encodeReadingRecordsJson(
          books: bundle.books,
          sessions: bundle.sessions,
          bookmarks: bundle.bookmarks,
          settings: bundle.settings,
          exportedAt: now,
        );
        final tempDir = await getTemporaryDirectory();
        tmpJson = File('${tempDir.path}/$fileName');
        await tmpJson.writeAsString(jsonText, flush: true);
        final shared = await LocalPlatform.shareFile(
          sourcePath: tmpJson.path,
          fileName: fileName,
          mimeType: 'application/json',
        );
        if (!shared) {
          _showSnackBar('无法打开系统分享面板');
        }
      } on PlatformException catch (error) {
        _showSnackBar(error.message ?? '分享阅读记录失败，请重试');
      } catch (error) {
        _showSnackBar('分享阅读记录失败：$error');
      }
    });
  }

  Future<void> _importBackupFlow({required bool restoreOriginalFiles}) async {
    if (_busy) return;
    ({String path, String name, int size})? picked;
    try {
      picked = await LocalPlatform.importFile(
        mimeTypes: restoreOriginalFiles
            ? const <String>[
                'application/zip',
                'application/json',
                'application/octet-stream',
              ]
            : const <String>[
                'application/json',
                'application/zip',
                'text/plain',
                'application/octet-stream',
              ],
      );
    } on PlatformException catch (error) {
      _showSnackBar(error.message ?? '打开文件选择器失败');
      return;
    } catch (error) {
      _showSnackBar('打开文件选择器失败：$error');
      return;
    }
    if (picked == null || !mounted) return;

    YohakuImportPackage? package;
    _ExportBundle? existingBundle;
    YohakuUnsupportedSchemaException? unsupportedSchema;
    String? parseError;

    await _runBusy('正在解析备份文件…', () async {
      try {
        existingBundle = await _buildExportPayload();
        package = await YohakuDataPortability.parseImportFile(
          File(picked!.path),
          existingBooks: existingBundle!.books,
          existingSessions: existingBundle!.sessions,
        );
      } on YohakuUnsupportedSchemaException catch (error) {
        unsupportedSchema = error;
      } catch (error) {
        parseError = error.toString();
      }
    });

    if (!mounted) return;
    if (unsupportedSchema != null) {
      await _showUnsupportedSchemaDialog(unsupportedSchema!);
      return;
    }
    if (parseError != null || package == null || existingBundle == null) {
      await _showErrorDialog(
        title: '无法解析备份文件',
        message: parseError ?? '文件格式不受支持或内容已损坏。',
      );
      return;
    }

    final confirmation = await _showImportPreviewDialog(
      package: package!,
      fileName: picked.name,
      restoreOriginalFiles: restoreOriginalFiles && package!.files.isNotEmpty,
    );
    if (confirmation == null || !mounted) return;

    await _runBusy(
      confirmation.restoreFiles ? '正在恢复备份与原文件…' : '正在合并阅读记录…',
      () async {
        try {
          var restoredFiles = 0;
          var skippedFiles = 0;

          if (confirmation.restoreFiles && package!.files.isNotEmpty) {
            final tempDir = await _resolveTempDir();
            for (final extracted in package!.files.values) {
              final existingDup = await BookFileActions.findDuplicateBySha256(
                widget.repository.local,
                extracted.sha256Hex,
              );
              if (existingDup != null) {
                skippedFiles++;
                continue;
              }
              final safeName = extracted.fileName
                  .replaceAll(RegExp(r'[/\\]'), '_')
                  .trim();
              final tmpBook = File(
                '${tempDir.path}/yohaku-restore-${DateTime.now().microsecondsSinceEpoch}-$safeName',
              );
              try {
                await tmpBook.writeAsBytes(extracted.bytes, flush: true);
                await widget.repository.local.importFile(
                  extracted.fileName,
                  tmpBook.path,
                );
                restoredFiles++;
              } catch (_) {
                skippedFiles++;
              } finally {
                if (await tmpBook.exists()) {
                  try {
                    await tmpBook.delete();
                  } catch (_) {}
                }
              }
            }
          }

          // Re-read local books after any file restore so SHA-256 remapping
          // links restored sessions and metadata directly to the local book IDs.
          final freshExisting = restoredFiles > 0
              ? await _buildExportPayload()
              : existingBundle!;

          final merged = YohakuDataPortability.mergePayloads(
            existingBooks: freshExisting.books,
            existingSessions: widget.sessionStore.sessions,
            existingBookmarks: freshExisting.bookmarks,
            existingBookMetas: widget.sessionStore.bookMetas,
            existingSettings: freshExisting.settings,
            incoming: package!.payload,
            policy: confirmation.policy,
            importSettings: confirmation.importSettings,
          );

          await widget.sessionStore.replaceAll(
            sessions: merged.sessions,
            metas: merged.bookMetas,
          );

          final restoredBookmarks = await _restoreMergedBookmarks(
            merged.bookmarks,
          );

          if (confirmation.importSettings && merged.settings != null) {
            await _applyImportedSettings(merged.settings!);
          }

          widget.onLibraryChanged();

          final parts = <String>[
            '新增 ${merged.addedSessions} 条阅读记录',
            if (merged.updatedSessions > 0) '更新 ${merged.updatedSessions} 条',
            if (restoredBookmarks > 0) '恢复 $restoredBookmarks 条书签',
            if (restoredFiles > 0) '恢复 $restoredFiles 本原文件',
            if (skippedFiles > 0 && confirmation.restoreFiles)
              '跳过 $skippedFiles 本重复文件',
          ];
          _showSnackBar('导入完成：${parts.join('，')}');
        } on YohakuUnsupportedSchemaException catch (error) {
          if (mounted) await _showUnsupportedSchemaDialog(error);
        } catch (error) {
          _showSnackBar('导入失败：$error');
        }
      },
    );
  }

  Future<int> _restoreMergedBookmarks(
    List<YohakuExportBookmark> bookmarks,
  ) async {
    var restored = 0;
    for (final mark in bookmarks) {
      final bookId = int.tryParse(mark.bookId);
      if (bookId == null) continue;
      final existing = widget.libraryState.bookmarksFor(bookId);
      if (existing.any((item) => item.id == mark.id)) continue;
      final novel = widget.repository.localBookOf(bookId);
      if (novel == null) continue;
      final detailed = novel.chapters.isNotEmpty
          ? novel
          : await widget.repository.detail(novel);
      if (detailed.chapters.isEmpty) continue;
      final safeChapter = mark.chapterIndex.clamp(
        0,
        detailed.chapters.length - 1,
      );
      final rawChapterId = mark.chapterId;
      final chapterId = (rawChapterId != null && rawChapterId > 0)
          ? rawChapterId
          : detailed.chapters[safeChapter].id;
      final pos = ReadingPosition(
        chapter: safeChapter,
        chapterId: chapterId,
        offset: 0,
        fraction: mark.fraction.clamp(0.0, 1.0),
        fontSize: widget.libraryState.fontSize,
        width: 360,
        updatedAt: (mark.createdAt ?? DateTime.now()).millisecondsSinceEpoch,
        lineHeight: widget.libraryState.lineHeight,
        paragraphIndex: mark.paragraphIndex ?? 0,
        paragraphFraction: 0,
        textOffset: mark.textOffset ?? 0,
      );
      final saved = await widget.libraryState.addBookmark(
        novel: detailed,
        position: pos,
        quote: mark.quote ?? '',
      );
      if (saved != null) restored++;
    }
    return restored;
  }

  Future<void> _applyImportedSettings(YohakuExportSettings imported) async {
    final themeMode = switch (imported.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    await widget.libraryState.setTheme(themeMode);

    await widget.libraryState.setTypography(
      fontSize: imported.fontSize.clamp(12.0, 27.0),
      lineHeight: imported.lineHeight.clamp(1.3, 2.2),
      persist: true,
    );

    final readerMode = switch (imported.readerMode) {
      'paged' => ReaderMode.paged,
      'vertical' => ReaderMode.vertical,
      _ => ReaderMode.scroll,
    };
    final currentPrefs = widget.libraryState.readerPreferences;
    await widget.libraryState.setReaderPreferences(
      currentPrefs.copyWith(
        margin: imported.marginHorizontal.clamp(12.0, 40.0),
        paragraphGap: imported.paragraphGap.clamp(0.0, 28.0),
        paragraphGapOverride: imported.paragraphGap != 12.0,
        mode: readerMode,
      ),
      persist: true,
    );

    final disabled = imported.extra['idle_timeout_disabled'] == true;
    await widget.sessionStore.setIdleTimeoutMinutes(
      disabled ? 0 : imported.idleTimeoutMinutes,
    );
  }

  Future<void> _clearCoverCache() async {
    for (final book in widget.repository.books) {
      LocalBookMedia.evict(book.id);
    }
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    widget.onLibraryChanged();
    _showSnackBar('已清理封面内存缓存');
  }

  // ---------------------------------------------------------------------------
  // Dialogs & Sheets
  // ---------------------------------------------------------------------------

  Future<void> _showUnsupportedSchemaDialog(
    YohakuUnsupportedSchemaException error,
  ) async {
    final colors = YohakuColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          '备份版本过高',
          style: YohakuTypography.body(colors.primaryText, size: 17),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '该备份使用 schema v${error.foundVersion}，当前应用最高支持 v${error.supportedVersion}。请先更新 Yohaku 后再导入，以免丢失新字段。',
              style: YohakuTypography.body(colors.secondaryText, size: 14),
            ),
            const SizedBox(height: YohakuSpacing.md),
            Text(
              error.message,
              style: YohakuTypography.monoSmall(colors.mutedText, size: 11.5),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _showErrorDialog({
    required String title,
    required String message,
  }) async {
    final colors = YohakuColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          title,
          style: YohakuTypography.body(colors.primaryText, size: 17),
        ),
        content: Text(
          message,
          style: YohakuTypography.body(colors.secondaryText, size: 14),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<_ImportConfirmation?> _showImportPreviewDialog({
    required YohakuImportPackage package,
    required String fileName,
    required bool restoreOriginalFiles,
  }) {
    final preview = package.preview;
    var policy = YohakuConflictPolicy.preferNewer;
    var restoreFiles = restoreOriginalFiles;
    var importSettings =
        restoreOriginalFiles && package.payload.settings != null;

    return showDialog<_ImportConfirmation>(
      context: context,
      builder: (dialogContext) {
        final colors = YohakuColors.of(dialogContext);
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(
                restoreOriginalFiles ? '恢复备份预览' : '合并阅读记录预览',
                style: YohakuTypography.body(colors.primaryText, size: 17),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      fileName,
                      style: YohakuTypography.monoSmall(
                        colors.secondaryText,
                        size: 12,
                      ),
                    ),
                    if (preview.exportedAt != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '导出时间 ${formatCivilDate(preview.exportedAt!)} · schema v${preview.schemaVersion}',
                        style: YohakuTypography.monoSmall(
                          colors.mutedText,
                          size: 11.5,
                        ),
                      ),
                    ],
                    const SizedBox(height: YohakuSpacing.md),
                    _hairline(colors),
                    const SizedBox(height: YohakuSpacing.sm),
                    _previewMetricRow(
                      colors,
                      label: '书籍记录',
                      value: '${preview.bookCount}',
                      detail: preview.duplicateBookCount > 0
                          ? '重复 ${preview.duplicateBookCount}'
                          : null,
                    ),
                    _previewMetricRow(
                      colors,
                      label: '阅读记录',
                      value: '${preview.sessionCount}',
                      detail: preview.duplicateSessionCount > 0
                          ? '重复 ${preview.duplicateSessionCount}'
                          : null,
                    ),
                    _previewMetricRow(
                      colors,
                      label: '书签摘录',
                      value: '${preview.bookmarkCount}',
                    ),
                    if (preview.hasFiles)
                      _previewMetricRow(
                        colors,
                        label: '内含原文件',
                        value: '${preview.fileCount}',
                        detail: preview.coverCount > 0
                            ? '封面 ${preview.coverCount}'
                            : null,
                      ),
                    const SizedBox(height: YohakuSpacing.sm),
                    _hairline(colors),
                    const SizedBox(height: YohakuSpacing.md),
                    Text(
                      '冲突处理策略',
                      style: YohakuTypography.caption(colors.secondaryText),
                    ),
                    const SizedBox(height: YohakuSpacing.xs),
                    _policyOption(
                      colors: colors,
                      title: '保留较新记录（推荐）',
                      subtitle: '按更新时间保留较新内容，重复导入不会重复累加',
                      selected: policy == YohakuConflictPolicy.preferNewer,
                      onTap: () => setDialogState(
                        () => policy = YohakuConflictPolicy.preferNewer,
                      ),
                    ),
                    _policyOption(
                      colors: colors,
                      title: '仅补充缺失',
                      subtitle: '保留本机已有记录，仅写入本机不存在的新条目',
                      selected: policy == YohakuConflictPolicy.preferLocal,
                      onTap: () => setDialogState(
                        () => policy = YohakuConflictPolicy.preferLocal,
                      ),
                    ),
                    _policyOption(
                      colors: colors,
                      title: '优先导入数据',
                      subtitle: '遇到相同 ID 记录时以导入文件为准',
                      selected: policy == YohakuConflictPolicy.preferImported,
                      onTap: () => setDialogState(
                        () => policy = YohakuConflictPolicy.preferImported,
                      ),
                    ),
                    if (preview.hasFiles) ...[
                      const SizedBox(height: YohakuSpacing.sm),
                      _dialogCheckRow(
                        colors: colors,
                        label: '恢复备份中的电子书原文件（按 SHA-256 自动去重）',
                        value: restoreFiles,
                        onChanged: (v) =>
                            setDialogState(() => restoreFiles = v),
                      ),
                    ],
                    if (package.payload.settings != null) ...[
                      const SizedBox(height: YohakuSpacing.xs),
                      _dialogCheckRow(
                        colors: colors,
                        label: '同时恢复外观与阅读排版设置',
                        value: importSettings,
                        onChanged: (v) =>
                            setDialogState(() => importSettings = v),
                      ),
                    ],
                    if (package.warnings.isNotEmpty) ...[
                      const SizedBox(height: YohakuSpacing.sm),
                      Text(
                        '解析提示：已跳过 ${package.warnings.length} 条格式异常记录。',
                        style: YohakuTypography.caption(colors.mutedText),
                      ),
                    ],
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(
                    _ImportConfirmation(
                      policy: policy,
                      restoreFiles: restoreFiles,
                      importSettings: importSettings,
                    ),
                  ),
                  child: Text(restoreFiles ? '开始恢复' : '开始合并'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showIdleTimeoutSheet() async {
    final colors = YohakuColors.of(context);
    final current = widget.sessionStore.idleTimeoutMinutes;
    final selected = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      builder: (context) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              YohakuSpacing.pageHorizontal,
              YohakuSpacing.lg,
              YohakuSpacing.pageHorizontal,
              YohakuSpacing.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '自动计时空闲暂停',
                  style: YohakuTypography.body(colors.primaryText, size: 16),
                ),
                const SizedBox(height: YohakuSpacing.xs),
                Text(
                  '在阅读页长时间无操作时自动暂停计时，防止误计挂机时长',
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
                const SizedBox(height: YohakuSpacing.md),
                for (var i = 0; i < _idleTimeoutOptions.length; i++) ...[
                  if (i > 0) _hairline(colors),
                  _sheetChoiceRow(
                    colors: colors,
                    label: _formatIdleTimeout(_idleTimeoutOptions[i]),
                    selected: current == _idleTimeoutOptions[i],
                    onTap: () =>
                        Navigator.of(context).pop(_idleTimeoutOptions[i]),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (selected != null) {
      await widget.sessionStore.setIdleTimeoutMinutes(selected);
    }
  }

  Future<void> _showUpstreamAcknowledgementsDialog() async {
    final colors = YohakuColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          '上游项目致谢',
          style: YohakuTypography.body(colors.primaryText, size: 17),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Yohaku 是一款离线优先的极简个人阅读器，其底层阅读排版与本地电子书解析引擎衍生自以下开源项目：',
                style: YohakuTypography.body(colors.primaryText, size: 14),
              ),
              const SizedBox(height: YohakuSpacing.md),
              _creditBlock(
                colors: colors,
                repo: 'mikufoxxx/Wenku8_Flutter',
                detail: 'Flutter 阅读器核心引擎、EPUB/TXT 本地解析、横排与竖排排版基础架构。',
              ),
              const SizedBox(height: YohakuSpacing.sm),
              _creditBlock(
                colors: colors,
                repo: 'MewX/light-novel-library_Wenku8_Android',
                detail: '原始轻小说文库 Android 开源项目与早期设计灵感。',
              ),
              const SizedBox(height: YohakuSpacing.md),
              _hairline(colors),
              const SizedBox(height: YohakuSpacing.md),
              Text(
                '许可协议',
                style: YohakuTypography.caption(colors.secondaryText),
              ),
              const SizedBox(height: YohakuSpacing.xs),
              Text(
                '本应用源码依据 GNU General Public License v3.0 or later (GPL-3.0-or-later) 开源发布，完整保留上游版权与许可声明。\n'
                '内置字体 Kalam、Monaspace Xenon 与霞鹜文楷屏幕版（LXGW WenKai Screen）均采用 SIL Open Font License 1.1 (OFL-1.1) 许可。',
                style: YohakuTypography.caption(colors.secondaryText),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    return Material(
      color: colors.background,
      child: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: _stateListenable,
          builder: (context, _) {
            final state = widget.libraryState;
            final prefs = state.readerPreferences;
            final fontSize = state.fontSize.clamp(12.0, 27.0);
            final lineHeight = state.lineHeight.clamp(1.3, 2.2);
            final paragraphGap = prefs.paragraphGap.clamp(0.0, 28.0);
            final margin = prefs.bindingMargin.clamp(12.0, 40.0);
            final copyOriginalsOnImport = !state.organization.linkLocalBooks;

            return ListView(
              padding: const EdgeInsets.fromLTRB(
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.lg,
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.xxl * 2,
              ),
              children: <Widget>[
                // Top bar
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Settings',
                        style: YohakuTypography.pageTitleEn(colors.primaryText),
                      ),
                    ),
                    if (_busy)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: colors.accent,
                            ),
                          ),
                          if (_busyMessage != null) ...[
                            const SizedBox(width: YohakuSpacing.sm),
                            Text(
                              _busyMessage!,
                              style: YohakuTypography.caption(colors.accent),
                            ),
                          ],
                        ],
                      ),
                  ],
                ),

                // -------------------------------------------------------------
                // Profile (Local-only identity for exported reading cards)
                // -------------------------------------------------------------
                const SizedBox(height: YohakuSpacing.xl),
                _sectionHeader(colors, 'Profile'),
                InkWell(
                  onTap: _busy
                      ? null
                      : () => showYohakuProfileEditorSheet(
                          context: context,
                          profileStore: _effectiveProfileStore,
                        ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: YohakuSpacing.md,
                    ),
                    child: Row(
                      children: <Widget>[
                        YohakuUserAvatar(
                          profile: _effectiveProfileStore.profile,
                          colors: colors,
                          size: 44,
                        ),
                        const SizedBox(width: YohakuSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                _effectiveProfileStore.profile.effectiveName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: YohakuTypography.body(
                                  colors.primaryText,
                                  size: 15.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _effectiveProfileStore.profile.bio.isNotEmpty
                                    ? _effectiveProfileStore.profile.bio
                                    : '点击自定义本地头像与昵称（用于月度/年度统计卡片）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: YohakuTypography.caption(
                                  colors.secondaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: YohakuSpacing.sm),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: colors.mutedText,
                        ),
                      ],
                    ),
                  ),
                ),

                // -------------------------------------------------------------
                // Appearance
                // -------------------------------------------------------------
                const SizedBox(height: YohakuSpacing.sectionGap),
                _sectionHeader(colors, 'Appearance'),
                _themeOptionRow(
                  colors: colors,
                  label: '跟随系统',
                  selected: state.theme == ThemeMode.system,
                  onTap: () => state.setTheme(ThemeMode.system),
                ),
                _hairline(colors),
                _themeOptionRow(
                  colors: colors,
                  label: '浅色（暖白纸张）',
                  selected: state.theme == ThemeMode.light,
                  onTap: () => state.setTheme(ThemeMode.light),
                ),
                _hairline(colors),
                _themeOptionRow(
                  colors: colors,
                  label: '深色（柔和墨黑）',
                  selected: state.theme == ThemeMode.dark,
                  onTap: () => state.setTheme(ThemeMode.dark),
                ),

                // -------------------------------------------------------------
                // Reading
                // -------------------------------------------------------------
                const SizedBox(height: YohakuSpacing.sectionGap),
                _sectionHeader(colors, 'Reading'),
                _navigationRow(
                  colors: colors,
                  title: '默认字体',
                  trailingText: state.fonts.label(state.readerFontId),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          FontSettingsPage(state: state, readerOnly: true),
                    ),
                  ),
                ),
                _hairline(colors),
                _sliderSettingRow(
                  colors: colors,
                  title: '字号',
                  valueLabel: '${fontSize.round()} sp',
                  value: fontSize,
                  min: 12,
                  max: 27,
                  step: 1,
                  onChanged: (v) =>
                      state.setTypography(fontSize: v, persist: false),
                  onChangeEnd: (v) =>
                      state.setTypography(fontSize: v, persist: true),
                ),
                _hairline(colors),
                _sliderSettingRow(
                  colors: colors,
                  title: '行距',
                  valueLabel: lineHeight.toStringAsFixed(2),
                  value: lineHeight,
                  min: 1.3,
                  max: 2.2,
                  step: 0.05,
                  onChanged: (v) =>
                      state.setTypography(lineHeight: v, persist: false),
                  onChangeEnd: (v) =>
                      state.setTypography(lineHeight: v, persist: true),
                ),
                _hairline(colors),
                _sliderSettingRow(
                  colors: colors,
                  title: '段落间距',
                  valueLabel: '${paragraphGap.round()} dp',
                  value: paragraphGap,
                  min: 0,
                  max: 28,
                  step: 2,
                  onChanged: (v) => state.setReaderPreferences(
                    prefs.copyWith(
                      paragraphGap: v,
                      paragraphGapOverride: v != 12,
                    ),
                    persist: false,
                  ),
                  onChangeEnd: (v) => state.setReaderPreferences(
                    prefs.copyWith(
                      paragraphGap: v,
                      paragraphGapOverride: v != 12,
                    ),
                    persist: true,
                  ),
                ),
                _hairline(colors),
                _sliderSettingRow(
                  colors: colors,
                  title: '左右页边距',
                  valueLabel: '${margin.round()} dp',
                  value: margin,
                  min: 12,
                  max: 40,
                  step: 2,
                  onChanged: (v) => state.setReaderPreferences(
                    prefs.copyWith(margin: v),
                    persist: false,
                  ),
                  onChangeEnd: (v) => state.setReaderPreferences(
                    prefs.copyWith(margin: v),
                    persist: true,
                  ),
                ),
                _hairline(colors),
                _readerModeRow(
                  colors: colors,
                  currentMode: prefs.mode,
                  onChanged: (mode) => state.setReaderPreferences(
                    prefs.copyWith(mode: mode),
                    persist: true,
                  ),
                ),
                _hairline(colors),
                _navigationRow(
                  colors: colors,
                  title: '自动计时空闲暂停',
                  trailingText: _formatIdleTimeout(
                    widget.sessionStore.idleTimeoutMinutes,
                  ),
                  trailingMonospace: true,
                  onTap: _showIdleTimeoutSheet,
                ),

                // -------------------------------------------------------------
                // Library
                // -------------------------------------------------------------
                const SizedBox(height: YohakuSpacing.sectionGap),
                _sectionHeader(colors, 'Library'),
                _navigationRow(
                  colors: colors,
                  title: '默认排序',
                  trailingText: widget.currentLibrarySortLabel,
                  onTap: widget.onSelectDefaultSort,
                ),
                _hairline(colors),
                _switchRow(
                  colors: colors,
                  title: '导入时复制原文件到应用目录',
                  subtitle: '保留受管原文件副本，确保随时可导出、分享与完整备份',
                  value: copyOriginalsOnImport,
                  onChanged: (copyOriginal) async {
                    try {
                      await state.organization.setLinkLocalBooks(!copyOriginal);
                    } catch (error) {
                      _showSnackBar('保存设置失败：$error');
                    }
                  },
                ),
                _hairline(colors),
                _actionRow(
                  colors: colors,
                  title: '清理封面内存缓存',
                  subtitle: '释放已解码的封面内存占用，不影响已导入书籍文件',
                  onTap: _clearCoverCache,
                ),

                // -------------------------------------------------------------
                // Data
                // -------------------------------------------------------------
                const SizedBox(height: YohakuSpacing.sectionGap),
                _sectionHeader(colors, 'Data'),
                _actionRow(
                  colors: colors,
                  title: '导出阅读记录 (JSON)',
                  subtitle: '导出书目、阅读会话、进度与书签，体积轻巧便于跨设备迁移',
                  onTap: _busy ? null : _exportReadingRecords,
                ),
                _hairline(colors),
                _actionRow(
                  colors: colors,
                  title: '导入 / 合并阅读记录',
                  subtitle: '导入前显示差异预览，支持按策略幂等合并且不重复累加时长',
                  onTap: _busy
                      ? null
                      : () => _importBackupFlow(restoreOriginalFiles: false),
                ),
                _hairline(colors),
                _actionRow(
                  colors: colors,
                  title: '完整备份 (ZIP，含原文件)',
                  subtitle: '打包全部阅读记录、封面与受管电子书原文件',
                  onTap: _busy ? null : _exportFullBackupZip,
                ),
                _hairline(colors),
                _actionRow(
                  colors: colors,
                  title: '恢复完整备份 (ZIP / JSON)',
                  subtitle: '自动校验 SHA-256 去重恢复原文件并合并阅读记录',
                  onTap: _busy
                      ? null
                      : () => _importBackupFlow(restoreOriginalFiles: true),
                ),
                _hairline(colors),
                _actionRow(
                  colors: colors,
                  title: '分享阅读记录 (JSON)',
                  subtitle: '通过系统分享面板直接发送 JSON 文件（如微信、文件传输助手等）',
                  onTap: _busy ? null : _shareReadingRecordsJson,
                ),

                // -------------------------------------------------------------
                // About
                // -------------------------------------------------------------
                const SizedBox(height: YohakuSpacing.sectionGap),
                _sectionHeader(colors, 'About'),
                _infoRow(
                  colors: colors,
                  title: '应用版本',
                  trailingText: 'Yohaku $_appVersion',
                ),
                _hairline(colors),
                _navigationRow(
                  colors: colors,
                  title: '开源许可证',
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Yohaku',
                    applicationVersion: _appVersion,
                    applicationLegalese:
                        'Copyright © 2026 Eurekaimer · GNU GPL-3.0-or-later',
                  ),
                ),
                _hairline(colors),
                _navigationRow(
                  colors: colors,
                  title: '上游项目致谢',
                  onTap: _showUpstreamAcknowledgementsDialog,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Minimalist Stationery Building Blocks
  // ---------------------------------------------------------------------------

  Widget _sectionHeader(YohakuColors colors, String title) => Padding(
    padding: const EdgeInsets.only(bottom: YohakuSpacing.sm),
    child: Text(
      title,
      style: YohakuTypography.sectionLabel(colors.secondaryText),
    ),
  );

  Widget _hairline(YohakuColors colors) => Divider(
    color: colors.divider,
    thickness: YohakuSpacing.hairline,
    height: YohakuSpacing.hairline,
  );

  Widget _themeOptionRow({
    required YohakuColors colors,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style:
                    YohakuTypography.body(
                      selected ? colors.accent : colors.primaryText,
                      size: 15,
                    ).copyWith(
                      fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                    ),
              ),
            ),
            if (selected) Icon(Icons.check, size: 18, color: colors.accent),
          ],
        ),
      ),
    );
  }

  Widget _navigationRow({
    required YohakuColors colors,
    required String title,
    String? trailingText,
    bool trailingMonospace = false,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                style: YohakuTypography.body(colors.primaryText, size: 15),
              ),
            ),
            if (trailingText != null) ...[
              const SizedBox(width: YohakuSpacing.md),
              Flexible(
                child: Text(
                  trailingText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: trailingMonospace
                      ? YohakuTypography.monoSmall(
                          colors.secondaryText,
                          size: 13,
                        )
                      : YohakuTypography.caption(
                          colors.secondaryText,
                        ).copyWith(fontSize: 13.5),
                ),
              ),
            ],
            const SizedBox(width: YohakuSpacing.xs),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: onTap == null ? colors.divider : colors.mutedText,
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow({
    required YohakuColors colors,
    required String title,
    required String trailingText,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title,
              style: YohakuTypography.body(colors.primaryText, size: 15),
            ),
          ),
          Text(
            trailingText,
            style: YohakuTypography.monoSmall(colors.secondaryText, size: 13),
          ),
        ],
      ),
    );
  }

  Widget _actionRow({
    required YohakuColors colors,
    required String title,
    String? subtitle,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: YohakuTypography.body(
                      enabled ? colors.primaryText : colors.mutedText,
                      size: 15,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: YohakuTypography.caption(colors.secondaryText),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: YohakuSpacing.sm),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: enabled ? colors.mutedText : colors.divider,
            ),
          ],
        ),
      ),
    );
  }

  Widget _switchRow({
    required YohakuColors colors,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: YohakuTypography.body(colors.primaryText, size: 15),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
              ],
            ),
          ),
          const SizedBox(width: YohakuSpacing.md),
          Switch.adaptive(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _sliderSettingRow({
    required YohakuColors colors,
    required String title,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required double step,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    final divisions = ((max - min) / step).round();
    final canDecrease = value > min + step * 0.1;
    final canIncrease = value < max - step * 0.1;

    double snap(double raw) {
      final steps = ((raw - min) / step).round();
      return (min + steps * step).clamp(min, max).toDouble();
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: YohakuTypography.body(colors.primaryText, size: 15),
                ),
              ),
              Text(
                valueLabel,
                style: YohakuTypography.monoSmall(colors.accent, size: 13),
              ),
            ],
          ),
          const SizedBox(height: YohakuSpacing.xs),
          Row(
            children: <Widget>[
              _stepperButton(
                colors: colors,
                icon: Icons.remove,
                semanticLabel: '减小$title',
                onTap: canDecrease
                    ? () {
                        final next = snap(value - step);
                        onChanged(next);
                        onChangeEnd(next);
                      }
                    : null,
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 1.5,
                    activeTrackColor: colors.accent,
                    inactiveTrackColor: colors.divider,
                    thumbColor: colors.accent,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                    overlayColor: colors.accent.withValues(alpha: 0.12),
                    activeTickMarkColor: Colors.transparent,
                    inactiveTickMarkColor: Colors.transparent,
                  ),
                  child: Slider(
                    value: value.clamp(min, max).toDouble(),
                    min: min,
                    max: max,
                    divisions: divisions > 0 ? divisions : null,
                    onChanged: (v) => onChanged(snap(v)),
                    onChangeEnd: (v) => onChangeEnd(snap(v)),
                  ),
                ),
              ),
              _stepperButton(
                colors: colors,
                icon: Icons.add,
                semanticLabel: '增大$title',
                onTap: canIncrease
                    ? () {
                        final next = snap(value + step);
                        onChanged(next);
                        onChangeEnd(next);
                      }
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stepperButton({
    required YohakuColors colors,
    required IconData icon,
    required String semanticLabel,
    VoidCallback? onTap,
  }) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
            icon,
            size: 16,
            color: onTap == null ? colors.divider : colors.secondaryText,
          ),
        ),
      ),
    );
  }

  Widget _readerModeRow({
    required YohakuColors colors,
    required ReaderMode currentMode,
    required ValueChanged<ReaderMode> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '阅读翻页方式',
            style: YohakuTypography.body(colors.primaryText, size: 15),
          ),
          const SizedBox(height: YohakuSpacing.sm),
          Row(
            children: <Widget>[
              for (var i = 0; i < ReaderMode.values.length; i++) ...[
                if (i > 0)
                  Container(
                    width: YohakuSpacing.hairline,
                    height: 14,
                    margin: const EdgeInsets.symmetric(
                      horizontal: YohakuSpacing.md,
                    ),
                    color: colors.divider,
                  ),
                _inlineModeChoice(
                  colors: colors,
                  label: ReaderMode.values[i].label,
                  selected: currentMode == ReaderMode.values[i],
                  onTap: () => onChanged(ReaderMode.values[i]),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _inlineModeChoice({
    required YohakuColors colors,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? colors.accent : Colors.transparent,
              width: 1.5,
            ),
          ),
        ),
        child: Text(
          label,
          style: YohakuTypography.body(
            selected ? colors.accent : colors.secondaryText,
            size: 14,
          ).copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
        ),
      ),
    );
  }

  Widget _sheetChoiceRow({
    required YohakuColors colors,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style:
                    YohakuTypography.body(
                      selected ? colors.accent : colors.primaryText,
                      size: 15,
                    ).copyWith(
                      fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                    ),
              ),
            ),
            if (selected) Icon(Icons.check, size: 18, color: colors.accent),
          ],
        ),
      ),
    );
  }

  Widget _previewMetricRow(
    YohakuColors colors, {
    required String label,
    required String value,
    String? detail,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: YohakuTypography.body(colors.primaryText, size: 14),
            ),
          ),
          if (detail != null) ...[
            Text(detail, style: YohakuTypography.caption(colors.mutedText)),
            const SizedBox(width: YohakuSpacing.sm),
          ],
          Text(
            value,
            style: YohakuTypography.monoSmall(colors.accent, size: 13.5),
          ),
        ],
      ),
    );
  }

  Widget _policyOption({
    required YohakuColors colors,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 18,
                color: selected ? colors.accent : colors.mutedText,
              ),
            ),
            const SizedBox(width: YohakuSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style:
                        YohakuTypography.body(
                          selected ? colors.accent : colors.primaryText,
                          size: 14,
                        ).copyWith(
                          fontWeight: selected
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: YohakuTypography.caption(colors.secondaryText),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dialogCheckRow({
    required YohakuColors colors,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                value ? Icons.check_box : Icons.check_box_outline_blank,
                size: 18,
                color: value ? colors.accent : colors.mutedText,
              ),
            ),
            const SizedBox(width: YohakuSpacing.sm),
            Expanded(
              child: Text(
                label,
                style: YohakuTypography.caption(colors.primaryText),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _creditBlock({
    required YohakuColors colors,
    required String repo,
    required String detail,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          repo,
          style: YohakuTypography.monoSmall(colors.accent, size: 12.5),
        ),
        const SizedBox(height: 2),
        Text(detail, style: YohakuTypography.caption(colors.secondaryText)),
      ],
    );
  }

  String _formatIdleTimeout(int minutes) => minutes <= 0 ? '关闭' : '$minutes 分钟';
}

class _ExportBundle {
  const _ExportBundle({
    required this.books,
    required this.sessions,
    required this.bookMetas,
    required this.bookmarks,
    required this.settings,
    required this.bookFiles,
    required this.coverFiles,
  });

  final List<YohakuExportBook> books;
  final List<ReadingSession> sessions;
  final List<BookReadingMeta> bookMetas;
  final List<YohakuExportBookmark> bookmarks;
  final YohakuExportSettings settings;
  final Map<String, File> bookFiles;
  final Map<String, File> coverFiles;
}

class _ImportConfirmation {
  const _ImportConfirmation({
    required this.policy,
    required this.restoreFiles,
    required this.importSettings,
  });

  final YohakuConflictPolicy policy;
  final bool restoreFiles;
  final bool importSettings;
}
