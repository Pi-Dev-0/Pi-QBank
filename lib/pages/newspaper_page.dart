import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_cef/webview_cef.dart' as cef;
import 'package:pi_qbank/widgets/loading_widget.dart';
import 'package:pi_qbank/services/english_bengali_translation_service.dart';

class NewspaperPage extends StatefulWidget {
  final String name;
  final String url;

  const NewspaperPage({
    super.key,
    required this.name,
    required this.url,
  });

  @visibleForTesting
  static void resetCefInitialization() {
    _NewspaperPageState._cefInitializing = null;
  }

  @override
  State<NewspaperPage> createState() => _NewspaperPageState();
}

class _NewspaperPageState extends State<NewspaperPage>
    with TickerProviderStateMixin {
  static const String _darkModePrefKey = 'newspaper_dark_mode';
  static const String _zoomPrefKey = 'newspaper_zoom_level';
  static const List<double> _zoomLevels = [
    0.50,
    0.67,
    0.75,
    0.80,
    0.90,
    1.00,
    1.10,
    1.25,
    1.50,
    1.75,
    2.00,
    2.50,
    3.00,
  ];

  // Controllers for the two supported embedded-webview backends.
  // webview_flutter is used on mobile/desktop (non-Linux); CEF is used on Linux.
  WebViewController? _webController;
  cef.WebViewController? _cefController;
  static Future<void>? _cefInitializing;
  bool _cefFailed = false;
  bool _isLoading = true;
  double _progress = 0;
  Timer? _loadingShowTimer;
  Timer? _loadingHideTimer;
  bool _initialLoadDone = false;
  bool _isPickerActive = false;
  bool _isDarkMode = false;
  double _zoomLevel = 1.0;
  int _lastWheelZoomTimestamp = 0;
  List<String> _userRules = [];
  late final EnglishBengaliTranslationService _translationService;
  bool _translationDialogOpen = false;
  String _lastTranslatedSelection = '';
  DateTime? _lastTranslatedSelectionAt;
  late String _siteKey;
  late AnimationController _bannerAnimController;
  late Animation<double> _bannerAnim;

  bool get _hasController => _webController != null || _cefController != null;

  bool get _isEmbeddedWebViewSupported =>
      !kIsWeb &&
      ((defaultTargetPlatform != TargetPlatform.linux &&
              WebViewPlatform.instance != null) ||
          (defaultTargetPlatform == TargetPlatform.linux));

  bool get _isCefPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS);

  // ─── SharedPreferences helpers ────────────────────────────────────────────

  Future<void> _runJavaScript(String code) async {
    try {
      if (_webController != null) {
        await _webController!.runJavaScript(code);
      } else if (_cefController != null) {
        await _cefController!.executeJavaScript(code);
      }
    } catch (_) {
      // Ignore JS errors before the page is ready.
    }
  }

  Future<bool> _canGoBack() async {
    if (_webController != null) {
      try {
        return await _webController!.canGoBack();
      } catch (_) {
        return false;
      }
    }
    if (_cefController != null) {
      try {
        final result = await _cefController!.evaluateJavascript(
          'Boolean(window.navigation ? window.navigation.canGoBack : (window.history.length > 1))',
        );
        return result == true || result == 'true';
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  Future<void> _goBack() async {
    if (_webController != null) {
      _webController!.goBack();
    } else if (_cefController != null) {
      await _cefController!.goBack();
    }
  }

  Future<void> _goForward() async {
    if (_webController != null) {
      _webController!.goForward();
    } else if (_cefController != null) {
      await _cefController!.goForward();
    }
  }

  Future<void> _reload() async {
    if (_webController != null) {
      _webController!.reload();
    } else if (_cefController != null) {
      await _cefController!.reload();
    }
  }

  Future<void> _handleBack() async {
    if (await _canGoBack()) {
      await _goBack();
    } else {
      if (!mounted) return;
      Navigator.of(context).pop();
    }
  }

  // ─── Loading overlay state ───────────────────────────────────────────────
  // A page load can emit several start/end pairs (redirects, client-side
  // navigation, iframes). Showing the full-screen loader for each pair makes it
  // flash repeatedly. The first load keeps the branded loader; later loads only
  // show a slim progress bar when they last long enough to notice.

  void _handleLoadStarted() {
    _loadingShowTimer?.cancel();
    _loadingHideTimer?.cancel();

    if (_bannerAnimController.isAnimating || _isPickerActive) {
      _bannerAnimController.reset();
    }
    if (mounted) {
      setState(() {
        _progress = 0;
        _isPickerActive = false;
      });
    }

    if (!_initialLoadDone) {
      if (!_isLoading) setState(() => _isLoading = true);
      return;
    }

    _loadingShowTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      if (!_isLoading) setState(() => _isLoading = true);
    });
  }

  void _handleLoadFinished() {
    _loadingShowTimer?.cancel();
    _loadingHideTimer?.cancel();

    // Wait one paint before hiding. A redirect in that window starts a new load
    // that cancels this timer, so the overlay never flickers between hops.
    _loadingHideTimer = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      if (_isLoading) setState(() => _isLoading = false);
      _initialLoadDone = true;
      _applyAllBlockRules();
      if (_isDarkMode) _applyDarkMode();
      if ((_zoomLevel - 1.0).abs() >= 0.001) _applyZoom();
      _injectZoomListeners();
      _injectTranslationSelectionListener();
    });
  }

  Future<void> _loadDarkMode() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_darkModePrefKey) ?? false;
    if (!mounted) return;
    setState(() => _isDarkMode = enabled);
    if (_webController != null) {
      try {
        await _webController!.setBackgroundColor(
          enabled ? const Color(0xFF121212) : Colors.white,
        );
      } catch (_) {}
    }
    if (_hasController && enabled) _applyDarkMode();
  }

  Future<void> _toggleDarkMode() async {
    final next = !_isDarkMode;
    setState(() => _isDarkMode = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_darkModePrefKey, next);
    if (_webController != null) {
      try {
        await _webController!.setBackgroundColor(
          next ? const Color(0xFF121212) : Colors.white,
        );
      } catch (_) {}
    }
    if (_hasController) _applyDarkMode();
  }

  // ─── Zoom methods ──────────────────────────────────────────────────────────

  Future<void> _loadZoomLevel() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getDouble(_zoomPrefKey);
    if (saved != null && saved >= 0.50 && saved <= 3.00) {
      if (!mounted) return;
      setState(() => _zoomLevel = saved);
      if (_hasController) _applyZoom();
    }
  }

  Future<void> _saveZoomLevel() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_zoomPrefKey, _zoomLevel);
  }

  Future<void> _zoomIn() async {
    double next = _zoomLevels.last;
    for (final level in _zoomLevels) {
      if (level > _zoomLevel + 0.01) {
        next = level;
        break;
      }
    }
    await _setZoom(next);
  }

  Future<void> _zoomOut() async {
    double next = _zoomLevels.first;
    for (final level in _zoomLevels.reversed) {
      if (level < _zoomLevel - 0.01) {
        next = level;
        break;
      }
    }
    await _setZoom(next);
  }

  Future<void> _resetZoom() async {
    await _setZoom(1.0);
  }

  Future<void> _setZoom(double zoom) async {
    final clamped = zoom.clamp(0.50, 3.00);
    if ((_zoomLevel - clamped).abs() < 0.001) return;
    setState(() => _zoomLevel = clamped);
    await _saveZoomLevel();
    _applyZoom();
  }

  void _applyZoom() {
    if (!_hasController) return;

    if ((_zoomLevel - 1.0).abs() < 0.001) {
      _runJavaScript('''
        (function() {
          var el = document.getElementById('pi-zoom-style');
          if (el && el.parentNode) {
            el.parentNode.removeChild(el);
          }
          try {
            document.documentElement.style.zoom = '';
            if (document.body) document.body.style.zoom = '';
          } catch(e) {}
        })();
      ''');
      return;
    }

    final zoomFactor = _zoomLevel.toStringAsFixed(2);
    _runJavaScript('''
      (function() {
        var styleId = 'pi-zoom-style';
        var el = document.getElementById(styleId);
        if (!el) {
          el = document.createElement('style');
          el.id = styleId;
          (document.head || document.documentElement).appendChild(el);
        }
        el.innerHTML = 'html { zoom: $zoomFactor !important; }';
        try {
          document.documentElement.style.zoom = '$zoomFactor';
        } catch(e) {}
      })();
    ''');
  }

  void _injectZoomListeners() {
    if (!_hasController) return;
    _runJavaScript(r'''
      (function() {
        if (window.__piZoomListenersAttached) return;
        window.__piZoomListenersAttached = true;

        function sendZoom(dir) {
          try {
            if (typeof NewspaperZoomChannel === 'function') {
              NewspaperZoomChannel(dir);
            } else if (window.NewspaperZoomChannel && typeof window.NewspaperZoomChannel.postMessage === 'function') {
              window.NewspaperZoomChannel.postMessage(dir);
            }
          } catch(e) {}
        }

        var lastWheel = 0;
        window.addEventListener('wheel', function(e) {
          if (e.ctrlKey || e.metaKey) {
            e.preventDefault();
            var now = Date.now();
            if (now - lastWheel < 80) return;
            lastWheel = now;
            if (e.deltaY < 0) {
              sendZoom('in');
            } else if (e.deltaY > 0) {
              sendZoom('out');
            }
          }
        }, { passive: false });

        window.addEventListener('keydown', function(e) {
          if (e.ctrlKey || e.metaKey) {
            if (e.key === '=' || e.key === '+') {
              e.preventDefault();
              sendZoom('in');
            } else if (e.key === '-' || e.key === '_') {
              e.preventDefault();
              sendZoom('out');
            } else if (e.key === '0') {
              e.preventDefault();
              sendZoom('reset');
            }
          }
        });
      })();
    ''');
  }

  void _handleZoomCommand(String cmd) {
    switch (cmd) {
      case 'in':
        _zoomIn();
        break;
      case 'out':
        _zoomOut();
        break;
      case 'reset':
        _resetZoom();
        break;
    }
  }

  // ─── Selection translation JavaScript ────────────────────────────────────
  // The listener is intentionally debounced because mobile long-press and
  // desktop drag selection both emit several selectionchange events.
  // Once a selection is captured it is cleared immediately: that closes the
  // selection handles and dismisses the native menu (Copy / Select all /
  // Share / Web search / Ask Gemini) so only the translation popup remains.
  static const String _translationSelectionJS = r'''
  (function() {
    if (window.__piTranslationSelectionAttached) return;
    window.__piTranslationSelectionAttached = true;

    var lastText = '';
    var lastSentAt = 0;
    var timer = null;

    // Suppress the native context menu on long press / right click.
    document.addEventListener('contextmenu', function(e) { e.preventDefault(); }, true);

    // Suppress the iOS long-press callout menu (Copy / Look Up / Share...).
    var styleId = 'pi-no-selection-callout';
    if (!document.getElementById(styleId)) {
      var style = document.createElement('style');
      style.id = styleId;
      style.innerHTML = '* { -webkit-touch-callout: none !important; }';
      (document.head || document.documentElement).appendChild(style);
    }

    window.__piClearTextSelection = function() {
      var selection = window.getSelection ? window.getSelection() : null;
      if (selection && !selection.isCollapsed) {
        try { selection.removeAllRanges(); } catch(e) {}
      }
    };

    function sendSelection() {
      var selection = window.getSelection ? window.getSelection() : null;
      if (!selection || selection.isCollapsed) return;

      var text = selection.toString().replace(/\s+/g, ' ').trim();
      if (!text || text.length > 3000) return;

      var node = selection.anchorNode;
      var parent = node && node.parentElement;
      if (parent && parent.closest &&
          parent.closest('input, textarea, select, [contenteditable="true"]')) {
        return;
      }

      var hasEnglish = /[A-Za-z]/.test(text);
      var hasBengali = /[\u0980-\u09FF]/.test(text);
      if (!hasEnglish && !hasBengali) return;

      var now = Date.now();
      if (text === lastText && now - lastSentAt < 1500) return;
      lastText = text;
      lastSentAt = now;

      // Clear before posting so the selection toolbar never lingers after
      // the translation popup opens.
      window.__piClearTextSelection();

      try {
        if (typeof NewspaperSelectionChannel === 'function') {
          NewspaperSelectionChannel(text);
        } else if (window.NewspaperSelectionChannel &&
            typeof window.NewspaperSelectionChannel.postMessage === 'function') {
          window.NewspaperSelectionChannel.postMessage(text);
        }
      } catch(e) {}
    }

    function scheduleSelection() {
      if (timer) clearTimeout(timer);
      timer = setTimeout(sendSelection, 450);
    }

    window.__piTranslateCurrentSelection = function() {
      if (timer) clearTimeout(timer);
      sendSelection();
    };

    document.addEventListener('selectionchange', scheduleSelection, true);
    document.addEventListener('mouseup', scheduleSelection, true);
    document.addEventListener('touchend', scheduleSelection, true);
  })();
  ''';

  void _injectTranslationSelectionListener() {
    if (!_hasController) return;
    _runJavaScript(_translationSelectionJS);
  }

  void _translateCurrentSelection() {
    if (!_hasController) return;
    _runJavaScript(r'''
      if (window.__piTranslateCurrentSelection) {
        window.__piTranslateCurrentSelection();
      }
    ''');
  }

  /// Clears the WebView selection so its native toolbar/menu closes. The JS
  /// listener also does this when it captures a selection; this call covers
  /// selections triggered from the app bar or overflow menu.
  void _clearTextSelection() {
    if (!_hasController) return;
    _runJavaScript(r'''
      if (window.__piClearTextSelection) window.__piClearTextSelection();
    ''');
  }

  void _onSelectedTextReceived(String text) {
    final selection = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (!mounted ||
        selection.isEmpty ||
        !RegExp(r'[A-Za-z\u0980-\u09FF]').hasMatch(selection)) {
      return;
    }

    final now = DateTime.now();
    if (_translationDialogOpen) return;
    if (selection == _lastTranslatedSelection &&
        _lastTranslatedSelectionAt != null &&
        now.difference(_lastTranslatedSelectionAt!) <
            const Duration(milliseconds: 1500)) {
      return;
    }

    _lastTranslatedSelection = selection;
    _lastTranslatedSelectionAt = now;
    unawaited(_showTranslationDialog(selection));
  }

  Future<void> _showTranslationDialog(String selection) async {
    _translationDialogOpen = true;
    _clearTextSelection();
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => _TranslationDialog(
          sourceText: selection,
          isDarkMode: _isDarkMode,
          translate: _translationService.translate,
        ),
      );
    } finally {
      _translationDialogOpen = false;
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      if (HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed) {
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastWheelZoomTimestamp < 80) return;
        _lastWheelZoomTimestamp = now;
        if (event.scrollDelta.dy < 0) {
          _zoomIn();
        } else if (event.scrollDelta.dy > 0) {
          _zoomOut();
        }
      }
    }
  }

  Future<void> _loadUserRules() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_siteKey);
    if (raw != null) {
      final List<dynamic> decoded = json.decode(raw);
      if (mounted) {
        setState(() => _userRules = decoded.cast<String>());
        // If the page is already done loading, re-apply rules now.
        if (!_isLoading) _applyAllBlockRules();
      }
    }
  }

  Future<void> _saveUserRules() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_siteKey, json.encode(_userRules));
  }

  // ─── Dark Mode CSS injection ──────────────────────────────────────────────

  void _applyDarkMode() {
    if (!_hasController) return;

    if (!_isDarkMode) {
      _runJavaScript('''
        (function() {
          if (window.__piDarkModeTimer) {
            clearInterval(window.__piDarkModeTimer);
            window.__piDarkModeTimer = null;
          }
          var el = document.getElementById('pi-darkmode-style');
          if (el && el.parentNode) {
            el.parentNode.removeChild(el);
          }
        })();
      ''');
      return;
    }

    const darkCss =
        'html { filter: invert(1) hue-rotate(180deg) !important; background-color: #f3f3f3 !important; color-scheme: dark !important; } '
        'img, video, canvas, iframe, [style*="background-image"] { filter: invert(1) hue-rotate(180deg) !important; } '
        '[style*="background-image"] img, [style*="background-image"] video, [style*="background-image"] canvas, iframe img { filter: none !important; }';
    final safeDarkCSS = json.encode(darkCss);

    _runJavaScript('''
      (function() {
        var styleId = 'pi-darkmode-style';
        var cssText = $safeDarkCSS;

        if (window.__piDarkModeTimer) {
          clearInterval(window.__piDarkModeTimer);
        }

        function applyDarkStyle() {
          var target = document.head || document.documentElement;
          if (!target) return;
          var el = document.getElementById(styleId);
          if (!el) {
            el = document.createElement('style');
            el.id = styleId;
            target.appendChild(el);
          }
          if (el.innerHTML !== cssText) {
            el.innerHTML = cssText;
          }
        }

        applyDarkStyle();
        window.__piDarkModeTimer = setInterval(applyDarkStyle, 1000);
      })();
    ''');
  }

  // ─── CSS injection ────────────────────────────────────────────────────────
  // Uses json.encode() to produce a safe JS string literal — handles quotes,
  // backslashes, and other special characters in selectors gracefully.
  // Clears previous interval via window.__piAdblockTimer to avoid accumulation.

  void _applyAllBlockRules() {
    if (!_hasController || _userRules.isEmpty) return;

    // Build the full CSS text and safely encode it as a JS string literal.
    final cssContent =
        '${_userRules.join(', ')} { display: none !important; visibility: hidden !important; opacity: 0 !important; max-height: 0 !important; overflow: hidden !important; }';
    final safeCSS = json.encode(cssContent); // produces "..." with escaping

    _runJavaScript('''
      (function() {
        var styleId = 'pi-adblock-style';
        var cssText = $safeCSS;

        // Clear any previously set interval to avoid accumulation
        if (window.__piAdblockTimer) {
          clearInterval(window.__piAdblockTimer);
        }

        function applyStyle() {
          var el = document.getElementById(styleId);
          if (!el) {
            el = document.createElement('style');
            el.id = styleId;
            document.head.appendChild(el);
          }
          if (el.innerHTML !== cssText) {
            el.innerHTML = cssText;
          }
        }

        applyStyle();
        // Keep re-applying to fight dynamically injected content
        window.__piAdblockTimer = setInterval(applyStyle, 1000);
      })();
    ''');
  }

  // ─── Element picker JavaScript ────────────────────────────────────────────
  // On mobile (touchstart), uses elementFromPoint for accurate target detection.
  // Sends the CSS selector back to Flutter via AdBlockerChannel.postMessage().

  static const String _pickerJS = r"""
  (function() {
    if (window.__piPickerActive) return;
    window.__piPickerActive = true;

    var _highlighted = null;

    function sanitizeClass(cls) {
      // Escape CSS-invalid characters in class names
      return cls.replace(/([!"#$%&'()*+,.\/:;<=>?@[\\\]^`{|}~])/g, '\\$1');
    }

    function getSelector(el) {
      if (!el || el.nodeType !== 1) return '';
      if (el.id) return '#' + el.id;
      var path = [];
      var current = el;
      while (current && current.nodeType === 1 && current !== document.body) {
        var sel = current.nodeName.toLowerCase();
        if (current.id) {
          path.unshift('#' + current.id);
          break;
        }
        if (current.className && typeof current.className === 'string') {
          var classes = current.className.trim().split(/\s+/)
            .filter(function(c) { return c.length > 0; })
            .slice(0, 2)
            .map(sanitizeClass)
            .join('.');
          if (classes) sel += '.' + classes;
        }
        // nth-of-type for uniqueness
        var sib = current;
        var nth = 1;
        while ((sib = sib.previousElementSibling)) {
          if (sib.nodeName === current.nodeName) nth++;
        }
        if (nth > 1) sel += ':nth-of-type(' + nth + ')';
        path.unshift(sel);
        current = current.parentElement;
        if (path.length >= 3) break;
      }
      return path.join(' > ');
    }

    function highlight(el) {
      if (_highlighted && _highlighted !== el) {
        _highlighted.style.outline = '';
        _highlighted.style.outlineOffset = '';
        _highlighted.style.cursor = '';
      }
      if (el && el !== document.body && el !== document.documentElement) {
        _highlighted = el;
        el.style.outline = '3px solid #FF6F00';
        el.style.outlineOffset = '2px';
        el.style.cursor = 'crosshair';
      }
    }

    function cleanup() {
      document.removeEventListener('mouseover', onOver, true);
      document.removeEventListener('mouseout', onOut, true);
      document.removeEventListener('click', onClick, true);
      document.removeEventListener('touchend', onTouch, true);
      if (_highlighted) {
        _highlighted.style.outline = '';
        _highlighted.style.outlineOffset = '';
        _highlighted.style.cursor = '';
      }
      window.__piPickerActive = false;
    }

    function onOver(e) { highlight(e.target); e.stopPropagation(); }
    function onOut(e) {
      if (e.target === _highlighted) {
        e.target.style.outline = '';
        e.target.style.outlineOffset = '';
        e.target.style.cursor = '';
      }
    }

    function onClick(e) {
      e.preventDefault();
      e.stopPropagation();
      var sel = getSelector(e.target);
      if (sel) {
        if (typeof AdBlockerChannel === 'function') AdBlockerChannel(sel);
        else if (AdBlockerChannel && typeof AdBlockerChannel.postMessage === 'function') AdBlockerChannel.postMessage(sel);
      }
      cleanup();
    }

    function onTouch(e) {
      e.preventDefault();
      e.stopPropagation();
      var touch = e.changedTouches[0];
      // elementFromPoint gives the actual element under the finger
      var el = document.elementFromPoint(touch.clientX, touch.clientY);
      if (el) {
        var sel = getSelector(el);
        if (sel) {
          if (typeof AdBlockerChannel === 'function') AdBlockerChannel(sel);
          else if (AdBlockerChannel && typeof AdBlockerChannel.postMessage === 'function') AdBlockerChannel.postMessage(sel);
        }
      }
      cleanup();
    }

    document.addEventListener('mouseover', onOver, true);
    document.addEventListener('mouseout', onOut, true);
    document.addEventListener('click', onClick, true);
    document.addEventListener('touchend', onTouch, { capture: true, passive: false });
  })();
  """;

  static const String _disablePickerJS = r"""
  (function() {
    window.__piPickerActive = false;
    // Remove highlight from any lingering element
    document.querySelectorAll('[style*="outline"]').forEach(function(el) {
      el.style.outline = '';
      el.style.outlineOffset = '';
      el.style.cursor = '';
    });
  })();
  """;

  // ─── Picker toggle ────────────────────────────────────────────────────────

  void _togglePicker() {
    if (!_hasController) return;
    setState(() => _isPickerActive = !_isPickerActive);
    if (_isPickerActive) {
      _bannerAnimController.forward();
      _runJavaScript(_pickerJS);
    } else {
      _bannerAnimController.reverse();
      _runJavaScript(_disablePickerJS);
    }
  }

  void _disablePicker() {
    if (!_hasController) return;
    if (_isPickerActive) {
      setState(() => _isPickerActive = false);
      _bannerAnimController.reverse();
      _runJavaScript(_disablePickerJS);
    }
  }

  // ─── Receiving a selector from JS ─────────────────────────────────────────

  void _onSelectorReceived(String selector) {
    _disablePicker();
    if (selector.isNotEmpty) {
      _showConfirmBlockDialog(selector);
    }
  }

  Future<void> _showConfirmBlockDialog(String selector) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _isDarkMode ? const Color(0xFF1E1E1E) : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.block, color: Colors.deepOrange.shade700, size: 22),
            const SizedBox(width: 8),
            Text(
              'Block this element?',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: _isDarkMode ? Colors.white : null,
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('CSS Selector:',
                style: TextStyle(
                    fontSize: 12,
                    color: _isDarkMode ? Colors.grey.shade400 : Colors.grey)),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _isDarkMode
                    ? const Color(0xFF2A2A2A)
                    : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color:
                      _isDarkMode ? Colors.grey.shade700 : Colors.grey.shade300,
                ),
              ),
              child: SelectableText(
                selector,
                style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: _isDarkMode
                        ? const Color(0xFF64B5F6)
                        : const Color(0xFF1565C0)),
              ),
            ),
            const SizedBox(height: 10),
            Text('This element will be hidden every time you visit this site.',
                style: TextStyle(
                    fontSize: 13,
                    color: _isDarkMode ? Colors.grey.shade400 : Colors.grey)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Cancel',
              style:
                  TextStyle(color: _isDarkMode ? Colors.grey.shade300 : null),
            ),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.block, size: 18),
            label: const Text('Block'),
            style: FilledButton.styleFrom(
                backgroundColor: Colors.deepOrange.shade700),
          ),
        ],
      ),
    );

    if (confirmed == true && !_userRules.contains(selector)) {
      setState(() => _userRules.add(selector));
      await _saveUserRules();
      _applyAllBlockRules();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('✅ Element blocked!'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.green.shade700,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  // ─── Ad Blocker bottom-sheet panel ───────────────────────────────────────

  void _showAdBlockerPanel() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _AdBlockerPanel(
        isDarkMode: _isDarkMode,
        isPickerActive: _isPickerActive,
        userRules: List.from(_userRules),
        onTogglePicker: () {
          Navigator.of(ctx).pop();
          _togglePicker();
        },
        onDeleteRule: (rule) async {
          setState(() => _userRules.remove(rule));
          await _saveUserRules();
          _applyAllBlockRules();
          if (ctx.mounted) Navigator.of(ctx).pop();
          if (mounted) _showAdBlockerPanel();
        },
        onClearAll: () async {
          setState(() => _userRules.clear());
          await _saveUserRules();
          // Remove the style tag entirely when there are no custom rules
          _runJavaScript('''
            (function() {
              if (window.__piAdblockTimer) clearInterval(window.__piAdblockTimer);
              var el = document.getElementById('pi-adblock-style');
              if (el) el.parentNode.removeChild(el);
              // Re-apply server-side rules if any
            })();
          ''');
          // Re-apply only server-side rules
          _applyAllBlockRules();
          if (ctx.mounted) Navigator.of(ctx).pop();
        },
      ),
    );
  }

  // ─── Lifecycle ────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _siteKey = 'adblock_rules_${Uri.parse(widget.url).host}';
    _translationService = EnglishBengaliTranslationService();

    _bannerAnimController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 300));
    _bannerAnim =
        CurvedAnimation(parent: _bannerAnimController, curve: Curves.easeOut);

    if (_isCefPlatform) {
      _isLoading = true;
      _startCef();
    } else if (_isEmbeddedWebViewSupported) {
      _webController = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..addJavaScriptChannel(
          'AdBlockerChannel',
          onMessageReceived: (JavaScriptMessage msg) {
            _onSelectorReceived(msg.message);
          },
        )
        ..addJavaScriptChannel(
          'NewspaperZoomChannel',
          onMessageReceived: (JavaScriptMessage msg) {
            _handleZoomCommand(msg.message);
          },
        )
        ..addJavaScriptChannel(
          'NewspaperSelectionChannel',
          onMessageReceived: (JavaScriptMessage msg) {
            _onSelectedTextReceived(msg.message);
          },
        )
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (int progress) {
              if (!mounted) return;
              setState(() => _progress = progress / 100);
              if (_isDarkMode && progress >= 30) {
                _applyDarkMode();
              }
              if ((_zoomLevel - 1.0).abs() >= 0.001 && progress >= 30) {
                _applyZoom();
              }
            },
            onPageStarted: (String url) => _handleLoadStarted(),
            onPageFinished: (String url) => _handleLoadFinished(),
            onWebResourceError: (WebResourceError error) {},
          ),
        )
        ..loadRequest(Uri.parse(widget.url));

      // Load persisted rules in background; _applyAllBlockRules() inside
      // _loadUserRules() will re-inject CSS if the page finishes first.
      _loadUserRules();
    } else {
      _isLoading = false;
    }

    _loadDarkMode();
    _loadZoomLevel();
  }

  Future<void> _startCef() async {
    try {
      if (!cef.WebviewManager().value) {
        _cefInitializing ??= cef.WebviewManager().initialize();
        await _cefInitializing;
      }
      if (!mounted) return;

      final controller = cef.WebviewManager().createWebView();
      controller.setWebviewListener(
        cef.WebviewEventsListener(
          onLoadStart: (_, __) => _handleLoadStarted(),
          onLoadEnd: (_, __) {
            _registerCefChannels(controller);
            _handleLoadFinished();
          },
        ),
      );

      await controller.initialize(widget.url);
      if (!mounted) {
        await controller.dispose();
        return;
      }

      await _registerCefChannels(controller);

      setState(() {
        _cefController = controller;
      });

      if (_isDarkMode) _applyDarkMode();
      if ((_zoomLevel - 1.0).abs() >= 0.001) _applyZoom();
      _injectTranslationSelectionListener();

      // Load persisted rules in background.
      _loadUserRules();
    } catch (e, stack) {
      debugPrint('Failed to initialize CEF for NewspaperPage: $e\n$stack');
      _cefInitializing = null;
      if (!mounted) return;
      setState(() {
        _cefFailed = true;
        _isLoading = false;
      });
    }
  }

  Future<void> _registerCefChannels(cef.WebViewController controller) async {
    try {
      await controller.setJavaScriptChannels({
        cef.JavascriptChannel(
          name: 'AdBlockerChannel',
          onMessageReceived: (cef.JavascriptMessage msg) {
            var value = msg.message;
            try {
              final decoded = jsonDecode(value);
              if (decoded is String) value = decoded;
            } on FormatException {
              // Already a bare string.
            }
            _onSelectorReceived(value);
          },
        ),
        cef.JavascriptChannel(
          name: 'NewspaperZoomChannel',
          onMessageReceived: (cef.JavascriptMessage msg) {
            var value = msg.message;
            try {
              final decoded = jsonDecode(value);
              if (decoded is String) value = decoded;
            } on FormatException {
              // Already a bare string.
            }
            _handleZoomCommand(value);
          },
        ),
        cef.JavascriptChannel(
          name: 'NewspaperSelectionChannel',
          onMessageReceived: (cef.JavascriptMessage msg) {
            var value = msg.message;
            try {
              final decoded = jsonDecode(value);
              if (decoded is String) value = decoded;
            } on FormatException {
              // Already a bare string.
            }
            _onSelectedTextReceived(value);
          },
        ),
      });
    } catch (e) {
      debugPrint('Failed to set CEF JavaScript channels: $e');
    }
  }

  Future<void> _openInBrowser() async {
    final uri = Uri.parse(widget.url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  void dispose() {
    _loadingShowTimer?.cancel();
    _loadingHideTimer?.cancel();
    _translationService.dispose();
    _bannerAnimController.dispose();
    _cefController?.dispose();
    super.dispose();
  }

  // ─── App bar actions ──────────────────────────────────────────────────────

  Widget _zoomControlAction() {
    final percent = (_zoomLevel * 100).round();
    final isDefault = (percent == 100);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: BoxDecoration(
        color: _isDarkMode
            ? Colors.white.withOpacity(0.08)
            : Colors.black.withOpacity(0.05),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _isDarkMode
              ? Colors.white.withOpacity(0.12)
              : Colors.black.withOpacity(0.08),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: 'Zoom out (Ctrl -)',
            child: InkWell(
              borderRadius:
                  const BorderRadius.horizontal(left: Radius.circular(20)),
              onTap: _zoomLevel <= _zoomLevels.first ? null : _zoomOut,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Icon(
                  Icons.remove_rounded,
                  size: 16,
                  color: _zoomLevel <= _zoomLevels.first
                      ? (_isDarkMode ? Colors.white24 : Colors.black26)
                      : (_isDarkMode ? Colors.white70 : Colors.black87),
                ),
              ),
            ),
          ),
          PopupMenuButton<double>(
            tooltip:
                'Zoom level ($percent%) - Click to choose or reset (Ctrl 0)',
            initialValue: _zoomLevel,
            onSelected: _setZoom,
            padding: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                '$percent%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isDefault ? FontWeight.w500 : FontWeight.bold,
                  color: !isDefault
                      ? Colors.deepOrange
                      : (_isDarkMode ? Colors.white70 : Colors.black87),
                ),
              ),
            ),
            itemBuilder: (context) => [
              PopupMenuItem<double>(
                value: 1.0,
                child: Row(
                  children: [
                    const Icon(Icons.restart_alt_rounded, size: 18),
                    const SizedBox(width: 8),
                    const Text('Reset (100%)'),
                    const Spacer(),
                    if (isDefault)
                      const Icon(Icons.check,
                          size: 16, color: Colors.deepOrange),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              ..._zoomLevels.map((level) {
                final lvlPercent = (level * 100).round();
                final isSelected = (_zoomLevel - level).abs() < 0.01;
                return PopupMenuItem<double>(
                  value: level,
                  child: Row(
                    children: [
                      Text('$lvlPercent%'),
                      const Spacer(),
                      if (isSelected)
                        const Icon(Icons.check,
                            size: 16, color: Colors.deepOrange),
                    ],
                  ),
                );
              }),
            ],
          ),
          Tooltip(
            message: 'Zoom in (Ctrl +)',
            child: InkWell(
              borderRadius:
                  const BorderRadius.horizontal(right: Radius.circular(20)),
              onTap: _zoomLevel >= _zoomLevels.last ? null : _zoomIn,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Icon(
                  Icons.add_rounded,
                  size: 16,
                  color: _zoomLevel >= _zoomLevels.last
                      ? (_isDarkMode ? Colors.white24 : Colors.black26)
                      : (_isDarkMode ? Colors.white70 : Colors.black87),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _darkModeAction() {
    return IconButton(
      tooltip: _isDarkMode ? 'Light mode' : 'Dark mode',
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: Icon(
          _isDarkMode ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
          key: ValueKey(_isDarkMode),
        ),
      ),
      onPressed: _toggleDarkMode,
    );
  }

  Widget _translationAction() {
    return IconButton(
      tooltip: 'Translate selected text (English ↔ বাংলা)',
      icon: const Icon(Icons.translate_rounded),
      onPressed: _translateCurrentSelection,
    );
  }

  Widget _adBlockerAction() {
    return Stack(
      alignment: Alignment.center,
      children: [
        IconButton(
          tooltip: 'Ad Blocker',
          icon: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: Icon(
              _isPickerActive ? Icons.shield : Icons.shield_outlined,
              key: ValueKey(_isPickerActive),
              color: _isPickerActive ? Colors.deepOrange.shade600 : null,
            ),
          ),
          onPressed: _showAdBlockerPanel,
        ),
        if (_userRules.isNotEmpty)
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: Colors.deepOrange.shade700,
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );
  }

  Widget _moreMenuAction() {
    return PopupMenuButton<String>(
      tooltip: 'More options',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (value) {
        switch (value) {
          case 'translate_selection':
            _translateCurrentSelection();
            break;
          case 'reload':
            _reload();
            break;
          case 'zoom_in':
            _zoomIn();
            break;
          case 'zoom_out':
            _zoomOut();
            break;
          case 'zoom_reset':
            _resetZoom();
            break;
          case 'browser':
            _openInBrowser();
            break;
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem<String>(
          value: 'translate_selection',
          child: Row(
            children: [
              Icon(Icons.translate_rounded, size: 20),
              SizedBox(width: 12),
              Text('Translate selected text'),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'reload',
          child: Row(
            children: [
              Icon(Icons.refresh_rounded, size: 20),
              SizedBox(width: 12),
              Text('Reload'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'zoom_in',
          child: Row(
            children: [
              const Icon(Icons.zoom_in_rounded, size: 20),
              const SizedBox(width: 12),
              Text('Zoom in (${(_zoomLevel * 100).round()}%)'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'zoom_out',
          child: const Row(
            children: [
              Icon(Icons.zoom_out_rounded, size: 20),
              SizedBox(width: 12),
              Text('Zoom out'),
            ],
          ),
        ),
        if ((_zoomLevel - 1.0).abs() > 0.01)
          const PopupMenuItem<String>(
            value: 'zoom_reset',
            child: Row(
              children: [
                Icon(Icons.restart_alt_rounded, size: 20),
                SizedBox(width: 12),
                Text('Reset zoom (100%)'),
              ],
            ),
          ),
        const PopupMenuItem<String>(
          value: 'browser',
          child: Row(
            children: [
              Icon(Icons.open_in_browser, size: 20),
              SizedBox(width: 12),
              Text('Open in browser'),
            ],
          ),
        ),
      ],
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (!_isEmbeddedWebViewSupported || _cefFailed) {
      return Scaffold(
        backgroundColor:
            _isDarkMode ? const Color(0xFF121212) : Colors.grey.shade50,
        appBar: AppBar(
          backgroundColor: _isDarkMode ? const Color(0xFF1E1E1E) : null,
          foregroundColor: _isDarkMode ? Colors.white : null,
          title: Text(widget.name,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          centerTitle: true,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            IconButton(
              tooltip: _isDarkMode ? 'Light mode' : 'Dark mode',
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Icon(
                  _isDarkMode
                      ? Icons.light_mode_rounded
                      : Icons.dark_mode_rounded,
                  key: ValueKey(_isDarkMode),
                ),
              ),
              onPressed: _toggleDarkMode,
            ),
            IconButton(
              tooltip: 'Open in Browser',
              icon: const Icon(Icons.open_in_browser),
              onPressed: _openInBrowser,
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Card(
                color: _isDarkMode ? const Color(0xFF1E1E1E) : null,
                elevation: 2,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
                child: Padding(
                  padding: const EdgeInsets.all(28.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: _isDarkMode
                              ? Colors.deepOrange.shade900.withOpacity(0.3)
                              : Colors.deepOrange.shade50,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.newspaper,
                            size: 48, color: Colors.deepOrange.shade700),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        widget.name,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: _isDarkMode ? Colors.white : null,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        widget.url,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 13,
                            color: _isDarkMode
                                ? Colors.grey.shade400
                                : Colors.grey.shade600),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        _isCefPlatform
                            ? 'Embedded web view could not be loaded. You can read ${widget.name} directly in your default browser.'
                            : 'Embedded web view is not supported on this platform. You can read ${widget.name} directly in your default browser.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 14,
                            color: _isDarkMode
                                ? Colors.grey.shade300
                                : Colors.grey.shade700,
                            height: 1.4),
                      ),
                      const SizedBox(height: 28),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ElevatedButton.icon(
                            onPressed: _openInBrowser,
                            icon: const Icon(Icons.open_in_browser),
                            label: const Text('Open in Browser'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.deepOrange.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor:
                                  _isDarkMode ? Colors.white70 : null,
                              side: _isDarkMode
                                  ? BorderSide(color: Colors.grey.shade700)
                                  : null,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            child: const Text('Back'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (_isCefPlatform && _cefController == null && !_cefFailed) {
      return Scaffold(
        backgroundColor:
            _isDarkMode ? const Color(0xFF121212) : Colors.grey.shade50,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.equal, control: true): _zoomIn,
      const SingleActivator(LogicalKeyboardKey.add, control: true): _zoomIn,
      const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
          _zoomIn,
      const SingleActivator(LogicalKeyboardKey.minus, control: true): _zoomOut,
      const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
          _zoomOut,
      const SingleActivator(LogicalKeyboardKey.digit0, control: true):
          _resetZoom,
      const SingleActivator(LogicalKeyboardKey.numpad0, control: true):
          _resetZoom,
      const SingleActivator(LogicalKeyboardKey.equal, meta: true): _zoomIn,
      const SingleActivator(LogicalKeyboardKey.add, meta: true): _zoomIn,
      const SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true): _zoomIn,
      const SingleActivator(LogicalKeyboardKey.minus, meta: true): _zoomOut,
      const SingleActivator(LogicalKeyboardKey.numpadSubtract, meta: true):
          _zoomOut,
      const SingleActivator(LogicalKeyboardKey.digit0, meta: true): _resetZoom,
      const SingleActivator(LogicalKeyboardKey.numpad0, meta: true): _resetZoom,
    };

    return CallbackShortcuts(
      bindings: shortcuts,
      child: Focus(
        autofocus: true,
        child: Listener(
          onPointerSignal: _onPointerSignal,
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (bool didPop, dynamic result) async {
              if (didPop) return;
              if (await _canGoBack()) {
                await _goBack();
              } else {
                if (!context.mounted) return;
                Navigator.of(context).pop();
              }
            },
            child: Scaffold(
              backgroundColor:
                  _isDarkMode ? const Color(0xFF121212) : Colors.white,
              appBar: AppBar(
                backgroundColor: _isDarkMode ? const Color(0xFF1E1E1E) : null,
                foregroundColor: _isDarkMode ? Colors.white : null,
                titleSpacing: 0,
                title: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w600),
                ),
                centerTitle: true,
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  tooltip: 'Back',
                  onPressed: _handleBack,
                ),
                actions: _isDesktop
                    ? [
                        IconButton(
                          tooltip: 'Previous page',
                          icon:
                              const Icon(Icons.chevron_left_rounded, size: 28),
                          onPressed: _goBack,
                        ),
                        IconButton(
                          tooltip: 'Next page',
                          icon:
                              const Icon(Icons.chevron_right_rounded, size: 28),
                          onPressed: _goForward,
                        ),
                        IconButton(
                          tooltip: 'Reload',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: _reload,
                        ),
                        _zoomControlAction(),
                        _darkModeAction(),
                        _translationAction(),
                        IconButton(
                          tooltip: 'Open in Browser',
                          icon: const Icon(Icons.open_in_browser),
                          onPressed: _openInBrowser,
                        ),
                        _adBlockerAction(),
                        IconButton(
                          tooltip: 'Close newspaper',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ]
                    : [
                        // Android/mobile: only the actions a reader needs. Back
                        // handles history, and reload/open-in-browser live in the
                        // overflow menu so the bar stays uncluttered.
                        _darkModeAction(),
                        _adBlockerAction(),
                        _moreMenuAction(),
                      ],
              ),
              body: Stack(
                children: [
                  if (_webController != null)
                    Positioned.fill(
                      child: WebViewWidget(controller: _webController!),
                    ),
                  if (_cefController != null)
                    Positioned.fill(
                      child: Container(
                        color: _isDarkMode
                            ? const Color(0xFF121212)
                            : Colors.white,
                        child: _cefController!.webviewWidget,
                      ),
                    ),
                  if (_isLoading)
                    _initialLoadDone
                        ? const Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: LinearProgressIndicator(
                              minHeight: 3,
                              color: Colors.deepOrange,
                            ),
                          )
                        : LoadingWidget(progress: _progress),
                  // Picker active banner
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: FadeTransition(
                      opacity: _bannerAnim,
                      child: SizeTransition(
                        sizeFactor: _bannerAnim,
                        axisAlignment: -1,
                        child: Material(
                          color: Colors.deepOrange.shade700,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            child: Row(
                              children: [
                                const Icon(Icons.touch_app,
                                    color: Colors.white, size: 20),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Text(
                                    'Tap any element to block it',
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14),
                                  ),
                                ),
                                GestureDetector(
                                  onTap: _disablePicker,
                                  child: const Icon(Icons.close,
                                      color: Colors.white, size: 20),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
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
}

class _TranslationDialog extends StatefulWidget {
  const _TranslationDialog({
    required this.sourceText,
    required this.isDarkMode,
    required this.translate,
  });

  final String sourceText;
  final bool isDarkMode;
  final TextTranslator translate;

  @override
  State<_TranslationDialog> createState() => _TranslationDialogState();
}

class _TranslationDialogState extends State<_TranslationDialog> {
  late TranslationDirection _direction;
  late Future<String> _translation;

  @override
  void initState() {
    super.initState();
    _direction =
        EnglishBengaliTranslationService.directionFor(widget.sourceText);
    _translation = _translate();
  }

  Future<String> _translate() =>
      widget.translate(widget.sourceText, direction: _direction);

  void _swapDirection() {
    setState(() {
      _direction = _direction.reversed;
      _translation = _translate();
    });
  }

  void _retry() {
    setState(() => _translation = _translate());
  }

  @override
  Widget build(BuildContext context) {
    final dialogColor = widget.isDarkMode ? const Color(0xFF1E1E1E) : null;
    final primaryText = widget.isDarkMode ? Colors.white : Colors.black87;
    final secondaryText =
        widget.isDarkMode ? Colors.grey.shade400 : Colors.grey.shade700;

    return AlertDialog(
      backgroundColor: dialogColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(Icons.translate_rounded, color: Colors.deepOrange.shade700),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${_direction.sourceLabel} → ${_direction.targetLabel}',
              style: TextStyle(color: primaryText, fontSize: 18),
            ),
          ),
          IconButton(
            tooltip: 'Swap translation direction',
            icon: const Icon(Icons.swap_horiz_rounded),
            color: Colors.deepOrange.shade700,
            onPressed: _swapDirection,
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Selected text',
                style: TextStyle(
                  color: secondaryText,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              _TranslationTextCard(
                text: widget.sourceText,
                isDarkMode: widget.isDarkMode,
                italic: true,
              ),
              const SizedBox(height: 16),
              Text(
                '${_direction.targetLabel} translation',
                style: TextStyle(
                  color: secondaryText,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              FutureBuilder<String>(
                future: _translation,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: _translationCardDecoration(widget.isDarkMode),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.deepOrange.shade700,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text('Translating…',
                              style: TextStyle(color: secondaryText)),
                        ],
                      ),
                    );
                  }

                  if (snapshot.hasError) {
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: _translationCardDecoration(widget.isDarkMode),
                      child: Text(
                        'Could not translate this selection. Check your internet connection and try again.',
                        style: TextStyle(color: secondaryText, height: 1.4),
                      ),
                    );
                  }

                  return _TranslationTextCard(
                    text: snapshot.data ?? '',
                    isDarkMode: widget.isDarkMode,
                    fontSize: 21,
                  );
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        FutureBuilder<String>(
          future: _translation,
          builder: (context, snapshot) {
            if (!snapshot.hasError) return const SizedBox.shrink();
            return TextButton(
              onPressed: _retry,
              child: const Text('Try again'),
            );
          },
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Close',
            style: TextStyle(
              color: widget.isDarkMode ? Colors.white70 : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _TranslationTextCard extends StatelessWidget {
  const _TranslationTextCard({
    required this.text,
    required this.isDarkMode,
    this.italic = false,
    this.fontSize = 15,
  });

  final String text;
  final bool isDarkMode;
  final bool italic;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: _translationCardDecoration(isDarkMode),
      child: SelectableText(
        text,
        style: TextStyle(
          color: isDarkMode ? Colors.white : Colors.black87,
          fontSize: fontSize,
          fontStyle: italic ? FontStyle.italic : FontStyle.normal,
          height: 1.45,
        ),
      ),
    );
  }
}

BoxDecoration _translationCardDecoration(bool isDarkMode) {
  return BoxDecoration(
    color: isDarkMode ? const Color(0xFF2A2A2A) : Colors.grey.shade100,
    borderRadius: BorderRadius.circular(10),
    border: Border.all(
      color: isDarkMode ? Colors.grey.shade700 : Colors.grey.shade300,
    ),
  );
}

// ─── Ad Blocker Bottom Sheet Panel ───────────────────────────────────────────

class _AdBlockerPanel extends StatelessWidget {
  final bool isDarkMode;
  final bool isPickerActive;
  final List<String> userRules;
  final VoidCallback onTogglePicker;
  final Future<void> Function(String) onDeleteRule;
  final VoidCallback onClearAll;

  const _AdBlockerPanel({
    required this.isDarkMode,
    required this.isPickerActive,
    required this.userRules,
    required this.onTogglePicker,
    required this.onDeleteRule,
    required this.onClearAll,
  });

  @override
  Widget build(BuildContext context) {
    final sheetBg = isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
    final titleColor = isDarkMode ? Colors.white : Colors.black87;
    final subColor = isDarkMode ? Colors.grey.shade400 : Colors.grey;
    final dividerColor = isDarkMode ? Colors.grey.shade800 : null;

    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.9,
      expand: false,
      builder: (ctx, scrollCtrl) {
        return Container(
          decoration: BoxDecoration(
            color: sheetBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SingleChildScrollView(
            controller: scrollCtrl,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Handle bar
                Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 4),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDarkMode
                        ? Colors.grey.shade700
                        : Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                // Header
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isDarkMode
                              ? Colors.deepOrange.shade900.withOpacity(0.3)
                              : Colors.deepOrange.shade50,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.shield,
                            color: Colors.deepOrange.shade700, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Ad Blocker',
                                style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: titleColor)),
                            Text('Block unwanted elements on this site',
                                style:
                                    TextStyle(fontSize: 12, color: subColor)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: dividerColor),
                // Picker toggle
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: onTogglePicker,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: isPickerActive
                              ? [
                                  Colors.deepOrange.shade600,
                                  Colors.orange.shade500
                                ]
                              : isDarkMode
                                  ? [
                                      const Color(0xFF2A2A2A),
                                      const Color(0xFF242424),
                                    ]
                                  : [Colors.grey.shade100, Colors.grey.shade50],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isPickerActive
                              ? Colors.deepOrange.shade400
                              : isDarkMode
                                  ? Colors.grey.shade700
                                  : Colors.grey.shade200,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isPickerActive ? Icons.touch_app : Icons.ads_click,
                            color: isPickerActive
                                ? Colors.white
                                : Colors.deepOrange.shade700,
                            size: 22,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isPickerActive
                                      ? 'Picker Mode Active — tap to stop'
                                      : 'Enable Element Picker',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                    color: isPickerActive
                                        ? Colors.white
                                        : titleColor,
                                  ),
                                ),
                                Text(
                                  isPickerActive
                                      ? 'Now tap any element on the page'
                                      : 'Tap to activate — then pick any element',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isPickerActive
                                        ? Colors.white70
                                        : isDarkMode
                                            ? Colors.grey.shade400
                                            : Colors.grey.shade600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            isPickerActive
                                ? Icons.stop_circle_outlined
                                : Icons.play_circle_outline,
                            color: isPickerActive
                                ? Colors.white
                                : Colors.deepOrange.shade700,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Rules header
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Blocked Elements (${userRules.length})',
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: titleColor),
                      ),
                      if (userRules.isNotEmpty)
                        TextButton.icon(
                          onPressed: onClearAll,
                          icon: const Icon(Icons.delete_sweep,
                              size: 16, color: Colors.red),
                          label: const Text('Clear All',
                              style:
                                  TextStyle(color: Colors.red, fontSize: 13)),
                          style: TextButton.styleFrom(
                              minimumSize: Size.zero,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4)),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: dividerColor),
                // Rules list
                userRules.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.block,
                                size: 48,
                                color: isDarkMode
                                    ? Colors.grey.shade700
                                    : Colors.grey.shade300),
                            const SizedBox(height: 12),
                            Text('No custom rules yet',
                                style: TextStyle(
                                    color: isDarkMode
                                        ? Colors.grey.shade400
                                        : Colors.grey.shade500,
                                    fontSize: 15)),
                            const SizedBox(height: 4),
                            Text('Use the element picker to block ads',
                                style: TextStyle(
                                    color: isDarkMode
                                        ? Colors.grey.shade600
                                        : Colors.grey.shade400,
                                    fontSize: 12)),
                          ],
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        itemCount: userRules.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (_, i) {
                          final rule = userRules[i];
                          return Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: isDarkMode
                                  ? const Color(0xFF2A2A2A)
                                  : Colors.grey.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isDarkMode
                                    ? Colors.grey.shade700
                                    : Colors.grey.shade200,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.block,
                                    size: 16,
                                    color: Colors.deepOrange.shade400),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    rule,
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 12,
                                      color: isDarkMode
                                          ? const Color(0xFF64B5F6)
                                          : const Color(0xFF1565C0),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 2,
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () => onDeleteRule(rule),
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: Icon(Icons.remove_circle_outline,
                                        size: 20, color: Colors.red.shade400),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
              ],
            ),
          ),
        );
      },
    );
  }
}
