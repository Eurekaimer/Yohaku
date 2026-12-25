import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yohaku/core/storage/book_file_actions.dart';

void main() {
  group('BookFileActions.formatForName & mimeTypeForName', () {
    test('recognizes standard e-book and archive extensions', () {
      final cases = <(String name, String format, String mime)>[
        ('novel.epub', 'epub', 'application/epub+zip'),
        ('NOVEL.EPUB', 'epub', 'application/epub+zip'),
        ('story.txt', 'txt', 'text/plain'),
        ('classic.mobi', 'mobi', 'application/x-mobipocket-ebook'),
        ('legacy.prc', 'prc', 'application/x-mobipocket-ebook'),
        ('kindle.azw3', 'azw3', 'application/vnd.amazon.mobi8-ebook'),
        ('kindle_old.azw', 'azw', 'application/vnd.amazon.ebook'),
        ('bundle.zip', 'zip', 'application/zip'),
        ('document.pdf', 'pdf', 'application/octet-stream'),
        ('unknown.fb2', 'fb2', 'application/octet-stream'),
        ('no_extension', '', 'application/octet-stream'),
        ('trailing_dot.', '', 'application/octet-stream'),
      ];

      for (final (name, expectedFormat, expectedMime) in cases) {
        expect(
          BookFileActions.formatForName(name),
          expectedFormat,
          reason: 'formatForName($name)',
        );
        expect(
          BookFileActions.mimeTypeForName(name),
          expectedMime,
          reason: 'mimeTypeForName($name)',
        );
      }
    });

    test(
      'handles Chinese & Japanese filenames and path prefixes accurately',
      () {
        final cjkCases = <(String name, String format, String mime)>[
          ('三体·死神永生.epub', 'epub', 'application/epub+zip'),
          ('雪国（川端康成）.txt', 'txt', 'text/plain'),
          ('吾輩は猫である.mobi', 'mobi', 'application/x-mobipocket-ebook'),
          ('人間失格_完全版.azw3', 'azw3', 'application/vnd.amazon.mobi8-ebook'),
          ('軽小説アーカイブ.zip', 'zip', 'application/zip'),
          ('无后缀中文书名', '', 'application/octet-stream'),
          (
            '/storage/emulated/0/Books/紅楼夢.EPUB',
            'epub',
            'application/epub+zip',
          ),
          (r'C:\図書館\こころ.TxT', 'txt', 'text/plain'),
        ];

        for (final (name, expectedFormat, expectedMime) in cjkCases) {
          expect(
            BookFileActions.formatForName(name),
            expectedFormat,
            reason: 'formatForName($name)',
          );
          expect(
            BookFileActions.mimeTypeForName(name),
            expectedMime,
            reason: 'mimeTypeForName($name)',
          );
        }
      },
    );
  });

  group('BookFileActions.computeFileSha256', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yohaku_sha256_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('matches crypto.sha256 for a typical UTF-8 file', () async {
      final bytes = Uint8List.fromList(
        utf8.encode('余白 Yohaku — 国境の長いトンネルを抜けると雪国であった。\n'),
      );
      final file = File('${tempDir.path}/sample.txt');
      await file.writeAsBytes(bytes, flush: true);

      final actual = await BookFileActions.computeFileSha256(file.path);
      final expected = sha256.convert(bytes).toString();
      expect(actual, expected);
      expect(actual, matches(RegExp(r'^[a-f0-9]{64}$')));
    });

    test('handles empty 0-byte file identically to crypto.sha256', () async {
      final file = File('${tempDir.path}/empty.epub');
      await file.writeAsBytes(const <int>[], flush: true);

      final actual = await BookFileActions.computeFileSha256(file.path);
      final expected = sha256.convert(const <int>[]).toString();
      expect(actual, expected);
      expect(
        actual,
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test(
      'handles multi-chunk binary file identically to crypto.sha256',
      () async {
        // 300 KiB ensures multiple stream chunks are read across the isolate boundary.
        final bytes = Uint8List(300 * 1024);
        for (var i = 0; i < bytes.length; i++) {
          bytes[i] = (i * 73 + (i >> 8) * 19 + 7) & 0xFF;
        }
        final file = File('${tempDir.path}/large_book.epub');
        await file.writeAsBytes(bytes, flush: true);

        final actual = await BookFileActions.computeFileSha256(file.path);
        final expected = sha256.convert(bytes).toString();
        expect(actual, expected);
      },
    );
  });
}
