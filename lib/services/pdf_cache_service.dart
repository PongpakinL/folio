import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/pdf_book.dart';
import 'saf_service.dart';

class ThumbnailResult {
  const ThumbnailResult({
    required this.thumbnailPath,
    required this.pageCount,
  });

  final String thumbnailPath;
  final int pageCount;
}

/// Manages lightweight JPEG cover thumbnails (~15–25 KB each) without copying PDF files.
class PdfCacheService {
  PdfCacheService(this._safService);

  final SafService _safService;

  Future<Directory> _thumbnailDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'thumbnails'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Removes any legacy full-PDF cache directory left over from earlier versions.
  Future<void> clearLegacyPdfCache() async {
    try {
      final base = await getApplicationSupportDirectory();
      final legacyDir = Directory(p.join(base.path, 'pdf_cache'));
      if (await legacyDir.exists()) {
        await legacyDir.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// Renders page 1 of [book] directly from its SAF URI into a small cached JPEG thumbnail.
  Future<ThumbnailResult?> generateCoverThumbnail(PdfBook book) async {
    final thumbDir = await _thumbnailDir();
    final thumbPath = p.join(thumbDir.path, '${book.id}_${book.lastModified}.jpg');
    final thumbFile = File(thumbPath);

    if (await thumbFile.exists() &&
        await thumbFile.length() > 0 &&
        book.pageCount > 0) {
      return ThumbnailResult(thumbnailPath: thumbPath, pageCount: book.pageCount);
    }

    await _deleteMatchingPrefix(thumbDir, '${book.id}_');

    final pageCount = await _safService.renderCoverThumbnail(
      documentUri: book.uri,
      targetPath: thumbPath,
      targetWidth: 360,
    );
    if (pageCount == null || pageCount <= 0) return null;

    return ThumbnailResult(
      thumbnailPath: await thumbFile.exists() ? thumbPath : '',
      pageCount: pageCount,
    );
  }

  Future<void> cleanupRemovedBooks(List<PdfBook> removedBooks) async {
    if (removedBooks.isEmpty) return;
    final thumbDir = await _thumbnailDir();
    for (final book in removedBooks) {
      await _deleteMatchingPrefix(thumbDir, '${book.id}_');
    }
  }

  Future<void> _deleteMatchingPrefix(Directory dir, String prefix) async {
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is File && p.basename(entity.path).startsWith(prefix)) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }
}
