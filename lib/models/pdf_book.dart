import 'dart:convert';
import 'package:crypto/crypto.dart';

/// Generates a stable filesystem-safe ID from a SAF document URI.
String bookIdFromUri(String uri) {
  return sha256.convert(utf8.encode(uri)).toString().substring(0, 24);
}

class PdfBook {
  const PdfBook({
    required this.id,
    required this.uri,
    required this.fileName,
    required this.title,
    required this.folderPath,
    required this.sizeBytes,
    required this.lastModified,
    this.pageCount = 0,
    this.currentPage = 1,
    this.lastZoom = 1.0,
    this.lastReadAt,
    this.thumbnailPath,
  });

  final String id;
  final String uri;
  final String fileName;
  final String title;
  final String folderPath;
  final int sizeBytes;
  final int lastModified;
  final int pageCount;
  final int currentPage;
  final double lastZoom;
  final int? lastReadAt;
  final String? thumbnailPath;

  /// Reading progress from 0.0 to 1.0.
  double get progress {
    if (pageCount <= 0) return 0.0;
    if (lastReadAt == null && currentPage <= 1) return 0.0;
    return (currentPage / pageCount).clamp(0.0, 1.0);
  }

  /// Display name of the folder; uses 'Root' for top-level files.
  String get folderDisplayName => folderPath.isEmpty ? 'Root' : folderPath;

  PdfBook copyWith({
    String? id,
    String? uri,
    String? fileName,
    String? title,
    String? folderPath,
    int? sizeBytes,
    int? lastModified,
    int? pageCount,
    int? currentPage,
    double? lastZoom,
    int? lastReadAt,
    bool clearLastReadAt = false,
    String? thumbnailPath,
    bool clearThumbnailPath = false,
  }) {
    return PdfBook(
      id: id ?? this.id,
      uri: uri ?? this.uri,
      fileName: fileName ?? this.fileName,
      title: title ?? this.title,
      folderPath: folderPath ?? this.folderPath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      lastModified: lastModified ?? this.lastModified,
      pageCount: pageCount ?? this.pageCount,
      currentPage: currentPage ?? this.currentPage,
      lastZoom: lastZoom ?? this.lastZoom,
      lastReadAt: clearLastReadAt ? null : (lastReadAt ?? this.lastReadAt),
      thumbnailPath:
          clearThumbnailPath ? null : (thumbnailPath ?? this.thumbnailPath),
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'uri': uri,
      'file_name': fileName,
      'title': title,
      'folder_path': folderPath,
      'size_bytes': sizeBytes,
      'last_modified': lastModified,
      'page_count': pageCount,
      'current_page': currentPage,
      'last_zoom': lastZoom,
      'last_read_at': lastReadAt,
      'thumbnail_path': thumbnailPath,
    };
  }

  factory PdfBook.fromMap(Map<String, Object?> map) {
    return PdfBook(
      id: map['id'] as String,
      uri: map['uri'] as String,
      fileName: map['file_name'] as String,
      title: map['title'] as String,
      folderPath: (map['folder_path'] as String?) ?? '',
      sizeBytes: (map['size_bytes'] as int?) ?? 0,
      lastModified: (map['last_modified'] as int?) ?? 0,
      pageCount: (map['page_count'] as int?) ?? 0,
      currentPage: (map['current_page'] as int?) ?? 1,
      lastZoom: (map['last_zoom'] as num?)?.toDouble() ?? 1.0,
      lastReadAt: map['last_read_at'] as int?,
      thumbnailPath: map['thumbnail_path'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PdfBook &&
            other.id == id &&
            other.uri == uri &&
            other.fileName == fileName &&
            other.title == title &&
            other.folderPath == folderPath &&
            other.sizeBytes == sizeBytes &&
            other.lastModified == lastModified &&
            other.pageCount == pageCount &&
            other.currentPage == currentPage &&
            other.lastZoom == lastZoom &&
            other.lastReadAt == lastReadAt &&
            other.thumbnailPath == thumbnailPath;
  }

  @override
  int get hashCode => Object.hash(
        id,
        uri,
        fileName,
        title,
        folderPath,
        sizeBytes,
        lastModified,
        pageCount,
        currentPage,
        lastZoom,
        lastReadAt,
        thumbnailPath,
      );
}
