import 'package:flutter/material.dart';

import 'app_typography.dart';
import 'book_documents.dart';
import '../app/theme/app_colors.dart';
import '../app/theme/app_spacing.dart';
import '../app/theme/app_typography.dart';
import 'library_state.dart';
import 'user_fonts.dart';

/// Minimalist offline font selector: built-in LXGW WenKai Screen + system + local TTF/OTF import.
class FontSettingsPage extends StatefulWidget {
  const FontSettingsPage({
    super.key,
    required this.state,
    this.readerOnly = false,
    this.documents,
    this.bookId,
    this.onReaderTypefaceChanged,
  });

  final LibraryState state;
  final bool readerOnly;
  final BookDocuments? documents;
  final int? bookId;
  final Future<void> Function(String)? onReaderTypefaceChanged;

  @override
  State<FontSettingsPage> createState() => _FontSettingsPageState();
}

class _FontSettingsPageState extends State<FontSettingsPage> {
  late final BookDocuments _documents = widget.documents ?? BookDocuments();
  bool _busy = false;
  String? _message;

  String get _selectedId => widget.state.readerTypefaceFor(widget.bookId);

  Future<void> _select(String id) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.state.fonts.ensureLoaded(id);
      if (widget.onReaderTypefaceChanged != null) {
        await widget.onReaderTypefaceChanged!(id);
      } else {
        await widget.state.setReaderTypeface(id, bookId: widget.bookId);
      }
    } catch (e) {
      if (mounted) setState(() => _message = '切换字体失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importLocalFont() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final picked = await _documents.pickFont();
      if (picked == null || picked.path == null) return;
      try {
        final imported = await widget.state.fonts.importFont(
          picked.path!,
          picked.name,
        );
        await _select(imported.id);
        if (mounted) setState(() => _message = '已导入字体：${imported.name}');
      } finally {
        await _documents.releaseBooks([picked]);
      }
    } catch (e) {
      if (mounted) setState(() => _message = '导入字体失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeFont(UserFont font) async {
    await widget.state.fonts.removeFont(font.id);
    if (_selectedId == font.id) {
      await _select(AppTypeface.lxgwWenKai.name);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('阅读字体', style: YohakuTypography.pageTitleZh(colors.primaryText)),
        actions: [
          TextButton(
            onPressed: _busy ? null : _importLocalFont,
            child: Text(
              '导入 TTF/OTF',
              style: YohakuTypography.body(colors.accent, size: 14),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: AnimatedBuilder(
        animation: Listenable.merge([widget.state, widget.state.fonts]),
        builder: (context, _) {
          final current = _selectedId;
          final userFonts = widget.state.fonts.fonts;
          return ListView(
            padding: const EdgeInsets.symmetric(
              horizontal: YohakuSpacing.pageHorizontal,
              vertical: YohakuSpacing.md,
            ),
            children: [
              if (_message != null) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _message!,
                    style: YohakuTypography.caption(colors.accent),
                  ),
                ),
              ],
              _sectionHeader(colors, 'Built-in'),
              _fontTile(
                colors: colors,
                id: AppTypeface.lxgwWenKai.name,
                title: '霞鹜文楷屏幕版（默认）',
                subtitle: 'LXGW WenKai GB Screen · SIL OFL 1.1',
                fontFamily: AppTypeface.lxgwWenKai.family,
                selected: current == AppTypeface.lxgwWenKai.name ||
                    current == followAppFont,
              ),
              Divider(color: colors.divider, height: 1),
              _fontTile(
                colors: colors,
                id: AppTypeface.system.name,
                title: '系统默认字体',
                subtitle: '使用设备系统无衬线字体',
                fontFamily: null,
                selected: current == AppTypeface.system.name,
              ),
              const SizedBox(height: 24),
              _sectionHeader(colors, 'Imported'),
              if (userFonts.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '尚未导入自定义字体。点击右上角可从本地导入 TTF / OTF 字体文件。',
                    style: YohakuTypography.caption(colors.secondaryText),
                  ),
                )
              else
                for (var i = 0; i < userFonts.length; i++) ...[
                  if (i > 0) Divider(color: colors.divider, height: 1),
                  _fontTile(
                    colors: colors,
                    id: userFonts[i].id,
                    title: userFonts[i].name,
                    subtitle: '${userFonts[i].extension.toUpperCase()} 本地字体',
                    fontFamily: userFonts[i].family,
                    selected: current == userFonts[i].id,
                    onDelete: () => _removeFont(userFonts[i]),
                  ),
                ],
            ],
          );
        },
      ),
    );
  }

  Widget _sectionHeader(YohakuColors colors, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(label, style: YohakuTypography.sectionLabel(colors.secondaryText)),
  );

  Widget _fontTile({
    required YohakuColors colors,
    required String id,
    required String title,
    required String subtitle,
    required String? fontFamily,
    required bool selected,
    VoidCallback? onDelete,
  }) {
    return InkWell(
      onTap: _busy ? null : () => _select(id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: fontFamily,
                      fontFamilyFallback: YohakuTypography.cjkFallback,
                      fontSize: 16,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected ? colors.accent : colors.primaryText,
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
            if (onDelete != null)
              IconButton(
                icon: Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: colors.secondaryText,
                ),
                onPressed: _busy ? null : onDelete,
              ),
            if (selected)
              Icon(Icons.check, size: 20, color: colors.accent),
          ],
        ),
      ),
    );
  }
}
