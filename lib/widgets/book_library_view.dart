import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import 'app_drawer.dart';
import 'custom_app_bar.dart';
import 'error_state_widget.dart';
import 'loading_widget.dart';
import 'question_paper_card.dart';

/// A single book/guide row from the registry.
class BookEntry {
  const BookEntry({
    required this.className,
    required this.title,
    required this.url,
  });

  final String className;
  final String title;
  final String url;

  bool get isAvailable => url.isNotEmpty && url != '#';
}

/// Decodes the base64 + XOR encoded Books registry response.
String decodeBooksBody(String body, String key) {
  final encrypted = base64.decode(body.trim());
  final keyBytes = utf8.encode(key);
  final decoded = <int>[];
  for (var i = 0; i < encrypted.length; i++) {
    decoded.add(encrypted[i] ^ keyBytes[i % keyBytes.length]);
  }
  return utf8.decode(decoded);
}

/// Shared browsing UI for the Books and Guide Books pages.
///
/// Both registries return rows of `[class, subject, url]`; the Books endpoint
/// additionally base64/XOR encodes the payload.
class BookLibraryView extends StatefulWidget {
  const BookLibraryView({
    super.key,
    required this.title,
    required this.apiUrl,
    required this.category,
    this.encrypted = false,
    this.encryptionKey = '',
    this.storageKey,
    this.showDrawer = false,
  });

  final String title;
  final String apiUrl;
  final String category;
  final bool encrypted;
  final String encryptionKey;

  /// SharedPreferences key used to remember the selected class.
  final String? storageKey;
  final bool showDrawer;

  @override
  State<BookLibraryView> createState() => _BookLibraryViewState();
}

class _BookLibraryViewState extends State<BookLibraryView> {
  static const _indigo = Color(0xFF4F46E5);
  static const _ink = Color(0xFF0F172A);
  static const _muted = Color(0xFF64748B);
  static const _border = Color(0xFFE2E8F0);
  static const _canvas = Color(0xFFF5F7FB);

  Map<String, List<BookEntry>> _grouped = {};
  String? _selectedClass;
  String _query = '';
  bool _availableOnly = false;
  bool _sortAscending = false;
  bool _isLoading = true;
  String? _errorMessage;
  bool _searchOpen = false;
  final _searchFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final response = await http.get(
        Uri.parse(widget.apiUrl),
        headers: {'Authorization': 'Bearer ${AppConfig.apiKey}'},
      );
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }

      final body = widget.encrypted
          ? decodeBooksBody(response.body, widget.encryptionKey)
          : response.body;
      final decoded = jsonDecode(body);
      if (decoded is! List) {
        throw const FormatException('Unexpected registry response');
      }

      final grouped = <String, List<BookEntry>>{};
      for (final row in decoded) {
        if (row is! List || row.length < 2) continue;
        final className = (row[0] ?? '').toString().trim();
        final subject = (row[1] ?? '').toString().trim();
        if (className.isEmpty ||
            className.toUpperCase() == 'CLASS' ||
            subject.isEmpty ||
            subject.toUpperCase() == 'SUBJECT') {
          continue; // header row / incomplete rows
        }
        final url = row.length > 2 ? (row[2] ?? '').toString().trim() : '';
        grouped.putIfAbsent(className, () => []).add(
              BookEntry(
                className: className,
                title: subject,
                url: url,
              ),
            );
      }

      String? savedClass;
      if (widget.storageKey != null) {
        final prefs = await SharedPreferences.getInstance();
        savedClass = prefs.getString(widget.storageKey!);
      }
      if (!mounted) return;

      setState(() {
        _grouped = grouped;
        _selectedClass = savedClass != null && grouped.containsKey(savedClass)
            ? savedClass
            : (grouped.isNotEmpty ? grouped.keys.first : null);
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage =
            'Unable to load ${widget.title.toLowerCase()}. Check your connection and try again.';
      });
    }
  }

  Future<void> _selectClass(String? className) async {
    setState(() => _selectedClass = className);
    if (widget.storageKey == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (className == null) {
      await prefs.remove(widget.storageKey!);
    } else {
      await prefs.setString(widget.storageKey!, className);
    }
  }

  List<BookEntry> get _visibleItems {
    final query = _query.trim().toLowerCase();
    final items = <BookEntry>[];
    for (final entry in _grouped.entries) {
      if (_selectedClass != null && entry.key != _selectedClass) continue;
      for (final item in entry.value) {
        if (_availableOnly && !item.isAvailable) continue;
        if (query.isNotEmpty &&
            !entry.key.toLowerCase().contains(query) &&
            !item.title.toLowerCase().contains(query)) {
          continue;
        }
        items.add(item);
      }
    }
    if (_sortAscending) {
      items.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    return items;
  }

  void _clearFilters() {
    setState(() {
      _query = '';
      _availableOnly = false;
      _selectedClass = _grouped.isNotEmpty ? _grouped.keys.first : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _canvas,
      drawer: widget.showDrawer ? const AppDrawer() : null,
      appBar: CustomAppBar(
        title: widget.title,
        centerTitle: !_searchOpen,
        showNotification: false,
        leading: _buildBackButton(),
        titleWidget: _searchOpen ? _buildAppBarSearch() : null,
        actions: _buildAppBarActions(),
      ),
      body: _isLoading
          ? LoadingWidget(loadingText: 'Loading ${widget.title}...')
          : _errorMessage != null
              ? ErrorStateWidget(
                  errorMessage: _errorMessage,
                  onRetry: _fetch,
                )
              : _grouped.isEmpty
                  ? _buildNoDataState()
                  : Column(
                      children: [
                        _buildClassChips(),
                        Expanded(child: _buildList()),
                      ],
                    ),
    );
  }

  Widget _buildNoDataState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _indigo.withAlpha(22),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.menu_book_rounded,
                  size: 38, color: _indigo),
            ),
            const SizedBox(height: 14),
            const Text('Nothing published yet',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800, color: _ink)),
            const SizedBox(height: 6),
            const Text(
              'The registry has no entries right now. Try again shortly.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: _muted, height: 1.4),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _fetch,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Refresh'),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _buildBackButton() {
    if (!Navigator.of(context).canPop()) return null;
    return IconButton(
      icon: const Icon(Icons.arrow_back_rounded),
      tooltip: 'Back',
      onPressed: () {
        final navigator = Navigator.of(context);
        if (navigator.canPop()) navigator.pop();
      },
    );
  }

  List<Widget> _buildAppBarActions() {
    final refresh = IconButton(
      icon: const Icon(Icons.refresh_rounded),
      tooltip: 'Refresh',
      onPressed: _fetch,
    );
    if (_searchOpen) return [refresh];

    return [
      IconButton(
        icon: const Icon(Icons.search_rounded),
        tooltip: 'Search',
        onPressed: () => setState(() => _searchOpen = true),
      ),
      _filterIconButton(
        icon: Icons.sort_by_alpha_rounded,
        tooltip: _sortAscending ? 'Sorted A–Z' : 'Sort A–Z',
        active: _sortAscending,
        onTap: () => setState(() => _sortAscending = !_sortAscending),
      ),
      _filterIconButton(
        icon: Icons.cloud_download_outlined,
        tooltip: _availableOnly ? 'Show all' : 'Available only',
        active: _availableOnly,
        onTap: () => setState(() => _availableOnly = !_availableOnly),
      ),
      refresh,
    ];
  }

  Widget _filterIconButton({
    required IconData icon,
    required String tooltip,
    required bool active,
    required VoidCallback onTap,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: active ? _indigo.withAlpha(45) : Colors.transparent,
        shape: BoxShape.circle,
      ),
      child: IconButton(
        icon: Icon(icon, size: 20),
        color: active ? _indigo : null,
        tooltip: tooltip,
        onPressed: onTap,
      ),
    );
  }

  Widget _buildAppBarSearch() {
    void closeSearch() {
      FocusScope.of(context).unfocus();
      setState(() {
        _query = '';
        _searchOpen = false;
      });
    }

    return SizedBox(
      height: 40,
      child: TextField(
        autofocus: true,
        focusNode: _searchFocusNode,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search ${widget.title.toLowerCase()}…',
          hintStyle: const TextStyle(fontSize: 12.5, color: _muted),
          prefixIcon: const Icon(Icons.search_rounded,
              size: 18, color: _indigo),
          suffixIcon: IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            tooltip: 'Close search',
            onPressed: closeSearch,
          ),
          filled: true,
          fillColor: const Color(0xFFF1F5F9),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Widget _buildClassChips() {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        scrollDirection: Axis.horizontal,
        itemCount: _grouped.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, index) {
          final value = index == 0 ? null : _grouped.keys.elementAt(index - 1);
          final selected = _selectedClass == value;
          return ChoiceChip(
            label: Text(value ?? 'All classes',
                style: TextStyle(
                    fontSize: 11.5,
                    color: selected ? Colors.white : _muted)),
            selected: selected,
            backgroundColor: Colors.white,
            selectedColor: _indigo,
            side: BorderSide(color: _border),
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            onSelected: (_) => _selectClass(value),
          );
        },
      ),
    );
  }

  Widget _buildList() {
    final items = _visibleItems;
    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off_rounded, size: 38, color: _muted),
            const SizedBox(height: 10),
            const Text('No matching entries',
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w700, color: _ink)),
            const SizedBox(height: 4),
            const Text('Try another search or clear the filters.',
                style: TextStyle(fontSize: 11.5, color: _muted)),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: _clearFilters,
              icon: const Icon(Icons.restart_alt_rounded, size: 16),
              label: const Text('Clear filters'),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: _indigo,
      onRefresh: _fetch,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: QuestionPaperCard(
              key: ValueKey('${widget.category}_${item.className}_${item.title}'),
              title: item.title,
              subtitle: item.className,
              year: '',
              examYear: '',
              downloadUrl: item.url,
              category: widget.category,
              index: index,
            ),
          );
        },
      ),
    );
  }
}
