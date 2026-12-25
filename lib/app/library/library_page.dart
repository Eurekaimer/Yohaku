import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../engine/book_documents.dart';
import '../../engine/catalog.dart';
import '../storage/book_file_actions.dart';
import '../storage/local_novel_repository.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../../engine/library_state.dart';
import '../statistics/reading_session.dart';
import '../statistics/reading_session_store.dart';
import 'book_detail_page.dart';
import 'cover_grid.dart';

/// Status filter tabs for [YohakuLibraryPage].
enum YohakuLibraryFilter { all, unread, reading, completed }

/// Minimalist, offline-first Library page for Yohaku.
class YohakuLibraryPage extends StatefulWidget {
  const YohakuLibraryPage({
    super.key,
    required this.repository,
    required this.libraryState,
    required this.sessionStore,
    required this.onOpenReader,
  });

  final LocalNovelRepository repository;
  final LibraryState libraryState;
  final ReadingSessionStore sessionStore;
  final void Function(Novel novel) onOpenReader;

  @override
  State<YohakuLibraryPage> createState() => _YohakuLibraryPageState();
}

class _YohakuLibraryPageState extends State<YohakuLibraryPage> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final Map<int, String> _originalFileNames = <int, String>{};

  YohakuLibrarySort get _sort => widget.libraryState.librarySort;
  YohakuLibraryFilter _filter = YohakuLibraryFilter.all;
  bool _searchOpen = false;
  String _searchQuery = '';
  bool _importing = false;
  int _importIndex = 0;
  int _importTotal = 0;
  bool _indexingFileNames = false;

  @override
  void initState() {
    super.initState();
    _attachListeners(widget);
    unawaited(_refreshOriginalFileNames());
  }

  @override
  void didUpdateWidget(covariant YohakuLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository.local != widget.repository.local ||
        oldWidget.libraryState != widget.libraryState ||
        oldWidget.sessionStore != widget.sessionStore) {
      _detachListeners(oldWidget);
      _attachListeners(widget);
      _originalFileNames.clear();
      unawaited(_refreshOriginalFileNames());
    }
  }

  @override
  void dispose() {
    _detachListeners(widget);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _attachListeners(YohakuLibraryPage target) {
    target.repository.local.addListener(_onLocalBooksChanged);
    target.libraryState.addListener(_onStateChanged);
    target.libraryState.historyChanges.addListener(_onStateChanged);
    target.libraryState.bookmarkChanges.addListener(_onStateChanged);
    target.sessionStore.addListener(_onStateChanged);
  }

  void _detachListeners(YohakuLibraryPage target) {
    target.repository.local.removeListener(_onLocalBooksChanged);
    target.libraryState.removeListener(_onStateChanged);
    target.libraryState.historyChanges.removeListener(_onStateChanged);
    target.libraryState.bookmarkChanges.removeListener(_onStateChanged);
    target.sessionStore.removeListener(_onStateChanged);
  }

  void _onLocalBooksChanged() {
    unawaited(_refreshOriginalFileNames());
    if (mounted) setState(() {});
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshOriginalFileNames() async {
    if (_indexingFileNames) return;
    _indexingFileNames = true;
    try {
      final root = widget.repository.local.directory.path;
      final books = widget.repository.books;
      final activeIds = {for (final book in books) book.id};
      _originalFileNames.removeWhere((id, _) => !activeIds.contains(id));

      var changed = false;
      for (final book in books) {
        if (_originalFileNames.containsKey(book.id)) continue;
        final file = File('$root/${book.id}/book.json');
        try {
          if (!await file.exists()) continue;
          final stat = await file.stat();
          if (stat.size <= 0 || stat.size > 4 * 1024 * 1024) continue;
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is Map && decoded['source'] is Map) {
            final rawName = (decoded['source'] as Map)['name'];
            if (rawName is String && rawName.trim().isNotEmpty) {
              _originalFileNames[book.id] = rawName
                  .replaceAll('\\', '/')
                  .split('/')
                  .last
                  .trim();
              changed = true;
            }
          }
        } catch (_) {
          // Ignore unreadable metadata entries; search still matches title/author.
        }
      }
      if (changed && mounted && _searchQuery.isNotEmpty) {
        setState(() {});
      }
    } finally {
      _indexingFileNames = false;
    }
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchController.clear();
        _searchQuery = '';
      }
    });
    if (_searchOpen) {
      unawaited(_refreshOriginalFileNames());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchOpen) _searchFocusNode.requestFocus();
      });
    } else {
      _searchFocusNode.unfocus();
    }
  }

  Future<void> _setView(YohakuLibraryView next) async {
    try {
      await widget.libraryState.setLibraryView(next);
    } catch (_) {
      _showSnackBar('书库视图保存失败，请重试');
    }
  }

  Future<void> _setSort(YohakuLibrarySort next) async {
    try {
      await widget.libraryState.setLibrarySort(next);
    } catch (_) {
      _showSnackBar('书库排序保存失败，请重试');
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _importLocalBooks() async {
    if (_importing) return;
    final documents = BookDocuments();
    List<BookDocumentSelection> picked;
    try {
      picked = await documents.pickCopiesForImport();
    } on PlatformException catch (error) {
      _showSnackBar(error.message ?? '无法打开本地文件选择器');
      return;
    } on MissingPluginException {
      _showSnackBar('当前平台不支持本地文件选择器');
      return;
    }
    if (picked.isEmpty) return;

    if (mounted) {
      setState(() {
        _importing = true;
        _importTotal = picked.length;
        _importIndex = 1;
      });
    }
    final toRelease = <BookDocumentSelection>[...picked];
    var importedCount = 0;
    final duplicates = <({String fileName, Novel existing})>[];
    final failures = <String>[];

    try {
      for (final (index, rawSelection) in picked.indexed) {
        if (mounted && index > 0) setState(() => _importIndex = index + 1);
        BookDocumentSelection staged;
        try {
          staged = await documents.stageForImport(rawSelection);
        } on PlatformException catch (error) {
          failures.add('${rawSelection.name}：${error.message ?? '读取失败'}');
          continue;
        }
        toRelease.add(staged);
        if (staged.error != null || staged.path == null) {
          failures.add('${staged.name}：${staged.error ?? '文件无法读取'}');
          continue;
        }

        final prepared = await documents.prepareBook(staged);
        toRelease.addAll(prepared);

        for (final item in prepared) {
          if (item.error != null || item.path == null) {
            failures.add('${item.name}：${item.error ?? '文件格式不受支持'}');
            continue;
          }
          try {
            final digest = await BookFileActions.computeFileSha256(item.path!);
            final existing = await BookFileActions.findDuplicateBySha256(
              widget.repository.local,
              digest,
            );
            if (existing != null) {
              duplicates.add((fileName: item.name, existing: existing));
              continue;
            }

            String? decodedPath;
            if (item.name.toLowerCase().endsWith('.txt')) {
              try {
                decodedPath = await documents.decodeTextFile(item.path!);
                toRelease.add(
                  BookDocumentSelection(name: item.name, path: decodedPath),
                );
              } on MissingPluginException {
                decodedPath = null;
              } on PlatformException catch (error) {
                failures.add('${item.name}：${error.message ?? '文本编码解析失败'}');
                continue;
              }
            }

            await widget.repository.local.importFile(
              item.name,
              item.path!,
              decodedPath: decodedPath,
            );
            importedCount++;
          } on FormatException catch (error) {
            failures.add('${item.name}：${error.message}');
          } catch (_) {
            failures.add('${item.name}：导入失败');
          }
        }
      }
    } finally {
      try {
        await documents.releaseBooks(toRelease);
      } catch (_) {
        // Temporary staging cleanup failure must not disrupt completed imports.
      }
      if (mounted) {
        setState(() => _importing = false);
      }
    }

    if (!mounted) return;
    unawaited(_refreshOriginalFileNames());

    if (duplicates.isNotEmpty || failures.isNotEmpty) {
      await _showImportReportDialog(
        importedCount: importedCount,
        duplicates: duplicates,
        failures: failures,
      );
    } else if (importedCount > 0) {
      _showSnackBar('已导入 $importedCount 本书籍');
    }
  }

  Future<void> _showImportReportDialog({
    required int importedCount,
    required List<({String fileName, Novel existing})> duplicates,
    required List<String> failures,
  }) async {
    final colors = YohakuColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          duplicates.isNotEmpty && failures.isEmpty ? '发现重复书籍' : '导入结果',
          style: YohakuTypography.bookTitle(colors.primaryText),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '已导入 $importedCount 本 · 重复 ${duplicates.length} 本 · 失败 ${failures.length} 个',
                style: YohakuTypography.body(colors.primaryText, size: 14),
              ),
              const SizedBox(height: YohakuSpacing.md),
              if (duplicates.isNotEmpty) ...[
                Text(
                  '以下文件内容与书库中已有书籍完全相同，已跳过导入以保留原有阅读进度：',
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
                const SizedBox(height: YohakuSpacing.sm),
                for (final dup in duplicates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '· ${dup.fileName}（已存在：《${dup.existing.title}》）',
                      style: YohakuTypography.caption(colors.primaryText),
                    ),
                  ),
              ],
              if (failures.isNotEmpty) ...[
                if (duplicates.isNotEmpty)
                  const SizedBox(height: YohakuSpacing.md),
                Text(
                  '以下文件未能导入：',
                  style: YohakuTypography.caption(colors.danger),
                ),
                const SizedBox(height: YohakuSpacing.sm),
                for (final msg in failures)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '· $msg',
                      style: YohakuTypography.caption(colors.secondaryText),
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  List<Novel> _visibleBooks() {
    final allBooks = widget.repository.books;
    final query = _searchQuery.trim().toLowerCase();
    final tokens = query.isEmpty
        ? const <String>[]
        : query.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

    final filtered = <Novel>[];
    for (final novel in allBooks) {
      final status = yohakuBookStatus(
        novel,
        widget.libraryState,
        widget.sessionStore,
      );
      final matchesFilter = switch (_filter) {
        YohakuLibraryFilter.all => true,
        YohakuLibraryFilter.unread => status == BookReadingStatus.unread,
        YohakuLibraryFilter.reading => status == BookReadingStatus.reading,
        YohakuLibraryFilter.completed => status == BookReadingStatus.completed,
      };
      if (!matchesFilter) continue;

      if (tokens.isNotEmpty) {
        final title = novel.title.toLowerCase();
        final author = novel.author.toLowerCase();
        final fileName = (_originalFileNames[novel.id] ?? '').toLowerCase();
        final matchedAll = tokens.every(
          (token) =>
              title.contains(token) ||
              author.contains(token) ||
              fileName.contains(token),
        );
        if (!matchedAll) continue;
      }
      filtered.add(novel);
    }

    int compareTitle(Novel a, Novel b) {
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
    }

    switch (_sort) {
      case YohakuLibrarySort.recentRead:
        filtered.sort((a, b) {
          final byRead =
              yohakuBookLastReadAt(
                b,
                widget.libraryState,
                widget.sessionStore,
              ).compareTo(
                yohakuBookLastReadAt(
                  a,
                  widget.libraryState,
                  widget.sessionStore,
                ),
              );
          if (byRead != 0) return byRead;
          final byImport = widget.repository.local
              .importedAt(b.id)
              .compareTo(widget.repository.local.importedAt(a.id));
          return byImport != 0 ? byImport : compareTitle(a, b);
        });
      case YohakuLibrarySort.recentImported:
        filtered.sort((a, b) {
          final byImport = widget.repository.local
              .importedAt(b.id)
              .compareTo(widget.repository.local.importedAt(a.id));
          return byImport != 0 ? byImport : compareTitle(a, b);
        });
      case YohakuLibrarySort.title:
        filtered.sort(compareTitle);
      case YohakuLibrarySort.author:
        filtered.sort((a, b) {
          final byAuthor = a.author.toLowerCase().compareTo(
            b.author.toLowerCase(),
          );
          return byAuthor != 0 ? byAuthor : compareTitle(a, b);
        });
      case YohakuLibrarySort.progress:
        filtered.sort((a, b) {
          final byProgress =
              yohakuBookProgress(
                b,
                widget.libraryState,
                widget.sessionStore,
              ).compareTo(
                yohakuBookProgress(a, widget.libraryState, widget.sessionStore),
              );
          if (byProgress != 0) return byProgress;
          final byRead =
              yohakuBookLastReadAt(
                b,
                widget.libraryState,
                widget.sessionStore,
              ).compareTo(
                yohakuBookLastReadAt(
                  a,
                  widget.libraryState,
                  widget.sessionStore,
                ),
              );
          return byRead != 0 ? byRead : compareTitle(a, b);
        });
    }
    return filtered;
  }

  String _chapterLabelFor(Novel novel, BookReadingMeta meta) {
    final volumePrefix = meta.volume != null ? '第${meta.volume}卷 · ' : '';
    if (novel.chapters.isEmpty) {
      if (novel.chapterCount > 0) {
        return '$volumePrefix共 ${novel.chapterCount} 章';
      }
      return '$volumePrefix未开始';
    }
    if (widget.libraryState.hasRead(novel.id)) {
      final index = widget.libraryState
          .chapterForNovel(novel)
          .clamp(0, novel.chapters.length - 1);
      final position = widget.libraryState.positionFor(novel.id);
      final chapterTitle = novel.readingTitleFor(
        index,
        paragraph: position?.paragraphIndex ?? 0,
        offset: position?.textOffset ?? 0,
      );
      if (volumePrefix.isNotEmpty) {
        return '$volumePrefix$chapterTitle';
      }
      final chapterVolume = novel.chapters[index].volumeTitle.trim();
      if (chapterVolume.isNotEmpty && chapterVolume != chapterTitle) {
        return '$chapterVolume · $chapterTitle';
      }
      return chapterTitle;
    }
    return '$volumePrefix未开始 · 共 ${novel.chapters.length} 章';
  }

  String? _relativeTimeLabel(int epochMs) {
    if (epochMs <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.isNegative) {
      return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    }
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays == 1) return '昨天';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    if (dt.year == now.year) {
      return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    }
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  String _sortLabel(YohakuLibrarySort sort) => switch (sort) {
    YohakuLibrarySort.recentRead => '最近阅读',
    YohakuLibrarySort.recentImported => '最近导入',
    YohakuLibrarySort.title => '书名',
    YohakuLibrarySort.author => '作者',
    YohakuLibrarySort.progress => '阅读进度',
  };

  String _filterLabel(YohakuLibraryFilter filter) => switch (filter) {
    YohakuLibraryFilter.all => '全部',
    YohakuLibraryFilter.unread => '未读',
    YohakuLibraryFilter.reading => '阅读中',
    YohakuLibraryFilter.completed => '已读完',
  };

  void _openDetail(Novel novel) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => YohakuBookDetailPage(
          novel: novel,
          repository: widget.repository,
          libraryState: widget.libraryState,
          sessionStore: widget.sessionStore,
          onOpenReader: widget.onOpenReader,
        ),
      ),
    );
  }

  Future<void> _showBookActions(Novel novel) async {
    final colors = YohakuColors.of(context);
    final action = await showModalBottomSheet<_LibraryBookAction>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  YohakuSpacing.pageHorizontal,
                  YohakuSpacing.lg,
                  YohakuSpacing.pageHorizontal,
                  YohakuSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YohakuTypography.bookTitle(colors.primaryText),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      novel.author.isEmpty ? '本地书籍' : novel.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YohakuTypography.caption(colors.secondaryText),
                    ),
                  ],
                ),
              ),
              Divider(
                height: YohakuSpacing.hairline,
                thickness: YohakuSpacing.hairline,
                color: colors.divider,
              ),
              _SheetActionItem(
                icon: Icons.info_outline,
                label: '查看详情',
                colors: colors,
                onTap: () =>
                    Navigator.of(sheetContext).pop(_LibraryBookAction.detail),
              ),
              _SheetActionItem(
                icon: Icons.edit_outlined,
                label: '编辑元数据',
                colors: colors,
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop(_LibraryBookAction.editMetadata),
              ),
              _SheetActionItem(
                icon: Icons.bookmark_border,
                label: '修改阅读状态',
                colors: colors,
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop(_LibraryBookAction.changeStatus),
              ),
              _SheetActionItem(
                icon: Icons.download_outlined,
                label: '导出原文件',
                colors: colors,
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop(_LibraryBookAction.exportOriginal),
              ),
              _SheetActionItem(
                icon: Icons.ios_share_outlined,
                label: '分享原文件',
                colors: colors,
                onTap: () => Navigator.of(
                  sheetContext,
                ).pop(_LibraryBookAction.shareOriginal),
              ),
              Divider(
                height: YohakuSpacing.hairline,
                thickness: YohakuSpacing.hairline,
                color: colors.divider,
              ),
              _SheetActionItem(
                icon: Icons.delete_outline,
                label: '从书库移除',
                colors: colors,
                destructive: true,
                onTap: () =>
                    Navigator.of(sheetContext).pop(_LibraryBookAction.remove),
              ),
              const SizedBox(height: YohakuSpacing.sm),
            ],
          ),
        );
      },
    );

    if (action == null || !mounted) return;
    switch (action) {
      case _LibraryBookAction.detail:
        _openDetail(novel);
      case _LibraryBookAction.editMetadata:
        final saved = await showYohakuEditBookMetadataDialog(
          context: context,
          novel: novel,
          repository: widget.repository,
          sessionStore: widget.sessionStore,
        );
        if (saved) _showSnackBar('已更新书籍元数据');
      case _LibraryBookAction.changeStatus:
        await _showChangeStatusSheet(novel);
      case _LibraryBookAction.exportOriginal:
        final result = await BookFileActions.exportOriginalFile(
          widget.repository.local,
          novel.id,
        );
        _showSnackBar(result.message);
      case _LibraryBookAction.shareOriginal:
        final result = await BookFileActions.shareOriginalFile(
          widget.repository.local,
          novel.id,
        );
        _showSnackBar(result.message);
      case _LibraryBookAction.remove:
        await _showRemoveBookDialog(novel);
    }
  }

  Future<void> _showChangeStatusSheet(Novel novel) async {
    final colors = YohakuColors.of(context);
    final current = yohakuBookStatus(
      novel,
      widget.libraryState,
      widget.sessionStore,
    );
    final picked = await showModalBottomSheet<BookReadingStatus>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.lg,
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.md,
              ),
              child: Text(
                '修改阅读状态',
                style: YohakuTypography.bookTitle(colors.primaryText),
              ),
            ),
            Divider(
              height: YohakuSpacing.hairline,
              thickness: YohakuSpacing.hairline,
              color: colors.divider,
            ),
            for (final status in BookReadingStatus.values)
              InkWell(
                onTap: () => Navigator.of(sheetContext).pop(status),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: YohakuSpacing.pageHorizontal,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          yohakuBookStatusLabel(status),
                          style: YohakuTypography.body(
                            current == status
                                ? colors.accent
                                : colors.primaryText,
                            size: 15,
                          ),
                        ),
                      ),
                      if (current == status)
                        Icon(Icons.check, size: 18, color: colors.accent),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: YohakuSpacing.sm),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final bookIdKey = '${novel.id}';
    final meta = widget.sessionStore.metaFor(bookIdKey);
    final today = formatCivilDate(DateTime.now());
    await widget.sessionStore.updateBookMeta(
      meta.copyWith(
        statusOverride: picked,
        startedDate:
            (picked == BookReadingStatus.reading ||
                    picked == BookReadingStatus.completed) &&
                (meta.startedDate == null || meta.startedDate!.isEmpty)
            ? today
            : meta.startedDate,
        completedDate:
            picked == BookReadingStatus.completed &&
                (meta.completedDate == null || meta.completedDate!.isEmpty)
            ? today
            : meta.completedDate,
        updatedAt: DateTime.now(),
      ),
    );
    _showSnackBar('已将《${novel.title}》设为${yohakuBookStatusLabel(picked)}');
  }

  Future<void> _showRemoveBookDialog(Novel novel) async {
    var mode = _RemoveBookMode.fileOnlyKeepHistory;
    var confirmedFullDelete = false;
    var deleting = false;

    final outcome = await showDialog<_RemoveBookMode>(
      context: context,
      builder: (dialogContext) {
        final colors = YohakuColors.of(dialogContext);
        return StatefulBuilder(
          builder: (context, setModalState) {
            final canConfirm =
                !deleting &&
                (mode == _RemoveBookMode.fileOnlyKeepHistory ||
                    confirmedFullDelete);

            return AlertDialog(
              title: Text(
                '从书库移除',
                style: YohakuTypography.bookTitle(colors.primaryText),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '选择移除《${novel.title}》的方式：',
                      style: YohakuTypography.caption(colors.secondaryText),
                    ),
                    const SizedBox(height: YohakuSpacing.md),
                    _RemovalOptionRow(
                      selected: mode == _RemoveBookMode.fileOnlyKeepHistory,
                      title: '仅移出书库并删除应用内保存的书籍文件（保留阅读记录与统计）',
                      subtitle: '推荐：保留热力图、阅读时长与历史统计数据',
                      destructive: false,
                      colors: colors,
                      onTap: deleting
                          ? null
                          : () => setModalState(() {
                              mode = _RemoveBookMode.fileOnlyKeepHistory;
                              confirmedFullDelete = false;
                            }),
                    ),
                    const SizedBox(height: YohakuSpacing.sm),
                    _RemovalOptionRow(
                      selected: mode == _RemoveBookMode.deleteFileAndHistory,
                      title: '彻底删除书籍文件与全部阅读记录（不可恢复）',
                      subtitle: '将一并清除本书的阅读会话、书签与统计记录',
                      destructive: true,
                      colors: colors,
                      onTap: deleting
                          ? null
                          : () => setModalState(() {
                              mode = _RemoveBookMode.deleteFileAndHistory;
                            }),
                    ),
                    if (mode == _RemoveBookMode.deleteFileAndHistory) ...[
                      const SizedBox(height: YohakuSpacing.md),
                      InkWell(
                        onTap: deleting
                            ? null
                            : () => setModalState(
                                () =>
                                    confirmedFullDelete = !confirmedFullDelete,
                              ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 22,
                              height: 22,
                              child: Checkbox(
                                value: confirmedFullDelete,
                                activeColor: colors.danger,
                                side: BorderSide(
                                  color: colors.danger,
                                  width: 1.2,
                                ),
                                onChanged: deleting
                                    ? null
                                    : (v) => setModalState(
                                        () => confirmedFullDelete = v == true,
                                      ),
                              ),
                            ),
                            const SizedBox(width: YohakuSpacing.sm),
                            Expanded(
                              child: Text(
                                '我已确认彻底删除全部阅读记录与统计，且了解此操作不可恢复',
                                style: YohakuTypography.caption(colors.danger),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: deleting
                      ? null
                      : () => Navigator.of(dialogContext).pop(null),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: mode == _RemoveBookMode.deleteFileAndHistory
                      ? FilledButton.styleFrom(backgroundColor: colors.danger)
                      : null,
                  onPressed: canConfirm
                      ? () {
                          setModalState(() => deleting = true);
                          Navigator.of(dialogContext).pop(mode);
                        }
                      : null,
                  child: Text(
                    mode == _RemoveBookMode.deleteFileAndHistory
                        ? '彻底删除'
                        : '移除书籍',
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (outcome == null || !mounted) return;
    try {
      await widget.repository.local.remove(novel.id);
      if (outcome == _RemoveBookMode.deleteFileAndHistory) {
        final bookIdKey = '${novel.id}';
        await widget.sessionStore.deleteSessionsForBook(bookIdKey);
        await widget.sessionStore.updateBookMeta(
          BookReadingMeta(
            bookId: bookIdKey,
            isPublicForBlog: false,
            updatedAt: DateTime.now(),
          ),
        );
        await widget.libraryState.hideReadingHistory(novel.id);
        final marks = widget.libraryState.bookmarksFor(novel.id);
        for (final mark in marks) {
          await widget.libraryState.removeBookmark(novel.id, mark.id);
        }
        _showSnackBar('已彻底删除《${novel.title}》及全部阅读记录');
      } else {
        _showSnackBar('已移出《${novel.title}》，阅读记录与统计已保留');
      }
    } on FormatException catch (error) {
      _showSnackBar(error.message);
    } catch (_) {
      _showSnackBar('移除失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    final allBooks = widget.repository.books;
    final visibleBooks = _visibleBooks();
    final view = widget.libraryState.libraryView;
    const views = {
      YohakuLibraryView.details: (Icons.view_agenda_outlined, '图文视图'),
      YohakuLibraryView.grid: (Icons.grid_view_outlined, '窗格视图'),
      YohakuLibraryView.list: (Icons.view_list_outlined, '列表视图'),
    };

    Widget buildBook(BuildContext context, int index) {
      final novel = visibleBooks[index];
      final progress = yohakuBookProgress(
        novel,
        widget.libraryState,
        widget.sessionStore,
      );
      void open() => widget.onOpenReader(novel);
      void menu() => _showBookActions(novel);
      if (view == YohakuLibraryView.grid) {
        return YohakuCoverTile(
          title: novel.title,
          coverUrl: novel.coverUrl,
          colors: colors,
          caption: '${(progress * 100).toStringAsFixed(1)}%',
          onTap: open,
          onMenu: menu,
        );
      }
      final detailed = view == YohakuLibraryView.details;
      return _LibraryBookRow(
        novel: novel,
        chapterLabel: detailed
            ? _chapterLabelFor(
                novel,
                widget.sessionStore.metaFor('${novel.id}'),
              )
            : null,
        progress: progress,
        relativeTime: detailed
            ? _relativeTimeLabel(
                yohakuBookLastReadAt(
                  novel,
                  widget.libraryState,
                  widget.sessionStore,
                ),
              )
            : null,
        colors: colors,
        onTap: open,
        onMenu: menu,
      );
    }

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top bar
            Padding(
              padding: const EdgeInsets.fromLTRB(
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.lg,
                YohakuSpacing.md,
                YohakuSpacing.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      'Library',
                      style: YohakuTypography.pageTitleEn(colors.primaryText),
                    ),
                  ),
                  PopupMenuButton<YohakuLibraryView>(
                    tooltip: '书库视图',
                    initialValue: view,
                    onSelected: _setView,
                    icon: Icon(
                      views[view]!.$1,
                      size: 21,
                      color: colors.primaryText,
                    ),
                    elevation: 0,
                    color: colors.surface,
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        YohakuSpacing.radiusSubtle,
                      ),
                      side: BorderSide(
                        color: colors.divider,
                        width: YohakuSpacing.hairline,
                      ),
                    ),
                    itemBuilder: (context) => [
                      for (final entry in views.entries)
                        PopupMenuItem(
                          value: entry.key,
                          child: Row(
                            children: [
                              Icon(
                                entry.value.$1,
                                size: 18,
                                color: colors.secondaryText,
                              ),
                              const SizedBox(width: YohakuSpacing.md),
                              Text(
                                entry.value.$2,
                                style: YohakuTypography.body(
                                  entry.key == view
                                      ? colors.accent
                                      : colors.primaryText,
                                  size: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  IconButton(
                    tooltip: _searchOpen ? '关闭搜索' : '搜索书库',
                    onPressed: _toggleSearch,
                    icon: Icon(
                      _searchOpen ? Icons.close : Icons.search,
                      size: 22,
                      color: _searchOpen ? colors.accent : colors.primaryText,
                    ),
                  ),
                  IconButton(
                    tooltip: '导入本地书籍',
                    onPressed: _importing ? null : _importLocalBooks,
                    icon: Icon(
                      Icons.add,
                      size: 24,
                      color: _importing ? colors.mutedText : colors.primaryText,
                    ),
                  ),
                ],
              ),
            ),

            if (_importing && _importTotal > 1)
              Semantics(
                liveRegion: true,
                child: Text(
                  '导入中 ($_importIndex/$_importTotal)…',
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
              ),
            if (_importing)
              LinearProgressIndicator(
                minHeight: 1.5,
                color: colors.accent,
                backgroundColor: colors.divider,
              ),

            // Inline underline search bar
            if (_searchOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  YohakuSpacing.pageHorizontal,
                  YohakuSpacing.xs,
                  YohakuSpacing.pageHorizontal,
                  YohakuSpacing.sm,
                ),
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  style: YohakuTypography.body(colors.primaryText, size: 15),
                  decoration: InputDecoration(
                    hintText: '搜索书名、作者或原文件名…',
                    prefixIcon: Icon(
                      Icons.search,
                      size: 18,
                      color: colors.mutedText,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 32,
                    ),
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空',
                            icon: Icon(
                              Icons.close,
                              size: 16,
                              color: colors.mutedText,
                            ),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),

            // Flat filter tabs + quiet sort selector
            Padding(
              padding: const EdgeInsets.fromLTRB(
                YohakuSpacing.pageHorizontal,
                YohakuSpacing.xs,
                YohakuSpacing.pageHorizontal,
                0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final filter in YohakuLibraryFilter.values)
                            Padding(
                              padding: const EdgeInsets.only(right: 18),
                              child: InkWell(
                                onTap: () => setState(() => _filter = filter),
                                child: Container(
                                  padding: const EdgeInsets.only(
                                    top: 6,
                                    bottom: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        color: _filter == filter
                                            ? colors.accent
                                            : Colors.transparent,
                                        width: 1.5,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    _filterLabel(filter),
                                    style:
                                        YohakuTypography.body(
                                          _filter == filter
                                              ? colors.primaryText
                                              : colors.mutedText,
                                          size: 13.5,
                                        ).copyWith(
                                          fontWeight: _filter == filter
                                              ? FontWeight.w500
                                              : FontWeight.w400,
                                        ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: YohakuSpacing.sm),
                  PopupMenuButton<YohakuLibrarySort>(
                    initialValue: _sort,
                    onSelected: _setSort,
                    elevation: 0,
                    surfaceTintColor: Colors.transparent,
                    color: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                      side: BorderSide(
                        color: colors.divider,
                        width: YohakuSpacing.hairline,
                      ),
                    ),
                    itemBuilder: (context) => [
                      for (final sort in YohakuLibrarySort.values)
                        PopupMenuItem<YohakuLibrarySort>(
                          value: sort,
                          height: 40,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _sortLabel(sort),
                                  style: YohakuTypography.body(
                                    sort == _sort
                                        ? colors.accent
                                        : colors.primaryText,
                                    size: 13.5,
                                  ),
                                ),
                              ),
                              if (sort == _sort)
                                Icon(
                                  Icons.check,
                                  size: 16,
                                  color: colors.accent,
                                ),
                            ],
                          ),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.only(
                        left: 6,
                        top: 6,
                        bottom: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _sortLabel(_sort),
                            style: YohakuTypography.caption(
                              colors.secondaryText,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.keyboard_arrow_down,
                            size: 16,
                            color: colors.mutedText,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Divider(
              height: YohakuSpacing.hairline,
              thickness: YohakuSpacing.hairline,
              color: colors.divider,
            ),

            // Content: Empty state or lazy book list
            Expanded(
              child: allBooks.isEmpty
                  ? _buildEmptyLibrary(colors)
                  : visibleBooks.isEmpty
                  ? _buildEmptyFilter(colors)
                  : view == YohakuLibraryView.grid
                  ? Padding(
                      padding: YohakuSpacing.pagePadding,
                      child: YohakuCoverGrid(
                        scrollable: true,
                        itemCount: visibleBooks.length,
                        itemBuilder: buildBook,
                      ),
                    )
                  : ListView.separated(
                      key: ValueKey(view),
                      padding: const EdgeInsets.only(bottom: YohakuSpacing.xxl),
                      itemCount: visibleBooks.length,
                      separatorBuilder: (_, _) => Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: YohakuSpacing.pageHorizontal,
                        ),
                        child: Divider(
                          height: YohakuSpacing.hairline,
                          thickness: YohakuSpacing.hairline,
                          color: colors.divider,
                        ),
                      ),
                      itemBuilder: buildBook,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyLibrary(YohakuColors colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: YohakuSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '书库里还没有书',
              style: YohakuTypography.bookTitle(colors.primaryText),
            ),
            const SizedBox(height: YohakuSpacing.sm),
            Text(
              '点击右上角 + 导入本地 EPUB 或 TXT 文件',
              textAlign: TextAlign.center,
              style: YohakuTypography.caption(colors.secondaryText),
            ),
            const SizedBox(height: YohakuSpacing.xl),
            OutlinedButton(
              onPressed: _importing ? null : _importLocalBooks,
              child: Text(
                _importing ? '正在导入…' : '导入本地书籍',
                style: YohakuTypography.body(colors.primaryText, size: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyFilter(YohakuColors colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: YohakuSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '没有符合条件的书籍',
              style: YohakuTypography.body(colors.secondaryText, size: 15),
            ),
            const SizedBox(height: YohakuSpacing.md),
            TextButton(
              onPressed: () {
                setState(() {
                  _filter = YohakuLibraryFilter.all;
                  _searchController.clear();
                  _searchQuery = '';
                });
              },
              child: const Text('重置筛选'),
            ),
          ],
        ),
      ),
    );
  }
}

enum _LibraryBookAction {
  detail,
  editMetadata,
  changeStatus,
  exportOriginal,
  shareOriginal,
  remove,
}

enum _RemoveBookMode { fileOnlyKeepHistory, deleteFileAndHistory }

class _LibraryBookRow extends StatelessWidget {
  const _LibraryBookRow({
    required this.novel,
    required this.chapterLabel,
    required this.progress,
    required this.relativeTime,
    required this.colors,
    required this.onTap,
    required this.onMenu,
  });

  final Novel novel;
  final String? chapterLabel;
  final double progress;
  final String? relativeTime;
  final YohakuColors colors;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final clamped = progress.clamp(0.0, 1.0);
    final progressText = '${(clamped * 100).toStringAsFixed(1)}%';
    if (chapterLabel == null) {
      return InkWell(
        onTap: onTap,
        onLongPress: onMenu,
        child: Padding(
          padding: const EdgeInsets.only(
            left: YohakuSpacing.pageHorizontal,
            right: YohakuSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  novel.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YohakuTypography.bookTitle(
                    colors.primaryText,
                  ).copyWith(fontSize: 15),
                ),
              ),
              const SizedBox(width: YohakuSpacing.sm),
              Expanded(
                flex: 2,
                child: Text(
                  novel.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YohakuTypography.caption(colors.secondaryText),
                ),
              ),
              const SizedBox(width: YohakuSpacing.sm),
              Text(
                progressText,
                style: YohakuTypography.monoSmall(
                  colors.secondaryText,
                  size: 11.5,
                ),
              ),
              IconButton(
                tooltip: '书籍操作',
                onPressed: onMenu,
                icon: Icon(Icons.more_horiz, size: 18, color: colors.mutedText),
              ),
            ],
          ),
        ),
      );
    }

    return InkWell(
      onTap: onTap,
      onLongPress: onMenu,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: YohakuSpacing.pageHorizontal,
          vertical: 14,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            YohakuBookCover(
              coverUrl: novel.coverUrl,
              title: novel.title,
              width: 48,
              height: 68,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          novel.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: YohakuTypography.bookTitle(colors.primaryText),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: onMenu,
                        borderRadius: BorderRadius.circular(
                          YohakuSpacing.radiusSubtle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.more_horiz,
                            size: 18,
                            color: colors.mutedText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    novel.author.isEmpty ? '本地书籍' : novel.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: YohakuTypography.bookAuthor(colors.secondaryText),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          chapterLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: YohakuTypography.caption(colors.mutedText),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        progressText,
                        style: YohakuTypography.monoSmall(
                          colors.secondaryText,
                          size: 11.5,
                        ),
                      ),
                      if (relativeTime != null) ...[
                        Text(
                          ' · ',
                          style: YohakuTypography.caption(colors.mutedText),
                        ),
                        Text(
                          relativeTime!,
                          style: YohakuTypography.monoSmall(
                            colors.mutedText,
                            size: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 1.5,
                    width: double.infinity,
                    color: colors.divider,
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: clamped,
                      child: Container(height: 1.5, color: colors.accent),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetActionItem extends StatelessWidget {
  const _SheetActionItem({
    required this.icon,
    required this.label,
    required this.colors,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final YohakuColors colors;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final fg = destructive ? colors.danger : colors.primaryText;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: YohakuSpacing.pageHorizontal,
          vertical: 14,
        ),
        child: Row(
          children: [
            Icon(icon, size: 19, color: fg),
            const SizedBox(width: 14),
            Expanded(
              child: Text(label, style: YohakuTypography.body(fg, size: 15)),
            ),
          ],
        ),
      ),
    );
  }
}

class _RemovalOptionRow extends StatelessWidget {
  const _RemovalOptionRow({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.destructive,
    required this.colors,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final bool destructive;
  final YohakuColors colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final activeColor = destructive ? colors.danger : colors.accent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
      child: Container(
        padding: const EdgeInsets.all(YohakuSpacing.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
          border: Border.all(
            color: selected ? activeColor : colors.divider,
            width: selected ? 1.2 : YohakuSpacing.hairline,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? activeColor : colors.mutedText,
                    width: selected ? 5 : 1.2,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: YohakuTypography.body(
                      destructive && selected
                          ? colors.danger
                          : colors.primaryText,
                      size: 13.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: YohakuTypography.caption(colors.mutedText),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
