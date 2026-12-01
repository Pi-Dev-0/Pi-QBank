import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:open_file/open_file.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Page colour treatments offered by the reader.
///
/// Chrome tokens travel with each treatment so the top bar, bottom dock,
/// search bar, sheets, and scrubber remain crisp and legible across modes.
enum _PdfColorMode {
  normal,
  sepia,
  night;

  String get label => switch (this) {
        _PdfColorMode.normal => 'Normal',
        _PdfColorMode.sepia => 'Sepia',
        _PdfColorMode.night => 'Night',
      };

  String get description => switch (this) {
        _PdfColorMode.normal => 'Crisp daylight paper',
        _PdfColorMode.sepia => 'Warm low-glare ink',
        _PdfColorMode.night => 'Dark inverted reading',
      };

  IconData get icon => switch (this) {
        _PdfColorMode.normal => Icons.light_mode_rounded,
        _PdfColorMode.sepia => Icons.local_cafe_rounded,
        _PdfColorMode.night => Icons.dark_mode_rounded,
      };

  bool get isDark => this == _PdfColorMode.night;

  Color get scaffoldBackground => switch (this) {
        _PdfColorMode.normal => const Color(0xFFE9EEF4),
        _PdfColorMode.sepia => const Color(0xFFE7D9BE),
        _PdfColorMode.night => const Color(0xFF0E1116),
      };

  Color get surface => switch (this) {
        _PdfColorMode.normal => Colors.white,
        _PdfColorMode.sepia => const Color(0xFFF7EFDE),
        _PdfColorMode.night => const Color(0xFF181D26),
      };

  Color get chromeGlass => switch (this) {
        _PdfColorMode.normal => const Color(0xEBFFFFFF),
        _PdfColorMode.sepia => const Color(0xF0F6ECDA),
        _PdfColorMode.night => const Color(0xEB171C24),
      };

  Color get fieldFill => switch (this) {
        _PdfColorMode.normal => const Color(0xFFF1F4F9),
        _PdfColorMode.sepia => const Color(0xFFECE0C7),
        _PdfColorMode.night => const Color(0xFF232A36),
      };

  Color get foreground => switch (this) {
        _PdfColorMode.normal => const Color(0xFF0F172A),
        _PdfColorMode.sepia => const Color(0xFF3E2E1E),
        _PdfColorMode.night => const Color(0xFFF1F5F9),
      };

  Color get subtitle => switch (this) {
        _PdfColorMode.normal => const Color(0xFF64748B),
        _PdfColorMode.sepia => const Color(0xFF7B6349),
        _PdfColorMode.night => const Color(0xFF94A3B8),
      };

  Color get accent => switch (this) {
        _PdfColorMode.normal => const Color(0xFF4F46E5),
        _PdfColorMode.sepia => const Color(0xFFB45309),
        _PdfColorMode.night => const Color(0xFF60A5FA),
      };

  Color get border => switch (this) {
        _PdfColorMode.normal => const Color(0x140F172A),
        _PdfColorMode.sepia => const Color(0x243E2E1E),
        _PdfColorMode.night => const Color(0x1FFFFFFF),
      };

  Color get track => switch (this) {
        _PdfColorMode.normal => const Color(0x1F0F172A),
        _PdfColorMode.sepia => const Color(0x2E3E2E1E),
        _PdfColorMode.night => const Color(0x33FFFFFF),
      };

  Color get thumbBorder => switch (this) {
        _PdfColorMode.normal => const Color(0xEBFFFFFF),
        _PdfColorMode.sepia => const Color(0xEBFFF4E0),
        _PdfColorMode.night => const Color(0x47FFFFFF),
      };

  Color get paperPreview => switch (this) {
        _PdfColorMode.normal => const Color(0xFFFFFFFF),
        _PdfColorMode.sepia => const Color(0xFFF4ECD8),
        _PdfColorMode.night => const Color(0xFF141820),
      };

  Color get inkPreview => switch (this) {
        _PdfColorMode.normal => const Color(0xFF0F172A),
        _PdfColorMode.sepia => const Color(0xFF3B2F2A),
        _PdfColorMode.night => const Color(0xFFE2E8F0),
      };
}

/// Page arrangement supported by the reader.
enum _PdfReadingDirection {
  vertical,
  horizontal;

  String get label => switch (this) {
        _PdfReadingDirection.vertical => 'Vertical',
        _PdfReadingDirection.horizontal => 'Horizontal',
      };

  IconData get icon => switch (this) {
        _PdfReadingDirection.vertical => Icons.view_day_rounded,
        _PdfReadingDirection.horizontal => Icons.view_carousel_rounded,
      };
}

/// An in-app PDF viewer for local and online PDFs.
///
/// This PDFium-based viewer is built on `pdfrx` and shared across every
/// supported platform. It provides continuous vertical/horizontal scrolling,
/// pinch/wheel zoom, clickable PDF links, full-text search, page thumbnails,
/// table of contents, bookmarks, reading position memory, and text selection.
class InAppPdfViewerPage extends StatefulWidget {
  const InAppPdfViewerPage({
    super.key,
    this.filePath,
    this.pdfUrl,
    this.password,
    required this.title,
  }) : assert(
          filePath != null || pdfUrl != null,
          'Either filePath or pdfUrl must be provided.',
        );

  /// A local PDF file. Takes precedence over [pdfUrl] when both are set.
  final String? filePath;

  /// A remote PDF, or a Google Drive share/download link.
  final String? pdfUrl;

  /// An optional password supplied by the caller. If it is not valid, the
  /// viewer asks the user for a password.
  final String? password;

  final String title;

  @override
  State<InAppPdfViewerPage> createState() => _InAppPdfViewerPageState();
}

class _InAppPdfViewerPageState extends State<InAppPdfViewerPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const ColorFilter _nightModeFilter = ColorFilter.matrix([
    -1,
    0,
    0,
    0,
    255,
    0,
    -1,
    0,
    0,
    255,
    0,
    0,
    -1,
    0,
    255,
    0,
    0,
    0,
    1,
    0,
  ]);

  /// Maps luminance onto a warm paper/ink ramp (#F4ECD8 paper, #3B2F2A ink)
  /// so sepia keeps strong text contrast instead of merely tinting the page.
  static const ColorFilter _sepiaModeFilter = ColorFilter.matrix([
    0.217,
    0.426,
    0.083,
    0,
    59,
    0.222,
    0.435,
    0.085,
    0,
    47,
    0.204,
    0.401,
    0.078,
    0,
    42,
    0,
    0,
    0,
    1,
    0,
  ]);

  static const String _prefColorModeKey = 'pdf_viewer_color_mode';
  static const String _prefDirectionKey = 'pdf_viewer_reading_direction';

  final PdfViewerController _controller = PdfViewerController();
  late final PdfTextSearcher _searcher;
  late final List<PdfViewerPagePaintCallback> _pagePaintCallbacks;
  late final VoidCallback _removeSearchListener;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  /// Turns a silently blank document into an actionable error + retry.
  Timer? _readyWatchdog;
  Timer? _zoomHudTimer;
  Timer? _savePageTimer;

  Uint8List? _bytes;
  bool _loading = true;
  double? _downloadProgress;
  int _downloadedBytes = 0;
  int? _downloadTotalBytes;
  String? _error;
  String? _errorDetail;

  int? _totalPages;
  int _currentPage = 1;
  int? _savedLastPage;
  double _currentZoom = 1.0;
  bool _showZoomHud = false;
  bool _ready = false;
  bool _textSelectionEnabled = false;
  String _selectedText = '';
  bool _askingPassword = false;
  _PdfColorMode _colorMode = _PdfColorMode.normal;
  _PdfReadingDirection _readingDirection = _PdfReadingDirection.vertical;
  bool _isFullscreen = false;
  bool _chromeVisible = true;
  bool _searchVisible = false;
  bool _searchCaseSensitive = false;
  bool _searchPending = false;
  String _lastQuery = '';
  String? _initialPassword;

  // Outline cache so opening the Table of Contents repeatedly is instant.
  Future<List<PdfOutlineNode>>? _outlineFuture;

  // Raw pointer tracking for tap-to-toggle chrome. A Listener is used instead
  // of a GestureDetector so pdfrx keeps receiving its own gestures.
  int _documentPointers = 0;
  Offset? _documentTapStart;
  DateTime? _documentTapStartTime;
  bool _documentTapMoved = false;

  late final Ticker _autoScrollTicker;
  bool _autoScrollEnabled = false;
  bool _autoScrollPaused = false;
  int _autoScrollSpeedIndex = 1;
  Duration _autoScrollLastElapsed = Duration.zero;

  static const List<String> _autoScrollSpeedLabels = [
    '0.5×',
    '1×',
    '1.5×',
    '2×',
    '3×',
  ];
  static const List<double> _autoScrollSpeedValues = [
    0.5,
    1,
    1.5,
    2,
    3,
  ];
  static const double _autoScrollBasePixelsPerSecond = 30;

  final Set<int> _bookmarkedPages = <int>{};
  SharedPreferences? _prefs;

  // Changing this gives pdfrx a fresh source name, which forces it to retry a
  // document that previously failed to parse.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialPassword = widget.password;
    _searcher = PdfTextSearcher(_controller);
    _pagePaintCallbacks = [
      _searcher.pageTextMatchPaintCallback,
    ];
    _removeSearchListener = _searcher.addListener(_handleSearchChanged);
    _controller.addListener(_handleControllerChanged);
    _autoScrollTicker = createTicker(_handleAutoScrollTick);
    _load(initial: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_isFullscreen) {
      // Never leave the system UI hidden after the reader is closed.
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _readyWatchdog?.cancel();
    _zoomHudTimer?.cancel();
    _savePageTimer?.cancel();
    _persistLastPageNow();
    _autoScrollTicker.dispose();
    _controller.removeListener(_handleControllerChanged);
    _removeSearchListener();
    _searcher.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android can restore the system bars after the app returns from the
    // background; re-apply immersive mode so fullscreen survives the trip.
    if (state == AppLifecycleState.resumed && _isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else if (state == AppLifecycleState.paused) {
      _persistLastPageNow();
    }
  }

  ColorFilter? get _activeColorFilter => switch (_colorMode) {
        _PdfColorMode.normal => null,
        _PdfColorMode.night => _nightModeFilter,
        _PdfColorMode.sepia => _sepiaModeFilter,
      };

  /// The top bar stays visible while searching, even in fullscreen.
  bool get _showTopBar => _searchVisible || (!_isFullscreen && _chromeVisible);

  /// The floating bottom dock hides during search, fullscreen, or auto-scroll.
  bool get _showBottomDock =>
      _ready &&
      !_searchVisible &&
      !_isFullscreen &&
      _chromeVisible &&
      !_autoScrollEnabled;

  /// Sepia maps every colour onto a warm luminance ramp, so standard yellow
  /// blends into the paper; use deeper amber highlights instead.
  Color get _matchHighlightColor => _colorMode == _PdfColorMode.sepia
      ? const Color(0x99B45309)
      : Colors.yellow.withOpacity(0.55);

  Color get _activeMatchHighlightColor => _colorMode == _PdfColorMode.sepia
      ? const Color(0xCC92400E)
      : Colors.orange.withOpacity(0.65);

  String get _autoScrollSpeedLabel =>
      _autoScrollSpeedLabels[_autoScrollSpeedIndex];

  String get _documentHash =>
      '${(widget.filePath ?? widget.pdfUrl ?? widget.title).hashCode}';

  String get _sourceName {
    final base = widget.filePath ?? widget.pdfUrl ?? widget.title;
    return '$base#viewer=$_loadGeneration';
  }

  String get _bookmarkKey => 'bookmarks_$_documentHash';
  String get _lastPageKey => 'last_page_$_documentHash';

  Future<void> _loadPreferences() async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;

      final savedBookmarks =
          prefs.getStringList(_bookmarkKey) ?? const <String>[];
      final savedPage = prefs.getInt(_lastPageKey);
      final savedModeName = prefs.getString(_prefColorModeKey);
      final savedDirName = prefs.getString(_prefDirectionKey);

      final restoredMode = _PdfColorMode.values
          .where((m) => m.name == savedModeName)
          .firstOrNull;
      final restoredDir = _PdfReadingDirection.values
          .where((d) => d.name == savedDirName)
          .firstOrNull;

      if (!mounted) return;
      setState(() {
        _bookmarkedPages
          ..clear()
          ..addAll(savedBookmarks.map(int.tryParse).whereType<int>());
        _savedLastPage = savedPage;
        if (restoredMode != null) _colorMode = restoredMode;
        if (restoredDir != null) _readingDirection = restoredDir;
      });
    } catch (_) {
      // Preferences are convenience data; storage errors must never block
      // opening the PDF.
    }
  }

  Future<void> _saveBookmarks() async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      final pages = _bookmarkedPages.toList()..sort();
      await prefs.setStringList(
        _bookmarkKey,
        pages.map((page) => '$page').toList(),
      );
    } catch (_) {}
  }

  void _scheduleSaveLastPage(int page) {
    _savePageTimer?.cancel();
    _savePageTimer = Timer(const Duration(milliseconds: 500), () {
      _persistLastPageNow(page: page);
    });
  }

  void _persistLastPageNow({int? page}) {
    if (!_ready || (_totalPages ?? 0) < 1) return;
    final target = page ?? _currentPage;
    final prefs = _prefs;
    if (prefs != null) {
      prefs.setInt(_lastPageKey, target);
    } else {
      SharedPreferences.getInstance().then((p) {
        _prefs = p;
        p.setInt(_lastPageKey, target);
      }).catchError((_) {});
    }
  }

  Future<void> _load({bool initial = false}) async {
    _resetSearch();
    _cancelReadyWatchdog();
    if (_autoScrollEnabled) _stopAutoScroll();
    _outlineFuture = null;

    final generation = _loadGeneration + 1;
    if (initial) {
      _loadGeneration = generation;
      await _loadPreferences();
    } else {
      setState(() {
        _loadGeneration = generation;
        _loading = true;
        _error = null;
        _errorDetail = null;
        _downloadProgress = null;
        _downloadedBytes = 0;
        _downloadTotalBytes = null;
        _bytes = null;
        _ready = false;
        _totalPages = null;
        _currentPage = 1;
        _selectedText = '';
      });
    }

    try {
      final Uint8List bytes;
      if (widget.filePath != null) {
        final file = File(widget.filePath!);
        if (!await file.exists()) {
          throw const _PdfViewerException(
            'The PDF file could not be found on this device.',
          );
        }
        bytes = await file.readAsBytes();
      } else {
        bytes = await _downloadPdf(widget.pdfUrl!);
      }

      if (!_looksLikePdf(bytes)) {
        throw _PdfViewerException(
          widget.filePath != null
              ? 'This file is not a valid PDF.'
              : 'The link did not return a PDF file. Try opening it in a browser.',
        );
      }
      if (!mounted || generation != _loadGeneration) return;

      setState(() {
        _bytes = bytes;
        _loading = false;
        _error = null;
        _errorDetail = null;
      });
      _startReadyWatchdog(generation);
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = e is _PdfViewerException
            ? e.message
            : widget.filePath != null
                ? 'Could not open the PDF. It may be damaged or password protected.'
                : 'Could not download the PDF. Check your connection and try again.';
        _errorDetail = e is _PdfViewerException ? null : e.toString();
      });
    }
  }

  void _startReadyWatchdog(int generation) {
    _readyWatchdog?.cancel();
    _readyWatchdog = Timer(const Duration(seconds: 20), () {
      if (!mounted ||
          generation != _loadGeneration ||
          _ready ||
          _bytes == null) {
        return;
      }
      if (_askingPassword) {
        _startReadyWatchdog(generation);
        return;
      }
      setState(() {
        _error =
            'This PDF could not be displayed. Try opening it in another app.';
      });
    });
  }

  void _cancelReadyWatchdog() {
    _readyWatchdog?.cancel();
    _readyWatchdog = null;
  }

  Future<Uint8List> _downloadPdf(String url) async {
    final client = http.Client();
    try {
      final original = Uri.parse(_normaliseUrl(url));
      final bytes = await _downloadBytes(original, client);
      if (_looksLikePdf(bytes)) return bytes;

      // Large Google Drive files answer with an HTML "virus scan" page instead
      // of the PDF. Follow its confirmation form once and use the real file.
      final confirmationUrl = _extractDriveConfirmationUrl(bytes, original);
      if (confirmationUrl != null) {
        if (mounted) {
          setState(() {
            _downloadProgress = null;
            _downloadedBytes = 0;
            _downloadTotalBytes = null;
          });
        }
        return _downloadBytes(confirmationUrl, client);
      }
      return bytes;
    } finally {
      client.close();
    }
  }

  Future<Uint8List> _downloadBytes(Uri uri, http.Client client) async {
    final request = http.Request('GET', uri);
    request.headers['User-Agent'] = 'Pi-QBank PDF Viewer';
    final response = await client.send(request);

    if (response.statusCode != 200) {
      throw _PdfViewerException(
        'Could not download the PDF (HTTP ${response.statusCode}).',
      );
    }

    final total = response.contentLength;
    var received = 0;
    final builder = BytesBuilder(copy: false);
    var lastReport = 0;

    await for (final chunk in response.stream) {
      builder.add(chunk);
      received += chunk.length;
      if (!mounted) continue;
      if (total != null && total > 0) {
        final progress = received / total;
        final previous = _downloadProgress;
        if (previous == null || progress - previous >= 0.01) {
          setState(() {
            _downloadProgress = progress.clamp(0.0, 1.0);
            _downloadedBytes = received;
            _downloadTotalBytes = total;
          });
        }
      } else if (received - lastReport >= 64 * 1024) {
        lastReport = received;
        setState(() {
          _downloadedBytes = received;
          _downloadTotalBytes = null;
        });
      }
    }

    return builder.takeBytes();
  }

  /// Turn common Google Drive share links into direct downloads.
  String _normaliseUrl(String url) {
    final uri = Uri.parse(url);
    if (uri.host != 'drive.google.com') return url;

    final id = uri.queryParameters['id'] ??
        RegExp(r'^/file/d/([^/]+)').firstMatch(uri.path)?.group(1);
    if (id != null && id.isNotEmpty) {
      return 'https://drive.google.com/uc?export=download&id=$id';
    }
    return url;
  }

  Uri? _extractDriveConfirmationUrl(Uint8List bytes, Uri original) {
    if (original.host != 'drive.google.com' &&
        original.host != 'drive.usercontent.google.com') {
      return null;
    }

    final html = utf8.decode(bytes, allowMalformed: true);
    final form = RegExp(
      r'<form[^>]+action="([^"]+)"[^>]*>(.*?)</form>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    if (form == null) return null;

    final action = form.group(1);
    final formBody = form.group(2);
    if (action == null || formBody == null) return null;

    final params = <String, String>{};
    for (final input in RegExp(
      r'<input[^>]*>',
      caseSensitive: false,
    ).allMatches(formBody)) {
      final tag = input.group(0);
      if (tag == null) continue;
      final name = RegExp(
        r'name="([^"]+)"',
        caseSensitive: false,
      ).firstMatch(tag)?.group(1);
      final value = RegExp(
        r'value="([^"]*)"',
        caseSensitive: false,
      ).firstMatch(tag)?.group(1);
      if (name != null && value != null) {
        params[name] = _decodeHtmlAttribute(value);
      }
    }

    if (params['id'] == null) return null;

    final base = original.resolve(_decodeHtmlAttribute(action));
    return base.replace(queryParameters: {
      ...base.queryParameters,
      ...params,
      'export': params['export'] ?? 'download',
    });
  }

  String _decodeHtmlAttribute(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  bool _looksLikePdf(Uint8List bytes) {
    final limit = bytes.length < 1024 ? bytes.length : 1024;
    final header = latin1.decode(bytes.sublist(0, limit), allowInvalid: true);
    return header.contains('%PDF-');
  }

  void _handleControllerChanged() {
    if (!mounted || !_ready || !_controller.isReady) return;
    final zoom = _controller.currentZoom;
    if ((zoom - _currentZoom).abs() >= 0.02) {
      _currentZoom = zoom;
      _triggerZoomHud();
    }
  }

  void _triggerZoomHud() {
    _zoomHudTimer?.cancel();
    if (!_showZoomHud && mounted) {
      setState(() => _showZoomHud = true);
    } else if (mounted) {
      setState(() {});
    }
    _zoomHudTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _showZoomHud = false);
    });
  }

  Future<void> _toggleBookmark({int? page}) async {
    if (!_ready || (_totalPages ?? 0) == 0) {
      _showMessage('The document is still loading.');
      return;
    }
    if (_autoScrollEnabled) _stopAutoScroll();

    final targetPage = page ?? _currentPage;
    final adding = !_bookmarkedPages.contains(targetPage);
    setState(() {
      if (adding) {
        _bookmarkedPages.add(targetPage);
      } else {
        _bookmarkedPages.remove(targetPage);
      }
    });
    HapticFeedback.selectionClick();
    await _saveBookmarks();

    if (!mounted) return;
    if (adding) {
      _showMessage(
        'Page $targetPage bookmarked',
        icon: Icons.bookmark_added_rounded,
        color: _colorMode.accent,
      );
    } else {
      _showMessage(
        'Bookmark removed from page $targetPage',
        icon: Icons.bookmark_remove_rounded,
      );
    }
  }

  void _handleViewerReady(
    PdfDocument document,
    PdfViewerController controller,
  ) {
    if (!mounted) return;
    _cancelReadyWatchdog();
    final total = document.pages.length;
    if (total == 0) {
      setState(() {
        _ready = true;
        _totalPages = 0;
        _currentPage = 1;
        _currentZoom = controller.currentZoom;
      });
      return;
    }

    final initialPage = (controller.pageNumber ?? 1).clamp(1, total);
    setState(() {
      _ready = true;
      _totalPages = total;
      _currentPage = initialPage;
      _currentZoom = controller.currentZoom;
      _outlineFuture = document.loadOutline();
    });

    final resumePage = _savedLastPage;
    if (resumePage != null && resumePage > 1 && resumePage <= total) {
      _showMessage(
        'Resumed at page $resumePage',
        icon: Icons.history_rounded,
        actionLabel: 'Page 1',
        onAction: () => _goToPage(1),
      );
    }
  }

  void _handleDocumentChanged(PdfDocument? document) {
    if (!mounted) return;
    final pages = document?.pages.length;
    if (pages == null) {
      if (_autoScrollEnabled) _stopAutoScroll();
      if (_searchVisible || _searcher.matches.isNotEmpty) {
        _resetSearch();
      }
      _outlineFuture = null;
      if (_totalPages != null || _ready) {
        setState(() {
          _totalPages = null;
          _ready = false;
        });
      }
      return;
    }
    _cancelReadyWatchdog();
    _outlineFuture ??= document?.loadOutline();
    if (pages == _totalPages) return;

    setState(() {
      _totalPages = pages;
      _currentPage = pages > 0 ? _currentPage.clamp(1, pages) : 1;
    });
  }

  void _handlePageChanged(int? pageNumber) {
    if (!mounted || pageNumber == null) return;
    final total = _totalPages;
    if (total != null && total < 1) return;
    final page = total == null ? pageNumber : pageNumber.clamp(1, total);
    if (page == _currentPage) return;
    setState(() => _currentPage = page);
    _scheduleSaveLastPage(page);
  }

  Future<String?> _askForPassword() async {
    if (_initialPassword != null) {
      final password = _initialPassword;
      _initialPassword = null;
      return password;
    }
    if (_askingPassword || !mounted) return null;
    _askingPassword = true;

    final textController = TextEditingController();
    var obscure = true;
    try {
      final password = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: _colorMode.surface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Row(
              children: [
                Icon(Icons.lock_outline_rounded, color: _colorMode.accent),
                const SizedBox(width: 10),
                Text(
                  'Password required',
                  style: TextStyle(color: _colorMode.foreground),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'This PDF is protected. Enter its password to unlock.',
                  style: TextStyle(color: _colorMode.subtitle, fontSize: 13.5),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: textController,
                  autofocus: true,
                  obscureText: obscure,
                  style: TextStyle(color: _colorMode.foreground),
                  decoration: InputDecoration(
                    labelText: 'Password',
                    filled: true,
                    fillColor: _colorMode.fieldFill,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    suffixIcon: IconButton(
                      tooltip: obscure ? 'Show password' : 'Hide password',
                      icon: Icon(
                        obscure
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        size: 20,
                      ),
                      onPressed: () =>
                          setDialogState(() => obscure = !obscure),
                    ),
                  ),
                  onSubmitted: (value) {
                    if (value.isNotEmpty) {
                      Navigator.of(dialogContext).pop(value);
                    }
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _colorMode.accent,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  if (textController.text.isNotEmpty) {
                    Navigator.of(dialogContext).pop(textController.text);
                  }
                },
                child: const Text('Unlock'),
              ),
            ],
          ),
        ),
      );
      return password;
    } finally {
      textController.dispose();
      _askingPassword = false;
    }
  }

  Future<void> _goToPage(int page) async {
    if (_autoScrollEnabled) _stopAutoScroll();
    final total = _totalPages;
    if (!_ready || total == null || total == 0) return;
    final target = page.clamp(1, total);
    await _controller.goToPage(
      pageNumber: target,
      duration: const Duration(milliseconds: 260),
    );
  }

  Future<void> _previousPage() => _goToPage(_currentPage - 1);

  Future<void> _nextPage() => _goToPage(_currentPage + 1);

  Future<void> _firstPage() => _goToPage(1);

  Future<void> _lastPage() async {
    final total = _totalPages;
    if (total == null) return;
    await _goToPage(total);
  }

  Future<void> _zoomIn() async {
    if (_autoScrollEnabled) _stopAutoScroll();
    if (!_ready) return;
    await _controller.zoomUp();
  }

  Future<void> _zoomOut() async {
    if (_autoScrollEnabled) _stopAutoScroll();
    if (!_ready) return;
    await _controller.zoomDown();
  }

  Future<void> _fitWidth() async {
    if (_autoScrollEnabled) _stopAutoScroll();
    if (!_ready) return;
    final total = _totalPages ?? _controller.pageCount;
    if (total < 1) return;
    final page = (_controller.pageNumber ?? _currentPage).clamp(1, total);
    await _controller.goTo(
      _controller.calcMatrixFitWidthForPage(pageNumber: page),
      duration: const Duration(milliseconds: 240),
    );
  }

  Future<void> _fitPage() async {
    if (_autoScrollEnabled) _stopAutoScroll();
    if (!_ready) return;
    final total = _totalPages ?? _controller.pageCount;
    if (total < 1) return;
    final page = (_controller.pageNumber ?? _currentPage).clamp(1, total);
    await _controller.goTo(
      _controller.calcMatrixForFit(pageNumber: page),
      duration: const Duration(milliseconds: 240),
    );
  }

  Future<void> _actualSize() async {
    if (_autoScrollEnabled) _stopAutoScroll();
    if (!_ready) return;
    final total = _totalPages ?? _controller.pageCount;
    if (total < 1) return;
    final page = (_controller.pageNumber ?? _currentPage).clamp(1, total);
    final pageRect = _controller.layout.pageLayouts[page - 1];
    await _controller.goTo(
      _controller.calcMatrixFor(pageRect.center, zoom: 1),
      duration: const Duration(milliseconds: 220),
    );
  }

  Future<void> _scrollBy(double dx, double dy) async {
    if (_autoScrollEnabled) _stopAutoScroll();
    if (!_ready) return;
    final matrix = _controller.value.clone()..translate(dx, dy);
    await _controller.goTo(
      _controller.makeMatrixInSafeRange(matrix),
      duration: const Duration(milliseconds: 110),
    );
  }

  void _startAutoScroll() {
    if (_autoScrollEnabled) return;
    if (!_ready) {
      _showMessage('The document is still loading.');
      return;
    }

    final viewRect = _controller.visibleRect;
    final documentSize = _controller.documentSize;
    final isHorizontal = _readingDirection == _PdfReadingDirection.horizontal;
    final remaining = isHorizontal
        ? documentSize.width - viewRect.width
        : documentSize.height - viewRect.height;

    if (remaining <= 1) {
      _showMessage('This document fits on screen; nothing to auto-scroll.');
      return;
    }

    final atEnd = isHorizontal
        ? viewRect.right >= documentSize.width - 1
        : viewRect.bottom >= documentSize.height - 1;
    if (atEnd) {
      _showMessage(
        'You are at the end of the document.',
        icon: Icons.info_outline_rounded,
        color: Colors.orange.shade700,
      );
      return;
    }

    _autoScrollLastElapsed = Duration.zero;
    setState(() {
      _autoScrollEnabled = true;
      _autoScrollPaused = false;
    });
    _autoScrollTicker.start();
    HapticFeedback.mediumImpact();
  }

  void _pauseAutoScroll() {
    if (!_autoScrollEnabled || _autoScrollPaused) return;
    _autoScrollTicker.stop();
    if (mounted) {
      setState(() => _autoScrollPaused = true);
    }
    HapticFeedback.selectionClick();
  }

  void _resumeAutoScroll() {
    if (!_autoScrollEnabled || !_autoScrollPaused) return;
    _autoScrollLastElapsed = Duration.zero;
    setState(() => _autoScrollPaused = false);
    _autoScrollTicker.start();
    HapticFeedback.selectionClick();
  }

  void _toggleAutoScrollPause() {
    if (_autoScrollPaused) {
      _resumeAutoScroll();
    } else {
      _pauseAutoScroll();
    }
  }

  void _stopAutoScroll() {
    if (!_autoScrollEnabled) return;
    _autoScrollTicker.stop();
    if (mounted) {
      setState(() {
        _autoScrollEnabled = false;
        _autoScrollPaused = false;
      });
    }
  }

  void _handleAutoScrollTick(Duration elapsed) {
    if (!_autoScrollEnabled || _autoScrollPaused) return;
    if (!_ready) {
      _stopAutoScroll();
      return;
    }

    final rawDeltaSeconds = (elapsed - _autoScrollLastElapsed).inMicroseconds /
        Duration.microsecondsPerSecond;
    _autoScrollLastElapsed = elapsed;
    if (rawDeltaSeconds <= 0) return;
    // Cap elapsed delta so a background trip never leaps ahead.
    final deltaSeconds = math.min(rawDeltaSeconds, 0.1);

    final pixels = _autoScrollBasePixelsPerSecond *
        _autoScrollSpeedValues[_autoScrollSpeedIndex] *
        deltaSeconds;
    final isHorizontal = _readingDirection == _PdfReadingDirection.horizontal;
    final before = _controller.visibleRect;
    final documentSize = _controller.documentSize;
    final matrix = _controller.value.clone()
      ..translate(isHorizontal ? -pixels : 0.0, isHorizontal ? 0.0 : -pixels);
    _controller.value = matrix;
    final after = _controller.visibleRect;

    final reachedEnd = isHorizontal
        ? after.right >= documentSize.width - 1
        : after.bottom >= documentSize.height - 1;
    final didNotMove = isHorizontal
        ? (after.left - before.left).abs() < 0.01
        : (after.top - before.top).abs() < 0.01;
    if (reachedEnd || didNotMove) {
      _stopAutoScroll();
      _showMessage(
        'Auto-scroll finished',
        icon: Icons.check_circle_rounded,
        color: Colors.green.shade700,
      );
    }
  }

  void _cycleAutoScrollSpeed() {
    setState(() {
      _autoScrollSpeedIndex =
          (_autoScrollSpeedIndex + 1) % _autoScrollSpeedLabels.length;
    });
    HapticFeedback.selectionClick();
  }

  Future<void> _showGoToPageDialog() async {
    final total = _totalPages;
    if (!_ready || total == null || total < 1) return;

    final textController = TextEditingController(text: '$_currentPage');
    textController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: textController.text.length,
    );

    final page = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _colorMode.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            Icon(Icons.tag_rounded, color: _colorMode.accent),
            const SizedBox(width: 10),
            Text(
              'Go to page',
              style: TextStyle(color: _colorMode.foreground),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: textController,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: TextStyle(
                color: _colorMode.foreground,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              decoration: InputDecoration(
                hintText: 'Page number',
                helperText: 'Enter a page between 1 and $total',
                helperStyle: TextStyle(color: _colorMode.subtitle),
                filled: true,
                fillColor: _colorMode.fieldFill,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (value) {
                final parsed = int.tryParse(value);
                if (parsed != null) Navigator.of(dialogContext).pop(parsed);
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                ActionChip(
                  label: const Text('First (1)'),
                  onPressed: () => Navigator.of(dialogContext).pop(1),
                ),
                const SizedBox(width: 8),
                ActionChip(
                  label: Text('Last ($total)'),
                  onPressed: () => Navigator.of(dialogContext).pop(total),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _colorMode.accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final parsed = int.tryParse(textController.text);
              if (parsed != null) Navigator.of(dialogContext).pop(parsed);
            },
            child: const Text('Go'),
          ),
        ],
      ),
    );
    textController.dispose();

    if (!mounted || page == null) return;
    if (page < 1 || page > total) {
      _showMessage('Enter a page number between 1 and $total.');
      return;
    }
    await _goToPage(page);
  }

  void _openSearch({String? initialQuery}) {
    if (!_ready) return;
    if (_autoScrollEnabled) _stopAutoScroll();
    setState(() {
      _searchVisible = true;
      _chromeVisible = true;
    });
    if (initialQuery != null && initialQuery.trim().isNotEmpty) {
      final clean = initialQuery.trim();
      _searchController.text = clean;
      _onSearchChanged(clean, immediate: true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchVisible) _searchFocusNode.requestFocus();
    });
  }

  void _closeSearch() {
    _searchFocusNode.unfocus();
    _resetSearch();
  }

  void _resetSearch() {
    final hadSearch = _searchVisible ||
        _searchPending ||
        _searchController.text.isNotEmpty ||
        _searcher.matches.isNotEmpty;

    _lastQuery = '';
    _searchVisible = false;
    _searchPending = false;
    _searcher.resetTextSearch();
    _searchController.clear();

    if (hadSearch && mounted) setState(() {});
  }

  void _handleSearchChanged() {
    if (!mounted) return;

    // A cancelled search can still publish one stale page result: pdfrx
    // checks its session before loading a page, but not after. Clear it so
    // highlights cannot reappear after the search bar has been closed.
    if (!_searchVisible && _searchController.text.trim().isEmpty) {
      if (_searcher.matches.isNotEmpty) {
        _searcher.resetTextSearch();
      }
      return;
    }

    final wasPending = _searchPending;
    if (_searcher.matches.isNotEmpty || !_searcher.isSearching) {
      _searchPending = false;
    }
    if (_searchVisible || wasPending != _searchPending) {
      setState(() {});
    }
  }

  Future<void> _goToNextMatch() async {
    if (!_ready || _searcher.matches.isEmpty) return;
    if (_autoScrollEnabled) _stopAutoScroll();
    await _searcher.goToNextMatch();
    if (mounted) setState(() {});
  }

  Future<void> _goToPrevMatch() async {
    if (!_ready || _searcher.matches.isEmpty) return;
    if (_autoScrollEnabled) _stopAutoScroll();
    await _searcher.goToPrevMatch();
    if (mounted) setState(() {});
  }

  void _onSearchChanged(String value, {bool immediate = false}) {
    if (!_ready) return;
    final query = value.trim();

    if (query.isEmpty) {
      _lastQuery = '';
      _searcher.resetTextSearch();
      setState(() => _searchPending = false);
      return;
    }

    if (!immediate && query == _lastQuery) return;

    _lastQuery = query;
    _searcher.resetTextSearch();
    setState(() => _searchPending = true);
    _searcher.startTextSearch(
      query,
      caseInsensitive: !_searchCaseSensitive,
      searchImmediately: immediate,
    );
  }

  void _toggleSearchCaseSensitive() {
    setState(() => _searchCaseSensitive = !_searchCaseSensitive);
    final query = _searchController.text.trim();
    if (query.isNotEmpty) {
      _onSearchChanged(query, immediate: true);
    }
  }

  void _handleEscape() {
    if (_searchVisible) {
      _closeSearch();
      return;
    }
    if (_textSelectionEnabled) {
      _disableTextSelection();
      return;
    }
    if (_isFullscreen) _exitFullscreen();
  }

  void _toggleTextSelection() {
    if (_autoScrollEnabled) _stopAutoScroll();
    setState(() {
      _textSelectionEnabled = !_textSelectionEnabled;
      _selectedText = '';
    });
    HapticFeedback.selectionClick();
  }

  void _disableTextSelection() {
    if (!_textSelectionEnabled) return;
    setState(() {
      _textSelectionEnabled = false;
      _selectedText = '';
    });
  }

  Future<void> _copySelectedText() async {
    final text = _selectedText.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.selectionClick();
    if (!mounted) return;
    _showMessage(
      'Copied to clipboard',
      icon: Icons.content_copy_rounded,
      color: _colorMode.accent,
    );
  }

  /// Enters or leaves distraction-free reading.
  void _toggleFullscreen() {
    final next = !_isFullscreen;
    setState(() {
      _isFullscreen = next;
      if (!next) _chromeVisible = true;
    });

    if (next) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    HapticFeedback.selectionClick();
  }

  void _exitFullscreen() {
    if (!_isFullscreen) return;
    _toggleFullscreen();
  }

  void _setColorMode(_PdfColorMode mode) {
    if (mode == _colorMode) return;
    setState(() => _colorMode = mode);
    HapticFeedback.selectionClick();
    _prefs?.setString(_prefColorModeKey, mode.name);
  }

  void _setReadingDirection(_PdfReadingDirection direction) {
    if (direction == _readingDirection) return;
    if (_autoScrollEnabled) _stopAutoScroll();
    final pageToPreserve = _currentPage;
    setState(() => _readingDirection = direction);
    HapticFeedback.selectionClick();
    _prefs?.setString(_prefDirectionKey, direction.name);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ready || !_controller.isReady) return;
      _controller.relayout();
      _controller.goToPage(
        pageNumber: pageToPreserve,
        duration: const Duration(milliseconds: 220),
      );
    });
  }

  void _handleDocumentPointerDown(PointerDownEvent event) {
    _documentPointers++;
    if (_documentPointers > 1) {
      _documentTapMoved = true;
      return;
    }
    _documentTapStart = event.position;
    _documentTapStartTime = DateTime.now();
    _documentTapMoved = false;
  }

  void _handleDocumentPointerMove(PointerMoveEvent event) {
    final start = _documentTapStart;
    if (start == null || _documentTapMoved) return;
    if ((event.position - start).distance > 10) {
      _documentTapMoved = true;
    }
  }

  void _handleDocumentPointerUp(PointerUpEvent event) {
    _documentPointers = math.max(0, _documentPointers - 1);
    if (_documentPointers > 0) return;

    final start = _documentTapStart;
    final startedAt = _documentTapStartTime;
    final moved = _documentTapMoved;
    _documentTapStart = null;
    _documentTapStartTime = null;
    _documentTapMoved = false;

    if (start == null || startedAt == null || moved) return;
    if ((event.position - start).distance > 10) return;
    if (DateTime.now().difference(startedAt) >
        const Duration(milliseconds: 350)) {
      return;
    }
    _toggleChrome();
  }

  void _handleDocumentPointerCancel(PointerCancelEvent event) {
    _documentPointers = math.max(0, _documentPointers - 1);
    if (_documentPointers == 0) {
      _documentTapStart = null;
      _documentTapStartTime = null;
      _documentTapMoved = false;
    }
  }

  void _toggleChrome() {
    if (_searchVisible || _isFullscreen || _textSelectionEnabled) return;
    setState(() => _chromeVisible = !_chromeVisible);
  }

  Future<void> _handleLinkTap(PdfLink link) async {
    if (link.dest != null) {
      if (_autoScrollEnabled) _stopAutoScroll();
      await _controller.goToDest(link.dest);
      return;
    }
    final url = link.url;
    if (url == null) return;

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _colorMode.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            Icon(Icons.link_rounded, color: _colorMode.accent),
            const SizedBox(width: 10),
            Text(
              'Open external link?',
              style: TextStyle(color: _colorMode.foreground, fontSize: 18),
            ),
          ],
        ),
        content: Text(
          url.toString(),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _colorMode.subtitle, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _colorMode.accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Open'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openExternally() async {
    try {
      if (widget.filePath != null) {
        final result = await OpenFile.open(widget.filePath!);
        if (result.type == ResultType.done) return;
      } else if (widget.pdfUrl != null) {
        final uri = Uri.parse(widget.pdfUrl!);
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return;
        }
      }
    } catch (_) {}

    if (!mounted) return;
    _showMessage('Could not open the PDF in another application.');
  }

  Future<void> _sharePdf() async {
    try {
      if (widget.filePath != null) {
        await Share.shareXFiles(
          [XFile(widget.filePath!)],
          subject: widget.title,
          text: 'Sharing PDF: ${widget.title}',
        );
      } else if (widget.pdfUrl != null) {
        await Share.share(widget.pdfUrl!, subject: widget.title);
      }
    } catch (_) {
      if (mounted) {
        _showMessage('Sharing is not available on this device.');
      }
    }
  }

  Future<void> _printPdf() async {
    final bytes = _bytes;
    if (bytes == null) return;
    try {
      await Printing.layoutPdf(
        name: widget.title,
        onLayout: (_) async => bytes,
      );
    } catch (_) {
      if (mounted) {
        _showMessage('Printing is not available on this device.');
      }
    }
  }

  void _retryViewer() {
    _resetSearch();
    if (_autoScrollEnabled) _stopAutoScroll();
    setState(() {
      _loadGeneration++;
      _ready = false;
      _totalPages = null;
      _currentPage = 1;
      _outlineFuture = null;
    });
  }

  PdfPageLayout _layoutPages(List<PdfPage> pages, PdfViewerParams params) {
    if (_readingDirection == _PdfReadingDirection.horizontal) {
      final height = pages.fold<double>(
            0,
            (prev, page) => math.max(prev, page.height),
          ) +
          params.margin * 2;
      final pageLayouts = <Rect>[];
      var x = params.margin;
      for (final page in pages) {
        pageLayouts.add(
          Rect.fromLTWH(
            x,
            (height - page.height) / 2,
            page.width,
            page.height,
          ),
        );
        x += page.width + params.margin;
      }
      return PdfPageLayout(
        pageLayouts: pageLayouts,
        documentSize: Size(x, height),
      );
    }

    final width = pages.fold<double>(
          0,
          (prev, page) => math.max(prev, page.width),
        ) +
        params.margin * 2;
    final pageLayouts = <Rect>[];
    var y = params.margin;
    for (final page in pages) {
      pageLayouts.add(
        Rect.fromLTWH(
          (width - page.width) / 2,
          y,
          page.width,
          page.height,
        ),
      );
      y += page.height + params.margin;
    }
    return PdfPageLayout(
      pageLayouts: pageLayouts,
      documentSize: Size(width, y),
    );
  }

  Future<List<PdfOutlineNode>> _loadOutlineSafely() async {
    final result = await _controller.useDocument((doc) => doc.loadOutline());
    return result ?? const <PdfOutlineNode>[];
  }

  Future<void> _showNavigatorSheet({int initialTab = 0}) async {
    if (!_ready || (_totalPages ?? 0) == 0) return;
    if (_autoScrollEnabled) _stopAutoScroll();

    final total = _totalPages ?? 0;
    final outlineFuture = _outlineFuture ??= _loadOutlineSafely();

    final result = await showModalBottomSheet<_NavigatorSelection>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _DocumentNavigatorSheet(
        initialTab: initialTab,
        totalPages: total,
        currentPage: _currentPage,
        colorMode: _colorMode,
        colorFilter: _activeColorFilter,
        documentRef: _controller.documentRef,
        outlineFuture: outlineFuture,
        bookmarkedPages: _bookmarkedPages,
        onToggleBookmark: (page) => _toggleBookmark(page: page),
        onClearBookmarks: () async {
          setState(() => _bookmarkedPages.clear());
          await _saveBookmarks();
        },
      ),
    );

    if (!mounted || result == null) return;
    if (result.dest != null) {
      await _controller.goToDest(result.dest);
    } else if (result.page != null) {
      await _goToPage(result.page!);
    }
  }

  Future<void> _showDisplaySettingsSheet() async {
    if (_autoScrollEnabled) _stopAutoScroll();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final zoomPercent = (_currentZoom * 100).round();
          return _ReaderSettingsSheet(
            colorMode: _colorMode,
            readingDirection: _readingDirection,
            zoomPercent: zoomPercent,
            autoScrollEnabled: _autoScrollEnabled,
            autoScrollSpeedLabel: _autoScrollSpeedLabel,
            autoScrollSpeedIndex: _autoScrollSpeedIndex,
            speedLabels: _autoScrollSpeedLabels,
            ready: _ready,
            onColorModeSelected: (mode) {
              _setColorMode(mode);
              setSheetState(() {});
            },
            onDirectionSelected: (dir) {
              _setReadingDirection(dir);
              setSheetState(() {});
            },
            onZoomIn: () async {
              await _zoomIn();
              setSheetState(() {});
            },
            onZoomOut: () async {
              await _zoomOut();
              setSheetState(() {});
            },
            onFitWidth: () async {
              await _fitWidth();
              setSheetState(() {});
            },
            onFitPage: () async {
              await _fitPage();
              setSheetState(() {});
            },
            onActualSize: () async {
              await _actualSize();
              setSheetState(() {});
            },
            onStartAutoScroll: () {
              Navigator.of(sheetContext).pop();
              _startAutoScroll();
            },
            onSpeedIndexSelected: (index) {
              setState(() => _autoScrollSpeedIndex = index);
              setSheetState(() {});
              HapticFeedback.selectionClick();
            },
          );
        },
      ),
    );
  }

  Future<void> _showDocumentInfoDialog() async {
    final total = _totalPages;
    final byteCount = _bytes?.length;
    final sourceLabel = widget.filePath ?? widget.pdfUrl ?? 'Unknown';
    String pageSizeLabel = '—';
    if (_ready && _controller.isReady && _controller.layout.pageLayouts.isNotEmpty) {
      final rect = _controller.layout.pageLayouts[
          (_currentPage - 1).clamp(0, _controller.layout.pageLayouts.length - 1)];
      pageSizeLabel = '${rect.width.round()} × ${rect.height.round()} pt';
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _colorMode.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            Icon(Icons.info_outline_rounded, color: _colorMode.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Document details',
                style: TextStyle(color: _colorMode.foreground, fontSize: 18),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow(
              label: 'Title',
              value: widget.title,
              colorMode: _colorMode,
            ),
            _InfoRow(
              label: 'Pages',
              value: total == null ? '—' : '$total',
              colorMode: _colorMode,
            ),
            _InfoRow(
              label: 'File size',
              value: byteCount == null ? '—' : _formatBytes(byteCount),
              colorMode: _colorMode,
            ),
            _InfoRow(
              label: 'Page size',
              value: pageSizeLabel,
              colorMode: _colorMode,
            ),
            _InfoRow(
              label: 'Bookmarks',
              value: '${_bookmarkedPages.length}',
              colorMode: _colorMode,
            ),
            _InfoRow(
              label: widget.filePath != null ? 'Location' : 'Source URL',
              value: sourceLabel,
              colorMode: _colorMode,
              maxLines: 3,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _showKeyboardShortcuts() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _colorMode.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Row(
          children: [
            Icon(Icons.keyboard_rounded, color: _colorMode.accent),
            const SizedBox(width: 10),
            Text(
              'Keyboard shortcuts',
              style: TextStyle(color: _colorMode.foreground, fontSize: 18),
            ),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ShortcutRow(
                  keys: '← / →',
                  action: 'Previous / next page',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'PgUp / PgDn',
                  action: 'Previous / next page',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'Home / End',
                  action: 'First / last page',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: '↑ / ↓',
                  action: 'Scroll vertically',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'Ctrl + / −',
                  action: 'Zoom in / out',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'Ctrl+0 / 1 / 2',
                  action: 'Fit page / width / 100%',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'Ctrl+F',
                  action: 'Search in document',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'Ctrl+G',
                  action: 'Go to page',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'Ctrl+B',
                  action: 'Toggle bookmark',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'F11',
                  action: 'Toggle fullscreen',
                  colorMode: _colorMode,
                ),
                _ShortcutRow(
                  keys: 'Esc',
                  action: 'Close bar / exit fullscreen',
                  colorMode: _colorMode,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _showMessage(
    String message, {
    IconData? icon,
    Color? color,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, color: Colors.white, size: 19),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
          action: actionLabel != null && onAction != null
              ? SnackBarAction(
                  label: actionLabel,
                  textColor: Colors.white,
                  onPressed: onAction,
                )
              : null,
          backgroundColor: color ?? const Color(0xFF1E293B),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            _showBottomDock ? 82 : 18,
          ),
          duration: const Duration(milliseconds: 2200),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final systemOverlayStyle = _colorMode.isDark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemOverlayStyle,
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): _previousPage,
          const SingleActivator(LogicalKeyboardKey.arrowRight): _nextPage,
          const SingleActivator(LogicalKeyboardKey.pageUp): _previousPage,
          const SingleActivator(LogicalKeyboardKey.pageDown): _nextPage,
          const SingleActivator(LogicalKeyboardKey.home): _firstPage,
          const SingleActivator(LogicalKeyboardKey.end): _lastPage,
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _scrollBy(0, -48),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _scrollBy(0, 48),
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              _openSearch,
          const SingleActivator(LogicalKeyboardKey.keyG, control: true):
              _showGoToPageDialog,
          const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
              _toggleBookmark(),
          const SingleActivator(LogicalKeyboardKey.f11): _toggleFullscreen,
          const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
          const SingleActivator(LogicalKeyboardKey.equal, control: true):
              _zoomIn,
          const SingleActivator(
            LogicalKeyboardKey.equal,
            control: true,
            shift: true,
          ): _zoomIn,
          const SingleActivator(LogicalKeyboardKey.add, control: true): _zoomIn,
          const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
              _zoomIn,
          const SingleActivator(LogicalKeyboardKey.minus, control: true):
              _zoomOut,
          const SingleActivator(
            LogicalKeyboardKey.numpadSubtract,
            control: true,
          ): _zoomOut,
          const SingleActivator(LogicalKeyboardKey.digit0, control: true):
              _fitPage,
          const SingleActivator(LogicalKeyboardKey.digit1, control: true):
              _fitWidth,
          const SingleActivator(LogicalKeyboardKey.digit2, control: true):
              _actualSize,
        },
        child: Focus(
          autofocus: true,
          child: PopScope(
            canPop: !_searchVisible && !_isFullscreen && !_textSelectionEnabled,
            onPopInvokedWithResult: (didPop, result) {
              if (didPop) return;
              if (_searchVisible) {
                _closeSearch();
              } else if (_textSelectionEnabled) {
                _disableTextSelection();
              } else if (_isFullscreen) {
                _exitFullscreen();
              }
            },
            child: Scaffold(
              backgroundColor: _colorMode.scaffoldBackground,
              appBar: !_showTopBar
                  ? null
                  : _searchVisible
                      ? _buildSearchAppBar()
                      : _buildReaderAppBar(),
              body: _buildBody(),
            ),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildReaderAppBar() {
    final total = _totalPages;
    final hasPages = _ready && total != null && total > 0;
    final isBookmarked = _bookmarkedPages.contains(_currentPage);
    final zoomPct = (_currentZoom * 100).round();
    final subtitle = hasPages
        ? 'Page $_currentPage of $total • $zoomPct%'
        : (_loading ? 'Loading…' : 'Preparing document…');

    final canShare =
        Platform.isAndroid || Platform.isMacOS || Platform.isWindows;
    final showShortcuts = !Platform.isAndroid;

    return _ReaderTopBar(
      title: widget.title,
      subtitle: subtitle,
      colorMode: _colorMode,
      controller: _controller,
      readingDirection: _readingDirection,
      ready: hasPages,
      isBookmarked: isBookmarked,
      bookmarkCount: _bookmarkedPages.length,
      onBack: () => Navigator.of(context).maybePop(),
      onTitleTap: hasPages ? () => _showNavigatorSheet(initialTab: 0) : null,
      onSearch: hasPages ? _openSearch : null,
      onNavigator: hasPages ? () => _showNavigatorSheet(initialTab: 0) : null,
      onToggleBookmark: hasPages ? () => _toggleBookmark() : null,
      moreMenu: PopupMenuButton<String>(
        tooltip: 'More options',
        icon: Icon(Icons.more_vert_rounded, color: _colorMode.foreground),
        menuPadding: const EdgeInsets.symmetric(vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: _colorMode.border),
        ),
        elevation: 14,
        shadowColor: Colors.black.withOpacity(0.25),
        surfaceTintColor: Colors.transparent,
        color: _colorMode.surface,
        constraints: const BoxConstraints(minWidth: 236, maxWidth: 276),
        onSelected: (value) {
          switch (value) {
            case 'display-settings':
              _showDisplaySettingsSheet();
            case 'toc':
              _showNavigatorSheet(initialTab: 1);
            case 'bookmarks':
              _showNavigatorSheet(initialTab: 2);
            case 'goto-page':
              _showGoToPageDialog();
            case 'share':
              _sharePdf();
            case 'print':
              _printPdf();
            case 'open-external':
              _openExternally();
            case 'doc-info':
              _showDocumentInfoDialog();
            case 'keyboard-shortcuts':
              _showKeyboardShortcuts();
          }
        },
        itemBuilder: (context) => [
          _buildMenuItem(
            value: 'display-settings',
            icon: Icons.tune_rounded,
            label: 'Display & reading',
            iconColor: _colorMode.accent,
            enabled: hasPages,
          ),
          _buildMenuItem(
            value: 'toc',
            icon: Icons.toc_rounded,
            label: 'Table of contents',
            iconColor: const Color(0xFF0EA5E9),
            enabled: hasPages,
          ),
          _buildMenuItem(
            value: 'bookmarks',
            icon: Icons.bookmarks_rounded,
            label: 'Bookmarks (${_bookmarkedPages.length})',
            iconColor: const Color(0xFFEF4444),
            enabled: hasPages,
          ),
          _buildMenuItem(
            value: 'goto-page',
            icon: Icons.tag_rounded,
            label: 'Go to page…',
            shortcut: total == null ? null : '$_currentPage/$total',
            iconColor: const Color(0xFF8B5CF6),
            enabled: hasPages,
          ),
          const PopupMenuDivider(height: 1),
          if (canShare)
            _buildMenuItem(
              value: 'share',
              icon: Icons.share_rounded,
              label: 'Share PDF',
              iconColor: const Color(0xFF0EA5E9),
            ),
          if (_bytes != null)
            _buildMenuItem(
              value: 'print',
              icon: Icons.print_rounded,
              label: 'Print',
              iconColor: const Color(0xFF10B981),
            ),
          _buildMenuItem(
            value: 'open-external',
            icon: Icons.open_in_new_rounded,
            label: 'Open in another app',
            iconColor: const Color(0xFF6366F1),
          ),
          const PopupMenuDivider(height: 1),
          _buildMenuItem(
            value: 'doc-info',
            icon: Icons.info_outline_rounded,
            label: 'Document info',
            iconColor: _colorMode.subtitle,
          ),
          if (showShortcuts)
            _buildMenuItem(
              value: 'keyboard-shortcuts',
              icon: Icons.keyboard_rounded,
              label: 'Keyboard shortcuts',
              iconColor: _colorMode.subtitle,
            ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _buildMenuItem({
    required String value,
    required IconData icon,
    required String label,
    String? shortcut,
    bool enabled = true,
    Color? iconColor,
  }) {
    return PopupMenuItem<String>(
      value: value,
      enabled: enabled,
      padding: EdgeInsets.zero,
      height: 44,
      child: _MenuRow(
        icon: icon,
        label: label,
        shortcut: shortcut,
        enabled: enabled,
        iconColor: iconColor,
        colorMode: _colorMode,
      ),
    );
  }

  PreferredSizeWidget _buildSearchAppBar() {
    final hasQuery = _searchController.text.trim().isNotEmpty;
    final matches = _searcher.matches.length;
    final current = _searcher.currentIndex;
    final searching =
        hasQuery && (_searchPending || (_searcher.isSearching && matches == 0));
    final status = !hasQuery
        ? ''
        : matches == 0
            ? (searching ? 'Searching…' : '0')
            : '${(current ?? 0) + 1}/$matches';
    final canNavigate = hasQuery && matches > 0;

    return _ReaderSearchBar(
      colorMode: _colorMode,
      controller: _searchController,
      focusNode: _searchFocusNode,
      caseSensitive: _searchCaseSensitive,
      searching: searching,
      progress: _searcher.isSearching ? _searcher.searchProgress : null,
      statusText: status,
      hasMatches: matches > 0,
      canNavigate: canNavigate,
      onClose: _closeSearch,
      onChanged: (v) => _onSearchChanged(v),
      onSubmitted: (_) {
        if (_searcher.matches.isNotEmpty) _goToNextMatch();
      },
      onClear: () {
        _searchController.clear();
        _onSearchChanged('');
        _searchFocusNode.requestFocus();
      },
      onToggleCaseSensitive: _toggleSearchCaseSensitive,
      onPrevMatch: _goToPrevMatch,
      onNextMatch: _goToNextMatch,
    );
  }

  Widget _buildBody() {
    if (_loading) return _buildLoading();

    if (_error != null) {
      return _buildErrorState(
        message: _error!,
        detail: _errorDetail,
        onRetry: _load,
      );
    }

    final bytes = _bytes;
    if (bytes == null) {
      return _buildErrorState(
        message: 'The PDF could not be loaded.',
        onRetry: _load,
      );
    }

    final initialPage = _savedLastPage != null && _savedLastPage! > 1
        ? _savedLastPage!
        : 1;

    final viewer = LayoutBuilder(
      builder: (context, constraints) {
        // On desktop platforms, the window may start at 0x0 or a tiny size
        // before layout completes; guard against negative minScale in pdfrx.
        if (constraints.maxWidth <= 28 || constraints.maxHeight <= 28) {
          return const SizedBox.shrink();
        }

        final params = PdfViewerParams(
          margin: 14,
          // Night and Sepia filters run above the viewer, so keep the raw
          // canvas neutral light here.
          backgroundColor: _colorMode == _PdfColorMode.normal
              ? const Color(0xFFE9EEF4)
              : const Color(0xFFEDEDED),
          layoutPages: _layoutPages,
          pageDropShadow: BoxShadow(
            color: Colors.black.withOpacity(0.16),
            blurRadius: 12,
            spreadRadius: 1,
            offset: const Offset(0, 4),
          ),
          maxImageBytesCachedOnMemory: 120 * 1024 * 1024,
          verticalCacheExtent: 1,
          scrollByMouseWheel: 0.25,
          enableKeyboardNavigation: false,
          enableTextSelection: _textSelectionEnabled,
          pagePaintCallbacks: _pagePaintCallbacks,
          matchTextColor: _matchHighlightColor,
          activeMatchTextColor: _activeMatchHighlightColor,
          linkHandlerParams: PdfLinkHandlerParams(
            onLinkTap: _handleLinkTap,
            linkColor: _colorMode.accent.withOpacity(0.14),
          ),
          onTextSelectionChange: (selections) {
            if (!mounted) return;
            final composed = selections
                .map((s) => s.text.trim())
                .where((t) => t.isNotEmpty)
                .join('\n');
            if (composed != _selectedText) {
              setState(() => _selectedText = composed);
            }
          },
          onViewerReady: _handleViewerReady,
          onDocumentChanged: _handleDocumentChanged,
          onPageChanged: _handlePageChanged,
          onInteractionStart: (_) {
            if (_autoScrollEnabled) _stopAutoScroll();
          },
          loadingBannerBuilder: (context, bytesDownloaded, totalBytes) =>
              _ViewerLoadingBanner(colorMode: _colorMode),
          errorBannerBuilder: (context, error, stackTrace, documentRef) {
            return _buildErrorState(
              message:
                  'The file may be damaged, password protected, or not a valid PDF.',
              detail: error.toString(),
              onRetry: _retryViewer,
            );
          },
        );

        // Local files use PdfViewer.file so PDFium reads directly from disk.
        final localPath = widget.filePath;
        if (localPath != null) {
          return PdfViewer.file(
            localPath,
            key: ValueKey<String>(_sourceName),
            controller: _controller,
            initialPageNumber: initialPage,
            passwordProvider: _askForPassword,
            params: params,
          );
        }
        return PdfViewer.data(
          bytes,
          key: ValueKey<String>(_sourceName),
          sourceName: _sourceName,
          controller: _controller,
          initialPageNumber: initialPage,
          passwordProvider: _askForPassword,
          params: params,
        );
      },
    );

    final colorFilter = _activeColorFilter;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _handleDocumentPointerDown,
            onPointerMove: _handleDocumentPointerMove,
            onPointerUp: _handleDocumentPointerUp,
            onPointerCancel: _handleDocumentPointerCancel,
            child: _OptionalColorFiltered(
              colorFilter: colorFilter,
              child: viewer,
            ),
          ),
        ),
        if (_ready)
          _PageScrollBar(
            controller: _controller,
            colorMode: _colorMode,
            readingDirection: _readingDirection,
            bottomDockVisible: _showBottomDock || _autoScrollEnabled,
            onUserInteraction: _stopAutoScroll,
          ),
        _buildZoomHud(),
        _buildTextSelectionBanner(),
        _buildBottomDock(),
        _buildAutoScrollControls(),
        if (_isFullscreen)
          Positioned(
            top: 12 + MediaQuery.viewPaddingOf(context).top,
            left: 14,
            child: _FullscreenExitButton(
              colorMode: _colorMode,
              onPressed: _exitFullscreen,
            ),
          ),
      ],
    );
  }

  Widget _buildZoomHud() {
    final topOffset = _showTopBar ? 14.0 : 14.0 + MediaQuery.viewPaddingOf(context).top;
    return Positioned(
      top: topOffset,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _showZoomHud && !_textSelectionEnabled ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 160),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: _colorMode.chromeGlass,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _colorMode.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.14),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.zoom_in_rounded,
                    size: 15,
                    color: _colorMode.accent,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${(_currentZoom * 100).round()}%',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _colorMode.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextSelectionBanner() {
    final topOffset = _showTopBar ? 12.0 : 12.0 + MediaQuery.viewPaddingOf(context).top;
    final hasSelection = _selectedText.trim().isNotEmpty;

    return Positioned(
      top: topOffset,
      left: 16,
      right: 16,
      child: IgnorePointer(
        ignoring: !_textSelectionEnabled,
        child: AnimatedSlide(
          offset: _textSelectionEnabled ? Offset.zero : const Offset(0, -0.8),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _textSelectionEnabled ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Material(
                  color: _colorMode.chromeGlass,
                  elevation: 8,
                  shadowColor: Colors.black.withOpacity(0.18),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: _colorMode.accent.withOpacity(0.45)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.text_fields_rounded,
                          size: 18,
                          color: _colorMode.accent,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            hasSelection
                                ? '${_selectedText.length} chars selected'
                                : 'Drag across text to select',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _colorMode.foreground,
                            ),
                          ),
                        ),
                        if (hasSelection) ...[
                          const SizedBox(width: 8),
                          _BannerActionChip(
                            icon: Icons.content_copy_rounded,
                            label: 'Copy',
                            color: _colorMode.accent,
                            onTap: _copySelectedText,
                          ),
                          const SizedBox(width: 6),
                          _BannerActionChip(
                            icon: Icons.search_rounded,
                            label: 'Find',
                            color: const Color(0xFF0EA5E9),
                            onTap: () {
                              final query = _selectedText;
                              _disableTextSelection();
                              _openSearch(initialQuery: query);
                            },
                          ),
                        ],
                        const SizedBox(width: 6),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: _colorMode.foreground,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: _disableTextSelection,
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomDock() {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final total = _totalPages ?? 0;
    final visible = _showBottomDock;

    return Positioned(
      left: 14,
      right: 48,
      bottom: 14 + bottomInset,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : const Offset(0, 0.75),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 170),
            child: Center(
              child: _ReaderBottomDock(
                colorMode: _colorMode,
                currentPage: _currentPage,
                totalPages: total,
                zoomPercent: (_currentZoom * 100).round(),
                textSelectionEnabled: _textSelectionEnabled,
                onPrevPage: _currentPage > 1 ? _previousPage : null,
                onNextPage: total > 0 && _currentPage < total ? _nextPage : null,
                onPageChipTap: _showGoToPageDialog,
                onPageChipLongPress: () => _showNavigatorSheet(initialTab: 0),
                onZoomOut: _zoomOut,
                onZoomIn: _zoomIn,
                onFitWidth: _fitWidth,
                onToggleTextSelection: _toggleTextSelection,
                onStartAutoScroll: _startAutoScroll,
                onOpenSettings: _showDisplaySettingsSheet,
                onToggleFullscreen: _toggleFullscreen,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAutoScrollControls() {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    return Positioned(
      left: 14,
      right: 48,
      bottom: 16 + bottomInset,
      child: IgnorePointer(
        ignoring: !_autoScrollEnabled,
        child: AnimatedSlide(
          offset: _autoScrollEnabled ? Offset.zero : const Offset(0, 0.65),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _autoScrollEnabled ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: Center(
              child: _AutoScrollPill(
                speedLabel: _autoScrollSpeedLabel,
                colorMode: _colorMode,
                paused: _autoScrollPaused,
                onTogglePause: _toggleAutoScrollPause,
                onSpeed: _cycleAutoScrollSpeed,
                onStop: _stopAutoScroll,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoading() {
    final progress = _downloadProgress;
    final subtitle = progress != null && _downloadTotalBytes != null
        ? '${(progress * 100).round()}% • ${_formatBytes(_downloadedBytes)} / ${_formatBytes(_downloadTotalBytes!)}'
        : _downloadedBytes > 0
            ? 'Downloaded ${_formatBytes(_downloadedBytes)}'
            : widget.filePath != null
                ? 'Opening document…'
                : 'Connecting…';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
            decoration: BoxDecoration(
              color: _colorMode.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: _colorMode.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.08),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 68,
                  height: 68,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 68,
                        height: 68,
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 4,
                          color: _colorMode.accent,
                          backgroundColor: _colorMode.track,
                        ),
                      ),
                      Icon(
                        Icons.picture_as_pdf_rounded,
                        size: 28,
                        color: _colorMode.accent,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  progress == null ? 'Opening PDF' : 'Downloading PDF',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: _colorMode.foreground,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: _colorMode.subtitle,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _colorMode.fieldFill,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _colorMode.foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState({
    required String message,
    String? detail,
    required VoidCallback onRetry,
  }) {
    final trimmedDetail = detail?.trim();

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
            decoration: BoxDecoration(
              color: _colorMode.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: _colorMode.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.08),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.red.withOpacity(0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.picture_as_pdf_outlined,
                    size: 38,
                    color: Colors.red.shade400,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Unable to open this PDF',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: _colorMode.foreground,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: _colorMode.subtitle,
                  ),
                ),
                if (trimmedDetail != null && trimmedDetail.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _colorMode.fieldFill,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      trimmedDetail,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: _colorMode.subtitle,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _colorMode.foreground,
                        side: BorderSide(color: _colorMode.border),
                      ),
                      onPressed: _openExternally,
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: const Text('Open externally'),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: _colorMode.accent,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// Sleek theme-aware reader header with title, live page/zoom metadata,
/// primary actions, and a hairline reading-progress indicator.
class _ReaderTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _ReaderTopBar({
    required this.title,
    required this.subtitle,
    required this.colorMode,
    required this.controller,
    required this.readingDirection,
    required this.ready,
    required this.isBookmarked,
    required this.bookmarkCount,
    required this.onBack,
    required this.onTitleTap,
    required this.onSearch,
    required this.onNavigator,
    required this.onToggleBookmark,
    required this.moreMenu,
  });

  final String title;
  final String subtitle;
  final _PdfColorMode colorMode;
  final PdfViewerController controller;
  final _PdfReadingDirection readingDirection;
  final bool ready;
  final bool isBookmarked;
  final int bookmarkCount;
  final VoidCallback onBack;
  final VoidCallback? onTitleTap;
  final VoidCallback? onSearch;
  final VoidCallback? onNavigator;
  final VoidCallback? onToggleBookmark;
  final Widget moreMenu;

  @override
  Size get preferredSize => const Size.fromHeight(58);

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final foreground = colorMode.foreground;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          height: preferredSize.height + topPadding,
          padding: EdgeInsets.only(top: topPadding),
          decoration: BoxDecoration(
            color: colorMode.chromeGlass,
            border: Border(
              bottom: BorderSide(color: colorMode.border),
            ),
          ),
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Back',
                      icon: Icon(Icons.arrow_back_rounded, color: foreground),
                      onPressed: onBack,
                    ),
                    Expanded(
                      child: InkWell(
                        onTap: onTitleTap,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 6,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: foreground,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: colorMode.subtitle,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Search (Ctrl+F)',
                      icon: Icon(
                        Icons.search_rounded,
                        color: onSearch != null
                            ? foreground
                            : foreground.withOpacity(0.35),
                      ),
                      onPressed: onSearch,
                    ),
                    IconButton(
                      tooltip: 'Pages, contents & bookmarks',
                      icon: Icon(
                        Icons.grid_view_rounded,
                        color: onNavigator != null
                            ? foreground
                            : foreground.withOpacity(0.35),
                      ),
                      onPressed: onNavigator,
                    ),
                    IconButton(
                      tooltip: isBookmarked
                          ? 'Remove bookmark'
                          : 'Bookmark this page',
                      icon: Icon(
                        isBookmarked
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        color: onToggleBookmark == null
                            ? foreground.withOpacity(0.35)
                            : isBookmarked
                                ? colorMode.accent
                                : foreground,
                      ),
                      onPressed: onToggleBookmark,
                    ),
                    moreMenu,
                  ],
                ),
              ),
              if (ready)
                ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) {
                    double fraction = 0;
                    if (controller.isReady) {
                      final docSize = controller.documentSize;
                      final viewRect = controller.visibleRect;
                      final isHoriz =
                          readingDirection == _PdfReadingDirection.horizontal;
                      final maxExtent = isHoriz
                          ? docSize.width - viewRect.width
                          : docSize.height - viewRect.height;
                      if (maxExtent > 1) {
                        final pos = isHoriz ? viewRect.left : viewRect.top;
                        fraction = (pos / maxExtent).clamp(0.0, 1.0);
                      } else {
                        fraction = 1.0;
                      }
                    }
                    return SizedBox(
                      height: 2.5,
                      child: LinearProgressIndicator(
                        value: fraction,
                        backgroundColor: Colors.transparent,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colorMode.accent,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Theme-aware search app bar with case-sensitivity toggle, match counter,
/// and incremental search progress bar.
class _ReaderSearchBar extends StatelessWidget implements PreferredSizeWidget {
  const _ReaderSearchBar({
    required this.colorMode,
    required this.controller,
    required this.focusNode,
    required this.caseSensitive,
    required this.searching,
    required this.progress,
    required this.statusText,
    required this.hasMatches,
    required this.canNavigate,
    required this.onClose,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.onToggleCaseSensitive,
    required this.onPrevMatch,
    required this.onNextMatch,
  });

  final _PdfColorMode colorMode;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool caseSensitive;
  final bool searching;
  final double? progress;
  final String statusText;
  final bool hasMatches;
  final bool canNavigate;
  final VoidCallback onClose;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final VoidCallback onToggleCaseSensitive;
  final VoidCallback onPrevMatch;
  final VoidCallback onNextMatch;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    final foreground = colorMode.foreground;
    final showStatus = statusText.isNotEmpty &&
        MediaQuery.sizeOf(context).width >= 350;

    return Container(
      height: preferredSize.height + topPadding,
      padding: EdgeInsets.only(top: topPadding),
      decoration: BoxDecoration(
        color: colorMode.surface,
        border: Border(bottom: BorderSide(color: colorMode.border)),
      ),
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Close search',
                  icon: Icon(Icons.arrow_back_rounded, color: foreground),
                  onPressed: onClose,
                ),
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(color: foreground, fontSize: 14),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Search in document',
                        hintStyle: TextStyle(
                          color: colorMode.subtitle.withOpacity(0.75),
                          fontSize: 14,
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: colorMode.subtitle,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 34,
                          minHeight: 34,
                        ),
                        suffixIcon: controller.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear',
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  Icons.cancel_rounded,
                                  size: 17,
                                  color: colorMode.subtitle,
                                ),
                                onPressed: onClear,
                              ),
                        suffixIconConstraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        filled: true,
                        fillColor: colorMode.fieldFill,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(11),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 9,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Match case',
                  child: InkWell(
                    onTap: onToggleCaseSensitive,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: caseSensitive
                            ? colorMode.accent.withOpacity(0.16)
                            : colorMode.fieldFill,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: caseSensitive
                              ? colorMode.accent.withOpacity(0.6)
                              : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        'Aa',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: caseSensitive
                              ? colorMode.accent
                              : colorMode.subtitle,
                        ),
                      ),
                    ),
                  ),
                ),
                if (showStatus)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, right: 2),
                    child: searching
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colorMode.accent,
                            ),
                          )
                        : Text(
                            statusText,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: hasMatches
                                  ? colorMode.foreground
                                  : colorMode.subtitle,
                            ),
                          ),
                  ),
                IconButton(
                  tooltip: 'Previous match',
                  visualDensity: VisualDensity.compact,
                  color: foreground,
                  onPressed: canNavigate ? onPrevMatch : null,
                  icon: const Icon(Icons.keyboard_arrow_up_rounded),
                ),
                IconButton(
                  tooltip: 'Next match',
                  visualDensity: VisualDensity.compact,
                  color: foreground,
                  onPressed: canNavigate ? onNextMatch : null,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
          if (progress != null)
            SizedBox(
              height: 2,
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                backgroundColor: Colors.transparent,
                valueColor: AlwaysStoppedAnimation<Color>(colorMode.accent),
              ),
            ),
        ],
      ),
    );
  }
}

/// Floating frosted-glass bottom dock providing one-tap access to the
/// everyday reading controls.
class _ReaderBottomDock extends StatelessWidget {
  const _ReaderBottomDock({
    required this.colorMode,
    required this.currentPage,
    required this.totalPages,
    required this.zoomPercent,
    required this.textSelectionEnabled,
    required this.onPrevPage,
    required this.onNextPage,
    required this.onPageChipTap,
    required this.onPageChipLongPress,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onFitWidth,
    required this.onToggleTextSelection,
    required this.onStartAutoScroll,
    required this.onOpenSettings,
    required this.onToggleFullscreen,
  });

  final _PdfColorMode colorMode;
  final int currentPage;
  final int totalPages;
  final int zoomPercent;
  final bool textSelectionEnabled;
  final VoidCallback? onPrevPage;
  final VoidCallback? onNextPage;
  final VoidCallback onPageChipTap;
  final VoidCallback onPageChipLongPress;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;
  final VoidCallback onFitWidth;
  final VoidCallback onToggleTextSelection;
  final VoidCallback onStartAutoScroll;
  final VoidCallback onOpenSettings;
  final VoidCallback onToggleFullscreen;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final showZoomGroup = screenWidth >= 540;
    final foreground = colorMode.foreground;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Material(
            color: colorMode.chromeGlass,
            elevation: 10,
            shadowColor: Colors.black.withOpacity(0.22),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
              side: BorderSide(color: colorMode.border),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _DockIconButton(
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Previous page',
                    color: foreground,
                    onPressed: onPrevPage,
                  ),
                  Tooltip(
                    message: 'Go to page (hold for thumbnails)',
                    child: InkWell(
                      onTap: onPageChipTap,
                      onLongPress: onPageChipLongPress,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colorMode.fieldFill,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          totalPages > 0 ? '$currentPage / $totalPages' : '—',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: foreground,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _DockIconButton(
                    icon: Icons.chevron_right_rounded,
                    tooltip: 'Next page',
                    color: foreground,
                    onPressed: onNextPage,
                  ),
                  Container(
                    width: 1,
                    height: 22,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    color: colorMode.border,
                  ),
                  if (showZoomGroup) ...[
                    _DockIconButton(
                      icon: Icons.remove_rounded,
                      tooltip: 'Zoom out',
                      color: foreground,
                      onPressed: onZoomOut,
                    ),
                    Tooltip(
                      message: 'Fit width',
                      child: InkWell(
                        onTap: onFitWidth,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 6,
                          ),
                          child: Text(
                            '$zoomPercent%',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colorMode.subtitle,
                            ),
                          ),
                        ),
                      ),
                    ),
                    _DockIconButton(
                      icon: Icons.add_rounded,
                      tooltip: 'Zoom in',
                      color: foreground,
                      onPressed: onZoomIn,
                    ),
                    Container(
                      width: 1,
                      height: 22,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      color: colorMode.border,
                    ),
                  ],
                  _DockIconButton(
                    icon: Icons.text_fields_rounded,
                    tooltip: textSelectionEnabled
                        ? 'Disable text selection'
                        : 'Select text',
                    color: foreground,
                    accentColor: colorMode.accent,
                    active: textSelectionEnabled,
                    onPressed: onToggleTextSelection,
                  ),
                  _DockIconButton(
                    icon: Icons.play_circle_outline_rounded,
                    tooltip: 'Start auto-scroll',
                    color: foreground,
                    onPressed: onStartAutoScroll,
                  ),
                  _DockIconButton(
                    icon: Icons.tune_rounded,
                    tooltip: 'Display & reading settings',
                    color: foreground,
                    onPressed: onOpenSettings,
                  ),
                  _DockIconButton(
                    icon: Icons.fullscreen_rounded,
                    tooltip: 'Fullscreen (F11)',
                    color: foreground,
                    onPressed: onToggleFullscreen,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockIconButton extends StatelessWidget {
  const _DockIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    this.accentColor,
    this.active = false,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final Color? accentColor;
  final bool active;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final effectiveAccent = accentColor ?? color;
    final iconColor = !enabled
        ? color.withOpacity(0.28)
        : active
            ? effectiveAccent
            : color;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: 36,
          height: 36,
          decoration: active
              ? BoxDecoration(
                  color: effectiveAccent.withOpacity(0.16),
                  shape: BoxShape.circle,
                )
              : null,
          alignment: Alignment.center,
          child: Icon(icon, size: 20, color: iconColor),
        ),
      ),
    );
  }
}

class _BannerActionChip extends StatelessWidget {
  const _BannerActionChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: color.withOpacity(0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavigatorSelection {
  const _NavigatorSelection.page(this.page) : dest = null;
  const _NavigatorSelection.dest(this.dest) : page = null;

  final int? page;
  final PdfDest? dest;
}

/// Three-tab document navigator: Page Thumbnails, PDF Outline/TOC, and Bookmarks.
class _DocumentNavigatorSheet extends StatefulWidget {
  const _DocumentNavigatorSheet({
    required this.initialTab,
    required this.totalPages,
    required this.currentPage,
    required this.colorMode,
    required this.colorFilter,
    required this.documentRef,
    required this.outlineFuture,
    required this.bookmarkedPages,
    required this.onToggleBookmark,
    required this.onClearBookmarks,
  });

  final int initialTab;
  final int totalPages;
  final int currentPage;
  final _PdfColorMode colorMode;
  final ColorFilter? colorFilter;
  final PdfDocumentRef documentRef;
  final Future<List<PdfOutlineNode>> outlineFuture;
  final Set<int> bookmarkedPages;
  final Future<void> Function(int page) onToggleBookmark;
  final Future<void> Function() onClearBookmarks;

  @override
  State<_DocumentNavigatorSheet> createState() =>
      _DocumentNavigatorSheetState();
}

class _DocumentNavigatorSheetState extends State<_DocumentNavigatorSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorMode = widget.colorMode;
    final foreground = colorMode.foreground;
    final sheetHeight = MediaQuery.sizeOf(context).height * 0.78;

    return Container(
      height: sheetHeight,
      decoration: BoxDecoration(
        color: colorMode.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: colorMode.border)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              decoration: BoxDecoration(
                color: foreground.withOpacity(0.18),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: colorMode.fieldFill,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: TabBar(
                        controller: _tabController,
                        dividerColor: Colors.transparent,
                        indicatorSize: TabBarIndicatorSize.tab,
                        indicator: BoxDecoration(
                          color: colorMode.surface,
                          borderRadius: BorderRadius.circular(11),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.08),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        labelColor: foreground,
                        unselectedLabelColor: colorMode.subtitle,
                        labelStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                        unselectedLabelStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                        tabs: [
                          const Tab(text: 'Pages'),
                          const Tab(text: 'Contents'),
                          Tab(text: 'Saved (${widget.bookmarkedPages.length})'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Close',
                    icon: Icon(Icons.close_rounded, color: foreground),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PdfDocumentViewBuilder(
                documentRef: widget.documentRef,
                builder: (context, document) {
                  return TabBarView(
                    controller: _tabController,
                    children: [
                      _PagesGridTab(
                        document: document,
                        totalPages: widget.totalPages,
                        currentPage: widget.currentPage,
                        colorMode: colorMode,
                        colorFilter: widget.colorFilter,
                        bookmarkedPages: widget.bookmarkedPages,
                        onSelectPage: (page) => Navigator.of(context)
                            .pop(_NavigatorSelection.page(page)),
                        onToggleBookmark: (page) async {
                          await widget.onToggleBookmark(page);
                          if (mounted) setState(() {});
                        },
                      ),
                      _OutlineTab(
                        outlineFuture: widget.outlineFuture,
                        colorMode: colorMode,
                        onSelectDest: (dest) => Navigator.of(context)
                            .pop(_NavigatorSelection.dest(dest)),
                        onSwitchToPages: () => _tabController.animateTo(0),
                      ),
                      _BookmarksTab(
                        document: document,
                        currentPage: widget.currentPage,
                        colorMode: colorMode,
                        colorFilter: widget.colorFilter,
                        bookmarkedPages: widget.bookmarkedPages,
                        onSelectPage: (page) => Navigator.of(context)
                            .pop(_NavigatorSelection.page(page)),
                        onToggleBookmark: (page) async {
                          await widget.onToggleBookmark(page);
                          if (mounted) setState(() {});
                        },
                        onClearAll: () async {
                          await widget.onClearBookmarks();
                          if (mounted) setState(() {});
                        },
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PagesGridTab extends StatefulWidget {
  const _PagesGridTab({
    required this.document,
    required this.totalPages,
    required this.currentPage,
    required this.colorMode,
    required this.colorFilter,
    required this.bookmarkedPages,
    required this.onSelectPage,
    required this.onToggleBookmark,
  });

  final PdfDocument? document;
  final int totalPages;
  final int currentPage;
  final _PdfColorMode colorMode;
  final ColorFilter? colorFilter;
  final Set<int> bookmarkedPages;
  final ValueChanged<int> onSelectPage;
  final ValueChanged<int> onToggleBookmark;

  @override
  State<_PagesGridTab> createState() => _PagesGridTabState();
}

class _PagesGridTabState extends State<_PagesGridTab> {
  ScrollController? _scrollController;
  bool _scrolledInitial = false;

  @override
  void dispose() {
    _scrollController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 720
        ? 5
        : width >= 500
            ? 4
            : 3;

    if (!_scrolledInitial) {
      _scrolledInitial = true;
      const horizontalPad = 32.0;
      const spacing = 12.0;
      const mainSpacing = 14.0;
      const aspect = 0.68;
      final itemWidth =
          (width - horizontalPad - (columns - 1) * spacing) / columns;
      final rowHeight = (itemWidth / aspect) + mainSpacing;
      final row = (widget.currentPage - 1) ~/ columns;
      final initialOffset = math.max(0.0, (row - 1) * rowHeight);
      _scrollController = ScrollController(initialScrollOffset: initialOffset);
    }

    final colorMode = widget.colorMode;

    return GridView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 12,
        mainAxisSpacing: 14,
        childAspectRatio: 0.68,
      ),
      itemCount: widget.totalPages,
      itemBuilder: (context, index) {
        final page = index + 1;
        final isCurrent = page == widget.currentPage;
        final isBookmarked = widget.bookmarkedPages.contains(page);

        return InkWell(
          onTap: () => widget.onSelectPage(page),
          onLongPress: () => widget.onToggleBookmark(page),
          borderRadius: BorderRadius.circular(12),
          child: Column(
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: colorMode.fieldFill,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isCurrent ? colorMode.accent : colorMode.border,
                      width: isCurrent ? 2.4 : 1,
                    ),
                    boxShadow: isCurrent
                        ? [
                            BoxShadow(
                              color: colorMode.accent.withOpacity(0.24),
                              blurRadius: 10,
                            ),
                          ]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (widget.document != null)
                          Padding(
                            padding: const EdgeInsets.all(4),
                            child: _OptionalColorFiltered(
                              colorFilter: widget.colorFilter,
                              child: PdfPageView(
                                document: widget.document,
                                pageNumber: page,
                                maximumDpi: 120,
                              ),
                            ),
                          )
                        else
                          Center(
                            child: Icon(
                              Icons.description_outlined,
                              color: colorMode.subtitle,
                            ),
                          ),
                        if (isBookmarked)
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: colorMode.accent,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(
                                Icons.bookmark_rounded,
                                size: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: isCurrent
                    ? BoxDecoration(
                        color: colorMode.accent,
                        borderRadius: BorderRadius.circular(8),
                      )
                    : null,
                child: Text(
                  '$page',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                    color: isCurrent ? Colors.white : colorMode.foreground,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OutlineTab extends StatelessWidget {
  const _OutlineTab({
    required this.outlineFuture,
    required this.colorMode,
    required this.onSelectDest,
    required this.onSwitchToPages,
  });

  final Future<List<PdfOutlineNode>> outlineFuture;
  final _PdfColorMode colorMode;
  final ValueChanged<PdfDest> onSelectDest;
  final VoidCallback onSwitchToPages;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PdfOutlineNode>>(
      future: outlineFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Center(
            child: CircularProgressIndicator(color: colorMode.accent),
          );
        }
        final nodes = snapshot.data ?? const <PdfOutlineNode>[];
        if (nodes.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colorMode.fieldFill,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.toc_rounded,
                      size: 36,
                      color: colorMode.subtitle,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No table of contents',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: colorMode.foreground,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'This PDF does not include an embedded outline. Browse visual page thumbnails instead.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorMode.subtitle,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: onSwitchToPages,
                    icon: const Icon(Icons.grid_view_rounded, size: 18),
                    label: const Text('Browse pages'),
                  ),
                ],
              ),
            ),
          );
        }

        final flat = <_FlatOutlineEntry>[];
        void flatten(List<PdfOutlineNode> items, int depth) {
          for (final item in items) {
            flat.add(_FlatOutlineEntry(item, depth));
            if (item.children.isNotEmpty) {
              flatten(item.children, depth + 1);
            }
          }
        }

        flatten(nodes, 0);

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 20),
          itemCount: flat.length,
          separatorBuilder: (_, __) => Divider(
            height: 1,
            color: colorMode.border,
          ),
          itemBuilder: (context, index) {
            final entry = flat[index];
            final dest = entry.node.dest;
            final pageLabel = dest != null ? 'p. ${dest.pageNumber}' : null;

            return ListTile(
              dense: entry.depth > 0,
              enabled: dest != null,
              contentPadding: EdgeInsets.only(
                left: 12.0 + math.min(entry.depth, 4) * 16.0,
                right: 12,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              title: Text(
                entry.node.title.trim().isEmpty
                    ? 'Untitled section'
                    : entry.node.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: entry.depth == 0 ? 14 : 13,
                  fontWeight:
                      entry.depth == 0 ? FontWeight.w600 : FontWeight.w400,
                  color: dest != null
                      ? colorMode.foreground
                      : colorMode.subtitle,
                ),
              ),
              trailing: pageLabel != null
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colorMode.fieldFill,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        pageLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: colorMode.subtitle,
                        ),
                      ),
                    )
                  : null,
              onTap: dest != null ? () => onSelectDest(dest) : null,
            );
          },
        );
      },
    );
  }
}

class _FlatOutlineEntry {
  const _FlatOutlineEntry(this.node, this.depth);
  final PdfOutlineNode node;
  final int depth;
}

class _BookmarksTab extends StatelessWidget {
  const _BookmarksTab({
    required this.document,
    required this.currentPage,
    required this.colorMode,
    required this.colorFilter,
    required this.bookmarkedPages,
    required this.onSelectPage,
    required this.onToggleBookmark,
    required this.onClearAll,
  });

  final PdfDocument? document;
  final int currentPage;
  final _PdfColorMode colorMode;
  final ColorFilter? colorFilter;
  final Set<int> bookmarkedPages;
  final ValueChanged<int> onSelectPage;
  final Future<void> Function(int page) onToggleBookmark;
  final Future<void> Function() onClearAll;

  @override
  Widget build(BuildContext context) {
    final pages = bookmarkedPages.toList()..sort();
    final currentBookmarked = bookmarkedPages.contains(currentPage);

    if (pages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colorMode.fieldFill,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.bookmarks_outlined,
                  size: 36,
                  color: colorMode.subtitle,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'No bookmarks yet',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: colorMode.foreground,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Save important pages for quick revision later.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: colorMode.subtitle,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: colorMode.accent,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => onToggleBookmark(currentPage),
                icon: const Icon(Icons.bookmark_add_rounded, size: 18),
                label: Text('Bookmark page $currentPage'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
          child: Row(
            children: [
              if (!currentBookmarked)
                TextButton.icon(
                  onPressed: () => onToggleBookmark(currentPage),
                  icon: Icon(
                    Icons.bookmark_add_outlined,
                    size: 18,
                    color: colorMode.accent,
                  ),
                  label: Text(
                    'Add page $currentPage',
                    style: TextStyle(color: colorMode.accent),
                  ),
                ),
              const Spacer(),
              TextButton.icon(
                onPressed: onClearAll,
                icon: Icon(
                  Icons.delete_sweep_outlined,
                  size: 18,
                  color: Colors.red.shade400,
                ),
                label: Text(
                  'Clear all',
                  style: TextStyle(color: Colors.red.shade400),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
            itemCount: pages.length,
            itemBuilder: (context, index) {
              final page = pages[index];
              final isCurrent = page == currentPage;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: isCurrent
                      ? colorMode.accent.withOpacity(0.10)
                      : colorMode.fieldFill,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isCurrent
                        ? colorMode.accent.withOpacity(0.55)
                        : colorMode.border,
                  ),
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  leading: SizedBox(
                    width: 40,
                    height: 54,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: document != null
                          ? _OptionalColorFiltered(
                              colorFilter: colorFilter,
                              child: PdfPageView(
                                document: document,
                                pageNumber: page,
                                maximumDpi: 96,
                              ),
                            )
                          : Container(
                              color: colorMode.surface,
                              child: Icon(
                                Icons.bookmark_rounded,
                                color: colorMode.accent,
                              ),
                            ),
                    ),
                  ),
                  title: Text(
                    'Page $page',
                    style: TextStyle(
                      color: colorMode.foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: isCurrent
                      ? Text(
                          'Currently viewing',
                          style: TextStyle(
                            color: colorMode.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : null,
                  trailing: IconButton(
                    tooltip: 'Remove bookmark',
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.red.shade400,
                    ),
                    onPressed: () => onToggleBookmark(page),
                  ),
                  onTap: () => onSelectPage(page),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Interactive reading & display settings modal sheet.
class _ReaderSettingsSheet extends StatelessWidget {
  const _ReaderSettingsSheet({
    required this.colorMode,
    required this.readingDirection,
    required this.zoomPercent,
    required this.autoScrollEnabled,
    required this.autoScrollSpeedLabel,
    required this.autoScrollSpeedIndex,
    required this.speedLabels,
    required this.ready,
    required this.onColorModeSelected,
    required this.onDirectionSelected,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFitWidth,
    required this.onFitPage,
    required this.onActualSize,
    required this.onStartAutoScroll,
    required this.onSpeedIndexSelected,
  });

  final _PdfColorMode colorMode;
  final _PdfReadingDirection readingDirection;
  final int zoomPercent;
  final bool autoScrollEnabled;
  final String autoScrollSpeedLabel;
  final int autoScrollSpeedIndex;
  final List<String> speedLabels;
  final bool ready;
  final ValueChanged<_PdfColorMode> onColorModeSelected;
  final ValueChanged<_PdfReadingDirection> onDirectionSelected;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFitWidth;
  final VoidCallback onFitPage;
  final VoidCallback onActualSize;
  final VoidCallback onStartAutoScroll;
  final ValueChanged<int> onSpeedIndexSelected;

  @override
  Widget build(BuildContext context) {
    final foreground = colorMode.foreground;

    return Container(
      decoration: BoxDecoration(
        color: colorMode.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: colorMode.border)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: foreground.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Icon(Icons.tune_rounded, color: colorMode.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Display & reading settings',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: foreground,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: Icon(Icons.close_rounded, color: foreground),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _SheetSectionLabel('Paper theme', colorMode: colorMode),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < _PdfColorMode.values.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(
                      child: _ThemePreviewCard(
                        mode: _PdfColorMode.values[i],
                        selected: _PdfColorMode.values[i] == colorMode,
                        accent: colorMode.accent,
                        onTap: () =>
                            onColorModeSelected(_PdfColorMode.values[i]),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 18),
              _SheetSectionLabel('Scroll layout', colorMode: colorMode),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0;
                      i < _PdfReadingDirection.values.length;
                      i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(
                      child: _OptionPillButton(
                        icon: _PdfReadingDirection.values[i].icon,
                        label: '${_PdfReadingDirection.values[i].label} scroll',
                        selected:
                            _PdfReadingDirection.values[i] == readingDirection,
                        colorMode: colorMode,
                        onTap: () => onDirectionSelected(
                          _PdfReadingDirection.values[i],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 18),
              _SheetSectionLabel('Zoom & fit', colorMode: colorMode),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: colorMode.fieldFill,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Zoom out',
                      onPressed: ready ? onZoomOut : null,
                      icon: Icon(Icons.remove_rounded, color: foreground),
                    ),
                    Expanded(
                      child: Text(
                        '$zoomPercent%',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: foreground,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Zoom in',
                      onPressed: ready ? onZoomIn : null,
                      icon: Icon(Icons.add_rounded, color: foreground),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _OptionPillButton(
                      icon: Icons.width_full_rounded,
                      label: 'Fit width',
                      selected: false,
                      colorMode: colorMode,
                      onTap: ready ? onFitWidth : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _OptionPillButton(
                      icon: Icons.fit_screen_rounded,
                      label: 'Fit page',
                      selected: false,
                      colorMode: colorMode,
                      onTap: ready ? onFitPage : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _OptionPillButton(
                      icon: Icons.crop_free_rounded,
                      label: '100%',
                      selected: false,
                      colorMode: colorMode,
                      onTap: ready ? onActualSize : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _SheetSectionLabel('Auto-scroll speed', colorMode: colorMode),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < speedLabels.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        onTap: () => onSpeedIndexSelected(i),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: i == autoScrollSpeedIndex
                                ? colorMode.accent.withOpacity(0.16)
                                : colorMode.fieldFill,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: i == autoScrollSpeedIndex
                                  ? colorMode.accent
                                  : Colors.transparent,
                              width: 1.5,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            speedLabels[i],
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: i == autoScrollSpeedIndex
                                  ? colorMode.accent
                                  : foreground,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: ready ? onStartAutoScroll : null,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text('Start auto-scroll ($autoScrollSpeedLabel)'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetSectionLabel extends StatelessWidget {
  const _SheetSectionLabel(this.text, {required this.colorMode});

  final String text;
  final _PdfColorMode colorMode;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.0,
        color: colorMode.subtitle,
      ),
    );
  }
}

class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.mode,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final _PdfColorMode mode;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: mode.paperPreview,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? accent : mode.border,
            width: selected ? 2.2 : 1,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: accent.withOpacity(0.22),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(mode.icon, size: 16, color: mode.inkPreview),
                if (selected)
                  Icon(Icons.check_circle_rounded, size: 16, color: accent),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Aa',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: mode.inkPreview,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              mode.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: mode.inkPreview,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionPillButton extends StatelessWidget {
  const _OptionPillButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.colorMode,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final _PdfColorMode colorMode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? colorMode.accent : colorMode.foreground;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        decoration: BoxDecoration(
          color: selected
              ? colorMode.accent.withOpacity(0.14)
              : colorMode.fieldFill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? colorMode.accent : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Applies [colorFilter] to [child] only when non-null without rebuilding or
/// detaching the underlying [PdfViewer] controller.
class _OptionalColorFiltered extends SingleChildRenderObjectWidget {
  const _OptionalColorFiltered({
    required this.colorFilter,
    required Widget super.child,
  });

  final ColorFilter? colorFilter;

  @override
  _RenderOptionalColorFiltered createRenderObject(BuildContext context) {
    return _RenderOptionalColorFiltered(colorFilter);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderOptionalColorFiltered renderObject,
  ) {
    renderObject.colorFilter = colorFilter;
  }
}

class _RenderOptionalColorFiltered extends RenderProxyBox {
  _RenderOptionalColorFiltered(this._colorFilter);

  ColorFilter? _colorFilter;

  set colorFilter(ColorFilter? value) {
    if (value == _colorFilter) return;
    _colorFilter = value;
    markNeedsPaint();
    markNeedsCompositingBitsUpdate();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _colorFilter != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    final filter = _colorFilter;
    if (filter == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushColorFilter(
      offset,
      filter,
      super.paint,
      oldLayer: layer is ColorFilterLayer ? layer as ColorFilterLayer : null,
    );
  }
}

/// Slim draggable page scrubber pinned to the right edge with a live page
/// preview bubble while dragging.
class _PageScrollBar extends StatefulWidget {
  const _PageScrollBar({
    required this.controller,
    required this.colorMode,
    required this.readingDirection,
    required this.bottomDockVisible,
    this.onUserInteraction,
  });

  final PdfViewerController controller;
  final _PdfColorMode colorMode;
  final _PdfReadingDirection readingDirection;
  final bool bottomDockVisible;
  final VoidCallback? onUserInteraction;

  @override
  State<_PageScrollBar> createState() => _PageScrollBarState();
}

class _PageScrollBarState extends State<_PageScrollBar> {
  static const double _barWidth = 38;
  static const double _thumbHeight = 62;
  static const double _edgeInset = 6;
  static const double _verticalInset = 12;
  static const Duration _idleHideDelay = Duration(milliseconds: 1600);

  bool _dragging = false;
  bool _hovering = false;
  bool _visible = true;
  double? _dragThumbTop;
  int _lastHapticPage = 0;
  Rect? _lastVisibleRect;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleControllerChanged);
    _scheduleHide(const Duration(milliseconds: 2200));
  }

  @override
  void didUpdateWidget(covariant _PageScrollBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _lastVisibleRect = null;
      _revealAndScheduleHide();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }

  void _handleControllerChanged() {
    if (!mounted || !widget.controller.isReady) return;
    final rect = widget.controller.visibleRect;
    final prev = _lastVisibleRect;
    final moved = prev == null ||
        (rect.top - prev.top).abs() > 0.5 ||
        (rect.left - prev.left).abs() > 0.5 ||
        (rect.width - prev.width).abs() > 0.5;
    if (!moved) return;
    _lastVisibleRect = rect;
    _revealAndScheduleHide();
  }

  void _revealAndScheduleHide([Duration delay = _idleHideDelay]) {
    if (!_visible && mounted) {
      setState(() => _visible = true);
    }
    _scheduleHide(delay);
  }

  void _scheduleHide([Duration delay = _idleHideDelay]) {
    _hideTimer?.cancel();
    if (_dragging || _hovering) return;
    _hideTimer = Timer(delay, () {
      if (!mounted || _dragging || _hovering) return;
      if (_visible) {
        setState(() => _visible = false);
      }
    });
  }

  List<Color> get _handleColors => switch (widget.colorMode) {
        _PdfColorMode.normal => const [
            Color(0xFF06B6D4),
            Color(0xFF6366F1),
            Color(0xFFEC4899),
          ],
        _PdfColorMode.sepia => const [
            Color(0xFFF59E0B),
            Color(0xFFEA580C),
            Color(0xFFBE185D),
          ],
        _PdfColorMode.night => const [
            Color(0xFF22D3EE),
            Color(0xFF3B82F6),
            Color(0xFFA855F7),
          ],
      };

  @override
  Widget build(BuildContext context) {
    if (!widget.controller.isReady) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        if (!controller.isReady) return const SizedBox.shrink();

        final documentSize = controller.documentSize;
        final viewRect = controller.visibleRect;
        final isHorizontal =
            widget.readingDirection == _PdfReadingDirection.horizontal;
        final maxExtent = isHorizontal
            ? documentSize.width - viewRect.width
            : documentSize.height - viewRect.height;
        final total = controller.pageCount;
        if (maxExtent <= 1 || total < 2) return const SizedBox.shrink();

        final bottomInset = MediaQuery.viewPaddingOf(context).bottom +
            (widget.bottomDockVisible ? 64 : 0);
        final isShown = _visible || _dragging || _hovering;

        return Positioned(
          top: _verticalInset,
          bottom: _verticalInset + bottomInset,
          right: _edgeInset,
          width: _barWidth,
          child: MouseRegion(
            onEnter: (_) {
              _hideTimer?.cancel();
              if (!_hovering || !_visible) {
                setState(() {
                  _hovering = true;
                  _visible = true;
                });
              }
            },
            onExit: (_) {
              if (_hovering) {
                setState(() => _hovering = false);
              }
              _scheduleHide();
            },
            child: IgnorePointer(
              ignoring: !isShown,
              child: AnimatedSlide(
                offset: isShown ? Offset.zero : const Offset(1.15, 0),
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: isShown ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 210),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final trackHeight = constraints.maxHeight;
                      final travel = math.max(0.0, trackHeight - _thumbHeight);
                      final currentOffset =
                          isHorizontal ? viewRect.left : viewRect.top;
                      final fraction =
                          (currentOffset / maxExtent).clamp(0.0, 1.0);
                      final naturalTop = fraction * travel;
                      final thumbTop =
                          (_dragThumbTop ?? naturalTop).clamp(0.0, travel);
                      final page = (controller.pageNumber ?? 1).clamp(1, total);
                      final progressPercent =
                          ((page / total) * 100).round().clamp(1, 100);
                      final handleColors = _handleColors;

                      return Semantics(
                        label: 'Page scroll bar',
                        value: 'Page $page of $total',
                        hint: 'Swipe up or down to move through the document',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (details) {
                            widget.onUserInteraction?.call();
                            _revealAndScheduleHide();
                            final y = details.localPosition.dy;
                            final onThumb =
                                y >= thumbTop && y <= thumbTop + _thumbHeight;
                            if (onThumb) return;
                            _applyFraction(
                              _fractionForPosition(y, travel),
                              duration: const Duration(milliseconds: 220),
                            );
                          },
                          onVerticalDragStart: (details) {
                            widget.onUserInteraction?.call();
                            _hideTimer?.cancel();
                            final y = details.localPosition.dy;
                            final onThumb =
                                y >= thumbTop && y <= thumbTop + _thumbHeight;
                            final startTop = onThumb
                                ? thumbTop
                                : (y - _thumbHeight / 2).clamp(0.0, travel);
                            setState(() {
                              _dragging = true;
                              _visible = true;
                              _dragThumbTop = startTop;
                            });
                            if (!onThumb) {
                              _applyFraction(
                                travel <= 0 ? 0 : startTop / travel,
                              );
                            }
                          },
                          onVerticalDragUpdate: (details) {
                            final next =
                                ((_dragThumbTop ?? thumbTop) + details.delta.dy)
                                    .clamp(0.0, travel);
                            setState(() => _dragThumbTop = next);
                            _applyFraction(travel <= 0 ? 0 : next / travel);
                          },
                          onVerticalDragEnd: (_) => _endDrag(),
                          onVerticalDragCancel: _endDrag,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              AnimatedPositioned(
                                duration: const Duration(milliseconds: 160),
                                curve: Curves.easeOut,
                                top: 0,
                                bottom: 0,
                                left: (_barWidth - (_dragging ? 6 : 4)) / 2,
                                width: _dragging ? 6 : 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: widget.colorMode.track,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                height: thumbTop + _thumbHeight * 0.5,
                                left: (_barWidth - (_dragging ? 6 : 4)) / 2,
                                width: _dragging ? 6 : 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        handleColors.first.withOpacity(0.72),
                                        handleColors.last.withOpacity(0.88),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                              if (_dragging)
                                Positioned(
                                  top: thumbTop + (_thumbHeight - 44) / 2,
                                  right: _barWidth + 12,
                                  child: Container(
                                    height: 44,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    decoration: BoxDecoration(
                                      color: widget.colorMode.chromeGlass,
                                      borderRadius: BorderRadius.circular(22),
                                      border: Border.all(
                                        color: handleColors[1].withOpacity(0.4),
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: handleColors[1]
                                              .withOpacity(0.22),
                                          blurRadius: 16,
                                          offset: const Offset(0, 4),
                                        ),
                                        BoxShadow(
                                          color:
                                              Colors.black.withOpacity(0.16),
                                          blurRadius: 10,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 8,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: handleColors,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Page $page of $total',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w800,
                                                color:
                                                    widget.colorMode.foreground,
                                              ),
                                            ),
                                            Text(
                                              '$progressPercent% read',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                color:
                                                    widget.colorMode.subtitle,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              Positioned(
                                top: thumbTop,
                                left: 0,
                                right: 0,
                                height: _thumbHeight,
                                child: AnimatedScale(
                                  scale: _dragging ? 1.08 : 1.0,
                                  duration: const Duration(milliseconds: 150),
                                  curve: Curves.easeOut,
                                  child: _buildThumb(page, total, handleColors),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildThumb(int page, int total, List<Color> handleColors) {
    final pageFontSize = page >= 1000
        ? 10.5
        : page >= 100
            ? 12.0
            : 13.5;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: handleColors,
          stops: const [0.0, 0.52, 1.0],
        ),
        borderRadius: BorderRadius.circular(_barWidth / 2),
        border: Border.all(
          color: Colors.white.withOpacity(widget.colorMode.isDark ? 0.35 : 0.7),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: handleColors.first.withOpacity(_dragging ? 0.55 : 0.32),
            blurRadius: _dragging ? 18 : 10,
            offset: const Offset(-1, -2),
          ),
          BoxShadow(
            color: handleColors.last.withOpacity(_dragging ? 0.55 : 0.32),
            blurRadius: _dragging ? 18 : 10,
            offset: const Offset(1, 3),
          ),
          BoxShadow(
            color: Colors.black.withOpacity(
              widget.colorMode.isDark ? 0.5 : 0.2,
            ),
            blurRadius: _dragging ? 12 : 6,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Soft top gloss highlight for a jewel-like pill feel.
          Positioned(
            top: 2,
            left: 5,
            right: 5,
            height: 18,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withOpacity(0.36),
                    Colors.white.withOpacity(0.0),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 12,
                  height: 2,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '$page',
                  maxLines: 1,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: pageFontSize,
                    fontWeight: FontWeight.w800,
                    height: 1.0,
                    letterSpacing: -0.3,
                    shadows: const [
                      Shadow(
                        color: Color(0x40000000),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '/$total',
                  maxLines: 1,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.88),
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  width: 12,
                  height: 2,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  double _fractionForPosition(double y, double travel) {
    if (travel <= 0) return 0;
    return ((y - _thumbHeight / 2) / travel).clamp(0.0, 1.0);
  }

  void _applyFraction(
    double fraction, {
    Duration duration = Duration.zero,
  }) {
    final controller = widget.controller;
    if (!controller.isReady) return;

    final viewRect = controller.visibleRect;
    final documentSize = controller.documentSize;
    final isHorizontal =
        widget.readingDirection == _PdfReadingDirection.horizontal;
    final clamped = fraction.clamp(0.0, 1.0);

    final Offset targetCenter;
    if (isHorizontal) {
      final maxLeft = documentSize.width - viewRect.width;
      if (maxLeft <= 0) return;
      final targetLeft = clamped * maxLeft;
      targetCenter = Offset(targetLeft + viewRect.width / 2, viewRect.center.dy);
    } else {
      final maxTop = documentSize.height - viewRect.height;
      if (maxTop <= 0) return;
      final targetTop = clamped * maxTop;
      targetCenter = Offset(viewRect.center.dx, targetTop + viewRect.height / 2);
    }

    final matrix =
        controller.calcMatrixFor(targetCenter, zoom: controller.currentZoom);

    if (duration == Duration.zero) {
      controller.value = matrix;
    } else {
      controller.goTo(matrix, duration: duration);
    }
    _maybeHaptic(targetCenter);
  }

  void _maybeHaptic(Offset targetCenter) {
    final layouts = widget.controller.layout.pageLayouts;
    final isHorizontal =
        widget.readingDirection == _PdfReadingDirection.horizontal;
    var page = layouts.length;
    for (var i = 0; i < layouts.length; i++) {
      final bound = isHorizontal ? layouts[i].right : layouts[i].bottom;
      final coord = isHorizontal ? targetCenter.dx : targetCenter.dy;
      if (coord < bound) {
        page = i + 1;
        break;
      }
    }
    if (page == _lastHapticPage) return;
    _lastHapticPage = page;
    HapticFeedback.selectionClick();
  }

  void _endDrag() {
    if (!mounted) return;
    _lastVisibleRect = widget.controller.isReady
        ? widget.controller.visibleRect
        : null;
    setState(() {
      _dragging = false;
      _dragThumbTop = null;
    });
    _scheduleHide();
  }
}

/// Floating control pill shown while an auto-scroll session is active.
class _AutoScrollPill extends StatelessWidget {
  const _AutoScrollPill({
    required this.speedLabel,
    required this.colorMode,
    required this.paused,
    required this.onTogglePause,
    required this.onSpeed,
    required this.onStop,
  });

  final String speedLabel;
  final _PdfColorMode colorMode;
  final bool paused;
  final VoidCallback onTogglePause;
  final VoidCallback onSpeed;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF10B981);
    const greenDark = Color(0xFF059669);
    final foreground = colorMode.foreground;
    final subtitle = colorMode.subtitle;
    final buttonColors = paused
        ? const [Color(0xFFF59E0B), Color(0xFFD97706)]
        : const [green, greenDark];

    return Semantics(
      label: 'Auto-scroll controls',
      child: Material(
        elevation: 12,
        shadowColor: Colors.black.withOpacity(0.28),
        color: colorMode.chromeGlass,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(30),
          side: BorderSide(color: colorMode.border),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 5, 6, 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                button: true,
                label: paused ? 'Resume auto-scroll' : 'Pause auto-scroll',
                child: Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(),
                  child: Ink(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: buttonColors,
                      ),
                      shape: BoxShape.circle,
                    ),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onTogglePause,
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: Icon(
                          paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                          size: 21,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: paused ? const Color(0xFFF59E0B) : green,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Auto-scroll',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: foreground,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    paused ? 'Paused' : 'Scrolling',
                    style: TextStyle(fontSize: 10, color: subtitle),
                  ),
                ],
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: 'Change auto-scroll speed',
                child: InkWell(
                  onTap: onSpeed,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: green.withOpacity(colorMode.isDark ? 0.18 : 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.speed_rounded,
                          size: 14,
                          color: green,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          speedLabel,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: green,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Stop auto-scroll',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: colorMode.subtitle,
                ),
                onPressed: onStop,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Floating button that brings the reader back out of fullscreen.
class _FullscreenExitButton extends StatelessWidget {
  const _FullscreenExitButton({
    required this.colorMode,
    required this.onPressed,
  });

  final _PdfColorMode colorMode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Exit fullscreen',
      child: Tooltip(
        message: 'Exit fullscreen (Esc)',
        child: Material(
          elevation: 6,
          shadowColor: Colors.black.withOpacity(0.28),
          color: colorMode.chromeGlass,
          shape: CircleBorder(
            side: BorderSide(color: colorMode.border),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 42,
              height: 42,
              child: Icon(
                Icons.fullscreen_exit_rounded,
                size: 22,
                color: colorMode.foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ViewerLoadingBanner extends StatelessWidget {
  const _ViewerLoadingBanner({required this.colorMode});

  final _PdfColorMode colorMode;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: colorMode.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colorMode.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: colorMode.accent,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Rendering pages…',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: colorMode.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    required this.colorMode,
    this.shortcut,
    this.enabled = true,
    this.iconColor,
  });

  final IconData icon;
  final String label;
  final _PdfColorMode colorMode;
  final String? shortcut;
  final bool enabled;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final effectiveIconColor = enabled
        ? (iconColor ?? colorMode.accent)
        : colorMode.subtitle.withOpacity(0.45);
    final labelColor =
        enabled ? colorMode.foreground : colorMode.subtitle.withOpacity(0.45);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: effectiveIconColor.withOpacity(0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: effectiveIconColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: labelColor,
              ),
            ),
          ),
          if (shortcut != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: colorMode.fieldFill,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                shortcut!,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: colorMode.subtitle,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    required this.colorMode,
    this.maxLines = 1,
  });

  final String label;
  final String value;
  final _PdfColorMode colorMode;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colorMode.subtitle,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colorMode.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.keys,
    required this.action,
    required this.colorMode,
  });

  final String keys;
  final String action;
  final _PdfColorMode colorMode;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 118),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: colorMode.fieldFill,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: colorMode.border),
            ),
            child: Text(
              keys,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: colorMode.foreground,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              action,
              style: TextStyle(
                fontSize: 13,
                color: colorMode.subtitle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PdfViewerException implements Exception {
  const _PdfViewerException(this.message);

  final String message;
}
