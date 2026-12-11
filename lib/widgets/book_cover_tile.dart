import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/pdf_book.dart';

/// Returns an adaptive grid column count:
/// 3 on phones (< 600dp), 4 on standard tablets (< 900dp), 5+ on larger screens.
int adaptiveGridColumnCount(double screenWidth) {
  if (screenWidth < 600) return 3;
  if (screenWidth < 900) return 4;
  if (screenWidth < 1200) return 5;
  return 6;
}

String formatFileSize(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String formatProgressText(PdfBook book) {
  if (book.pageCount <= 0) return 'PDF';
  if (book.lastReadAt == null && book.currentPage <= 1) {
    return '${book.pageCount} pages';
  }
  final pct = (book.progress * 100).round();
  return 'p. ${book.currentPage}/${book.pageCount} • $pct%';
}

class BookCoverImage extends StatelessWidget {
  const BookCoverImage({
    super.key,
    required this.thumbnailPath,
    this.borderRadius = BorderRadius.zero,
  });

  final String? thumbnailPath;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasFile = thumbnailPath != null &&
        thumbnailPath!.isNotEmpty &&
        File(thumbnailPath!).existsSync();

    return ClipRRect(
      borderRadius: borderRadius,
      child: hasFile
          ? Image.file(
              File(thumbnailPath!),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, _, _) => _PlaceholderCover(colorScheme),
            )
          : _PlaceholderCover(colorScheme),
    );
  }
}

class _PlaceholderCover extends StatelessWidget {
  const _PlaceholderCover(this.colorScheme);

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.picture_as_pdf_outlined,
        size: 40,
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
      ),
    );
  }
}

class BookGridCard extends StatelessWidget {
  const BookGridCard({
    super.key,
    required this.book,
    required this.onTap,
    this.showFolderBadge = false,
  });

  final PdfBook book;
  final VoidCallback onTap;
  final bool showFolderBadge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final progress = book.progress;

    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BookCoverImage(thumbnailPath: book.thumbnailPath),
                  if (showFolderBadge && book.folderPath.isNotEmpty)
                    Positioned(
                      top: 8,
                      left: 8,
                      right: 8,
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surface.withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            book.folderPath,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (progress > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 4,
                        backgroundColor:
                            colorScheme.surface.withValues(alpha: 0.6),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatProgressText(book),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BookListTile extends StatelessWidget {
  const BookListTile({
    super.key,
    required this.book,
    required this.onTap,
    this.showFolderBadge = false,
  });

  final PdfBook book;
  final VoidCallback onTap;
  final bool showFolderBadge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sizeText = formatFileSize(book.sizeBytes);
    final subtitleParts = <String>[
      if (showFolderBadge && book.folderPath.isNotEmpty) book.folderPath,
      formatProgressText(book),
      if (sizeText.isNotEmpty) sizeText,
    ];

    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 54,
                height: 74,
                child: BookCoverImage(
                  thumbnailPath: book.thumbnailPath,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitleParts.join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (book.progress > 0) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: book.progress,
                          minHeight: 4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
