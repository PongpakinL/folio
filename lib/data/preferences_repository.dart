import 'package:shared_preferences/shared_preferences.dart';

import '../models/reader_settings.dart';
import '../services/saf_service.dart';

class PreferencesRepository {
  PreferencesRepository(this._prefs);

  final SharedPreferences _prefs;

  static const _keyRootFolderUri = 'root_folder_uri';
  static const _keyRootFolderName = 'root_folder_name';
  static const _keyLibraryViewMode = 'library_view_mode';
  static const _keyLibrarySortOption = 'library_sort_option';
  static const _keyLayoutMode = 'reader_layout_mode';
  static const _keyReadingMode = 'reader_reading_mode';
  static const _keyKeepScreenAwake = 'reader_keep_screen_awake';

  SafFolder? getRootFolder() {
    final uri = _prefs.getString(_keyRootFolderUri);
    if (uri == null || uri.isEmpty) return null;
    final name = _prefs.getString(_keyRootFolderName) ?? 'Selected Folder';
    return SafFolder(uri: uri, name: name);
  }

  Future<void> saveRootFolder(SafFolder folder) async {
    await _prefs.setString(_keyRootFolderUri, folder.uri);
    await _prefs.setString(_keyRootFolderName, folder.name);
  }

  LibraryViewMode getLibraryViewMode() {
    final name = _prefs.getString(_keyLibraryViewMode);
    return LibraryViewMode.values.firstWhere(
      (mode) => mode.name == name,
      orElse: () => LibraryViewMode.grid,
    );
  }

  Future<void> setLibraryViewMode(LibraryViewMode mode) async {
    await _prefs.setString(_keyLibraryViewMode, mode.name);
  }

  LibrarySortOption getLibrarySortOption() {
    final name = _prefs.getString(_keyLibrarySortOption);
    return LibrarySortOption.values.firstWhere(
      (opt) => opt.name == name,
      orElse: () => LibrarySortOption.lastRead,
    );
  }

  Future<void> setLibrarySortOption(LibrarySortOption option) async {
    await _prefs.setString(_keyLibrarySortOption, option.name);
  }

  ReaderPreferences getReaderPreferences() {
    final layoutName = _prefs.getString(_keyLayoutMode);
    final layoutMode = ReadingLayoutMode.values.firstWhere(
      (mode) => mode.name == layoutName,
      orElse: () => ReadingLayoutMode.verticalContinuous,
    );
    final readingMode = _prefs.getBool(_keyReadingMode) ?? false;
    final keepScreenAwake = _prefs.getBool(_keyKeepScreenAwake) ?? true;
    return ReaderPreferences(
      layoutMode: layoutMode,
      readingMode: readingMode,
      keepScreenAwake: keepScreenAwake,
    );
  }

  Future<void> saveReaderPreferences(ReaderPreferences prefs) async {
    await _prefs.setString(_keyLayoutMode, prefs.layoutMode.name);
    await _prefs.setBool(_keyReadingMode, prefs.readingMode);
    await _prefs.setBool(_keyKeepScreenAwake, prefs.keepScreenAwake);
  }
}
