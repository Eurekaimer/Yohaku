import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../book_documents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';

/// Immutable local reader profile used on reading cards and personal settings.
@immutable
class UserProfile {
  const UserProfile({this.displayName = '', this.bio = '', this.avatarPath});

  final String displayName;
  final String bio;
  final String? avatarPath;

  /// Non-empty display name with a quiet default fallback.
  String get effectiveName =>
      displayName.trim().isEmpty ? 'Yohaku Reader' : displayName.trim();

  Map<String, Object?> toJson() => <String, Object?>{
    'display_name': displayName,
    'bio': bio,
    'avatar_path': avatarPath,
  };

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final rawName = json['display_name'] ?? json['displayName'];
    final rawBio = json['bio'];
    final rawAvatar = json['avatar_path'] ?? json['avatarPath'];
    final avatar = rawAvatar is String && rawAvatar.trim().isNotEmpty
        ? rawAvatar.trim()
        : null;
    return UserProfile(
      displayName: rawName is String ? rawName : '',
      bio: rawBio is String ? rawBio : '',
      avatarPath: avatar,
    );
  }

  UserProfile copyWith({
    String? displayName,
    String? bio,
    String? avatarPath,
    bool clearAvatar = false,
  }) => UserProfile(
    displayName: displayName ?? this.displayName,
    bio: bio ?? this.bio,
    avatarPath: clearAvatar ? null : (avatarPath ?? this.avatarPath),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserProfile &&
          other.displayName == displayName &&
          other.bio == bio &&
          other.avatarPath == avatarPath;

  @override
  int get hashCode => Object.hash(displayName, bio, avatarPath);
}

/// Offline-first store for the local [UserProfile] and its managed avatar file.
class UserProfileStore extends ChangeNotifier {
  UserProfileStore._({
    required UserProfile profile,
    SharedPreferences? prefs,
    Directory? directory,
  }) : _profile = profile,
       _prefs = prefs,
       _directory = directory;

  /// Creates an in-memory store with no [SharedPreferences] persistence.
  /// Intended for unit and widget tests.
  factory UserProfileStore.inMemory([
    UserProfile initial = const UserProfile(),
    Directory? directory,
  ]) => UserProfileStore._(profile: initial, directory: directory);

  static const String prefsKey = 'yohaku_user_profile_v1';
  static const String avatarFolderName = 'user-profile';
  static const int maxAvatarBytes = 20 * 1024 * 1024; // 20 MiB
  static const int maxDisplayNameLength = 40;
  static const int maxBioLength = 80;

  static const Set<String> _allowedExtensions = <String>{
    'png',
    'jpg',
    'jpeg',
    'webp',
    'gif',
    'heic',
    'heif',
    'bmp',
  };

  final SharedPreferences? _prefs;
  Directory? _directory;
  UserProfile _profile;

  UserProfile get profile => _profile;

  /// Loads the persisted profile from [SharedPreferences].
  static Future<UserProfileStore> load([
    SharedPreferences? prefs,
    Directory? directory,
  ]) async {
    final storage = prefs ?? await SharedPreferences.getInstance();
    final resolvedDir = directory ?? await _tryGetSupportDirectory();
    var loaded = const UserProfile();
    final raw = storage.getString(prefsKey);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          loaded = UserProfile.fromJson(decoded);
        } else if (decoded is Map) {
          loaded = UserProfile.fromJson(
            decoded.map((k, v) => MapEntry<String, dynamic>(k.toString(), v)),
          );
        }
      } catch (_) {
        // Ignore corrupted JSON payloads and start cleanly.
      }
    }
    return UserProfileStore._(
      profile: loaded,
      prefs: storage,
      directory: resolvedDir,
    );
  }

  /// Updates the user's display name and/or short reading bio.
  Future<void> updateProfile({String? displayName, String? bio}) async {
    final nextName = displayName != null
        ? _normalizeField(displayName, maxDisplayNameLength)
        : _profile.displayName;
    final nextBio = bio != null
        ? _normalizeField(bio, maxBioLength)
        : _profile.bio;
    final updated = _profile.copyWith(displayName: nextName, bio: nextBio);
    if (updated == _profile) return;
    _profile = updated;
    await _persist();
    notifyListeners();
  }

  /// Copies [sourcePath] into `<appSupportDir>/user-profile/avatar_<ts>.<ext>`,
  /// removes the previously managed avatar file, and persists the new path.
  Future<void> setAvatarFromFile(String sourcePath) async {
    final trimmed = sourcePath.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('头像文件路径为空');
    }
    final sourceFile = File(trimmed);
    if (!await sourceFile.exists()) {
      throw FileSystemException('未找到所选头像文件', trimmed);
    }
    final stat = await sourceFile.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw FileSystemException('所选路径不是有效图片文件', trimmed);
    }
    if (stat.size <= 0) {
      throw const FormatException('所选图片文件为空');
    }
    if (stat.size > maxAvatarBytes) {
      throw const FormatException('头像图片不能超过 20 MB');
    }

    final baseDir = await _resolveSupportDirectory();
    final avatarDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}$avatarFolderName',
    );
    await avatarDir.create(recursive: true);

    final ext = _extractSafeExtension(trimmed);
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final targetPath =
        '${avatarDir.path}${Platform.pathSeparator}avatar_$timestamp.$ext';
    final copied = await sourceFile.copy(targetPath);

    final previousPath = _profile.avatarPath;
    _profile = _profile.copyWith(avatarPath: copied.path);
    await _persist();
    notifyListeners();

    if (previousPath != null && previousPath != copied.path) {
      await _deleteManagedAvatar(previousPath, avatarDir);
    }
  }

  /// Removes the managed avatar file if present and clears [UserProfile.avatarPath].
  Future<void> clearAvatar() async {
    final previousPath = _profile.avatarPath;
    if (previousPath == null) return;

    Directory? avatarDir;
    final baseDir = _directory ?? await _tryGetSupportDirectory();
    if (baseDir != null) {
      avatarDir = Directory(
        '${baseDir.path}${Platform.pathSeparator}$avatarFolderName',
      );
    }

    _profile = _profile.copyWith(clearAvatar: true);
    await _persist();
    notifyListeners();

    await _deleteManagedAvatar(previousPath, avatarDir);
  }

  Future<void> _persist() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setString(prefsKey, jsonEncode(_profile.toJson()));
  }

  Future<Directory> _resolveSupportDirectory() async {
    final existing = _directory;
    if (existing != null) return existing;
    final resolved = await getApplicationSupportDirectory();
    _directory = resolved;
    return resolved;
  }

  static Future<Directory?> _tryGetSupportDirectory() async {
    try {
      return await getApplicationSupportDirectory();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _deleteManagedAvatar(
    String path,
    Directory? avatarDir,
  ) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      if (avatarDir != null) {
        final dirPrefix = '${avatarDir.path}${Platform.pathSeparator}';
        if (!file.path.startsWith(dirPrefix)) {
          return;
        }
      }
      await file.delete();
    } catch (_) {
      // Best-effort cleanup of stale managed avatar files.
    }
  }

  static String _extractSafeExtension(String path) {
    final sepIndex = math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    final fileName = sepIndex >= 0 ? path.substring(sepIndex + 1) : path;
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex > 0 && dotIndex < fileName.length - 1) {
      final candidate = fileName.substring(dotIndex + 1).toLowerCase();
      if (_allowedExtensions.contains(candidate)) {
        return candidate;
      }
    }
    return 'jpg';
  }

  static String _normalizeField(String value, int maxChars) {
    final trimmed = value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    final chars = trimmed.characters;
    if (chars.length <= maxChars) return trimmed;
    return chars.take(maxChars).toString();
  }
}

/// Quiet circular avatar widget displaying the local managed avatar image
/// or a crisp hairline monogram fallback.
class YohakuUserAvatar extends StatelessWidget {
  const YohakuUserAvatar({
    super.key,
    required this.profile,
    required this.colors,
    this.size = 44,
  });

  final UserProfile profile;
  final YohakuColors colors;
  final double size;

  @override
  Widget build(BuildContext context) {
    final avatarPath = profile.avatarPath;
    final File? avatarFile = (avatarPath != null && avatarPath.isNotEmpty)
        ? File(avatarPath)
        : null;
    final hasFile = avatarFile != null && avatarFile.existsSync();
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final cachePx = (size * math.max(3.0, dpr)).round().clamp(96, 512);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.accentSoft,
        border: Border.all(
          color: colors.divider,
          width: YohakuSpacing.hairline,
        ),
      ),
      child: ClipOval(
        child: hasFile
            ? Image.file(
                avatarFile,
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: cachePx,
                cacheHeight: cachePx,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => _buildMonogram(),
              )
            : _buildMonogram(),
      ),
    );
  }

  Widget _buildMonogram() {
    final name = profile.effectiveName;
    final firstChar = name.characters.isEmpty
        ? 'Y'
        : name.characters.first.toUpperCase();
    return Center(
      child: Text(
        firstChar,
        style: TextStyle(
          fontFamily: YohakuTypography.displayHandwritten,
          fontFamilyFallback: YohakuTypography.cjkFallback,
          fontSize: size * 0.44,
          fontWeight: FontWeight.w700,
          height: 1.0,
          color: colors.accent,
        ),
      ),
    );
  }
}

/// Opens a clean flat modal bottom sheet for editing the local reader profile.
Future<void> showYohakuProfileEditorSheet({
  required BuildContext context,
  required UserProfileStore profileStore,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _YohakuProfileEditorSheet(profileStore: profileStore),
  );
}

class _YohakuProfileEditorSheet extends StatefulWidget {
  const _YohakuProfileEditorSheet({required this.profileStore});

  final UserProfileStore profileStore;

  @override
  State<_YohakuProfileEditorSheet> createState() =>
      _YohakuProfileEditorSheetState();
}

class _YohakuProfileEditorSheetState extends State<_YohakuProfileEditorSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _bioController;
  bool _pickingAvatar = false;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final initial = widget.profileStore.profile;
    _nameController = TextEditingController(text: initial.displayName);
    _bioController = TextEditingController(text: initial.bio);
    widget.profileStore.addListener(_onProfileChanged);
  }

  @override
  void dispose() {
    widget.profileStore.removeListener(_onProfileChanged);
    _nameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  void _onProfileChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pickAvatar() async {
    if (_pickingAvatar || _saving) return;
    setState(() {
      _pickingAvatar = true;
      _errorText = null;
    });
    final documents = BookDocuments();
    BookDocumentSelection? selection;
    try {
      selection = await documents.pickImage();
      final selectedPath = selection?.path;
      if (selectedPath != null && selectedPath.isNotEmpty) {
        await widget.profileStore.setAvatarFromFile(selectedPath);
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _errorText = error.message ?? '无法打开图片选择器';
        });
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() {
          _errorText = '当前平台暂不支持选择本地图片';
        });
      }
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _errorText = error.message;
        });
      }
    } on FileSystemException catch (error) {
      if (mounted) {
        setState(() {
          _errorText = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorText = '更新头像失败，请重试';
        });
      }
    } finally {
      if (selection != null) {
        try {
          await documents.releaseBooks(<BookDocumentSelection>[selection]);
        } catch (_) {
          // Best-effort cleanup of temporary picker copy.
        }
      }
      if (mounted) {
        setState(() => _pickingAvatar = false);
      }
    }
  }

  Future<void> _removeAvatar() async {
    if (_pickingAvatar || _saving) return;
    setState(() => _errorText = null);
    await widget.profileStore.clearAvatar();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errorText = null;
    });
    try {
      await widget.profileStore.updateProfile(
        displayName: _nameController.text,
        bio: _bioController.text,
      );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _errorText = '保存失败，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    final profile = widget.profileStore.profile;
    final hasAvatar =
        profile.avatarPath != null && profile.avatarPath!.isNotEmpty;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          YohakuSpacing.pageHorizontal,
          YohakuSpacing.lg,
          YohakuSpacing.pageHorizontal,
          YohakuSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 32,
                height: 3,
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: YohakuSpacing.lg),
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Profile',
                        style: YohakuTypography.sectionLabel(colors.mutedText),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '编辑个人信息',
                        style: YohakuTypography.pageTitleZh(
                          colors.primaryText,
                        ).copyWith(fontSize: 19),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.secondaryText,
                  ),
                  child: const Text('取消'),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.lg),
            Divider(
              height: YohakuSpacing.hairline,
              thickness: YohakuSpacing.hairline,
              color: colors.divider,
            ),
            const SizedBox(height: YohakuSpacing.xl),
            Row(
              children: <Widget>[
                GestureDetector(
                  onTap: _pickingAvatar ? null : _pickAvatar,
                  child: Stack(
                    alignment: Alignment.bottomRight,
                    children: <Widget>[
                      YohakuUserAvatar(
                        profile: profile,
                        colors: colors,
                        size: 64,
                      ),
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.surface,
                          border: Border.all(
                            color: colors.divider,
                            width: YohakuSpacing.hairline,
                          ),
                        ),
                        child: Icon(
                          Icons.photo_outlined,
                          size: 13,
                          color: colors.accent,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: YohakuSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '点击头像更换图片',
                        style: YohakuTypography.body(
                          colors.primaryText,
                          size: 14.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '仅保存于本机，用于阅读卡片展示',
                        style: YohakuTypography.caption(colors.mutedText),
                      ),
                      if (hasAvatar) ...<Widget>[
                        const SizedBox(height: 6),
                        GestureDetector(
                          onTap: _pickingAvatar ? null : _removeAvatar,
                          child: Text(
                            '移除头像',
                            style: YohakuTypography.caption(colors.danger),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: YohakuSpacing.xl),
            Text('昵称', style: YohakuTypography.caption(colors.secondaryText)),
            const SizedBox(height: 4),
            TextField(
              controller: _nameController,
              maxLength: UserProfileStore.maxDisplayNameLength,
              textInputAction: TextInputAction.next,
              style: YohakuTypography.body(colors.primaryText, size: 15.5),
              decoration: InputDecoration(
                hintText: 'Yohaku Reader',
                counterStyle: YohakuTypography.monoSmall(
                  colors.mutedText,
                  size: 11,
                ),
              ),
            ),
            const SizedBox(height: YohakuSpacing.md),
            Text(
              '个性签名（选填）',
              style: YohakuTypography.caption(colors.secondaryText),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: _bioController,
              maxLength: UserProfileStore.maxBioLength,
              maxLines: 2,
              minLines: 1,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              style: YohakuTypography.body(colors.primaryText, size: 15),
              decoration: InputDecoration(
                hintText: '留白处，静心读一本书',
                counterStyle: YohakuTypography.monoSmall(
                  colors.mutedText,
                  size: 11,
                ),
              ),
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: YohakuSpacing.sm),
              Text(_errorText!, style: YohakuTypography.caption(colors.danger)),
            ],
            const SizedBox(height: YohakuSpacing.xl),
            SizedBox(
              height: 44,
              child: FilledButton(
                onPressed: _saving || _pickingAvatar ? null : _save,
                child: Text(
                  _saving ? '保存中…' : '保存',
                  style: YohakuTypography.body(
                    Theme.of(context).colorScheme.onPrimary,
                    size: 15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
