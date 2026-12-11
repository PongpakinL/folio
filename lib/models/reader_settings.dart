enum ReadingLayoutMode {
  verticalContinuous,
  horizontalPaged,
}

enum LibraryViewMode {
  grid,
  list,
}

enum LibrarySortOption {
  lastRead,
  title,
  dateModified,
  progress,
}

class ReaderPreferences {
  const ReaderPreferences({
    this.layoutMode = ReadingLayoutMode.verticalContinuous,
    this.readingMode = false,
    this.keepScreenAwake = true,
  });

  final ReadingLayoutMode layoutMode;
  final bool readingMode;
  final bool keepScreenAwake;

  ReaderPreferences copyWith({
    ReadingLayoutMode? layoutMode,
    bool? readingMode,
    bool? keepScreenAwake,
  }) {
    return ReaderPreferences(
      layoutMode: layoutMode ?? this.layoutMode,
      readingMode: readingMode ?? this.readingMode,
      keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
    );
  }
}
