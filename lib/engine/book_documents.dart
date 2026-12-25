import 'package:flutter/services.dart';

class BookDocumentSelection {
  const BookDocumentSelection({
    required this.name,
    this.path,
    this.error,
    this.originReference,
    this.originName,
  }) : token = null,
       reference = null,
       assert((path == null) != (error == null));
  const BookDocumentSelection.pending({required this.name, required this.token})
    : path = null,
      reference = null,
      originReference = null,
      originName = null,
      error = null;
  const BookDocumentSelection.linked({
    required this.name,
    required this.reference,
  }) : path = null,
       token = null,
       originReference = null,
       originName = null,
       error = null;
  final String name;
  final String? path, error, token, reference;
  final String? originReference, originName;

  factory BookDocumentSelection.fromMap(Map<dynamic, dynamic> value) =>
      value['reference'] is String
      ? BookDocumentSelection.linked(
          name: value['name'] as String,
          reference: value['reference'] as String,
        )
      : value['token'] is String
      ? BookDocumentSelection.pending(
          name: value['name'] as String,
          token: value['token'] as String,
        )
      : BookDocumentSelection(
          name: value['name'] as String,
          path: value['path'] as String?,
          error: value['error'] as String?,
        );
}

class BookDocuments {
  BookDocuments();
  static const channel = MethodChannel('org.mewx.wenku8/book_documents');

  static Future<List<({String name, String? path, String? error})>>
  _prepareNative(String name, String path) async {
    final values = await channel.invokeListMethod<dynamic>('prepareBook', {
      'name': name,
      'path': path,
    });
    return [
      for (final value in values ?? const [])
        (
          name: value['name'] as String,
          path: value['path'] as String?,
          error: value['error'] as String?,
        ),
    ];
  }

  Future<BookDocumentSelection?> pickImage() async {
    final value = await channel.invokeMapMethod<String, dynamic>('pickImage');
    return value == null
        ? null
        : BookDocumentSelection(
            name: value['name'] as String,
            path: value['path'] as String,
          );
  }

  Future<BookDocumentSelection?> pickFont() async {
    final value = await channel.invokeMapMethod<String, dynamic>('pickFont');
    return value == null
        ? null
        : BookDocumentSelection(
            name: value['name'] as String,
            path: value['path'] as String,
          );
  }

  /// Copies the chosen dictionary files into controlled temporary storage.
  /// The dictionary repository must commit its own copies, then release these
  /// selections; no external URI grant is retained as a dictionary location.
  /// Hosts accept at most 64 files and stream no more than 512 MiB per file.
  Future<List<BookDocumentSelection>> pickDictionaryFiles() async {
    final values = await channel.invokeListMethod<dynamic>(
      'pickDictionaryFiles',
    );
    return [
      for (final value in values ?? const [])
        BookDocumentSelection.fromMap(value as Map<dynamic, dynamic>),
    ];
  }

  Future<BookDocumentSelection?> pickTextReference() async {
    final value = await channel.invokeMapMethod<String, dynamic>(
      'pickTextReference',
    );
    return value == null ? null : BookDocumentSelection.fromMap(value);
  }

  Future<BookDocumentSelection?> pickOriginalReference() async {
    final value = await channel.invokeMapMethod<String, dynamic>(
      'pickOriginalReference',
    );
    return value == null ? null : BookDocumentSelection.fromMap(value);
  }

  Future<List<BookDocumentSelection>> pickBooks() async {
    final values = await channel.invokeListMethod<dynamic>('pickBooks');
    return [
      for (final value in values ?? const [])
        BookDocumentSelection(
          name: value['name'] as String,
          path: value['path'] as String?,
          error: value['error'] as String?,
        ),
    ];
  }

  Future<List<BookDocumentSelection>> pickCopiesForImport() async {
    final values = await channel.invokeListMethod<dynamic>('pickBooks', {
      'deferred': true,
    });
    return [
      for (final value in values ?? const [])
        BookDocumentSelection.fromMap(value),
    ];
  }

  Future<BookDocumentSelection> stageForImport(
    BookDocumentSelection book,
  ) async {
    if (book.token == null) return book;
    final value = (await channel.invokeMapMethod<String, dynamic>(
      'stageImportBook',
      {'token': book.token},
    ))!;
    return BookDocumentSelection.fromMap(value);
  }

  Future<void> releaseBooks(Iterable<BookDocumentSelection> books) async {
    final selections = books.toList();
    await channel.invokeMethod<void>('releaseBooks', {
      'paths': selections
          .map((book) => book.path)
          .whereType<String>()
          .toSet()
          .toList(),
      if (selections.any((book) => book.token != null))
        'tokens': selections
            .map((book) => book.token)
            .whereType<String>()
            .toSet()
            .toList(),
    });
  }

  /// Existing TXT/EPUB callers keep their original, platform-independent path.
  /// MOBI is reconstructed as EPUB and ZIP yields a batch of staged originals.
  Future<List<BookDocumentSelection>> prepareBook(
    BookDocumentSelection book,
  ) async {
    if (book.error != null ||
        book.path == null && book.reference == null ||
        RegExp(r'\.(txt|epub)$', caseSensitive: false).hasMatch(book.name)) {
      return [book];
    }
    try {
      final List<({String name, String? path, String? error})> values;
      if (book.reference != null) {
        final converted = await channel.invokeListMethod<dynamic>(
          'prepareLinkedDocument',
          {'name': book.name, 'reference': book.reference},
        );
        values = [
          for (final value in converted ?? const [])
            (
              name: value['name'] as String,
              path: value['path'] as String?,
              error: value['error'] as String?,
            ),
        ];
      } else {
        values = await _prepareNative(book.name, book.path!);
      }
      return [
        for (final value in values)
          BookDocumentSelection(
            name: value.name,
            path: value.path,
            error: value.error,
            originReference: book.reference,
            originName: book.reference == null ? null : book.name,
          ),
      ];
    } on PlatformException catch (failure) {
      return [
        BookDocumentSelection(
          name: book.name,
          error: failure.message ?? '无法解析这本书',
        ),
      ];
    }
  }

  Future<String> decodeText(String path, {String encoding = 'auto'}) async =>
      (await channel.invokeMethod<String>('decodeText', {
        'path': path,
        'encoding': encoding,
      }))!;
  Future<String> decodeTextFile(
    String path, {
    String encoding = 'auto',
  }) async => (await channel.invokeMethod<String>('decodeTextFile', {
    'path': path,
    'encoding': encoding,
  }))!;
}
