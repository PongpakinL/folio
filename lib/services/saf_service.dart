import 'package:flutter/services.dart';

/// Represents a root folder selected via Android Storage Access Framework (SAF).
class SafFolder {
  const SafFolder({
    required this.uri,
    required this.name,
  });

  final String uri;
  final String name;
}

/// An open zero-copy random-access handle to a SAF PDF document.
class OpenSafDocument {
  const OpenSafDocument({
    required this.handle,
    required this.fileSize,
    this.fdPath,
  });

  final int handle;
  final int fileSize;

  /// Optional `/proc/self/fd/<fd>` path for direct native C++ PDFium access
  /// without MethodChannel round-trips.
  final String? fdPath;
}

/// Metadata for a PDF file discovered during a recursive SAF folder scan.
class ScannedPdfFile {
  const ScannedPdfFile({
    required this.uri,
    required this.name,
    required this.folderPath,
    required this.sizeBytes,
    required this.lastModified,
  });

  final String uri;
  final String name;
  final String folderPath;
  final int sizeBytes;
  final int lastModified;

  /// Human-readable title derived from the file name without the `.pdf` extension.
  String get displayTitle {
    if (name.toLowerCase().endsWith('.pdf') && name.length > 4) {
      return name.substring(0, name.length - 4);
    }
    return name;
  }

  factory ScannedPdfFile.fromMap(Map<Object?, Object?> map) {
    return ScannedPdfFile(
      uri: (map['uri'] as String?) ?? '',
      name: (map['name'] as String?) ?? '',
      folderPath: (map['folderPath'] as String?) ?? '',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      lastModified: (map['lastModified'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Bridge to Android Storage Access Framework (SAF) operations implemented in `MainActivity.kt`.
abstract class SafService {
  Future<SafFolder?> pickFolder();
  Future<bool> hasFolderPermission(String treeUri);
  Future<List<ScannedPdfFile>> scanPdfFiles(String treeUri);

  /// Renders page 1 directly from the SAF descriptor to [targetPath] without copying the PDF.
  /// Returns the total page count of the PDF.
  Future<int?> renderCoverThumbnail({
    required String documentUri,
    required String targetPath,
    int targetWidth = 360,
  });

  /// Opens a zero-copy random-access handle to a SAF PDF document.
  Future<OpenSafDocument> openDocument(String documentUri);

  /// Reads [size] bytes starting at [position] from an open SAF document handle.
  Future<Uint8List> readDocumentRange({
    required int handle,
    required int position,
    required int size,
  });

  /// Closes an open SAF document handle.
  Future<void> closeDocument(int handle);
}

class AndroidSafService implements SafService {
  AndroidSafService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.ereader.pdf_ereader/saf');

  final MethodChannel _channel;

  @override
  Future<SafFolder?> pickFolder() async {
    final result = await _channel.invokeMapMethod<String, dynamic>('pickFolder');
    if (result == null) return null;
    final uri = result['uri'] as String?;
    final name = result['name'] as String?;
    if (uri == null || uri.isEmpty) return null;
    return SafFolder(uri: uri, name: name ?? 'Selected Folder');
  }

  @override
  Future<bool> hasFolderPermission(String treeUri) async {
    final granted = await _channel.invokeMethod<bool>(
      'hasFolderPermission',
      {'treeUri': treeUri},
    );
    return granted ?? false;
  }

  @override
  Future<List<ScannedPdfFile>> scanPdfFiles(String treeUri) async {
    final rawList = await _channel.invokeListMethod<dynamic>(
      'scanPdfFiles',
      {'treeUri': treeUri},
    );
    if (rawList == null) return const [];
    return rawList
        .whereType<Map<Object?, Object?>>()
        .map(ScannedPdfFile.fromMap)
        .where((file) => file.uri.isNotEmpty)
        .toList();
  }

  @override
  Future<int?> renderCoverThumbnail({
    required String documentUri,
    required String targetPath,
    int targetWidth = 360,
  }) async {
    return _channel.invokeMethod<int>(
      'renderCoverThumbnail',
      {
        'documentUri': documentUri,
        'targetPath': targetPath,
        'targetWidth': targetWidth,
      },
    );
  }

  @override
  Future<OpenSafDocument> openDocument(String documentUri) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'openDocument',
      {'documentUri': documentUri},
    );
    if (result == null) {
      throw PlatformException(
        code: 'OPEN_EMPTY',
        message: 'Failed to open PDF document',
      );
    }
    final rawFdPath = result['fdPath'] as String?;
    return OpenSafDocument(
      handle: (result['handle'] as num).toInt(),
      fileSize: (result['fileSize'] as num).toInt(),
      fdPath: (rawFdPath != null && rawFdPath.isNotEmpty) ? rawFdPath : null,
    );
  }

  @override
  Future<Uint8List> readDocumentRange({
    required int handle,
    required int position,
    required int size,
  }) async {
    final bytes = await _channel.invokeMethod<Uint8List>(
      'readDocumentRange',
      {
        'handle': handle,
        'position': position,
        'size': size,
      },
    );
    return bytes ?? Uint8List(0);
  }

  @override
  Future<void> closeDocument(int handle) async {
    await _channel.invokeMethod<void>(
      'closeDocument',
      {'handle': handle},
    );
  }
}
