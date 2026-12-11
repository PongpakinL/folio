import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../data/library_repository.dart';
import '../models/bookmark.dart';
import '../models/pdf_book.dart';
import '../models/reader_settings.dart';
import '../providers/app_providers.dart';
import '../services/saf_service.dart';
import '../widgets/book_cover_tile.dart';

/// Lightweight in-memory 256 KB read-ahead chunk cache used only when a SAF
/// provider does not expose a directly readable `/proc/self/fd/<fd>` path.
class _BufferedSafReader {
  _BufferedSafReader({
    required this.safService,
    required this.handle,
    required this.fileSize,
  });

  static const int _chunkSize = 256 * 1024;
  static const int _maxCachedChunks = 24; // ~6 MB cap

  final SafService safService;
  final int handle;
  final int fileSize;
  final LinkedHashMap<int, Uint8List> _chunks = LinkedHashMap<int, Uint8List>();

  Future<int> read(Uint8List buffer, int position, int size) async {
    if (position >= fileSize || size <= 0) return 0;
    final toRead = math.min(size, fileSize - position);
    var written = 0;

    while (written < toRead) {
      final currentPos = position + written;
      final chunkIndex = currentPos ~/ _chunkSize;
      final chunkOffset = currentPos % _chunkSize;

      Uint8List? chunk = _chunks.remove(chunkIndex);
      if (chunk == null) {
        final chunkStart = chunkIndex * _chunkSize;
        final chunkLen = math.min(_chunkSize, fileSize - chunkStart);
        chunk = await safService.readDocumentRange(
          handle: handle,
          position: chunkStart,
          size: chunkLen,
        );
        if (chunk.isEmpty) break;
        if (_chunks.length >= _maxCachedChunks) {
          _chunks.remove(_chunks.keys.first);
        }
      }
      _chunks[chunkIndex] = chunk;

      final available = chunk.length - chunkOffset;
      if (available <= 0) break;
      final copyLen = math.min(toRead - written, available);
      buffer.setRange(written, written + copyLen, chunk, chunkOffset);
      written += copyLen;
    }

    return written;
  }
}

class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    super.key,
    required this.book,
  });

  final PdfBook book;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with SingleTickerProviderStateMixin {
  final PdfViewerController _pdfController = PdfViewerController();

  OpenSafDocument? _openDoc;
  _BufferedSafReader? _bufferedReader;
  PdfDocument? _document;
  String? _loadError;
  bool _isPreparing = true;

  bool _showChrome = true;
  bool _showPageGrid = false;
  late final ValueNotifier<int> _currentPageNotifier;
  int _pageCount = 0;
  double _currentZoom = 1.0;
  bool _restoredInitialZoom = false;

  // Live pinch-out shrink animation & spring-back before page preview buffer.
  bool _pinchStartedAtMinZoom = false;
  double? _pinchBaselineDistance;
  final Map<int, Offset> _pointerPositions = <int, Offset>{};
  final ValueNotifier<double> _overPinchScaleNotifier =
      ValueNotifier<double>(1.0);
  late final AnimationController _springBackController;
  Animation<double>? _springBackAnimation;

  // Instant zero-delay tap tracking (bypasses double-tap gesture arena wait).
  Offset? _tapDownPosition;
  DateTime? _tapDownTime;
  bool _tapCanceled = false;

  final ValueNotifier<List<PdfBookmark>> _bookmarksNotifier =
      ValueNotifier<List<PdfBookmark>>(const []);
  Timer? _saveDebounce;
  late final LibraryRepository _libraryRepo;
  late final SafService _safService;

  int get _currentPage => _currentPageNotifier.value;

  @override
  void initState() {
    super.initState();
    _libraryRepo = ref.read(libraryRepositoryProvider);
    _safService = ref.read(safServiceProvider);
    _currentPageNotifier = ValueNotifier<int>(
      widget.book.currentPage.clamp(1, 999999),
    );
    _pageCount = widget.book.pageCount;
    _currentZoom = widget.book.lastZoom > 0 ? widget.book.lastZoom : 1.0;
    _springBackController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        final anim = _springBackAnimation;
        if (anim != null) {
          _overPinchScaleNotifier.value = anim.value;
        }
      });

    _applyWakelock(ref.read(readerPreferencesProvider).keepScreenAwake);
    _applySystemUiMode(showChrome: true);
    _prepareBook();
    _loadBookmarks();
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _persistProgressNow();
    final handle = _openDoc?.handle;
    if (handle != null) {
      _safService.closeDocument(handle);
    }
    _springBackController.dispose();
    _overPinchScaleNotifier.dispose();
    _currentPageNotifier.dispose();
    _bookmarksNotifier.dispose();
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _springBackToOriginalSize() {
    final start = _overPinchScaleNotifier.value;
    if (start >= 0.999) {
      _overPinchScaleNotifier.value = 1.0;
      return;
    }
    _springBackAnimation = Tween<double>(begin: start, end: 1.0).animate(
      CurvedAnimation(
        parent: _springBackController,
        curve: Curves.easeOutCubic,
      ),
    );
    _springBackController
      ..reset()
      ..forward();
  }

  Future<void> _prepareBook() async {
    setState(() {
      _isPreparing = true;
      _loadError = null;
    });
    final previousHandle = _openDoc?.handle;
    if (previousHandle != null) {
      await _safService.closeDocument(previousHandle);
      _openDoc = null;
      _bufferedReader = null;
    }
    try {
      final doc = await _safService.openDocument(widget.book.uri);
      if (!mounted) {
        await _safService.closeDocument(doc.handle);
        return;
      }
      setState(() {
        _openDoc = doc;
        _bufferedReader = doc.fdPath == null
            ? _BufferedSafReader(
                safService: _safService,
                handle: doc.handle,
                fileSize: doc.fileSize,
              )
            : null;
        _isPreparing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not open PDF file: $e';
        _isPreparing = false;
      });
    }
  }

  Future<void> _loadBookmarks() async {
    final list = await _libraryRepo.getBookmarks(widget.book.id);
    if (!mounted) return;
    _bookmarksNotifier.value = list;
  }

  Future<void> _toggleCurrentPageBookmark() async {
    final page = _currentPage;
    final added = await _libraryRepo.toggleBookmark(
      bookId: widget.book.id,
      pageNumber: page,
    );
    await _loadBookmarks();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            added
                ? 'Bookmarked page $page'
                : 'Removed bookmark on page $page',
          ),
        ),
      );
  }

  void _applyWakelock(bool keepAwake) {
    if (keepAwake) {
      WakelockPlus.enable();
    } else {
      WakelockPlus.disable();
    }
  }

  void _applySystemUiMode({required bool showChrome}) {
    if (showChrome) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  void _toggleChrome() {
    setState(() {
      _showChrome = !_showChrome;
    });
    _applySystemUiMode(showChrome: _showChrome);
  }

  void _openPageGridPreview() {
    if (_document == null || _pageCount <= 0 || _showPageGrid) return;
    setState(() {
      _showPageGrid = true;
      _showChrome = true;
    });
    _applySystemUiMode(showChrome: true);
  }

  void _closePageGridPreview() {
    if (!_showPageGrid) return;
    _overPinchScaleNotifier.value = 1.0;
    setState(() {
      _showPageGrid = false;
    });
  }

  void _scheduleProgressSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), _persistProgressNow);
  }

  void _persistProgressNow() {
    final zoom = _pdfController.isReady ? _pdfController.currentZoom : _currentZoom;
    _currentZoom = zoom;
    _libraryRepo.updateReadingProgress(
      bookId: widget.book.id,
      currentPage: _currentPage,
      pageCount: _pageCount,
      lastZoom: zoom,
    );
  }

  Future<void> _onViewerReady(
    PdfDocument document,
    PdfViewerController controller,
  ) async {
    final totalPages = document.pages.length;
    final clampedPage = _currentPage.clamp(1, totalPages > 0 ? totalPages : 1);
    _currentPageNotifier.value = clampedPage;
    if (mounted) {
      setState(() {
        _document = document;
        _pageCount = totalPages;
      });
    }

    // Restore saved zoom level if the user had zoomed in on this book previously.
    if (!_restoredInitialZoom &&
        widget.book.lastZoom > 1.01 &&
        controller.isReady) {
      _restoredInitialZoom = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !controller.isReady) return;
        controller.setZoom(controller.centerPosition, widget.book.lastZoom);
      });
    }

    _scheduleProgressSave();
  }

  void _jumpToPage(
    int pageNumber, {
    Duration duration = const Duration(milliseconds: 180),
  }) {
    if (!_pdfController.isReady || _pageCount <= 0) return;
    final clamped = pageNumber.clamp(1, _pageCount);
    _currentPageNotifier.value = clamped;
    _pdfController.goToPage(
      pageNumber: clamped,
      duration: duration,
    );
  }

  void _handleInstantTap(Offset localPosition, bool isHorizontal) {
    if (_showPageGrid) return;
    if (isHorizontal) {
      final width = MediaQuery.sizeOf(context).width;
      final dx = localPosition.dx;
      if (dx < width * 0.28) {
        if (_currentPage > 1) {
          _jumpToPage(_currentPage - 1);
        }
        return;
      }
      if (dx > width * 0.72) {
        if (_currentPage < _pageCount) {
          _jumpToPage(_currentPage + 1);
        }
        return;
      }
    }
    _toggleChrome();
  }

  Future<void> _showJumpToPageDialog() async {
    if (_pageCount <= 0) return;
    final result = await showDialog<int>(
      context: context,
      builder: (_) => _JumpToPageDialog(
        currentPage: _currentPage,
        pageCount: _pageCount,
      ),
    );
    if (result != null && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _jumpToPage(result, duration: Duration.zero);
        _scheduleProgressSave();
      });
    }
  }

  void _showBookmarksSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.92,
          builder: (context, scrollController) {
            return ValueListenableBuilder<List<PdfBookmark>>(
              valueListenable: _bookmarksNotifier,
              builder: (context, bookmarks, _) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: Row(
                        children: [
                          const Icon(Icons.bookmarks_outlined),
                          const SizedBox(width: 10),
                          Text(
                            'Bookmarks (${bookmarks.length})',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: _BookmarksPreviewGrid(
                        document: _document,
                        bookmarks: bookmarks,
                        currentPage: _currentPage,
                        scrollController: scrollController,
                        onSelectBookmark: (bookmark) {
                          Navigator.of(sheetContext).pop();
                          _closePageGridPreview();
                          _jumpToPage(bookmark.pageNumber);
                        },
                        onDeleteBookmark: (bookmark) async {
                          if (bookmark.id == null) return;
                          await _libraryRepo.deleteBookmark(bookmark.id!);
                          await _loadBookmarks();
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  void _showReaderSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        return Consumer(
          builder: (context, ref, _) {
            final prefs = ref.watch(readerPreferencesProvider);
            final notifier = ref.read(readerPreferencesProvider.notifier);

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reading Settings',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Page layout',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ReadingLayoutMode>(
                      segments: const [
                        ButtonSegment(
                          value: ReadingLayoutMode.verticalContinuous,
                          icon: Icon(Icons.view_day_outlined),
                          label: Text('Vertical scroll'),
                        ),
                        ButtonSegment(
                          value: ReadingLayoutMode.horizontalPaged,
                          icon: Icon(Icons.auto_stories_outlined),
                          label: Text('Page swipe'),
                        ),
                      ],
                      selected: {prefs.layoutMode},
                      onSelectionChanged: (selection) {
                        notifier.setLayoutMode(selection.first);
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.menu_book_outlined),
                    title: const Text('Reading mode'),
                    subtitle: const Text(
                      'Warm yellow eye-protection paper tint for pages',
                    ),
                    value: prefs.readingMode,
                    onChanged: (_) => notifier.toggleReadingMode(),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.screen_lock_portrait_outlined),
                    title: const Text('Keep screen awake'),
                    subtitle: const Text('Prevent screen timeout while reading'),
                    value: prefs.keepScreenAwake,
                    onChanged: (_) async {
                      await notifier.toggleKeepScreenAwake();
                      _applyWakelock(!prefs.keepScreenAwake);
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  PdfViewerParams _buildViewerParams({
    required Color viewerBg,
    required bool isHorizontal,
  }) {
    return PdfViewerParams(
      backgroundColor: viewerBg,
      panEnabled: true,
      scaleEnabled: true,
      scrollPhysics: const ClampingScrollPhysics(),
      limitRenderingCache: false,
      maxImageBytesCachedOnMemory: 180 * 1024 * 1024,
      horizontalCacheExtent: 2.0,
      verticalCacheExtent: 2.0,
      layoutStrategy: isHorizontal
          ? const SequentialPagesLayout(
              scrollDirection: Axis.horizontal,
              fitMode: PdfFitMode.fit,
              spacing: 12.0,
              margin: 8.0,
            )
          : const SequentialPagesLayout(
              scrollDirection: Axis.vertical,
              fitMode: PdfFitMode.fill,
              spacing: 8.0,
              margin: 8.0,
            ),
      paging: isHorizontal
          ? const PdfPaging(
              duration: Duration(milliseconds: 200),
              settleDelay: Duration(milliseconds: 40),
              flingVelocity: 140.0,
            )
          : null,
      onDocumentChanged: (doc) {
        if (mounted && doc != _document) {
          setState(() {
            _document = doc;
          });
        }
      },
      onViewerReady: _onViewerReady,
      onPageChanged: (pageNumber) {
        if (pageNumber == null || !mounted) return;
        // Update ValueNotifier directly so dragging never triggers a full
        // ReaderScreen rebuild.
        _currentPageNotifier.value = pageNumber;
        _scheduleProgressSave();
      },
      onInteractionEnd: (_) {
        _scheduleProgressSave();
      },
      onGeneralTap: (context, controller, details) {
        // Disable built-in double-tap to zoom; single taps are handled
        // instantly by the surrounding Listener.
        if (details.type == PdfViewerGeneralTapType.doubleTap ||
            details.type == PdfViewerGeneralTapType.tap) {
          return true;
        }
        return false;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(readerPreferencesProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isHorizontal = prefs.layoutMode == ReadingLayoutMode.horizontalPaged;
    final viewerBg = prefs.readingMode
        ? (theme.brightness == Brightness.dark
            ? const Color(0xFF2B261C)
            : const Color(0xFFE6D9B5))
        : (theme.brightness == Brightness.dark
            ? const Color(0xFF1B1B1F)
            : colorScheme.surfaceContainerHighest);

    return PopScope(
      canPop: !_showPageGrid,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showPageGrid) {
          _closePageGridPreview();
        }
      },
      child: Scaffold(
        backgroundColor: viewerBg,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            if (_isPreparing)
              const Center(child: CircularProgressIndicator())
            else if (_loadError != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 48,
                        color: colorScheme.error,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _loadError!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _prepareBook,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else if (_openDoc != null)
              Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (event) {
                  _pointerPositions[event.pointer] = event.localPosition;
                  if (_pointerPositions.length == 1) {
                    _tapDownPosition = event.localPosition;
                    _tapDownTime = DateTime.now();
                    _tapCanceled = false;
                  } else {
                    _tapCanceled = true;
                    if (_pointerPositions.length == 2 && !_showPageGrid) {
                      _springBackController.stop();
                      _overPinchScaleNotifier.value = 1.0;
                      _pinchStartedAtMinZoom = _pdfController.isReady &&
                          _pdfController.currentZoom <=
                              _pdfController.minScale * 1.05;
                      final pts = _pointerPositions.values.toList();
                      final dist = (pts[0] - pts[1]).distance;
                      _pinchBaselineDistance =
                          _pinchStartedAtMinZoom && dist > 10 ? dist : null;
                    }
                  }
                },
                onPointerMove: (event) {
                  _pointerPositions[event.pointer] = event.localPosition;
                  if (!_tapCanceled &&
                      _tapDownPosition != null &&
                      (event.localPosition - _tapDownPosition!).distance >
                          12.0) {
                    _tapCanceled = true;
                  }

                  if (_pointerPositions.length == 2 && !_showPageGrid) {
                    final atMinZoom = _pdfController.isReady &&
                        _pdfController.currentZoom <=
                            _pdfController.minScale * 1.05;
                    if (!atMinZoom) {
                      _pinchBaselineDistance = null;
                      if (_overPinchScaleNotifier.value != 1.0) {
                        _overPinchScaleNotifier.value = 1.0;
                      }
                      return;
                    }

                    final pts = _pointerPositions.values.toList();
                    final dist = (pts[0] - pts[1]).distance;
                    if (dist <= 10) return;

                    _pinchBaselineDistance ??= dist;
                    final baseline = _pinchBaselineDistance!;
                    final ratio = (dist / baseline).clamp(0.55, 1.0);

                    if (ratio < 1.0) {
                      _overPinchScaleNotifier.value = ratio;
                    } else if (_overPinchScaleNotifier.value != 1.0) {
                      _overPinchScaleNotifier.value = 1.0;
                    }

                    final triggerThreshold =
                        _pinchStartedAtMinZoom ? 0.72 : 0.65;
                    if (ratio <= triggerThreshold) {
                      _pinchBaselineDistance = null;
                      _pinchStartedAtMinZoom = false;
                      _openPageGridPreview();
                    }
                  }
                },
                onPointerCancel: (event) {
                  _pointerPositions.remove(event.pointer);
                  _tapCanceled = true;
                  if (_pointerPositions.length < 2) {
                    _pinchBaselineDistance = null;
                    _pinchStartedAtMinZoom = false;
                    if (!_showPageGrid &&
                        _overPinchScaleNotifier.value < 0.999) {
                      _springBackToOriginalSize();
                    }
                  }
                },
                onPointerUp: (event) {
                  _pointerPositions.remove(event.pointer);
                  if (_pointerPositions.length < 2) {
                    _pinchBaselineDistance = null;
                    _pinchStartedAtMinZoom = false;
                    if (!_showPageGrid &&
                        _overPinchScaleNotifier.value < 0.999) {
                      _springBackToOriginalSize();
                    }
                  }
                  if (!_tapCanceled &&
                      _pointerPositions.isEmpty &&
                      _tapDownPosition != null &&
                      _tapDownTime != null) {
                    final elapsed =
                        DateTime.now().difference(_tapDownTime!).inMilliseconds;
                    if (elapsed < 350) {
                      _handleInstantTap(event.localPosition, isHorizontal);
                    }
                  }
                  if (_pointerPositions.isEmpty) {
                    _tapDownPosition = null;
                    _tapDownTime = null;
                    _tapCanceled = false;
                  }
                },
                child: ValueListenableBuilder<double>(
                  valueListenable: _overPinchScaleNotifier,
                  builder: (context, overScale, viewerChild) {
                    // Keep the exact same widget tree depth at all times so
                    // PdfViewer is never unmounted/remounted (no white flash).
                    final isShrinking = overScale < 0.999;
                    final radius = isShrinking
                        ? ((1.0 - overScale) * 48.0).clamp(0.0, 20.0)
                        : 0.0;
                    return Transform.scale(
                      scale: overScale,
                      child: ClipRRect(
                        clipBehavior:
                            isShrinking ? Clip.antiAlias : Clip.none,
                        borderRadius: BorderRadius.circular(radius),
                        child: viewerChild,
                      ),
                    );
                  },
                  child: _openDoc!.fdPath != null
                      ? PdfViewer.file(
                          _openDoc!.fdPath!,
                          controller: _pdfController,
                          initialPageNumber: _currentPage,
                          params: _buildViewerParams(
                            viewerBg: viewerBg,
                            isHorizontal: isHorizontal,
                          ),
                        )
                      : PdfViewer.custom(
                          fileSize: _openDoc!.fileSize,
                          sourceName: widget.book.uri,
                          read: _bufferedReader!.read,
                          controller: _pdfController,
                          initialPageNumber: _currentPage,
                          params: _buildViewerParams(
                            viewerBg: viewerBg,
                            isHorizontal: isHorizontal,
                          ),
                        ),
                ),
              ),

            // Zero-cost hardware-accelerated warm yellow eye-protection tint
            // (replaces expensive per-frame BlendMode.multiply ColorFilter).
            if (prefs.readingMode && !_showPageGrid)
              const Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Color(0x2CE8BD4A),
                  ),
                ),
              ),

            // Adaptive Grid Preview overlay with smooth transition
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !(_showPageGrid && _document != null),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    return FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: 0.94, end: 1.0)
                            .animate(animation),
                        child: child,
                      ),
                    );
                  },
                  child: (_showPageGrid && _document != null)
                      ? _PageGridPreviewOverlay(
                          key: const ValueKey('page_grid_overlay'),
                          document: _document!,
                          pageCount: _pageCount,
                          currentPage: _currentPage,
                          bookmarkedPages: {
                            for (final b in _bookmarksNotifier.value)
                              b.pageNumber,
                          },
                          onSelectPage: (pageNumber) {
                            _closePageGridPreview();
                            _jumpToPage(pageNumber);
                          },
                          onClose: _closePageGridPreview,
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),

            // Top AppBar overlay (hidden while page grid preview has its own bar)
            if (!_showPageGrid)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeInOut,
                top: _showChrome ? 0 : -120,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !_showChrome,
                  child: Material(
                    color: colorScheme.surface.withValues(alpha: 0.94),
                    elevation: 2,
                    child: SafeArea(
                      bottom: false,
                      child: SizedBox(
                        height: kToolbarHeight,
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Back',
                              icon: const Icon(Icons.arrow_back),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            Expanded(
                              child: Text(
                                widget.book.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            ValueListenableBuilder<int>(
                              valueListenable: _currentPageNotifier,
                              builder: (context, currentPage, _) {
                                return ValueListenableBuilder<List<PdfBookmark>>(
                                  valueListenable: _bookmarksNotifier,
                                  builder: (context, bookmarks, _) {
                                    final isBookmarked = bookmarks.any(
                                      (b) => b.pageNumber == currentPage,
                                    );
                                    return IconButton(
                                      tooltip: isBookmarked
                                          ? 'Remove bookmark'
                                          : 'Bookmark this page',
                                      icon: Icon(
                                        isBookmarked
                                            ? Icons.bookmark
                                            : Icons.bookmark_border,
                                        color: isBookmarked
                                            ? colorScheme.primary
                                            : null,
                                      ),
                                      onPressed: _toggleCurrentPageBookmark,
                                    );
                                  },
                                );
                              },
                            ),
                            IconButton(
                              tooltip: 'Bookmarks',
                              icon: const Icon(Icons.bookmarks_outlined),
                              onPressed: _showBookmarksSheet,
                            ),
                            IconButton(
                              tooltip: 'Reading settings',
                              icon: const Icon(Icons.tune_rounded),
                              onPressed: _showReaderSettingsSheet,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Bottom page scrubber overlay
            if (!_showPageGrid)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeInOut,
                bottom: _showChrome ? 0 : -140,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !_showChrome,
                  child: Material(
                    color: colorScheme.surface.withValues(alpha: 0.94),
                    elevation: 4,
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                        child: ValueListenableBuilder<int>(
                          valueListenable: _currentPageNotifier,
                          builder: (context, currentPage, _) {
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: _showJumpToPageDialog,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        child: Text(
                                          _pageCount > 0
                                              ? 'Page $currentPage of $_pageCount'
                                              : 'Loading...',
                                          style: theme.textTheme.labelLarge,
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      tooltip: 'Page previews',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.grid_view_rounded),
                                      onPressed: _document != null
                                          ? _openPageGridPreview
                                          : null,
                                    ),
                                    IconButton(
                                      tooltip: prefs.readingMode
                                          ? 'Disable reading mode'
                                          : 'Enable reading mode',
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(
                                        prefs.readingMode
                                            ? Icons.menu_book
                                            : Icons.menu_book_outlined,
                                        color: prefs.readingMode
                                            ? colorScheme.primary
                                            : null,
                                      ),
                                      onPressed: () => ref
                                          .read(
                                            readerPreferencesProvider.notifier,
                                          )
                                          .toggleReadingMode(),
                                    ),
                                    IconButton(
                                      tooltip: isHorizontal
                                          ? 'Switch to vertical scroll'
                                          : 'Switch to horizontal swipe',
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(
                                        isHorizontal
                                            ? Icons.view_day_outlined
                                            : Icons.auto_stories_outlined,
                                      ),
                                      onPressed: () => ref
                                          .read(
                                            readerPreferencesProvider.notifier,
                                          )
                                          .setLayoutMode(
                                            isHorizontal
                                                ? ReadingLayoutMode
                                                    .verticalContinuous
                                                : ReadingLayoutMode
                                                    .horizontalPaged,
                                          ),
                                    ),
                                  ],
                                ),
                                if (_pageCount > 1)
                                  Slider(
                                    min: 1,
                                    max: _pageCount.toDouble(),
                                    value: currentPage
                                        .clamp(1, _pageCount)
                                        .toDouble(),
                                    label: '$currentPage',
                                    onChanged: (value) {
                                      _currentPageNotifier.value =
                                          value.round();
                                    },
                                    onChangeEnd: (value) {
                                      _jumpToPage(
                                        value.round(),
                                        duration: Duration.zero,
                                      );
                                      _scheduleProgressSave();
                                    },
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _JumpToPageDialog extends StatefulWidget {
  const _JumpToPageDialog({
    required this.currentPage,
    required this.pageCount,
  });

  final int currentPage;
  final int pageCount;

  @override
  State<_JumpToPageDialog> createState() => _JumpToPageDialogState();
}

class _JumpToPageDialogState extends State<_JumpToPageDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '${widget.currentPage}');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Go to page'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: 'Page number (1–${widget.pageCount})',
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Go'),
        ),
      ],
    );
  }
}

class _PageGridPreviewOverlay extends StatefulWidget {
  const _PageGridPreviewOverlay({
    super.key,
    required this.document,
    required this.pageCount,
    required this.currentPage,
    required this.bookmarkedPages,
    required this.onSelectPage,
    required this.onClose,
  });

  final PdfDocument document;
  final int pageCount;
  final int currentPage;
  final Set<int> bookmarkedPages;
  final ValueChanged<int> onSelectPage;
  final VoidCallback onClose;

  @override
  State<_PageGridPreviewOverlay> createState() =>
      _PageGridPreviewOverlayState();
}

class _PageGridPreviewOverlayState extends State<_PageGridPreviewOverlay> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final width = MediaQuery.sizeOf(context).width;
      final crossAxisCount = adaptiveGridColumnCount(width);
      final row = (widget.currentPage - 1) ~/ crossAxisCount;
      final itemWidth = (width - 24 - (crossAxisCount - 1) * 12) / crossAxisCount;
      final rowExtent = (itemWidth / 0.62) + 12;
      final estimatedOffset =
          (row * rowExtent).clamp(0.0, _scrollController.position.maxScrollExtent);
      _scrollController.jumpTo(estimatedOffset);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: colorScheme.surface,
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: SizedBox(
              height: kToolbarHeight,
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Close previews',
                    icon: const Icon(Icons.close),
                    onPressed: widget.onClose,
                  ),
                  Expanded(
                    child: Text(
                      'Pages (${widget.pageCount})',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: GridView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(12),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: adaptiveGridColumnCount(
                  MediaQuery.sizeOf(context).width,
                ),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.62,
              ),
              itemCount: widget.pageCount,
              itemBuilder: (context, index) {
                final pageNumber = index + 1;
                final isCurrent = pageNumber == widget.currentPage;
                final isBookmarked =
                    widget.bookmarkedPages.contains(pageNumber);

                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => widget.onSelectPage(pageNumber),
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isCurrent
                            ? colorScheme.primary
                            : colorScheme.outlineVariant,
                        width: isCurrent ? 2.5 : 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(
                                color: Colors.white,
                                child: PdfPageView(
                                  document: widget.document,
                                  pageNumber: pageNumber,
                                  maximumDpi: 90,
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              if (isBookmarked)
                                Positioned(
                                  top: 4,
                                  right: 4,
                                  child: Container(
                                    padding: const EdgeInsets.all(2),
                                    decoration: BoxDecoration(
                                      color: colorScheme.surface
                                          .withValues(alpha: 0.85),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Icon(
                                      Icons.bookmark,
                                      size: 16,
                                      color: colorScheme.primary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          color: isCurrent
                              ? colorScheme.primaryContainer
                              : colorScheme.surfaceContainerHighest,
                          alignment: Alignment.center,
                          child: Text(
                            '$pageNumber',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: isCurrent
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: isCurrent
                                  ? colorScheme.onPrimaryContainer
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _BookmarksPreviewGrid extends StatelessWidget {
  const _BookmarksPreviewGrid({
    required this.document,
    required this.bookmarks,
    required this.currentPage,
    required this.scrollController,
    required this.onSelectBookmark,
    required this.onDeleteBookmark,
  });

  final PdfDocument? document;
  final List<PdfBookmark> bookmarks;
  final int currentPage;
  final ScrollController scrollController;
  final ValueChanged<PdfBookmark> onSelectBookmark;
  final ValueChanged<PdfBookmark> onDeleteBookmark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (bookmarks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No bookmarks yet. Tap the bookmark icon in the reader toolbar to save a page.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return GridView.builder(
      controller: scrollController,
      padding: const EdgeInsets.all(12),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: adaptiveGridColumnCount(
          MediaQuery.sizeOf(context).width,
        ),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.62,
      ),
      itemCount: bookmarks.length,
      itemBuilder: (context, index) {
        final bookmark = bookmarks[index];
        final isCurrent = bookmark.pageNumber == currentPage;

        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onSelectBookmark(bookmark),
          child: Container(
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isCurrent
                    ? colorScheme.primary
                    : colorScheme.outlineVariant,
                width: isCurrent ? 2 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (document != null)
                        Container(
                          color: Colors.white,
                          child: PdfPageView(
                            document: document,
                            pageNumber: bookmark.pageNumber,
                            maximumDpi: 90,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                            ),
                          ),
                        )
                      else
                        Container(
                          color: colorScheme.surfaceContainerHighest,
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.bookmark_rounded,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: Material(
                          color: colorScheme.surface.withValues(alpha: 0.85),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => onDeleteBookmark(bookmark),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.close,
                                size: 15,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 5,
                  ),
                  color: isCurrent
                      ? colorScheme.primaryContainer
                      : colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Text(
                    'Page ${bookmark.pageNumber}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight:
                          isCurrent ? FontWeight.bold : FontWeight.normal,
                      color: isCurrent
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
