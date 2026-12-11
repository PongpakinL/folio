import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class AppDatabase {
  AppDatabase({
    DatabaseFactory? factory,
    this.customPath,
  }) : _factory = factory ?? databaseFactory;

  final DatabaseFactory _factory;
  final String? customPath;
  Database? _db;

  static const _dbName = 'pdf_ereader.db';
  static const _dbVersion = 1;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    final dbPath = customPath ?? p.join(await _factory.getDatabasesPath(), _dbName);
    _db = await _factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _dbVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE books (
              id TEXT PRIMARY KEY,
              uri TEXT NOT NULL UNIQUE,
              file_name TEXT NOT NULL,
              title TEXT NOT NULL,
              folder_path TEXT NOT NULL DEFAULT '',
              size_bytes INTEGER NOT NULL DEFAULT 0,
              last_modified INTEGER NOT NULL DEFAULT 0,
              page_count INTEGER NOT NULL DEFAULT 0,
              current_page INTEGER NOT NULL DEFAULT 1,
              last_zoom REAL NOT NULL DEFAULT 1.0,
              last_read_at INTEGER,
              thumbnail_path TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE bookmarks (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              book_id TEXT NOT NULL,
              page_number INTEGER NOT NULL,
              label TEXT NOT NULL,
              created_at INTEGER NOT NULL,
              UNIQUE(book_id, page_number),
              FOREIGN KEY(book_id) REFERENCES books(id) ON DELETE CASCADE
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_bookmarks_book_id ON bookmarks(book_id, page_number)',
          );
        },
      ),
    );
    return _db!;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
