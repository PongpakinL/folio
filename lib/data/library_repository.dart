import 'package:sqflite/sqflite.dart';

import '../models/bookmark.dart';
import '../models/pdf_book.dart';
import '../services/saf_service.dart';
import 'app_database.dart';

class SyncResult {
  const SyncResult({
    required this.books,
    required this.removedBooks,
  });

  final List<PdfBook> books;
  final List<PdfBook> removedBooks;
}

class LibraryRepository {
  LibraryRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  Future<List<PdfBook>> getAllBooks() async {
    final db = await _appDatabase.database;
    final rows = await db.query('books');
    return rows.map(PdfBook.fromMap).toList();
  }

  Future<PdfBook?> getBook(String bookId) async {
    final db = await _appDatabase.database;
    final rows = await db.query(
      'books',
      where: 'id = ?',
      whereArgs: [bookId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return PdfBook.fromMap(rows.first);
  }

  /// Synchronizes the SQLite index with the latest recursive SAF scan.
  /// Preserves reading progress, zoom, and bookmarks for existing files,
  /// invalidates thumbnails if file metadata changed, and removes deleted files.
  Future<SyncResult> syncScannedFiles(List<ScannedPdfFile> scannedFiles) async {
    final db = await _appDatabase.database;
    final existingRows = await db.query('books');
    final existingById = {
      for (final row in existingRows)
        row['id'] as String: PdfBook.fromMap(row),
    };

    final seenIds = <String>{};
    final removedBooks = <PdfBook>[];

    await db.transaction((txn) async {
      for (final file in scannedFiles) {
        final id = bookIdFromUri(file.uri);
        seenIds.add(id);
        final existing = existingById[id];

        if (existing == null) {
          final book = PdfBook(
            id: id,
            uri: file.uri,
            fileName: file.name,
            title: file.displayTitle,
            folderPath: file.folderPath,
            sizeBytes: file.sizeBytes,
            lastModified: file.lastModified,
          );
          await txn.insert(
            'books',
            book.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          final fileChanged = existing.lastModified != file.lastModified ||
              existing.sizeBytes != file.sizeBytes;
          final updated = existing.copyWith(
            uri: file.uri,
            fileName: file.name,
            title: file.displayTitle,
            folderPath: file.folderPath,
            sizeBytes: file.sizeBytes,
            lastModified: file.lastModified,
            clearThumbnailPath: fileChanged,
            pageCount: fileChanged ? 0 : existing.pageCount,
          );
          await txn.update(
            'books',
            updated.toMap(),
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      for (final entry in existingById.entries) {
        if (!seenIds.contains(entry.key)) {
          removedBooks.add(entry.value);
          await txn.delete(
            'books',
            where: 'id = ?',
            whereArgs: [entry.key],
          );
        }
      }
    });

    final books = await getAllBooks();
    return SyncResult(books: books, removedBooks: removedBooks);
  }

  Future<void> updateReadingProgress({
    required String bookId,
    required int currentPage,
    required int pageCount,
    required double lastZoom,
    int? lastReadAt,
  }) async {
    final db = await _appDatabase.database;
    await db.update(
      'books',
      {
        'current_page': currentPage,
        if (pageCount > 0) 'page_count': pageCount,
        'last_zoom': lastZoom,
        'last_read_at': lastReadAt ?? DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<void> updateThumbnailAndPageCount({
    required String bookId,
    required String thumbnailPath,
    required int pageCount,
  }) async {
    final db = await _appDatabase.database;
    await db.update(
      'books',
      {
        'thumbnail_path': thumbnailPath,
        if (pageCount > 0) 'page_count': pageCount,
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  /// Clears the opened/recent history and reading progress for all books.
  Future<void> clearRecents() async {
    final db = await _appDatabase.database;
    await db.update('books', {
      'last_read_at': null,
      'current_page': 1,
      'last_zoom': 1.0,
    });
  }

  Future<List<PdfBookmark>> getBookmarks(String bookId) async {
    final db = await _appDatabase.database;
    final rows = await db.query(
      'bookmarks',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'page_number ASC',
    );
    return rows.map(PdfBookmark.fromMap).toList();
  }

  /// Toggles a bookmark on [pageNumber]. Returns `true` if added, `false` if removed.
  Future<bool> toggleBookmark({
    required String bookId,
    required int pageNumber,
    String? label,
  }) async {
    final db = await _appDatabase.database;
    final existing = await db.query(
      'bookmarks',
      where: 'book_id = ? AND page_number = ?',
      whereArgs: [bookId, pageNumber],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      await db.delete(
        'bookmarks',
        where: 'book_id = ? AND page_number = ?',
        whereArgs: [bookId, pageNumber],
      );
      return false;
    }

    final bookmark = PdfBookmark(
      bookId: bookId,
      pageNumber: pageNumber,
      label: label ?? 'Page $pageNumber',
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await db.insert('bookmarks', bookmark.toMap());
    return true;
  }

  Future<void> deleteBookmark(int bookmarkId) async {
    final db = await _appDatabase.database;
    await db.delete(
      'bookmarks',
      where: 'id = ?',
      whereArgs: [bookmarkId],
    );
  }
}
