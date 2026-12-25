import '../../engine/book_search.dart';
import '../../engine/catalog.dart';
import '../../engine/local_books.dart';

/// Purely offline [NovelRepository] backed exclusively by [LocalBookStore].
///
/// Performs zero network I/O and exposes no remote catalog or cache layer.
class LocalNovelRepository implements NovelRepository {
  const LocalNovelRepository(this.local);

  /// The underlying durable local book store.
  final LocalBookStore local;

  /// Opens the application's local book store and wraps it in a repository.
  static Future<LocalNovelRepository> open() async =>
      LocalNovelRepository(await LocalBookStore.forApp());

  /// Current visible library books (standalone originals and merged series).
  List<Novel> get books => local.books;

  /// Returns the local [Novel] matching [id], or `null` if absent.
  Novel? localBookOf(int id) => local.book(id);

  /// Reloads library metadata, series, and custom covers from disk.
  Future<void> refresh() => local.load();

  @override
  Future<List<Novel>> list() async => local.books;

  @override
  Future<Novel?> find(int id) async => local.book(id);

  @override
  Future<List<Novel>> search(String query) async {
    final pattern = BookSearch(query);
    return local.books
        .where(
          (novel) => pattern.matches(
            title: novel.title,
            author: novel.author,
            tags: novel.genre,
            summary: novel.summary,
            id: '${novel.id}',
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<Novel> detail(Novel novel) async => local.book(novel.id) ?? novel;

  @override
  Future<List<NovelChapter>> chapters(int id) async =>
      local.book(id)?.chapters ?? const [];

  @override
  Future<String> chapterContent(int novelId, NovelChapter chapter) =>
      local.chapterContent(novelId, chapter);

  @override
  Future<NovelPage> browse({
    NovelSort sort = NovelSort.lastUpdate,
    int page = 1,
    bool refresh = false,
  }) async {
    if (refresh) await this.refresh();
    final items = sort == NovelSort.fullFlag
        ? local.books.where((book) => book.isComplete).toList(growable: false)
        : local.books;
    return NovelPage.fromItems(items, page);
  }

  @override
  Future<NovelPage> searchPage(
    String query, {
    int page = 1,
    bool refresh = false,
  }) async {
    if (refresh) await this.refresh();
    return NovelPage.fromItems(await search(query), page);
  }

  @override
  Future<NovelPage> authorPage(
    String author, {
    int page = 1,
    bool refresh = false,
  }) async {
    if (refresh) await this.refresh();
    final matches = local.books
        .where((book) => sameNovelAuthor(book.author, author))
        .toList(growable: false);
    return NovelPage.fromItems(matches, page);
  }

  @override
  Future<NovelPage> searchFilteredPage(
    String query, {
    BookSearchField field = BookSearchField.all,
    int page = 1,
    bool refresh = false,
  }) async {
    if (refresh) await this.refresh();
    if (field == BookSearchField.all) {
      return NovelPage.fromItems(await search(query), page);
    }
    final pattern = BookSearch(query, field: field);
    final matches = local.books
        .where(
          (book) => pattern.matches(
            title: book.title,
            author: book.author,
            tags: book.genre,
            summary: book.summary,
            id: '${book.id}',
          ),
        )
        .toList(growable: false);
    return NovelPage.fromItems(matches, page);
  }
}
