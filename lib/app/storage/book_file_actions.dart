import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;

import '../../engine/book_documents.dart';
import '../../engine/catalog.dart';
import '../../engine/local_books.dart';
import '../../engine/local_platform.dart';

/// Metadata describing a genuine, app-managed original book file on disk.
class BookFileInfo {
  const BookFileInfo({
    required this.path,
    required this.fileName,
    required this.mimeType,
    required this.format,
    required this.sizeBytes,
    required this.sha256,
    required this.isCopiedOriginal,
  });

  /// Absolute path to the managed original file (`<bookDir>/original`).
  final String path;

  /// Original file name preserved at import time.
  final String fileName;

  /// Accurate MIME type derived from [fileName].
  final String mimeType;

  /// Lowercase file extension without leading dot (e.g. `epub`, `txt`).
  final String format;

  /// Actual byte size on disk.
  final int sizeBytes;

  /// Lowercase 64-character SHA-256 hex digest of the file bytes.
  final String sha256;

  /// Whether the file is an in-app copied original rather than an external link.
  final bool isCopiedOriginal;
}

/// Display metadata only; never grants permission to export a file.
class BookStorageLocation {
  const BookStorageLocation({
    required this.path,
    required this.fileName,
    required this.linked,
    required this.exists,
    required this.sizeBytes,
    required this.sha256,
  });

  final String path;
  final String fileName;
  final bool linked;
  final bool? exists;
  final int? sizeBytes;
  final String? sha256;

  String get format => BookFileActions.formatForName(fileName);
  String get mode => linked
      ? '外部文件链接'
      : exists == true
      ? '应用内受管副本'
      : '缺少原文件';
}

/// Inspection, content-addressed deduplication, export, and sharing for
/// app-managed original book files stored by [LocalBookStore].
abstract final class BookFileActions {
  /// Message returned when a book lacks a managed in-app original copy.
  static const missingOriginalMessage = '该书籍为旧版链接导入或缺少受管原文件，无法伪造导出，请重新导入完整原文件';

  static final RegExp _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');

  /// Extracts the lowercase extension without a leading dot, or `''` if absent.
  static String formatForName(String name) {
    final base = name.trim().replaceAll('\\', '/').split('/').last;
    final dot = base.lastIndexOf('.');
    if (dot < 0 || dot == base.length - 1) return '';
    return base.substring(dot + 1).toLowerCase();
  }

  /// Returns an accurate MIME type for an e-book or archive [name].
  static String mimeTypeForName(String name) => switch (formatForName(name)) {
    'epub' => 'application/epub+zip',
    'txt' => 'text/plain',
    'mobi' || 'prc' => 'application/x-mobipocket-ebook',
    'azw3' => 'application/vnd.amazon.mobi8-ebook',
    'azw' => 'application/vnd.amazon.ebook',
    'zip' => 'application/zip',
    _ => 'application/octet-stream',
  };

  /// Computes the lowercase SHA-256 hex digest of the file at [path] off the
  /// UI isolate using chunked streaming.
  static Future<String> computeFileSha256(String path) => Isolate.run(() async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  });

  static Future<BookStorageLocation> inspectStorageLocation(
    LocalBookStore store,
    int bookId,
  ) async {
    final root = store.directory.absolute.path;
    final source = await _readBookSource(root, bookId);
    final link = source?['linkedText'] ?? source?['linkedOriginal'];
    final linked = link is Map || store.isLinkedBook(bookId);
    final rawName = (link is Map ? link['name'] : null) ?? source?['name'];
    final name = rawName is String
        ? rawName.replaceAll('\\', '/').split('/').last
        : '';
    final digest = (link is Map ? link['digest'] : null) ?? source?['digest'];
    String? hash = digest is String && _sha256Pattern.hasMatch(digest)
        ? digest
        : null;
    final reference = link is Map ? link['reference'] : null;
    var path = linked
        ? (reference is String ? reference : '')
        : '$root/$bookId/original';
    bool? exists;
    int? size;
    if (linked) {
      if (link is Map && link['size'] is int) size = link['size'] as int;
      if (path.isNotEmpty) {
        try {
          final location = await BookDocuments.channel
              .invokeMapMethod<String, dynamic>('linkedStorageLocation', {
                'reference': path,
              });
          path = location?['path'] as String? ?? path;
          exists = location?['readable'] as bool?;
          final actual = location?['size'] as int?;
          if (actual != null && actual != size) hash = null;
          size = actual ?? size;
        } on PlatformException {
          exists = false;
        } on MissingPluginException {
          // Hosts without SAF can only show the saved reference.
        }
      }
    } else {
      final stat = await File(path).stat();
      exists = stat.type == FileSystemEntityType.file && stat.size > 0;
      if (exists) {
        size = stat.size;
        if (hash == null) {
          try {
            hash = await computeFileSha256(path);
          } on FileSystemException {
            exists = false;
          }
        }
      }
    }
    return BookStorageLocation(
      path: path,
      fileName: name,
      linked: linked,
      exists: exists,
      sizeBytes: size,
      sha256: hash,
    );
  }

  /// Inspects `<bookDir>/original` inside [store] for [bookId].
  ///
  /// Returns [BookFileInfo] only when a genuine, non-empty, in-app copied
  /// original file exists on disk alongside valid metadata. Returns `null` for
  /// legacy/linked entries, merged series, or missing originals—never
  /// fabricates a substitute file.
  static Future<BookFileInfo?> inspectOriginalFile(
    LocalBookStore store,
    int bookId,
  ) async {
    if (!isLocalBook(bookId) || store.isLinkedBook(bookId)) return null;

    final rootPath = store.directory.path;
    final source = await _readBookSource(rootPath, bookId);
    if (source == null ||
        source['linkedText'] != null ||
        source['linkedOriginal'] != null) {
      return null;
    }

    final rawName = source['name'];
    if (rawName is! String || rawName.trim().isEmpty) return null;
    final fileName = rawName.replaceAll('\\', '/').split('/').last.trim();
    if (fileName.isEmpty) return null;

    final originalFile = File('$rootPath/$bookId/original');
    final stat = await originalFile.stat();
    if (stat.type != FileSystemEntityType.file || stat.size <= 0) {
      return null;
    }

    final digest = await computeFileSha256(originalFile.path);
    return BookFileInfo(
      path: originalFile.path,
      fileName: fileName,
      mimeType: mimeTypeForName(fileName),
      format: formatForName(fileName),
      sizeBytes: stat.size,
      sha256: digest,
      isCopiedOriginal: true,
    );
  }

  /// Exports the genuine managed original file for [bookId] via the platform
  /// save picker. Never fabricates a file if the managed original is absent.
  static Future<({bool exported, String message})> exportOriginalFile(
    LocalBookStore store,
    int bookId,
  ) async {
    final info = await inspectOriginalFile(store, bookId);
    if (info == null) {
      return (exported: false, message: missingOriginalMessage);
    }
    try {
      final exported = await LocalPlatform.exportFile(
        sourcePath: info.path,
        fileName: info.fileName,
        mimeType: info.mimeType,
      );
      return exported
          ? (exported: true, message: '已导出原文件：${info.fileName}')
          : (exported: false, message: '已取消导出');
    } on PlatformException catch (error) {
      return (exported: false, message: error.message ?? '导出原文件失败，请重试');
    }
  }

  /// Shares the genuine managed original file for [bookId] via the platform
  /// share sheet. Never fabricates a file if the managed original is absent.
  static Future<({bool shared, String message})> shareOriginalFile(
    LocalBookStore store,
    int bookId,
  ) async {
    final info = await inspectOriginalFile(store, bookId);
    if (info == null) {
      return (shared: false, message: missingOriginalMessage);
    }
    try {
      final shared = await LocalPlatform.shareFile(
        sourcePath: info.path,
        fileName: info.fileName,
        mimeType: info.mimeType,
      );
      return shared
          ? (shared: true, message: '已打开分享面板：${info.fileName}')
          : (shared: false, message: '未完成分享');
    } on PlatformException catch (error) {
      return (shared: false, message: error.message ?? '分享原文件失败，请重试');
    }
  }

  /// Finds an existing book in [store] whose stored content SHA-256 digest
  /// matches [sha256Hex]. Matching is strictly by content digest, never by
  /// filename or title.
  static Future<Novel?> findDuplicateBySha256(
    LocalBookStore store,
    String sha256Hex,
  ) async {
    final normalized = sha256Hex.trim().toLowerCase();
    if (!_sha256Pattern.hasMatch(normalized)) return null;

    final rootPath = store.directory.path;
    final candidateId =
        localBookIdStart |
        (int.parse(normalized.substring(0, 8), radix: 16) & 0x1fffffff);
    if (store.contains(candidateId)) {
      final source = await _readBookSource(rootPath, candidateId);
      final digest = source?['digest'];
      if (digest is String && digest.toLowerCase() == normalized) {
        return store.book(candidateId);
      }
    }

    final remainingIds = [
      for (final book in store.originals)
        if (book.id != candidateId) book.id,
    ];
    if (remainingIds.isEmpty) return null;

    final matchedId = await Isolate.run(() async {
      for (final id in remainingIds) {
        final source = await _readBookSource(rootPath, id);
        final digest = source?['digest'];
        if (digest is String && digest.toLowerCase() == normalized) {
          return id;
        }
      }
      return null;
    });
    return matchedId == null ? null : store.book(matchedId);
  }

  static Future<Map<String, dynamic>?> _readBookSource(
    String rootPath,
    int bookId,
  ) async {
    final metadata = File('$rootPath/$bookId/book.json');
    try {
      final stat = await metadata.stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size <= 0 ||
          stat.size > 4 * 1024 * 1024) {
        return null;
      }
      final decoded = jsonDecode(await metadata.readAsString());
      if (decoded is! Map) return null;
      final source = decoded['source'];
      if (source is! Map) return null;
      return Map<String, dynamic>.from(source);
    } catch (_) {
      return null;
    }
  }
}
