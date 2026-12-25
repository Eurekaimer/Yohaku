import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library/book_detail_page.dart';
import '../library/cover_grid.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'reading_books.dart';
import 'reading_session_store.dart';

enum _BookAction { read, edit, delete }

class ReadingBookTile extends StatelessWidget {
  const ReadingBookTile({
    super.key,
    required this.book,
    required this.store,
    required this.library,
    required this.colors,
    required this.caption,
    this.pendingCovers,
  });

  final ReadingBook book;
  final ReadingSessionStore store;
  final ReadingLibrary? library;
  final YohakuColors colors;
  final String caption;
  final Set<Future<void>>? pendingCovers;

  @override
  Widget build(BuildContext context) => YohakuCoverTile(
    title: book.title,
    coverUrl: book.coverUrl,
    colors: colors,
    caption: caption,
    pendingCovers: pendingCovers,
    onMenu: () => _showActions(context),
  );

  Future<void> _showActions(BuildContext context) async {
    final host = library;
    final id = book.localId;
    final novel = id == null ? null : host?.repository.localBookOf(id);
    final palette = YohakuColors.of(context);
    final action = await showModalBottomSheet<_BookAction>(
      context: context,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  book.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: YohakuTypography.bookTitle(palette.primaryText),
                ),
              ),
              if (novel != null) ...[
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: const Text('阅读'),
                  onTap: () => Navigator.pop(sheet, _BookAction.read),
                ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('编辑书籍信息'),
                  onTap: () => Navigator.pop(sheet, _BookAction.edit),
                ),
              ],
              ListTile(
                textColor: palette.danger,
                iconColor: palette.danger,
                leading: const Icon(Icons.delete_outline),
                title: const Text('删除阅读记录'),
                onTap: () => Navigator.pop(sheet, _BookAction.delete),
              ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case _BookAction.read:
        host!.openReader(novel!);
      case _BookAction.edit:
        await showYohakuEditBookMetadataDialog(
          context: context,
          novel: novel!,
          repository: host!.repository,
          sessionStore: store,
        );
      case _BookAction.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('删除全部阅读记录？'),
            scrollable: true,
            content: Text(
              '将清除《${book.title}》所有月份的阅读时长、进度和读完记录。'
              '书籍文件、书签和批注不受影响。此操作不可恢复。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialog, true),
                style: TextButton.styleFrom(foregroundColor: palette.danger),
                child: const Text('删除'),
              ),
            ],
          ),
        );
        if (confirmed != true || !context.mounted) return;
        try {
          if (id != null) await host?.state.deleteReadingProgress(id);
          await store.deleteBookHistory(book.id, keepMetadata: novel != null);
        } catch (error) {
          if (error is! StateError &&
              error is! PlatformException &&
              error is! FormatException) {
            rethrow;
          }
          if (!context.mounted) return;
          await showDialog<void>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: const Text('删除阅读记录失败'),
              content: const Text('无法保存更改，请重试。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('关闭'),
                ),
              ],
            ),
          );
        }
    }
  }
}
