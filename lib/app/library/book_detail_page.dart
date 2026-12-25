import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../engine/catalog.dart';
import '../storage/book_file_actions.dart';
import '../storage/local_novel_repository.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../../engine/library_state.dart';
import '../../engine/local_book_media.dart';
import '../statistics/reading_session.dart';
import '../statistics/reading_session_store.dart';

/// Computes normalized reading progress (`0.0..1.0`) for [novel] from persisted
/// reading position, chapter progress, or latest reading session fallback.
double yohakuBookProgress(
  Novel novel,
  LibraryState libraryState,
  ReadingSessionStore sessionStore,
) {
  final position = libraryState.positionFor(novel.id);
  final chapterCount = novel.chapters.isNotEmpty
      ? novel.chapters.length
      : novel.chapterCount;

  if (libraryState.finishedReading(novel)) return 1.0;

  if (position != null && chapterCount > 0) {
    final chapterIndex =
        libraryState.chapterForPosition(novel, position) ??
        position.chapter.clamp(0, chapterCount - 1);
    final raw =
        (chapterIndex + position.fraction.clamp(0.0, 1.0)) / chapterCount;
    return raw.clamp(0.0, 1.0);
  }

  if (libraryState.hasRead(novel.id) && chapterCount > 0) {
    final chapterIndex = libraryState.chapterForNovel(novel);
    return (chapterIndex / chapterCount).clamp(0.0, 1.0);
  }

  final bookIdKey = '${novel.id}';
  for (final session in sessionStore.sessions) {
    if (session.bookId == bookIdKey && session.progressAfter != null) {
      return session.progressAfter!.clamp(0.0, 1.0);
    }
  }
  return 0.0;
}

/// Resolves the effective [BookReadingStatus] for [novel], honoring explicit
/// user overrides in [ReadingSessionStore] before inferring from reading data.
BookReadingStatus yohakuBookStatus(
  Novel novel,
  LibraryState libraryState,
  ReadingSessionStore sessionStore,
) {
  final bookIdKey = '${novel.id}';
  final meta = sessionStore.metaFor(bookIdKey);
  if (meta.statusOverride != null) return meta.statusOverride!;
  if (libraryState.finishedReading(novel)) return BookReadingStatus.completed;
  if (libraryState.hasRead(novel.id) ||
      sessionStore.totalSecondsForBook(bookIdKey) > 0) {
    return BookReadingStatus.reading;
  }
  return BookReadingStatus.unread;
}

/// Returns the most recent reading timestamp in epoch milliseconds across
/// [LibraryState] and [ReadingSessionStore], or `0` if never read.
int yohakuBookLastReadAt(
  Novel novel,
  LibraryState libraryState,
  ReadingSessionStore sessionStore,
) {
  var latest = libraryState.lastReadAt(novel.id);
  final bookIdKey = '${novel.id}';
  for (final session in sessionStore.sessions) {
    if (session.bookId == bookIdKey) {
      final ms = session.endedAt.millisecondsSinceEpoch;
      if (ms > latest) latest = ms;
      break;
    }
  }
  return latest;
}

/// Human-readable Chinese label for [BookReadingStatus].
String yohakuBookStatusLabel(BookReadingStatus status) => switch (status) {
  BookReadingStatus.unread => '未读',
  BookReadingStatus.reading => '阅读中',
  BookReadingStatus.completed => '已读完',
};

/// Formats total seconds compactly for Monaspace Xenon metric readouts.
String yohakuFormatDuration(int totalSeconds) {
  if (totalSeconds <= 0) return '0m';
  if (totalSeconds < 60) return '< 1m';
  final totalMinutes = totalSeconds ~/ 60;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours == 0) return '${minutes}m';
  if (minutes == 0) return '${hours}h';
  return '${hours}h ${minutes}m';
}

/// Formats byte sizes compactly for Monaspace Xenon file details.
String yohakuFormatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Merges tags stored in [BookReadingMeta] and [Novel.tags] without duplicates.
List<String> yohakuMergedTags(Novel novel, BookReadingMeta meta) {
  final seen = <String>{};
  final merged = <String>[];
  for (final tag in [...meta.tags, ...novel.tags]) {
    final trimmed = tag.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      merged.add(trimmed);
    }
  }
  return merged;
}

/// Flat, zero-shadow book cover with bounded memory decoding and quiet
/// typographic fallback for covers without artwork.
class YohakuBookCover extends StatefulWidget {
  const YohakuBookCover({
    super.key,
    required this.coverUrl,
    required this.title,
    required this.width,
    required this.height,
    this.colors,
    this.pendingCovers,
  });

  final YohakuColors? colors;
  final Set<Future<void>>? pendingCovers;
  final String? coverUrl;
  final String title;
  final double width;
  final double height;

  @override
  State<YohakuBookCover> createState() => _YohakuBookCoverState();
}

class _YohakuBookCoverState extends State<YohakuBookCover> {
  Uint8List? _bytes;
  String? _loadedUrl;
  Completer<void>? _pending;

  void _settled() {
    _pending?.complete();
    _pending = null;
  }

  @override
  void dispose() {
    _settled();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _syncCover();
  }

  @override
  void didUpdateWidget(covariant YohakuBookCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverUrl != widget.coverUrl ||
        oldWidget.pendingCovers != widget.pendingCovers) {
      _syncCover();
    }
  }

  void _syncCover() {
    _settled();
    final url = widget.coverUrl;
    _loadedUrl = url;
    if (url == null || url.isEmpty) {
      _bytes = null;
      return;
    }
    // An export must wait for the first decoded frame, not just the file read.
    final pending = widget.pendingCovers;
    if (pending != null) {
      final load = _pending = Completer<void>();
      pending.add(load.future);
      load.future.then((_) => pending.remove(load.future));
    }
    final cached = LocalBookMedia.peek(url);
    if (cached != null) {
      _bytes = cached;
      return;
    }
    _bytes = null;
    LocalBookMedia.loadCover(url)
        .then((bytes) {
          if (!mounted || _loadedUrl != url) return;
          setState(() => _bytes = bytes);
        })
        .catchError((Object _) {
          if (!mounted || _loadedUrl != url) return;
          _settled();
          if (_bytes != null) setState(() => _bytes = null);
        });
  }

  String _monogram(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'^[《「『【\[(\s]+'), '');
    if (cleaned.isEmpty) return '书';
    final runes = cleaned.runes.take(2).toList(growable: false);
    return String.fromCharCodes(runes);
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors ?? YohakuColors.of(context);
    final dpr = widget.pendingCovers == null
        ? MediaQuery.devicePixelRatioOf(context)
        : 3.0;
    final cacheWidth = (widget.width * dpr).round().clamp(96, 360);
    final placeholderBg =
        Color.lerp(colors.surface, colors.divider, 0.28) ?? colors.surface;

    return Container(
      width: widget.width,
      height: widget.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: placeholderBg,
        borderRadius: BorderRadius.circular(YohakuSpacing.radiusCover),
        border: Border.all(
          color: colors.divider,
          width: YohakuSpacing.hairline,
        ),
      ),
      child: _bytes != null
          ? Image.memory(
              _bytes!,
              width: widget.width,
              height: widget.height,
              fit: BoxFit.cover,
              cacheWidth: cacheWidth,
              filterQuality: FilterQuality.medium,
              frameBuilder: widget.pendingCovers == null
                  ? null
                  : (_, child, frame, _) {
                      if (frame != null) _settled();
                      return child;
                    },
              errorBuilder: (_, _, _) {
                _settled();
                return _buildPlaceholder(colors);
              },
            )
          : _buildPlaceholder(colors),
    );
  }

  Widget _buildPlaceholder(YohakuColors colors) {
    final isLarge = widget.width >= 64;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          _monogram(widget.title),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.clip,
          style: TextStyle(
            fontFamily: YohakuTypography.bodyCjk,
            fontFamilyFallback: YohakuTypography.cjkFallback,
            fontSize: isLarge ? 20 : 14,
            fontWeight: FontWeight.w500,
            height: 1.2,
            letterSpacing: 1,
            color: colors.secondaryText,
          ),
        ),
      ),
    );
  }
}

/// Clean flat dialog to edit book title, author, volume, and tags.
Future<bool> showYohakuEditBookMetadataDialog({
  required BuildContext context,
  required Novel novel,
  required LocalNovelRepository repository,
  required ReadingSessionStore sessionStore,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _YohakuEditBookMetadataDialog(
      novel: novel,
      repository: repository,
      sessionStore: sessionStore,
    ),
  );
  return result == true;
}

class _YohakuEditBookMetadataDialog extends StatefulWidget {
  const _YohakuEditBookMetadataDialog({
    required this.novel,
    required this.repository,
    required this.sessionStore,
  });

  final Novel novel;
  final LocalNovelRepository repository;
  final ReadingSessionStore sessionStore;

  @override
  State<_YohakuEditBookMetadataDialog> createState() =>
      _YohakuEditBookMetadataDialogState();
}

class _YohakuEditBookMetadataDialogState
    extends State<_YohakuEditBookMetadataDialog> {
  late final BookReadingMeta _currentMeta;
  late final TextEditingController _titleController;
  late final TextEditingController _authorController;
  late final TextEditingController _volumeController;
  late final TextEditingController _tagsController;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _currentMeta = widget.sessionStore.metaFor('${widget.novel.id}');
    final initialTags = yohakuMergedTags(widget.novel, _currentMeta);
    _titleController = TextEditingController(text: widget.novel.title);
    _authorController = TextEditingController(
      text: widget.novel.author == '本地书籍' ? '' : widget.novel.author,
    );
    _volumeController = TextEditingController(
      text: _currentMeta.volume?.toString() ?? '',
    );
    _tagsController = TextEditingController(text: initialTags.join('、'));
  }

  @override
  void dispose() {
    _titleController.dispose();
    _authorController.dispose();
    _volumeController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    final title = _titleController.text.trim();
    final author = _authorController.text.trim();
    final volumeRaw = _volumeController.text.trim();
    if (title.isEmpty) {
      setState(() => _errorText = '书名不能为空');
      return;
    }
    if (title.length > 160 || author.length > 160) {
      setState(() => _errorText = '书名与作者均限制在 160 字以内');
      return;
    }
    int? volume;
    if (volumeRaw.isNotEmpty) {
      volume = int.tryParse(volumeRaw);
      if (volume == null || volume <= 0 || volume > 9999) {
        setState(() => _errorText = '卷号需为 1–9999 的正整数，或留空');
        return;
      }
    }
    final tags = _tagsController.text
        .split(RegExp(r'[,，、;；\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false);

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      if (widget.repository.local.contains(widget.novel.id)) {
        final summary = widget.novel.summary.length > 4000
            ? widget.novel.summary.substring(0, 4000)
            : widget.novel.summary;
        await widget.repository.local.updateMetadata(
          widget.novel.id,
          title: title,
          author: author.isEmpty ? '本地书籍' : author,
          summary: summary,
          tags: tags,
        );
      }
      await widget.sessionStore.updateBookMeta(
        _currentMeta.copyWith(
          volume: volume,
          clearVolume: volume == null,
          tags: tags,
          updatedAt: DateTime.now(),
        ),
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _errorText = error is FormatException ? error.message : '保存失败，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    return AlertDialog(
      title: Text(
        '编辑元数据',
        style: YohakuTypography.bookTitle(colors.primaryText),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _titleController,
              enabled: !_saving,
              maxLength: 160,
              style: YohakuTypography.body(colors.primaryText, size: 15),
              decoration: InputDecoration(
                labelText: '书名',
                labelStyle: YohakuTypography.caption(colors.secondaryText),
                counterText: '',
              ),
            ),
            const SizedBox(height: YohakuSpacing.md),
            TextField(
              controller: _authorController,
              enabled: !_saving,
              maxLength: 160,
              style: YohakuTypography.body(colors.primaryText, size: 15),
              decoration: InputDecoration(
                labelText: '作者',
                hintText: '留空则显示为“本地书籍”',
                labelStyle: YohakuTypography.caption(colors.secondaryText),
                counterText: '',
              ),
            ),
            const SizedBox(height: YohakuSpacing.md),
            TextField(
              controller: _volumeController,
              enabled: !_saving,
              keyboardType: TextInputType.number,
              style: YohakuTypography.monoSmall(colors.primaryText, size: 14),
              decoration: InputDecoration(
                labelText: '卷号（选填）',
                hintText: '例如：1',
                labelStyle: YohakuTypography.caption(colors.secondaryText),
              ),
            ),
            const SizedBox(height: YohakuSpacing.md),
            TextField(
              controller: _tagsController,
              enabled: !_saving,
              style: YohakuTypography.body(colors.primaryText, size: 14.5),
              decoration: InputDecoration(
                labelText: '标签（选填）',
                hintText: '使用顿号、逗号或空格分隔',
                labelStyle: YohakuTypography.caption(colors.secondaryText),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: YohakuSpacing.md),
              Text(_errorText!, style: YohakuTypography.caption(colors.danger)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _handleSave,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    );
  }
}

/// Minimalist book detail page for Yohaku.
class YohakuBookDetailPage extends StatefulWidget {
  const YohakuBookDetailPage({
    super.key,
    required this.novel,
    required this.repository,
    required this.libraryState,
    required this.sessionStore,
    required this.onOpenReader,
  });

  final Novel novel;
  final LocalNovelRepository repository;
  final LibraryState libraryState;
  final ReadingSessionStore sessionStore;
  final void Function(Novel novel) onOpenReader;

  @override
  State<YohakuBookDetailPage> createState() => _YohakuBookDetailPageState();
}

class _YohakuBookDetailPageState extends State<YohakuBookDetailPage> {
  BookStorageLocation? _fileInfo;
  bool _loadingFileInfo = true;
  bool _exporting = false;
  bool _sharing = false;

  Novel get _currentNovel =>
      widget.repository.localBookOf(widget.novel.id) ?? widget.novel;

  String get _bookIdKey => '${widget.novel.id}';

  @override
  void initState() {
    super.initState();
    _attachListeners(widget);
    unawaited(_loadFileInfo());
  }

  @override
  void didUpdateWidget(covariant YohakuBookDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository.local != widget.repository.local ||
        oldWidget.libraryState != widget.libraryState ||
        oldWidget.sessionStore != widget.sessionStore) {
      _detachListeners(oldWidget);
      _attachListeners(widget);
    }
    if (oldWidget.novel.id != widget.novel.id ||
        oldWidget.repository.local != widget.repository.local) {
      unawaited(_loadFileInfo());
    }
  }

  @override
  void dispose() {
    _detachListeners(widget);
    super.dispose();
  }

  void _attachListeners(YohakuBookDetailPage target) {
    target.repository.local.addListener(_onStoreChanged);
    target.libraryState.addListener(_onStoreChanged);
    target.libraryState.historyChanges.addListener(_onStoreChanged);
    target.libraryState.bookmarkChanges.addListener(_onStoreChanged);
    target.sessionStore.addListener(_onStoreChanged);
  }

  void _detachListeners(YohakuBookDetailPage target) {
    target.repository.local.removeListener(_onStoreChanged);
    target.libraryState.removeListener(_onStoreChanged);
    target.libraryState.historyChanges.removeListener(_onStoreChanged);
    target.libraryState.bookmarkChanges.removeListener(_onStoreChanged);
    target.sessionStore.removeListener(_onStoreChanged);
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadFileInfo() async {
    if (mounted) setState(() => _loadingFileInfo = true);
    final id = widget.novel.id;
    final info = await BookFileActions.inspectStorageLocation(
      widget.repository.local,
      id,
    );
    if (!mounted || widget.novel.id != id) return;
    setState(() {
      _fileInfo = info;
      _loadingFileInfo = false;
    });
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleExportOriginal() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final result = await BookFileActions.exportOriginalFile(
        widget.repository.local,
        _currentNovel.id,
      );
      _showSnackBar(result.message);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _handleShareOriginal() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final result = await BookFileActions.shareOriginalFile(
        widget.repository.local,
        _currentNovel.id,
      );
      _showSnackBar(result.message);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _handleEditMetadata() async {
    final saved = await showYohakuEditBookMetadataDialog(
      context: context,
      novel: _currentNovel,
      repository: widget.repository,
      sessionStore: widget.sessionStore,
    );
    if (saved) {
      _showSnackBar('已更新书籍元数据');
    }
  }

  Future<void> _updateStatus(BookReadingStatus status) async {
    final meta = widget.sessionStore.metaFor(_bookIdKey);
    final today = formatCivilDate(DateTime.now());
    final updated = meta.copyWith(
      statusOverride: status,
      startedDate:
          (status == BookReadingStatus.reading ||
                  status == BookReadingStatus.completed) &&
              (meta.startedDate == null || meta.startedDate!.isEmpty)
          ? today
          : meta.startedDate,
      completedDate:
          status == BookReadingStatus.completed &&
              (meta.completedDate == null || meta.completedDate!.isEmpty)
          ? today
          : meta.completedDate,
      updatedAt: DateTime.now(),
    );
    await widget.sessionStore.updateBookMeta(updated);
  }

  DateTime? _parseCivilDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  Future<void> _pickLifecycleDate({required bool isStarted}) async {
    final meta = widget.sessionStore.metaFor(_bookIdKey);
    final current = _parseCivilDate(
      isStarted ? meta.startedDate : meta.completedDate,
    );
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(1990, 1, 1),
      lastDate: DateTime(now.year + 1, 12, 31),
      helpText: isStarted ? '选择开始阅读日期' : '选择完成阅读日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) return;
    final formatted = formatCivilDate(picked);
    await widget.sessionStore.updateBookMeta(
      isStarted
          ? meta.copyWith(startedDate: formatted, updatedAt: DateTime.now())
          : meta.copyWith(completedDate: formatted, updatedAt: DateTime.now()),
    );
  }

  Future<void> _clearLifecycleDate({required bool isStarted}) async {
    final meta = widget.sessionStore.metaFor(_bookIdKey);
    await widget.sessionStore.updateBookMeta(
      isStarted
          ? meta.copyWith(clearStartedDate: true, updatedAt: DateTime.now())
          : meta.copyWith(clearCompletedDate: true, updatedAt: DateTime.now()),
    );
  }

  Future<void> _changeRereadCount(int delta) async {
    final meta = widget.sessionStore.metaFor(_bookIdKey);
    final next = (meta.rereadCount + delta).clamp(0, 99);
    if (next == meta.rereadCount) return;
    await widget.sessionStore.updateBookMeta(
      meta.copyWith(rereadCount: next, updatedAt: DateTime.now()),
    );
  }

  Widget _copyableDetail(String label, String? value, YohakuColors colors) {
    if (value == null || value.isEmpty) {
      return _FileDetailRow(label: label, value: '—', colors: colors);
    }
    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: value));
      _showSnackBar('已复制$label');
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: YohakuSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: YohakuTypography.caption(colors.mutedText),
                ),
              ),
              IconButton(
                tooltip: '复制$label',
                onPressed: copy,
                icon: Icon(
                  Icons.copy_outlined,
                  size: 16,
                  color: colors.secondaryText,
                ),
              ),
            ],
          ),
          SelectableText(
            value,
            onTap: copy,
            style: YohakuTypography.monoSmall(colors.secondaryText, size: 12.5),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    final novel = _currentNovel;
    final meta = widget.sessionStore.metaFor(_bookIdKey);
    final status = yohakuBookStatus(
      novel,
      widget.libraryState,
      widget.sessionStore,
    );
    final progress = yohakuBookProgress(
      novel,
      widget.libraryState,
      widget.sessionStore,
    );
    final totalSeconds = widget.sessionStore.totalSecondsForBook(_bookIdKey);
    final sessionCount = widget.sessionStore.sessions
        .where((s) => s.bookId == _bookIdKey)
        .length;
    final bookmarkCount = widget.libraryState.bookmarksFor(novel.id).length;
    final tags = yohakuMergedTags(novel, meta);
    final hasReadingStarted =
        status != BookReadingStatus.unread ||
        progress > 0 ||
        totalSeconds > 0 ||
        widget.libraryState.hasRead(novel.id);
    final formatBadge = _fileInfo?.format.toUpperCase();

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(
          '书籍详情',
          style: YohakuTypography.body(colors.primaryText, size: 16),
        ),
        actions: [
          TextButton(
            onPressed: _handleEditMetadata,
            child: Text(
              '编辑元数据',
              style: YohakuTypography.body(colors.accent, size: 14),
            ),
          ),
          const SizedBox(width: YohakuSpacing.sm),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          YohakuSpacing.pageHorizontal,
          YohakuSpacing.sm,
          YohakuSpacing.pageHorizontal,
          YohakuSpacing.xxl,
        ),
        children: [
          // Header: 76x108 cover + title + author + format badge + volume/tags
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              YohakuBookCover(
                coverUrl: novel.coverUrl,
                title: novel.title,
                width: 76,
                height: 108,
              ),
              const SizedBox(width: YohakuSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      style: YohakuTypography.pageTitleZh(
                        colors.primaryText,
                      ).copyWith(fontSize: 19, height: 1.32),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      novel.author.isEmpty ? '本地书籍' : novel.author,
                      style: YohakuTypography.bookAuthor(colors.secondaryText),
                    ),
                    const SizedBox(height: YohakuSpacing.md),
                    Wrap(
                      spacing: YohakuSpacing.sm,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (formatBadge != null && formatBadge.isNotEmpty)
                          _HairlineBadge(
                            label: formatBadge,
                            mono: true,
                            colors: colors,
                          ),
                        if (meta.volume != null)
                          _HairlineBadge(
                            label: '第 ${meta.volume} 卷',
                            mono: false,
                            colors: colors,
                          ),
                        for (final tag in tags)
                          _HairlineBadge(
                            label: tag,
                            mono: false,
                            colors: colors,
                            muted: true,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: YohakuSpacing.xl),

          // Primary CTA + Hairline Export / Share buttons
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton(
              onPressed: () => widget.onOpenReader(novel),
              child: Text(
                hasReadingStarted ? '继续阅读' : '开始阅读',
                style: YohakuTypography.body(
                  Theme.of(context).colorScheme.onPrimary,
                  size: 15,
                ).copyWith(fontWeight: FontWeight.w500),
              ),
            ),
          ),
          const SizedBox(height: YohakuSpacing.sm),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: OutlinedButton.icon(
                    onPressed: _exporting ? null : _handleExportOriginal,
                    icon: Icon(
                      Icons.download_outlined,
                      size: 16,
                      color: colors.primaryText,
                    ),
                    label: Text(
                      _exporting ? '导出中…' : '导出原文件',
                      style: YohakuTypography.body(
                        colors.primaryText,
                        size: 13.5,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: YohakuSpacing.sm),
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: OutlinedButton.icon(
                    onPressed: _sharing ? null : _handleShareOriginal,
                    icon: Icon(
                      Icons.ios_share_outlined,
                      size: 16,
                      color: colors.primaryText,
                    ),
                    label: Text(
                      _sharing ? '准备中…' : '分享原文件',
                      style: YohakuTypography.body(
                        colors.primaryText,
                        size: 13.5,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: YohakuSpacing.xl),
          Divider(
            height: YohakuSpacing.hairline,
            thickness: YohakuSpacing.hairline,
            color: colors.divider,
          ),
          const SizedBox(height: YohakuSpacing.xl),

          // Reading Summary (Monaspace Xenon)
          _SectionHeading(title: '阅读概览', enLabel: 'Summary', colors: colors),
          const SizedBox(height: YohakuSpacing.md),
          Row(
            children: [
              Expanded(
                child: _MetricCell(
                  label: '阅读进度',
                  value: '${(progress * 100).toStringAsFixed(1)}%',
                  colors: colors,
                ),
              ),
              Expanded(
                child: _MetricCell(
                  label: '累计时长',
                  value: yohakuFormatDuration(totalSeconds),
                  colors: colors,
                ),
              ),
              Expanded(
                child: _MetricCell(
                  label: '阅读次数',
                  value: '$sessionCount',
                  colors: colors,
                ),
              ),
              Expanded(
                child: _MetricCell(
                  label: '书签标注',
                  value: '$bookmarkCount',
                  colors: colors,
                ),
              ),
            ],
          ),
          const SizedBox(height: YohakuSpacing.md),
          _HairlineProgressBar(progress: progress, colors: colors),

          const SizedBox(height: YohakuSpacing.xl),
          Divider(
            height: YohakuSpacing.hairline,
            thickness: YohakuSpacing.hairline,
            color: colors.divider,
          ),
          const SizedBox(height: YohakuSpacing.xl),

          // Editable Reading Status & Lifecycle Dates
          _SectionHeading(
            title: '阅读状态与日期',
            enLabel: 'Reading Log',
            colors: colors,
          ),
          const SizedBox(height: YohakuSpacing.md),
          _StatusSelectorRow(
            current: status,
            colors: colors,
            onSelected: _updateStatus,
          ),
          const SizedBox(height: YohakuSpacing.md),
          _DateSettingRow(
            label: '开始阅读日期',
            value: meta.startedDate,
            colors: colors,
            onPick: () => _pickLifecycleDate(isStarted: true),
            onClear: meta.startedDate == null
                ? null
                : () => _clearLifecycleDate(isStarted: true),
          ),
          Divider(
            height: YohakuSpacing.hairline,
            thickness: YohakuSpacing.hairline,
            color: colors.divider,
          ),
          _DateSettingRow(
            label: '完成阅读日期',
            value: meta.completedDate,
            colors: colors,
            onPick: () => _pickLifecycleDate(isStarted: false),
            onClear: meta.completedDate == null
                ? null
                : () => _clearLifecycleDate(isStarted: false),
          ),
          Divider(
            height: YohakuSpacing.hairline,
            thickness: YohakuSpacing.hairline,
            color: colors.divider,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '重读次数',
                    style: YohakuTypography.body(
                      colors.primaryText,
                      size: 14.5,
                    ),
                  ),
                ),
                _StepperIconButton(
                  icon: Icons.remove,
                  enabled: meta.rereadCount > 0,
                  colors: colors,
                  onTap: () => _changeRereadCount(-1),
                ),
                SizedBox(
                  width: 40,
                  child: Text(
                    '${meta.rereadCount}',
                    textAlign: TextAlign.center,
                    style: YohakuTypography.monoSmall(
                      colors.primaryText,
                      size: 14,
                    ),
                  ),
                ),
                _StepperIconButton(
                  icon: Icons.add,
                  enabled: meta.rereadCount < 99,
                  colors: colors,
                  onTap: () => _changeRereadCount(1),
                ),
              ],
            ),
          ),

          const SizedBox(height: YohakuSpacing.xl),
          Divider(
            height: YohakuSpacing.hairline,
            thickness: YohakuSpacing.hairline,
            color: colors.divider,
          ),
          const SizedBox(height: YohakuSpacing.xl),

          // File Details (Monaspace Xenon)
          _SectionHeading(title: '原文件信息', enLabel: 'File', colors: colors),
          const SizedBox(height: YohakuSpacing.md),
          if (_loadingFileInfo)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: YohakuSpacing.sm),
              child: Text(
                '正在读取原文件信息…',
                style: YohakuTypography.caption(colors.mutedText),
              ),
            )
          else if (_fileInfo case final info?) ...[
            _FileDetailRow(label: '存储方式', value: info.mode, colors: colors),
            _FileDetailRow(
              label: '原文件名',
              value: info.fileName.isEmpty ? '—' : info.fileName,
              colors: colors,
            ),
            _copyableDetail('完整保存路径', info.path, colors),
            Divider(height: YohakuSpacing.hairline, color: colors.divider),
            _FileDetailRow(
              label: '文件状态',
              value: switch (info.exists) {
                true => '可用',
                false => '不存在或无法访问',
                null => '无法确认',
              },
              colors: colors,
            ),
            _FileDetailRow(
              label: '格式',
              value: info.format.isEmpty ? '—' : info.format.toUpperCase(),
              colors: colors,
            ),
            _FileDetailRow(
              label: '大小',
              value: info.sizeBytes == null
                  ? '—'
                  : yohakuFormatFileSize(info.sizeBytes!),
              colors: colors,
            ),
            _copyableDetail('SHA-256', info.sha256, colors),
            Text(
              info.linked
                  ? '外部文件由原存储位置管理，移动或删除后链接可能失效。大小与指纹以导入记录为准。'
                  : info.exists == true
                  ? 'Android 应用私有目录无法由第三方文件管理器直接浏览。点击「导出原文件」可将副本保存到 Download 或 Documents。'
                  : BookFileActions.missingOriginalMessage,
              style: YohakuTypography.caption(colors.secondaryText),
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.title,
    required this.enLabel,
    required this.colors,
  });

  final String title;
  final String enLabel;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: YohakuTypography.body(
            colors.primaryText,
            size: 15,
          ).copyWith(fontWeight: FontWeight.w500),
        ),
        const SizedBox(width: YohakuSpacing.sm),
        Text(
          enLabel,
          style: YohakuTypography.sectionLabel(
            colors.mutedText,
          ).copyWith(fontSize: 13.5, fontWeight: FontWeight.w400),
        ),
      ],
    );
  }
}

class _HairlineBadge extends StatelessWidget {
  const _HairlineBadge({
    required this.label,
    required this.mono,
    required this.colors,
    this.muted = false,
  });

  final String label;
  final bool mono;
  final YohakuColors colors;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final textColor = muted ? colors.mutedText : colors.secondaryText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(YohakuSpacing.radiusCover),
        border: Border.all(
          color: colors.divider,
          width: YohakuSpacing.hairline,
        ),
      ),
      child: Text(
        label,
        style: mono
            ? YohakuTypography.monoSmall(textColor, size: 11)
            : YohakuTypography.caption(textColor).copyWith(fontSize: 11.5),
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
    required this.label,
    required this.value,
    required this.colors,
  });

  final String label;
  final String value;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: YohakuTypography.statNumber(colors.primaryText, size: 18),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: YohakuTypography.caption(
            colors.mutedText,
          ).copyWith(fontSize: 11.5),
        ),
      ],
    );
  }
}

class _HairlineProgressBar extends StatelessWidget {
  const _HairlineProgressBar({required this.progress, required this.colors});

  final double progress;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    final clamped = progress.clamp(0.0, 1.0);
    return Container(
      height: 1.5,
      width: double.infinity,
      color: colors.divider,
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: clamped,
        child: Container(height: 1.5, color: colors.accent),
      ),
    );
  }
}

class _StatusSelectorRow extends StatelessWidget {
  const _StatusSelectorRow({
    required this.current,
    required this.colors,
    required this.onSelected,
  });

  final BookReadingStatus current;
  final YohakuColors colors;
  final ValueChanged<BookReadingStatus> onSelected;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final status in BookReadingStatus.values)
          Expanded(
            child: InkWell(
              onTap: () => onSelected(status),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: current == status ? colors.accent : colors.divider,
                      width: current == status ? 1.5 : YohakuSpacing.hairline,
                    ),
                  ),
                ),
                child: Text(
                  yohakuBookStatusLabel(status),
                  textAlign: TextAlign.center,
                  style:
                      YohakuTypography.body(
                        current == status
                            ? colors.accent
                            : colors.secondaryText,
                        size: 14,
                      ).copyWith(
                        fontWeight: current == status
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _DateSettingRow extends StatelessWidget {
  const _DateSettingRow({
    required this.label,
    required this.value,
    required this.colors,
    required this.onPick,
    this.onClear,
  });

  final String label;
  final String? value;
  final YohakuColors colors;
  final VoidCallback onPick;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final hasValue = value != null && value!.trim().isNotEmpty;
    return InkWell(
      onTap: onPick,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: YohakuTypography.body(colors.primaryText, size: 14.5),
              ),
            ),
            Text(
              hasValue ? value! : '未设置',
              style: hasValue
                  ? YohakuTypography.monoSmall(colors.secondaryText, size: 13)
                  : YohakuTypography.caption(colors.mutedText),
            ),
            if (hasValue && onClear != null) ...[
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onClear,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 15, color: colors.mutedText),
                ),
              ),
            ] else ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 17, color: colors.mutedText),
            ],
          ],
        ),
      ),
    );
  }
}

class _StepperIconButton extends StatelessWidget {
  const _StepperIconButton({
    required this.icon,
    required this.enabled,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final YohakuColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(YohakuSpacing.radiusSubtle),
          border: Border.all(
            color: colors.divider,
            width: YohakuSpacing.hairline,
          ),
        ),
        child: Icon(
          icon,
          size: 16,
          color: enabled ? colors.primaryText : colors.mutedText,
        ),
      ),
    );
  }
}

class _FileDetailRow extends StatelessWidget {
  const _FileDetailRow({
    required this.label,
    required this.value,
    required this.colors,
  });

  final String label;
  final String value;
  final YohakuColors colors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: YohakuTypography.caption(colors.mutedText),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: YohakuTypography.monoSmall(
                colors.secondaryText,
                size: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
