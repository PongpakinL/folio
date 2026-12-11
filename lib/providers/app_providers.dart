import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/app_database.dart';
import '../data/library_repository.dart';
import '../data/preferences_repository.dart';
import '../models/pdf_book.dart';
import '../models/reader_settings.dart';
import '../services/pdf_cache_service.dart';
import '../services/saf_service.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider must be overridden in main()');
});

final safServiceProvider = Provider<SafService>((ref) {
  return AndroidSafService();
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return LibraryRepository(ref.watch(appDatabaseProvider));
});

final preferencesRepositoryProvider = Provider<PreferencesRepository>((ref) {
  return PreferencesRepository(ref.watch(sharedPreferencesProvider));
});

final pdfCacheServiceProvider = Provider<PdfCacheService>((ref) {
  return PdfCacheService(ref.watch(safServiceProvider));
});

class ReaderPreferencesNotifier extends Notifier<ReaderPreferences> {
  @override
  ReaderPreferences build() {
    return ref.watch(preferencesRepositoryProvider).getReaderPreferences();
  }

  Future<void> setLayoutMode(ReadingLayoutMode mode) async {
    state = state.copyWith(layoutMode: mode);
    await ref.read(preferencesRepositoryProvider).saveReaderPreferences(state);
  }

  Future<void> toggleReadingMode() async {
    state = state.copyWith(readingMode: !state.readingMode);
    await ref.read(preferencesRepositoryProvider).saveReaderPreferences(state);
  }

  Future<void> toggleKeepScreenAwake() async {
    state = state.copyWith(keepScreenAwake: !state.keepScreenAwake);
    await ref.read(preferencesRepositoryProvider).saveReaderPreferences(state);
  }
}

final readerPreferencesProvider =
    NotifierProvider<ReaderPreferencesNotifier, ReaderPreferences>(
  ReaderPreferencesNotifier.new,
);

class LibraryState {
  static const recentsFolderKey = '__recents__';

  const LibraryState({
    this.rootFolder,
    this.books = const [],
    this.isInitialized = false,
    this.isScanning = false,
    this.errorMessage,
    this.searchQuery = '',
    this.selectedFolderFilter = recentsFolderKey,
    this.viewMode = LibraryViewMode.grid,
    this.sortOption = LibrarySortOption.lastRead,
  });

  final SafFolder? rootFolder;
  final List<PdfBook> books;
  final bool isInitialized;
  final bool isScanning;
  final String? errorMessage;
  final String searchQuery;

  /// `null` means All folders; [recentsFolderKey] means opened books;
  /// `""` means root folder only; otherwise a subfolder path.
  final String? selectedFolderFilter;
  final LibraryViewMode viewMode;
  final LibrarySortOption sortOption;

  bool get hasRecentBooks => books.any((b) => b.lastReadAt != null);

  /// Distinct folder paths present in the library, sorted alphabetically with root (`""`) first.
  List<String> get availableFolders {
    final set = <String>{for (final b in books) b.folderPath};
    final list = set.toList()
      ..sort((a, b) {
        if (a.isEmpty) return -1;
        if (b.isEmpty) return 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    return list;
  }

  /// Books filtered by folder and search query, then sorted by [sortOption].
  List<PdfBook> get filteredBooks => booksForFolderFilter(selectedFolderFilter);

  /// Books filtered by an explicit [folderFilter] (`null` = All,
  /// [recentsFolderKey] = Recents, `""` = Root, or subfolder path) and the
  /// current search query, then sorted by [sortOption].
  List<PdfBook> booksForFolderFilter(String? folderFilter) {
    final query = searchQuery.trim().toLowerCase();
    final filtered = books.where((book) {
      if (folderFilter == recentsFolderKey) {
        if (book.lastReadAt == null) return false;
      } else if (folderFilter != null && book.folderPath != folderFilter) {
        return false;
      }
      if (query.isNotEmpty) {
        final inTitle = book.title.toLowerCase().contains(query);
        final inFile = book.fileName.toLowerCase().contains(query);
        final inFolder = book.folderPath.toLowerCase().contains(query);
        if (!inTitle && !inFile && !inFolder) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      switch (sortOption) {
        case LibrarySortOption.lastRead:
          final aRead = a.lastReadAt ?? -1;
          final bRead = b.lastReadAt ?? -1;
          if (aRead != bRead) return bRead.compareTo(aRead);
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case LibrarySortOption.title:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case LibrarySortOption.dateModified:
          final cmp = b.lastModified.compareTo(a.lastModified);
          if (cmp != 0) return cmp;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case LibrarySortOption.progress:
          final cmp = b.progress.compareTo(a.progress);
          if (cmp != 0) return cmp;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      }
    });

    return filtered;
  }

  LibraryState copyWith({
    SafFolder? rootFolder,
    bool clearRootFolder = false,
    List<PdfBook>? books,
    bool? isInitialized,
    bool? isScanning,
    String? errorMessage,
    bool clearError = false,
    String? searchQuery,
    String? selectedFolderFilter,
    bool clearFolderFilter = false,
    LibraryViewMode? viewMode,
    LibrarySortOption? sortOption,
  }) {
    return LibraryState(
      rootFolder: clearRootFolder ? null : (rootFolder ?? this.rootFolder),
      books: books ?? this.books,
      isInitialized: isInitialized ?? this.isInitialized,
      isScanning: isScanning ?? this.isScanning,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      searchQuery: searchQuery ?? this.searchQuery,
      selectedFolderFilter: clearFolderFilter
          ? null
          : (selectedFolderFilter ?? this.selectedFolderFilter),
      viewMode: viewMode ?? this.viewMode,
      sortOption: sortOption ?? this.sortOption,
    );
  }
}

class LibraryController extends Notifier<LibraryState> {
  bool _generatingThumbnails = false;

  @override
  LibraryState build() {
    final prefs = ref.read(preferencesRepositoryProvider);
    return LibraryState(
      rootFolder: prefs.getRootFolder(),
      viewMode: prefs.getLibraryViewMode(),
      sortOption: prefs.getLibrarySortOption(),
    );
  }

  Future<void> initialize() async {
    if (state.isInitialized) return;
    // Free any full-PDF copies left over from older versions.
    await ref.read(pdfCacheServiceProvider).clearLegacyPdfCache();
    final repo = ref.read(libraryRepositoryProvider);
    final cachedBooks = await repo.getAllBooks();
    state = state.copyWith(
      books: cachedBooks,
      isInitialized: true,
    );

    final folder = state.rootFolder;
    if (folder != null) {
      await rescanFolder();
    }
  }

  Future<void> pickRootFolder() async {
    final saf = ref.read(safServiceProvider);
    final prefs = ref.read(preferencesRepositoryProvider);
    try {
      final picked = await saf.pickFolder();
      if (picked == null) return;
      await prefs.saveRootFolder(picked);
      state = state.copyWith(
        rootFolder: picked,
        selectedFolderFilter: LibraryState.recentsFolderKey,
        clearError: true,
      );
      await rescanFolder();
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Could not select folder: $e',
      );
    }
  }

  Future<void> rescanFolder() async {
    final folder = state.rootFolder;
    if (folder == null || state.isScanning) return;

    state = state.copyWith(isScanning: true, clearError: true);
    try {
      final saf = ref.read(safServiceProvider);
      final hasPermission = await saf.hasFolderPermission(folder.uri);
      if (!hasPermission) {
        state = state.copyWith(
          isScanning: false,
          errorMessage:
              'Folder access expired. Please re-select your PDF folder.',
        );
        return;
      }

      final scannedFiles = await saf.scanPdfFiles(folder.uri);
      final repo = ref.read(libraryRepositoryProvider);
      final syncResult = await repo.syncScannedFiles(scannedFiles);

      // Clean up cached files for removed PDFs.
      await ref
          .read(pdfCacheServiceProvider)
          .cleanupRemovedBooks(syncResult.removedBooks);

      // Reset folder filter if the previously selected subfolder no longer exists.
      final validFolders = {for (final b in syncResult.books) b.folderPath};
      final shouldResetFilter = state.selectedFolderFilter != null &&
          state.selectedFolderFilter != LibraryState.recentsFolderKey &&
          !validFolders.contains(state.selectedFolderFilter);

      state = state.copyWith(
        books: syncResult.books,
        isScanning: false,
        clearFolderFilter: shouldResetFilter,
      );

      // Generate missing cover thumbnails in the background.
      _generateMissingThumbnails();
    } catch (e) {
      state = state.copyWith(
        isScanning: false,
        errorMessage: 'Failed to scan folder: $e',
      );
    }
  }

  Future<void> refreshBookFromDb(String bookId) async {
    final repo = ref.read(libraryRepositoryProvider);
    final updated = await repo.getBook(bookId);
    if (updated == null) return;
    final nextBooks = [
      for (final b in state.books)
        if (b.id == bookId) updated else b,
    ];
    state = state.copyWith(books: nextBooks);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setFolderFilter(String? folderPath) {
    if (folderPath == null) {
      state = state.copyWith(clearFolderFilter: true);
    } else {
      state = state.copyWith(selectedFolderFilter: folderPath);
    }
  }

  Future<void> toggleViewMode() async {
    final next = state.viewMode == LibraryViewMode.grid
        ? LibraryViewMode.list
        : LibraryViewMode.grid;
    state = state.copyWith(viewMode: next);
    await ref.read(preferencesRepositoryProvider).setLibraryViewMode(next);
  }

  Future<void> setSortOption(LibrarySortOption option) async {
    state = state.copyWith(sortOption: option);
    await ref.read(preferencesRepositoryProvider).setLibrarySortOption(option);
  }

  Future<void> clearRecents() async {
    await ref.read(libraryRepositoryProvider).clearRecents();
    state = state.copyWith(
      books: [
        for (final b in state.books)
          b.copyWith(
            clearLastReadAt: true,
            currentPage: 1,
            lastZoom: 1.0,
          ),
      ],
    );
  }

  Future<void> _generateMissingThumbnails() async {
    if (_generatingThumbnails) return;
    _generatingThumbnails = true;
    try {
      final cacheService = ref.read(pdfCacheServiceProvider);
      final repo = ref.read(libraryRepositoryProvider);

      final pending = state.books
          .where((b) => b.thumbnailPath == null || b.thumbnailPath!.isEmpty)
          .toList();

      for (final book in pending) {
        try {
          final result = await cacheService.generateCoverThumbnail(book);
          if (result == null) continue;
          await repo.updateThumbnailAndPageCount(
            bookId: book.id,
            thumbnailPath: result.thumbnailPath,
            pageCount: result.pageCount,
          );
          final updated = book.copyWith(
            thumbnailPath: result.thumbnailPath,
            pageCount: result.pageCount,
          );
          state = state.copyWith(
            books: [
              for (final b in state.books)
                if (b.id == book.id) updated else b,
            ],
          );
        } catch (_) {
          // Skip individual corrupt/unreadable PDFs without aborting the batch.
        }
      }
    } finally {
      _generatingThumbnails = false;
    }
  }
}

final libraryControllerProvider =
    NotifierProvider<LibraryController, LibraryState>(
  LibraryController.new,
);
