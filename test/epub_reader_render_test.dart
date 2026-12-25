import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yohaku/app/storage/local_novel_repository.dart';
import 'package:yohaku/app/profile/user_profile_store.dart';
import 'package:yohaku/app/statistics/reading_session_store.dart';
import 'package:yohaku/engine/library_state.dart';
import 'package:yohaku/engine/local_books.dart';
import 'package:yohaku/main.dart';
import 'package:yohaku/engine/pages.dart';
import 'package:yohaku/engine/reader_preferences.dart';

const _chinese = '窗外的雪渐渐停了。';
const _english = 'The snow stopped.';

List<int> _epub() {
  final archive = Archive()
    ..addFile(
      ArchiveFile.string('mimetype', 'application/epub+zip')
        ..compression = CompressionType.none,
    )
    ..addFile(
      ArchiveFile.string('META-INF/container.xml', '''
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>'''),
    )
    ..addFile(
      ArchiveFile.string('OEBPS/content.opf', '''
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Snowfall</dc:title><dc:language>zh</dc:language><dc:identifier id="id">snowfall</dc:identifier>
  </metadata>
  <manifest><item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest>
  <spine toc="toc"><itemref idref="ch1"/></spine>
</package>'''),
    )
    ..addFile(
      ArchiveFile.string('OEBPS/toc.ncx', '''
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head><meta name="dtb:uid" content="snowfall"/></head><docTitle><text>Snowfall</text></docTitle>
  <navMap><navPoint id="first" playOrder="1"><navLabel><text>Winter</text></navLabel><content src="ch1.xhtml"/></navPoint></navMap>
</ncx>'''),
    )
    ..addFile(
      ArchiveFile.string('OEBPS/ch1.xhtml', '''
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Winter</title></head>
<body><h1>Winter</h1><p>$_chinese</p><p>$_english</p></body></html>'''),
    );
  return ZipEncoder().encode(archive);
}

void main() {
  late Directory root;
  late LocalBookStore store;
  late LibraryState state;
  late ReadingSessionStore sessions;
  late UserProfileStore profile;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('epub_reader_');
    store = LocalBookStore(root);
    await store.load();
    final bytes = _epub();
    final staged = await File('${root.path}/import.source').writeAsBytes(bytes);
    final book = await store.importFile('Snowfall.epub', staged.path);
    await staged.delete();
    await store.load();
    expect((await store.original(book.id)).bytes, orderedEquals(bytes));
    final chapter = store.books.single.chapters.single;
    final body = await store.chapterContent(book.id, chapter);
    expect(body, contains(_chinese));
    expect(body, contains(_english));
    state = await LibraryState.load();
    sessions = await ReadingSessionStore.load();
    profile = UserProfileStore.inMemory();
  });

  tearDown(() async {
    profile.dispose();
    sessions.dispose();
    state.dispose();
    store.dispose();
    await root.delete(recursive: true);
  });

  for (final mode in [ReaderMode.scroll, ReaderMode.paged]) {
    for (final theme in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('EPUB body paints in ${mode.name} / ${theme.name}', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(412, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await state.setTheme(theme);
        expect(state.reduceMotion, isTrue);
        expect(state.readerPreferences.pageEffect, ReaderPageEffect.slide);
        await state.setReaderPreferences(
          state.readerPreferences.copyWith(mode: mode),
          persist: false,
        );
        final screen = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: screen,
            child: YohakuApp(
              state: state,
              repository: LocalNovelRepository(store),
              sessionStore: sessions,
              profileStore: profile,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Snowfall'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ReaderPage), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('reader-article-boundary'))),
          const Size(412, 860),
        );
        Finder paragraph(String text) =>
            find.textContaining(text, findRichText: true);
        for (
          var i = 0;
          i < 100 && paragraph(_chinese).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(screen),
        );
        final pixels = await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          } finally {
            image.dispose();
          }
        });
        for (final text in [_chinese, _english]) {
          final rect = tester
              .getRect(paragraph(text).first)
              .intersect(Offset.zero & boundary.size);
          expect(rect.isEmpty, isFalse);
          // Sample the composited screen, not just the article beneath the controls.
          var ink = 0, paper = 0;
          for (var y = rect.top.ceil(); y < rect.bottom.floor(); y++) {
            for (var x = rect.left.ceil(); x < rect.right.floor(); x++) {
              final offset = (y * boundary.size.width.toInt() + x) * 4;
              if (pixels!.getUint8(offset + 3) != 255) continue;
              final red = pixels.getUint8(offset);
              if (theme == ThemeMode.dark ? red > 150 : red < 110) ink++;
              if (theme == ThemeMode.dark ? red < 70 : red > 200) paper++;
            }
          }
          expect(ink, greaterThan(100), reason: text);
          expect(paper, greaterThan(100), reason: text);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
