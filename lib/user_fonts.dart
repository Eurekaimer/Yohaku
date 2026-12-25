import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app_typography.dart';

const followAppFont = 'followApp';

bool validFontChoice(Object? value, {bool follow = false}) =>
    value is String &&
    (AppTypeface.values.any((font) => font.name == value) ||
        (follow && value == followAppFont) ||
        RegExp(r'^font_[a-z0-9-]{1,64}$').hasMatch(value));

class UserFont {
  const UserFont(this.id, this.name, this.extension);
  final String id, name, extension;
  String get family => 'YohakuUser_$id';
  Map<String, String> toJson() => {
    'id': id,
    'name': name,
    'extension': extension,
  };
}

/// Offline-only local font store: bundled LXGW WenKai Screen + system + user-imported TTF/OTF.
class UserFontStore extends ChangeNotifier {
  UserFontStore({Directory? directory, this.loader}) : _directory = directory;

  static const maxBytes = 32 * 1024 * 1024;
  final Future<void> Function(String family, File file)? loader;
  Directory? _directory;
  final _fonts = <UserFont>[];
  final Map<String, Future<void>> _loads = {};
  final _loadedFaces = <String>{};
  bool _loaded = false;
  bool _disposed = false;

  bool isLoaded(String id) =>
      id == AppTypeface.system.name ||
      id == AppTypeface.lxgwWenKai.name ||
      _loadedFaces.contains(id);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  List<UserFont> get fonts => List.unmodifiable(_fonts);

  UserFont? find(String id) =>
      _fonts.where((font) => font.id == id).firstOrNull;

  bool available(String id) =>
      id == AppTypeface.system.name ||
      id == AppTypeface.lxgwWenKai.name ||
      find(id) != null;

  String label(String id) => id == followAppFont
      ? '跟随默认'
      : find(id)?.name ?? AppTypeface.fromRecord(id).label;

  String? family(String id) {
    if (find(id) case final userFont?) return userFont.family;
    return AppTypeface.fromRecord(id).family;
  }

  Future<Directory> _root() async => _directory ??= Directory(
    '${(await getApplicationSupportDirectory()).path}/user-fonts',
  );

  File _file(Directory root, UserFont font) =>
      File('${root.path}/${font.id}.${font.extension}');

  Future<void> load() async {
    if (_loaded) return;
    final root = await _root();
    final index = File('${root.path}/fonts.json');
    if (await index.exists()) {
      try {
        if (await index.length() <= 128 * 1024) {
          final raw = jsonDecode(await index.readAsString());
          if (raw is List) {
            for (final value in raw.take(20)) {
              if (value is! Map ||
                  !validFontChoice(value['id']) ||
                  !(value['id'] as String).startsWith('font_') ||
                  value['name'] is! String ||
                  !['ttf', 'otf'].contains(value['extension'])) {
                continue;
              }
              final font = UserFont(
                value['id'] as String,
                value['name'] as String,
                value['extension'] as String,
              );
              if (await _file(root, font).exists() && find(font.id) == null) {
                _fonts.add(font);
              }
            }
          }
        }
      } catch (_) {
        // Ignore corrupt index rather than blocking startup.
      }
    }
    _loaded = true;
  }

  Future<void> ensureLoaded(String id) async {
    final font = find(id);
    if (font == null || isLoaded(id)) return;
    final loading = _loads.putIfAbsent(id, () async {
      final root = await _root();
      final file = _file(root, font);
      if (!await file.exists()) return;
      if (loader != null) {
        await loader!(font.family, file);
      } else {
        final bytes = await file.readAsBytes();
        final fontLoader = FontLoader(font.family)
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await fontLoader.load();
      }
      _loadedFaces.add(id);
      _changed();
    });
    try {
      await loading;
    } catch (_) {
      _loads.remove(id);
      rethrow;
    }
  }

  Future<UserFont> importFont(String path, String originalName) async {
    await load();
    final ext = originalName.split('.').last.toLowerCase();
    if (ext != 'ttf' && ext != 'otf') {
      throw const FormatException('仅支持导入 TTF 或 OTF 字体文件');
    }
    final source = File(path);
    if (!await source.exists()) {
      throw const FileSystemException('字体文件不存在');
    }
    final length = await source.length();
    if (length <= 0 || length > maxBytes) {
      throw const FormatException('字体文件大小超出限制（最大 32 MiB）');
    }
    final root = await _root();
    await root.create(recursive: true);
    final rand = Random.secure();
    final suffix = List.generate(
      8,
      (_) => rand.nextInt(36).toRadixString(36),
    ).join();
    final id = 'font_$suffix';
    final displayName = originalName
        .replaceAll(RegExp(r'\.(ttf|otf)$', caseSensitive: false), '')
        .trim();
    final font = UserFont(id, displayName.isEmpty ? id : displayName, ext);
    await source.copy(_file(root, font).path);
    _fonts.add(font);
    await _saveIndex(root);
    await ensureLoaded(font.id);
    _changed();
    return font;
  }

  Future<void> remove(String id) => removeFont(id);

  Future<void> removeFont(String id) async {
    await load();
    final font = find(id);
    if (font == null) return;
    final root = await _root();
    final file = _file(root, font);
    if (await file.exists()) await file.delete();
    _fonts.removeWhere((f) => f.id == id);
    _loadedFaces.remove(id);
    _loads.remove(id);
    await _saveIndex(root);
    _changed();
  }

  Future<void> _saveIndex(Directory root) async {
    final index = File('${root.path}/fonts.json');
    await index.writeAsString(jsonEncode([for (final f in _fonts) f.toJson()]));
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
