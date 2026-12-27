import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum AppLanguage {
  system('跟随系统', null),
  simplified('简体中文', Locale('zh', 'CN')),
  hongKong('繁體中文 · 香港', Locale('zh', 'HK')),
  taiwan('繁體中文 · 台灣', Locale('zh', 'TW'));

  const AppLanguage(this.label, this.locale);
  final String label;
  final Locale? locale;
  static AppLanguage fromRecord(Object? value) =>
      values.firstWhere((v) => v.name == value, orElse: () => system);
}

Locale chineseLocale(Locale? locale) => Locale(
  'zh',
  locale?.countryCode == 'HK' || locale?.countryCode == 'MO'
      ? 'HK'
      : locale?.countryCode == 'TW' || locale?.scriptCode == 'Hant'
      ? 'TW'
      : 'CN',
);

/// Offline OpenCC dictionary conversion. Text is converted once per bounded
/// cache entry, never in a painter or on a scroll/animation callback.
abstract final class ChineseText {
  static Future<void>? _loading;
  static Map<String, _Lexicon> _lexicons = {};
  static final _cache = <(String, bool, String), String>{};
  static int _cacheUnits = 0;
  static Future<_Lexicon>? _searchLexicon;

  /// Normalize queries for the simplified catalogue, not the user's stored
  /// book text or display preference. Dictionaries load only on first search.
  static Future<String> searchQuery(String source) async {
    if (!RegExp(r'[\u3400-\u9fff]').hasMatch(source)) return source;
    final lexicon = await (_searchLexicon ??= () async {
      const names = ['TSPhrases', 'TSCharacters'];
      final sources = await Future.wait([
        for (final name in names)
          rootBundle.loadString('assets/opencc/$name.txt'),
      ]);
      return compute(_readLexicon, sources);
    }());
    return lexicon.convert(source);
  }

  static Future<List<String>> readerParagraphs(
    List<String> paragraphs,
    Locale locale,
  ) async {
    final region = chineseLocale(locale).countryCode!;
    if (region == 'CN') return paragraphs;
    final job = (paragraphs: paragraphs, region: region, lexicons: _lexicons);
    if (paragraphs.fold<int>(0, (sum, p) => sum + p.length) > 32 * 1024) {
      return compute(_readerParagraphs, job);
    }
    return _readerParagraphs(job);
  }

  static Future<void> prepare() => _loading ??= () async {
    const names = [
      'STCharacters',
      'STPhrases',
      'TWVariants',
      'HKVariants',
      'TWPhrasesIT',
      'TWPhrasesName',
      'TWPhrasesOther',
    ];
    final sources = await Future.wait(
      names.map((n) => rootBundle.loadString('assets/opencc/$n.txt')),
    );
    _lexicons = await compute(_readLexicons, {
      for (var i = 0; i < names.length; i++) names[i]: sources[i],
    });
  }();

  static String convert(String source, Locale locale, {bool reader = false}) {
    final region = chineseLocale(locale).countryCode!;
    if (region == 'CN' || source.isEmpty || _lexicons.isEmpty) return source;
    final key = (region, reader, source);
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit;
      return hit;
    }
    var text = _lexicons['standard']!.convert(source, preserveOffsets: reader);
    if (region == 'TW' && !reader) text = _lexicons['phrases']!.convert(text);
    text = _lexicons[region]!.convert(text, preserveOffsets: reader);
    if (source.length < 8192) {
      _cache[key] = text;
      _cacheUnits += source.length + text.length;
      while (_cache.length > 2048 || _cacheUnits > 256 * 1024) {
        final oldest = _cache.keys.first;
        _cacheUnits -= oldest.$3.length + _cache.remove(oldest)!.length;
      }
    }
    return text;
  }
}

List<String> _readerParagraphs(
  ({List<String> paragraphs, String region, Map<String, _Lexicon> lexicons})
  job,
) => [
  for (final text in job.paragraphs)
    text.trim() == '[插图]' ||
            text.trimLeft().startsWith('<!--image-->') ||
            job.lexicons.isEmpty
        ? text
        : job.lexicons[job.region]!.convert(
            job.lexicons['standard']!.convert(text, preserveOffsets: true),
            preserveOffsets: true,
          ),
];

class _Lexicon {
  final _characters = <int, String>{};
  final _phrases = <String, String>{};
  final _longest = <int, int>{};

  // Index by two UTF-16 units so ordinary prose rarely needs a substring.
  static int _prefix(String text, int i) =>
      (text.codeUnitAt(i) << 16) | text.codeUnitAt(i + 1);

  void add(String key, String value) {
    if (key.length == 1) {
      _characters[key.codeUnitAt(0)] ??= value;
      return;
    }
    _phrases[key] ??= value;
    final prefix = _prefix(key, 0);
    if ((_longest[prefix] ?? 0) < key.length) _longest[prefix] = key.length;
  }

  String convert(String input, {bool preserveOffsets = false}) {
    StringBuffer? out;
    var start = 0;
    for (var i = 0; i < input.length;) {
      String? value;
      var length = 1;
      if (_phrases.isNotEmpty && i + 1 < input.length) {
        final max = _longest[_prefix(input, i)];
        if (max != null) {
          length = max.clamp(1, input.length - i);
          for (; length > 1; length--) {
            value = _phrases[input.substring(i, i + length)];
            if (value != null && (!preserveOffsets || value.length == length)) {
              break;
            }
          }
        }
      }
      if (length == 1) value = _characters[input.codeUnitAt(i)];
      if (value == null || (preserveOffsets && value.length != length)) {
        i++;
        continue;
      }
      out ??= StringBuffer();
      if (start < i) out.write(input.substring(start, i));
      out.write(value);
      i += length;
      start = i;
    }
    if (out == null) return input;
    if (start < input.length) out.write(input.substring(start));
    return out.toString();
  }
}

_Lexicon _readLexicon(List<String> sources) {
  final lexicon = _Lexicon();
  for (final source in sources) {
    for (final line in source.split('\n')) {
      if (line.isEmpty || line.startsWith('#')) continue;
      final fields = line.trim().split('\t');
      if (fields.length != 2) continue;
      final forms = fields[1];
      final space = forms.indexOf(' ');
      lexicon.add(fields[0], space < 0 ? forms : forms.substring(0, space));
    }
  }
  return lexicon;
}

Map<String, _Lexicon> _readLexicons(Map<String, String> sources) {
  return {
    'standard': _readLexicon([sources['STPhrases']!, sources['STCharacters']!]),
    'TW': _readLexicon([sources['TWVariants']!]),
    'HK': _readLexicon([sources['HKVariants']!]),
    'phrases': _readLexicon([
      sources['TWPhrasesIT']!,
      sources['TWPhrasesName']!,
      sources['TWPhrasesOther']!,
    ]),
  };
}

String appText(BuildContext context, String value) => ChineseText.convert(
  value,
  Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN'),
);

/// All ordinary app labels share the locale; book source data stays unchanged.
class AppText extends StatelessWidget {
  const AppText(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  });
  final String data;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;

  @override
  Widget build(BuildContext context) => Text(
    appText(context, data),
    style: style,
    strutStyle: strutStyle,
    textAlign: textAlign,
    textDirection: textDirection,
    locale: locale,
    softWrap: softWrap,
    overflow: overflow,
    textScaler: textScaler,
    maxLines: maxLines,
    semanticsLabel: semanticsLabel == null
        ? null
        : appText(context, semanticsLabel!),
    textWidthBasis: textWidthBasis,
    textHeightBehavior: textHeightBehavior,
    selectionColor: selectionColor,
  );
}
