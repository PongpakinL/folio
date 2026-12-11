import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_ereader/data/app_database.dart';
import 'package:pdf_ereader/main.dart';
import 'package:pdf_ereader/models/pdf_book.dart';
import 'package:pdf_ereader/providers/app_providers.dart';
import 'package:pdf_ereader/services/pdf_cache_service.dart';
import 'package:pdf_ereader/services/saf_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeSafService implements SafService {
  _FakeSafService({
    this.folderToPick,
    this.scannedFiles = const [],
  });

  final SafFolder? folderToPick;
  final List<ScannedPdfFile> scannedFiles;

  @override
  Future<SafFolder?> pickFolder() async => folderToPick;

  @override
  Future<bool> hasFolderPermission(String treeUri) async => true;

  @override
  Future<List<ScannedPdfFile>> scanPdfFiles(String treeUri) async =>
      scannedFiles;

  @override
  Future<int?> renderCoverThumbnail({
    required String documentUri,
    required String targetPath,
    int targetWidth = 360,
  }) async =>
      null;

  @override
  Future<OpenSafDocument> openDocument(String documentUri) async =>
      const OpenSafDocument(handle: 1, fileSize: 0);

  @override
  Future<Uint8List> readDocumentRange({
    required int handle,
    required int position,
    required int size,
  }) async =>
      Uint8List(0);

  @override
  Future<void> closeDocument(int handle) async {}
}

class _NoOpPdfCacheService extends PdfCacheService {
  _NoOpPdfCacheService(super.safService);

  @override
  Future<void> clearLegacyPdfCache() async {}

  @override
  Future<ThumbnailResult?> generateCoverThumbnail(PdfBook book) async => null;

  @override
  Future<void> cleanupRemovedBooks(List<PdfBook> removedBooks) async {}
}

void main() {
  sqfliteFfiInit();

  testWidgets('Shows folder picker onboarding when no folder is selected',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: inMemoryDatabasePath,
    );
    final fakeSaf = _FakeSafService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          safServiceProvider.overrideWithValue(fakeSaf),
          pdfCacheServiceProvider
              .overrideWithValue(_NoOpPdfCacheService(fakeSaf)),
        ],
        child: const PdfEReaderApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Choose your PDF folder'), findsOneWidget);
    expect(find.text('Select PDF Folder'), findsOneWidget);

    await db.close();
  });

  testWidgets('Picking a folder from onboarding loads scanned PDFs',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: inMemoryDatabasePath,
    );
    final fakeSaf = _FakeSafService(
      folderToPick: const SafFolder(
        uri: 'content://tree/MyBooks',
        name: 'MyBooks',
      ),
      scannedFiles: const [
        ScannedPdfFile(
          uri: 'content://tree/MyBooks/1',
          name: 'Getting Started.pdf',
          folderPath: '',
          sizeBytes: 512,
          lastModified: 1000,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          safServiceProvider.overrideWithValue(fakeSaf),
          pdfCacheServiceProvider
              .overrideWithValue(_NoOpPdfCacheService(fakeSaf)),
        ],
        child: const PdfEReaderApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select PDF Folder'));
    await tester.pumpAndSettle();

    expect(find.text('MyBooks'), findsOneWidget);
    // Defaults to Recents tab (empty before opening a book).
    expect(find.text('No recent books yet'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'All'));
    await tester.pumpAndSettle();
    expect(find.text('Getting Started'), findsOneWidget);

    await db.close();
  });

  testWidgets('Displays scanned PDFs, folder filter chips, and search',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'root_folder_uri': 'content://com.android.externalstorage/tree/Books',
      'root_folder_name': 'Books',
    });
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(
      factory: databaseFactoryFfi,
      customPath: inMemoryDatabasePath,
    );
    final fakeSaf = _FakeSafService(
      scannedFiles: const [
        ScannedPdfFile(
          uri: 'content://tree/1',
          name: 'Flutter Deep Dive.pdf',
          folderPath: 'Tech',
          sizeBytes: 2048,
          lastModified: 1000,
        ),
        ScannedPdfFile(
          uri: 'content://tree/2',
          name: 'Classic Essays.pdf',
          folderPath: '',
          sizeBytes: 1024,
          lastModified: 2000,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          safServiceProvider.overrideWithValue(fakeSaf),
          pdfCacheServiceProvider
              .overrideWithValue(_NoOpPdfCacheService(fakeSaf)),
        ],
        child: const PdfEReaderApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Books'), findsOneWidget);
    // Defaults to Recents tab on open.
    expect(find.text('No recent books yet'), findsOneWidget);

    // Folder filter chips should be visible: Recents first, All last.
    expect(find.widgetWithText(FilterChip, 'Recents'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Root'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'Tech'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'All'), findsOneWidget);

    // Switch to All to see all scanned PDFs.
    await tester.tap(find.widgetWithText(FilterChip, 'All'));
    await tester.pumpAndSettle();
    expect(find.text('Flutter Deep Dive'), findsOneWidget);
    expect(find.text('Classic Essays'), findsOneWidget);

    // Filter to Tech subfolder.
    await tester.tap(find.widgetWithText(FilterChip, 'Tech'));
    await tester.pumpAndSettle();
    expect(find.text('Flutter Deep Dive'), findsOneWidget);
    expect(find.text('Classic Essays'), findsNothing);

    // Switch back to All and toggle grid -> list view.
    await tester.tap(find.widgetWithText(FilterChip, 'All'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to list view'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch to grid view'), findsOneWidget);

    await db.close();
  });
}
