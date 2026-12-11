import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/pdf_book.dart';
import '../models/reader_settings.dart';
import '../providers/app_providers.dart';
import '../widgets/book_cover_tile.dart';
import 'reader_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _FolderTab {
  const _FolderTab({
    required this.filterKey,
    required this.label,
  });

  final String? filterKey;
  final String label;
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  final PageController _pageController = PageController();
  final Map<String, GlobalKey> _chipKeys = <String, GlobalKey>{};
  bool _isAnimatingToTab = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(libraryControllerProvider.notifier).initialize();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  GlobalKey _chipKeyFor(String? filterKey) {
    final mapKey = filterKey ?? '__all__';
    return _chipKeys.putIfAbsent(mapKey, GlobalKey.new);
  }

  void _ensureChipVisible(String? filterKey) {
    final ctx = _chipKeyFor(filterKey).currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.5,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _selectTab({
    required int index,
    required String? filterKey,
    required LibraryController controller,
  }) async {
    controller.setFolderFilter(filterKey);
    _ensureChipVisible(filterKey);
    if (!_pageController.hasClients) return;
    final current = _pageController.page?.round() ?? 0;
    if (current == index) return;
    _isAnimatingToTab = true;
    try {
      await _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    } finally {
      _isAnimatingToTab = false;
    }
  }

  void _toggleSearch() {
    setState(() {
      _isSearching = !_isSearching;
      if (!_isSearching) {
        _searchController.clear();
        ref.read(libraryControllerProvider.notifier).setSearchQuery('');
      }
    });
  }

  Future<void> _openBook(PdfBook book) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(book: book),
      ),
    );
    if (!mounted) return;
    await ref.read(libraryControllerProvider.notifier).refreshBookFromDb(book.id);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryControllerProvider);
    final controller = ref.read(libraryControllerProvider.notifier);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (!state.isInitialized) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (state.rootFolder == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Folio')),
        body: _EmptyFolderOnboarding(
          onPickFolder: controller.pickRootFolder,
        ),
      );
    }

    final filteredBooks = state.filteredBooks;
    final folders = state.availableFolders;
    final showFolderChips = state.books.isNotEmpty;
    final folderTabs = <_FolderTab>[
      const _FolderTab(
        filterKey: LibraryState.recentsFolderKey,
        label: 'Recents',
      ),
      for (final folder in folders)
        _FolderTab(
          filterKey: folder,
          label: folder.isEmpty ? 'Root' : folder,
        ),
      const _FolderTab(
        filterKey: null,
        label: 'All',
      ),
    ];

    final selectedTabIndex = folderTabs
        .indexWhere((t) => t.filterKey == state.selectedFolderFilter)
        .clamp(0, folderTabs.length - 1);

    if (showFolderChips && !_isAnimatingToTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients || _isAnimatingToTab) {
          return;
        }
        final current = _pageController.page?.round() ?? 0;
        if (current != selectedTabIndex) {
          _pageController.jumpToPage(selectedTabIndex);
        }
      });
    }

    return Scaffold(
      appBar: AppBar(
        title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search PDFs...',
                  border: InputBorder.none,
                ),
                onChanged: controller.setSearchQuery,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.rootFolder!.name,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${filteredBooks.length} ${filteredBooks.length == 1 ? 'book' : 'books'}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
        actions: [
          IconButton(
            tooltip: _isSearching ? 'Close search' : 'Search',
            icon: Icon(_isSearching ? Icons.close : Icons.search),
            onPressed: _toggleSearch,
          ),
          IconButton(
            tooltip: state.viewMode == LibraryViewMode.grid
                ? 'Switch to list view'
                : 'Switch to grid view',
            icon: Icon(
              state.viewMode == LibraryViewMode.grid
                  ? Icons.view_list_outlined
                  : Icons.grid_view_outlined,
            ),
            onPressed: controller.toggleViewMode,
          ),
          MenuAnchor(
            builder: (context, menuController, _) {
              return IconButton(
                tooltip: 'Sort books',
                icon: const Icon(Icons.sort),
                onPressed: () {
                  if (menuController.isOpen) {
                    menuController.close();
                  } else {
                    menuController.open();
                  }
                },
              );
            },
            menuChildren: [
              _sortMenuItem(
                LibrarySortOption.lastRead,
                'Last read',
                state.sortOption == LibrarySortOption.lastRead,
                controller.setSortOption,
              ),
              _sortMenuItem(
                LibrarySortOption.title,
                'Title (A–Z)',
                state.sortOption == LibrarySortOption.title,
                controller.setSortOption,
              ),
              _sortMenuItem(
                LibrarySortOption.dateModified,
                'Date modified',
                state.sortOption == LibrarySortOption.dateModified,
                controller.setSortOption,
              ),
              _sortMenuItem(
                LibrarySortOption.progress,
                'Reading progress',
                state.sortOption == LibrarySortOption.progress,
                controller.setSortOption,
              ),
            ],
          ),
          MenuAnchor(
            builder: (context, menuController, _) {
              return IconButton(
                tooltip: 'More options',
                icon: const Icon(Icons.more_vert),
                onPressed: () {
                  if (menuController.isOpen) {
                    menuController.close();
                  } else {
                    menuController.open();
                  }
                },
              );
            },
            menuChildren: [
              MenuItemButton(
                leadingIcon:
                    const Icon(Icons.history_toggle_off_outlined, size: 20),
                onPressed: state.hasRecentBooks
                    ? () async {
                        await controller.clearRecents();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            const SnackBar(
                              duration: Duration(seconds: 2),
                              content: Text('Cleared recents'),
                            ),
                          );
                      }
                    : null,
                child: const Text('Clear recents'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.refresh, size: 20),
                onPressed: state.isScanning ? null : controller.rescanFolder,
                child: const Text('Rescan folder'),
              ),
              MenuItemButton(
                leadingIcon: const Icon(Icons.folder_open_outlined, size: 20),
                onPressed: controller.pickRootFolder,
                child: const Text('Change PDF folder'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (state.isScanning) const LinearProgressIndicator(minHeight: 2),
          if (state.errorMessage != null)
            MaterialBanner(
              content: Text(state.errorMessage!),
              leading: Icon(Icons.error_outline, color: colorScheme.error),
              actions: [
                TextButton(
                  onPressed: controller.pickRootFolder,
                  child: const Text('Select Folder'),
                ),
                TextButton(
                  onPressed: controller.rescanFolder,
                  child: const Text('Retry'),
                ),
              ],
            ),
          if (showFolderChips)
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                children: [
                  for (var i = 0; i < folderTabs.length; i++)
                    Padding(
                      key: _chipKeyFor(folderTabs[i].filterKey),
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(folderTabs[i].label),
                        selected: i == selectedTabIndex,
                        onSelected: (_) => _selectTab(
                          index: i,
                          filterKey: folderTabs[i].filterKey,
                          controller: controller,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: showFolderChips
                ? PageView.builder(
                    controller: _pageController,
                    itemCount: folderTabs.length,
                    onPageChanged: (index) {
                      if (_isAnimatingToTab) return;
                      final tab = folderTabs[index];
                      controller.setFolderFilter(tab.filterKey);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _ensureChipVisible(tab.filterKey);
                      });
                    },
                    itemBuilder: (context, index) {
                      final tab = folderTabs[index];
                      final tabBooks = state.booksForFolderFilter(tab.filterKey);
                      return _buildBooksBody(
                        context: context,
                        state: state,
                        controller: controller,
                        books: tabBooks,
                        folderFilter: tab.filterKey,
                      );
                    },
                  )
                : _buildBooksBody(
                    context: context,
                    state: state,
                    controller: controller,
                    books: filteredBooks,
                    folderFilter: state.selectedFolderFilter,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildBooksBody({
    required BuildContext context,
    required LibraryState state,
    required LibraryController controller,
    required List<PdfBook> books,
    required String? folderFilter,
  }) {
    final showBadge =
        folderFilter == null || folderFilter == LibraryState.recentsFolderKey;

    return RefreshIndicator(
      onRefresh: controller.rescanFolder,
      child: books.isEmpty
          ? _EmptyLibraryState(
              isRecentsEmpty: folderFilter == LibraryState.recentsFolderKey &&
                  state.searchQuery.isEmpty,
              isFiltered: state.searchQuery.isNotEmpty || folderFilter != null,
              onRescan: controller.rescanFolder,
              onChangeFolder: controller.pickRootFolder,
            )
          : state.viewMode == LibraryViewMode.grid
              ? GridView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(12),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: adaptiveGridColumnCount(
                      MediaQuery.sizeOf(context).width,
                    ),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.62,
                  ),
                  itemCount: books.length,
                  itemBuilder: (context, index) {
                    final book = books[index];
                    return BookGridCard(
                      book: book,
                      showFolderBadge: showBadge,
                      onTap: () => _openBook(book),
                    );
                  },
                )
              : ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: books.length,
                  itemBuilder: (context, index) {
                    final book = books[index];
                    return BookListTile(
                      book: book,
                      showFolderBadge: showBadge,
                      onTap: () => _openBook(book),
                    );
                  },
                ),
    );
  }

  MenuItemButton _sortMenuItem(
    LibrarySortOption value,
    String label,
    bool selected,
    ValueChanged<LibrarySortOption> onSelected,
  ) {
    return MenuItemButton(
      leadingIcon: Icon(
        selected ? Icons.check : Icons.sort,
        size: 20,
      ),
      onPressed: () => onSelected(value),
      child: Text(label),
    );
  }
}

class _EmptyFolderOnboarding extends StatelessWidget {
  const _EmptyFolderOnboarding({required this.onPickFolder});

  final VoidCallback onPickFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book_rounded,
                size: 72,
                color: colorScheme.primary,
              ),
              const SizedBox(height: 20),
              Text(
                'Choose your PDF folder',
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                'Select a folder on your device. All PDF files inside it—including subfolders—will appear in your library automatically.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 28),
              FilledButton.icon(
                onPressed: onPickFolder,
                icon: const Icon(Icons.folder_open),
                label: const Text('Select PDF Folder'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyLibraryState extends StatelessWidget {
  const _EmptyLibraryState({
    required this.isRecentsEmpty,
    required this.isFiltered,
    required this.onRescan,
    required this.onChangeFolder,
  });

  final bool isRecentsEmpty;
  final bool isFiltered;
  final VoidCallback onRescan;
  final VoidCallback onChangeFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(
          height: MediaQuery.of(context).size.height * 0.65,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isRecentsEmpty
                        ? Icons.history_rounded
                        : (isFiltered
                            ? Icons.search_off_rounded
                            : Icons.picture_as_pdf_outlined),
                    size: 56,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    isRecentsEmpty
                        ? 'No recent books yet'
                        : (isFiltered
                            ? 'No matching PDFs'
                            : 'No PDF files found in this folder'),
                    style: theme.textTheme.titleMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isRecentsEmpty
                        ? 'Books you open will appear here for quick access.'
                        : (isFiltered
                            ? 'Try clearing your search or choosing another folder tab.'
                            : 'Pull down to rescan after adding PDFs, or choose a different folder.'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (!isFiltered) ...[
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      children: [
                        OutlinedButton.icon(
                          onPressed: onRescan,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Rescan'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: onChangeFolder,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Change Folder'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
