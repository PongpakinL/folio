import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_ereader/data/app_database.dart';
import 'package:pdf_ereader/data/library_repository.dart';
import 'package:pdf_ereader/services/saf_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late AppDatabase appDb;
  late LibraryRepository repo;

  setUp(() {
    appDb = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: inMemoryDatabasePath,
    );
    repo = LibraryRepository(appDb);
  });

  tearDown(() async {
    await appDb.close();
  });

  test('syncScannedFiles inserts, preserves progress, invalidates modified, and removes deleted', () async {
    const fileA = ScannedPdfFile(
      uri: 'content://tree/doc/1',
      name: 'Clean Architecture.pdf',
      folderPath: '',
      sizeBytes: 1024,
      lastModified: 1000,
    );
    const fileB = ScannedPdfFile(
      uri: 'content://tree/doc/2',
      name: 'Dune.pdf',
      folderPath: 'SciFi',
      sizeBytes: 2048,
      lastModified: 2000,
    );

    final firstSync = await repo.syncScannedFiles([fileA, fileB]);
    expect(firstSync.books.length, 2);
    expect(firstSync.removedBooks, isEmpty);

    final bookA = firstSync.books.firstWhere((b) => b.uri == fileA.uri);
    final bookB = firstSync.books.firstWhere((b) => b.uri == fileB.uri);
    expect(bookA.title, 'Clean Architecture');
    expect(bookB.folderPath, 'SciFi');

    // Save reading progress, thumbnail, and bookmark on bookA.
    await repo.updateReadingProgress(
      bookId: bookA.id,
      currentPage: 42,
      pageCount: 200,
      lastZoom: 1.5,
      lastReadAt: 5000,
    );
    await repo.updateThumbnailAndPageCount(
      bookId: bookA.id,
      thumbnailPath: '/tmp/thumb_a.png',
      pageCount: 200,
    );
    await repo.toggleBookmark(bookId: bookA.id, pageNumber: 42);
    await repo.toggleBookmark(bookId: bookB.id, pageNumber: 10);

    // Rescan: fileA unchanged, fileB removed, fileC added.
    const fileC = ScannedPdfFile(
      uri: 'content://tree/doc/3',
      name: 'Algorithms.pdf',
      folderPath: 'CS/Core',
      sizeBytes: 4096,
      lastModified: 3000,
    );

    final secondSync = await repo.syncScannedFiles([fileA, fileC]);
    expect(secondSync.books.length, 2);
    expect(secondSync.removedBooks.map((b) => b.uri), [fileB.uri]);

    final updatedA = secondSync.books.firstWhere((b) => b.uri == fileA.uri);
    expect(updatedA.currentPage, 42);
    expect(updatedA.lastZoom, 1.5);
    expect(updatedA.thumbnailPath, '/tmp/thumb_a.png');

    // Cascade delete should have removed bookB's bookmarks.
    expect(await repo.getBookmarks(bookB.id), isEmpty);
    expect((await repo.getBookmarks(bookA.id)).length, 1);

    // Modify fileA's timestamp -> thumbnail should be cleared while progress stays.
    const modifiedA = ScannedPdfFile(
      uri: 'content://tree/doc/1',
      name: 'Clean Architecture.pdf',
      folderPath: '',
      sizeBytes: 1500,
      lastModified: 9999,
    );
    final thirdSync = await repo.syncScannedFiles([modifiedA]);
    final reloadedA = thirdSync.books.single;
    expect(reloadedA.currentPage, 42);
    expect(reloadedA.thumbnailPath, isNull);
  });

  test('toggleBookmark adds, sorts, and removes bookmarks cleanly', () async {
    const file = ScannedPdfFile(
      uri: 'content://tree/doc/99',
      name: 'Notes.pdf',
      folderPath: '',
      sizeBytes: 512,
      lastModified: 100,
    );
    final sync = await repo.syncScannedFiles([file]);
    final bookId = sync.books.single.id;

    expect(await repo.toggleBookmark(bookId: bookId, pageNumber: 15), isTrue);
    expect(await repo.toggleBookmark(bookId: bookId, pageNumber: 3), isTrue);

    final bookmarks = await repo.getBookmarks(bookId);
    expect(bookmarks.map((b) => b.pageNumber), [3, 15]);

    expect(await repo.toggleBookmark(bookId: bookId, pageNumber: 3), isFalse);
    final afterRemove = await repo.getBookmarks(bookId);
    expect(afterRemove.map((b) => b.pageNumber), [15]);
  });

  test('clearRecents clears lastReadAt for all books', () async {
    const file = ScannedPdfFile(
      uri: 'content://tree/doc/100',
      name: 'Recent Book.pdf',
      folderPath: '',
      sizeBytes: 512,
      lastModified: 100,
    );
    final sync = await repo.syncScannedFiles([file]);
    final bookId = sync.books.single.id;

    await repo.updateReadingProgress(
      bookId: bookId,
      currentPage: 5,
      pageCount: 20,
      lastZoom: 1.0,
      lastReadAt: 12345,
    );
    expect((await repo.getBook(bookId))?.lastReadAt, 12345);

    await repo.clearRecents();
    final cleared = await repo.getBook(bookId);
    expect(cleared?.lastReadAt, isNull);
    expect(cleared?.currentPage, 1);
    expect(cleared?.lastZoom, 1.0);
    expect(cleared?.progress, 0.0);
  });
}
