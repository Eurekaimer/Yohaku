export 'dictionary_sheet.dart';
export 'dictionary_store.dart';
export 'reader_text_picker.dart';

/// Offline-only reader: external online dictionary URLs are disabled.
Uri? readerDictionaryUri(String selectedText) => null;

Future<bool> launchReaderDictionary(String selectedText) async => false;
