import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_ereader/models/pdf_book.dart';
import 'package:pdf_ereader/models/reader_settings.dart';
import 'package:pdf_ereader/providers/app_providers.dart';

void main() {
  final books = [
    const PdfBook(
      id: '1',
      uri: 'content://1',
      fileName: 'Zebra Guide.pdf',
      title: 'Zebra Guide',
      folderPath: '',
      sizeBytes: 100,
      lastModified: 1000,
      pageCount: 100,
      currentPage: 50,
      lastReadAt: 5000,
    ),
    const PdfBook(
      id: '2',
      uri: 'content://2',
      fileName: 'Alpha Manual.pdf',
      title: 'Alpha Manual',
      folderPath: 'Tech',
      sizeBytes: 200,
      lastModified: 3000,
      pageCount: 100,
      currentPage: 80,
      lastReadAt: 2000,
    ),
    const PdfBook(
      id: '3',
      uri: 'content://3',
      fileName: 'Beta Novel.pdf',
      title: 'Beta Novel',
      folderPath: 'Fiction',
      sizeBytes: 300,
      lastModified: 2000,
      pageCount: 200,
      currentPage: 1,
      lastReadAt: null,
    ),
  ];

  test('availableFolders lists root first then subfolders alphabetically', () {
    final state = LibraryState(books: books);
    expect(state.availableFolders, ['', 'Fiction', 'Tech']);
  });

  test('filteredBooks filters by folder and search query', () {
    final byFolder = LibraryState(
      books: books,
      selectedFolderFilter: 'Tech',
    );
    expect(byFolder.filteredBooks.map((b) => b.id), ['2']);

    final bySearch = LibraryState(
      books: books,
      selectedFolderFilter: null,
      searchQuery: 'novel',
    );
    expect(bySearch.filteredBooks.map((b) => b.id), ['3']);

    final byRecents = LibraryState(
      books: books,
      selectedFolderFilter: LibraryState.recentsFolderKey,
    );
    expect(byRecents.filteredBooks.map((b) => b.id), ['1', '2']);
  });

  test('filteredBooks sorts correctly for all LibrarySortOption values', () {
    expect(
      LibraryState(
        books: books,
        selectedFolderFilter: null,
        sortOption: LibrarySortOption.lastRead,
      ).filteredBooks.map((b) => b.id),
      ['1', '2', '3'],
    );
    expect(
      LibraryState(
        books: books,
        selectedFolderFilter: null,
        sortOption: LibrarySortOption.title,
      ).filteredBooks.map((b) => b.id),
      ['2', '3', '1'],
    );
    expect(
      LibraryState(
        books: books,
        selectedFolderFilter: null,
        sortOption: LibrarySortOption.dateModified,
      ).filteredBooks.map((b) => b.id),
      ['2', '3', '1'],
    );
    expect(
      LibraryState(
        books: books,
        selectedFolderFilter: null,
        sortOption: LibrarySortOption.progress,
      ).filteredBooks.map((b) => b.id),
      ['2', '1', '3'],
    );
  });
}
