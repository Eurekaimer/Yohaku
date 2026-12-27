import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yohaku/engine/app_language.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ChineseText.prepare);
  const tw = Locale('zh', 'TW');

  test('reader preserves UTF-16 offsets and image markers', () async {
    final paragraphs = ['A𠀀头发与发展㓆发', '[插图]', '<!--image-->头发', ''];
    expect(await ChineseText.readerParagraphs(paragraphs, tw), [
      'A𠀀頭髮與發展㓆發',
      '[插图]',
      '<!--image-->头发',
      '',
    ]);
    expect(ChineseText.convert('㓆', tw), '𠗣');
  });

  testWidgets('changing locale updates visible text and semantics together', (
    tester,
  ) async {
    Widget label(Locale locale) => Localizations(
      locale: locale,
      delegates: const [DefaultWidgetsLocalizations.delegate],
      child: const AppText('头发', semanticsLabel: '发展'),
    );
    await tester.pumpWidget(label(const Locale('zh', 'CN')));
    expect(find.text('头发'), findsOneWidget);
    await tester.pumpWidget(label(tw));
    expect(find.text('頭髮'), findsOneWidget);
    expect(tester.widget<Text>(find.byType(Text)).semanticsLabel, '發展');
  });
}
