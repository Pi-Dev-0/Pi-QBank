import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../widgets/custom_app_bar.dart';
import '../widgets/error_state_widget.dart';
import '../widgets/loading_widget.dart';

const _indigo = Color(0xFF4F46E5);
const _violet = Color(0xFF7C3AED);
const _ink = Color(0xFF0F172A);
const _muted = Color(0xFF64748B);
const _border = Color(0xFFE2E8F0);
const _canvas = Color(0xFFF5F7FB);

const _classColors = <Color>[
  Color(0xFF4F46E5),
  Color(0xFF0EA5E9),
  Color(0xFF059669),
  Color(0xFFF59E0B),
  Color(0xFFEC4899),
  Color(0xFF7C3AED),
];

/// A subject suggestion returned by the Apps Script registry.
class SuggestionItem {
  const SuggestionItem({
    required this.className,
    required this.subject,
    required this.suggestion,
  });

  final String className;
  final String subject;
  final String suggestion;

  factory SuggestionItem.fromJson(Map<String, dynamic> json) => SuggestionItem(
        className: (json['class'] ?? '').toString(),
        subject: (json['subject'] ?? '').toString(),
        suggestion: (json['suggestion'] ?? '').toString(),
      );
}

/// One titled block inside a subject's suggestion text.
class SuggestionSection {
  const SuggestionSection({required this.title, required this.content});

  final String title;
  final String content;
}

/// Parses the registry's `\(Title)` / `\\` separated suggestion format.
///
/// Backslashes are structural markers in the source data: `\(Title)` starts a
/// section, `\\` separates entries and `\n` is an escaped newline. They are
/// decoded here so no stray `\` characters ever reach the UI.
///
/// Kept public so it can be unit tested independently of the network layer.
List<SuggestionSection> parseSuggestionSections(String raw) {
  final fallbackTitle = DateTime.now().year.toString();

  String cleanBody(String text) {
    return text
        .split(RegExp(r'\\{2,}|\n+'))
        .map((line) =>
            line.trim().replaceAll(RegExp(r'^\\+|\\+$'), '').trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  final normalized = raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(r'\n', '\n');
  final titlePattern = RegExp(r'\\\((.*?)\)');
  final matches = titlePattern.allMatches(normalized).toList();

  if (matches.isEmpty) {
    final body = cleanBody(normalized);
    return body.isEmpty
        ? const <SuggestionSection>[]
        : [SuggestionSection(title: fallbackTitle, content: body)];
  }

  final sections = <SuggestionSection>[];

  // Anything before the first header keeps the year as its title.
  final leading = cleanBody(normalized.substring(0, matches.first.start));
  if (leading.isNotEmpty) {
    sections.add(SuggestionSection(title: fallbackTitle, content: leading));
  }

  for (var i = 0; i < matches.length; i++) {
    final title = matches[i].group(1)?.trim();
    final start = matches[i].end;
    final end =
        i + 1 < matches.length ? matches[i + 1].start : normalized.length;
    final body = cleanBody(normalized.substring(start, end));
    if (body.isNotEmpty) {
      sections.add(
        SuggestionSection(
          title: title?.isNotEmpty == true ? title! : fallbackTitle,
          content: body,
        ),
      );
    }
  }
  return sections;
}

class SuggestionsPage extends StatefulWidget {
  const SuggestionsPage({super.key});

  @override
  State<SuggestionsPage> createState() => _SuggestionsPageState();
}

class _SuggestionsPageState extends State<SuggestionsPage> {
  Map<String, List<SuggestionItem>> _grouped = {};
  final Set<String> _expandedClasses = {};
  String _query = '';
  String? _classFilter;
  DateTime? _lastUpdated;

  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _fetchSuggestions();
  }

  Future<void> _fetchSuggestions() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final response = await http.get(Uri.parse(AppConfig.suggestionApi));
      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }

      final decoded = json.decode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['status'] != 'success') {
        throw Exception('Unexpected response from the server');
      }
      final rawList = decoded['data'];
      if (rawList is! List) throw const FormatException('Missing data list');

      final grouped = <String, List<SuggestionItem>>{};
      for (final raw in rawList) {
        if (raw is! Map<String, dynamic>) continue;
        final item = SuggestionItem.fromJson(raw);
        if (item.className.isEmpty &&
            item.subject.isEmpty &&
            item.suggestion.isEmpty) {
          continue;
        }
        grouped.putIfAbsent(item.className, () => []).add(item);
      }

      if (!mounted) return;
      setState(() {
        _grouped = grouped;
        _lastUpdated = DateTime.now();
        _isLoading = false;
        _errorMessage = null;
        _expandedClasses.clear();
        _expandedClasses.addAll(grouped.keys.take(2));
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage =
            'Unable to load suggestions. Please check your internet connection.';
      });
    }
  }

  int get _subjectCount =>
      _grouped.values.fold<int>(0, (sum, items) => sum + items.length);

  List<MapEntry<String, List<SuggestionItem>>> get _visibleGroups {
    final query = _query.trim().toLowerCase();
    final entries = <MapEntry<String, List<SuggestionItem>>>[];

    for (final entry in _grouped.entries) {
      if (_classFilter != null && entry.key != _classFilter) continue;
      final matches = query.isEmpty
          ? entry.value
          : entry.value
              .where((item) =>
                  entry.key.toLowerCase().contains(query) ||
                  item.subject.toLowerCase().contains(query) ||
                  item.suggestion.toLowerCase().contains(query))
              .toList();
      if (matches.isNotEmpty) {
        entries.add(MapEntry(entry.key, matches));
      }
    }
    return entries;
  }

  Color _colorForClass(String className) {
    var hash = 0;
    for (final code in className.codeUnits) {
      hash = (hash * 31 + code) & 0xffffffff;
    }
    return _classColors[hash.abs() % _classColors.length];
  }

  void _snack(String message, {IconData icon = Icons.check_circle_rounded, Color? color}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(message,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5)),
              ),
            ],
          ),
          backgroundColor: color ?? _ink,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          margin: const EdgeInsets.all(16),
        ),
      );
  }

  void _toggleClass(String className) {
    setState(() {
      if (_expandedClasses.contains(className)) {
        _expandedClasses.remove(className);
      } else {
        _expandedClasses.add(className);
      }
    });
  }

  void _toggleAll({required bool expand}) {
    setState(() {
      if (expand) {
        _expandedClasses.addAll(_visibleGroups.map((entry) => entry.key));
      } else {
        _expandedClasses.clear();
      }
    });
  }

  void _showSuggestionSheet(SuggestionItem item) {
    final sections = parseSuggestionSections(item.suggestion);
    final keys = List<GlobalKey>.generate(sections.length, (_) => GlobalKey());
    final accent = _colorForClass(item.className);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.82,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 12),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: accent.withAlpha(24),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(Icons.menu_book_rounded,
                          color: accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.subject,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: _ink),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${item.className} · ${sections.length} section'
                            '${sections.length == 1 ? '' : 's'}',
                            style: const TextStyle(fontSize: 11, color: _muted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy all',
                      icon: const Icon(Icons.copy_rounded, size: 19),
                      color: _indigo,
                      onPressed: () {
                        final text = sections
                            .map((section) =>
                                '${section.title}\n${section.content}')
                            .join('\n\n');
                        Clipboard.setData(ClipboardData(text: text));
                        _snack('Suggestion copied to clipboard', icon: Icons.copy_rounded);
                      },
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close_rounded, size: 19),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              if (sections.length > 1)
                SizedBox(
                  height: 34,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: sections.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, index) {
                      return ActionChip(
                        label: Text(sections[index].title,
                            style: const TextStyle(fontSize: 11)),
                        backgroundColor: const Color(0xFFF1F5F9),
                        side: BorderSide.none,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        onPressed: () {
                          final context = keys[index].currentContext;
                          if (context != null) {
                            Scrollable.ensureVisible(
                              context,
                              alignment: 0.05,
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeOut,
                            );
                          }
                        },
                      );
                    },
                  ),
                ),
              const SizedBox(height: 8),
              Expanded(
                child: sections.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'No details were provided for this subject.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: _muted, fontSize: 12.5),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                        itemCount: sections.length,
                        itemBuilder: (_, index) {
                          final section = sections[index];
                          return Container(
                            key: keys[index],
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: _border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: accent.withAlpha(24),
                                    borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(14)),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: accent,
                                          borderRadius:
                                              BorderRadius.circular(7),
                                        ),
                                        child: Center(
                                          child: Text('${index + 1}',
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800)),
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      Expanded(
                                        child: Text(
                                          section.title,
                                          style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w800,
                                              color: accent),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: SelectableText(
                                    section.content,
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        height: 1.5,
                                        color: _ink),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _canvas,
      appBar: CustomAppBar(
        title: 'Suggestions',
        centerTitle: true,
        showNotification: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh suggestions',
            onPressed: _fetchSuggestions,
          ),
        ],
      ),
      body: _isLoading
          ? const LoadingWidget(loadingText: 'Loading Suggestions...')
          : _errorMessage != null
              ? ErrorStateWidget(
                  errorMessage: _errorMessage,
                  onRetry: _fetchSuggestions,
                )
              : _grouped.isEmpty
                  ? _buildEmptyState()
                  : Column(
                      children: [
                        _buildHero(),
                        _buildSearch(),
                        Expanded(child: _buildClassList()),
                      ],
                    ),
    );
  }

  Widget _buildEmptyState() {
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
              child: const Icon(Icons.tips_and_updates_outlined,
                  size: 38, color: _indigo),
            ),
            const SizedBox(height: 16),
            const Text('Nothing here yet',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800, color: _ink)),
            const SizedBox(height: 6),
            const Text(
              'No suggestions have been published. Try refreshing in a moment.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: _muted, height: 1.4),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _fetchSuggestions,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Refresh'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHero() {
    final updated = _lastUpdated == null
        ? 'Just now'
        : 'Updated ${DateTime.now().difference(_lastUpdated!).inMinutes < 1 ? 'just now' : '${DateTime.now().difference(_lastUpdated!).inMinutes} min ago'}';
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_indigo, _violet],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _violet.withAlpha(55),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -18,
            top: -26,
            child: Container(
              width: 90,
              height: 90,
              decoration: const BoxDecoration(
                  color: Colors.white24, shape: BoxShape.circle),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.tips_and_updates_rounded,
                        color: Colors.white, size: 18),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'STUDY GUIDE',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Suggestions for every class',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              const Text(
                'Open a class, then tap a subject to see its topic outline.',
                style: TextStyle(
                    color: Colors.white70, fontSize: 11.5, height: 1.35),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  _heroChip(Icons.school_outlined, '${_grouped.length} classes'),
                  _heroChip(Icons.book_outlined, '$_subjectCount subjects'),
                  _heroChip(Icons.schedule_outlined, updated),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(38),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withAlpha(50)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 12),
          const SizedBox(width: 5),
          Text(label,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  Widget _buildSearch() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: TextField(
        onChanged: (value) => setState(() => _query = value),
        decoration: InputDecoration(
          hintText: 'Search classes or subjects…',
          prefixIcon: const Icon(Icons.search_rounded, size: 19, color: _indigo),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _query = ''),
                ),
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _indigo, width: 1.5),
          ),
        ),
      ),
    );
  }

  Widget _buildClassList() {
    final groups = _visibleGroups;
    if (groups.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off_rounded, size: 38, color: _muted),
            const SizedBox(height: 10),
            const Text('No matching suggestions',
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w700, color: _ink)),
            const SizedBox(height: 4),
            const Text('Try a different search or class filter.',
                style: TextStyle(fontSize: 11.5, color: _muted)),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: () {
                setState(() {
                  _query = '';
                  _classFilter = null;
                });
              },
              icon: const Icon(Icons.restart_alt_rounded, size: 16),
              label: const Text('Clear filters'),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: _indigo,
      onRefresh: _fetchSuggestions,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        children: [
          Row(
            children: [
              const Text('Classes',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: _muted)),
              const Spacer(),
              TextButton(
                onPressed: () => _toggleAll(
                    expand: _expandedClasses.length < groups.length),
                child: Text(
                  _expandedClasses.length < groups.length
                      ? 'Expand all'
                      : 'Collapse all',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _grouped.length + 1,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, index) {
                final value = index == 0 ? null : _grouped.keys.elementAt(index - 1);
                final selected = _classFilter == value;
                return ChoiceChip(
                  label: Text(value ?? 'All classes',
                      style: TextStyle(
                          fontSize: 11,
                          color: selected ? Colors.white : _muted)),
                  selected: selected,
                  backgroundColor: Colors.white,
                  selectedColor: _indigo,
                  side: BorderSide(color: _border),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  onSelected: (_) => setState(() => _classFilter = value),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          for (final entry in groups)
            _ClassCard(
              className: entry.key,
              subjects: entry.value,
              color: _colorForClass(entry.key),
              expanded: _expandedClasses.contains(entry.key),
              onToggle: () => _toggleClass(entry.key),
              onSubjectTap: _showSuggestionSheet,
            ),
        ],
      ),
    );
  }
}

class _ClassCard extends StatelessWidget {
  const _ClassCard({
    required this.className,
    required this.subjects,
    required this.color,
    required this.expanded,
    required this.onToggle,
    required this.onSubjectTap,
  });

  final String className;
  final List<SuggestionItem> subjects;
  final Color color;
  final bool expanded;
  final VoidCallback onToggle;
  final void Function(SuggestionItem item) onSubjectTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: const Color(0x0A0F172A),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: color.withAlpha(24),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(Icons.school_outlined, color: color, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          className,
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: _ink),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${subjects.length} subject'
                          '${subjects.length == 1 ? '' : 's'} available',
                          style: const TextStyle(fontSize: 11, color: _muted),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.keyboard_arrow_down_rounded,
                        color: color, size: 22),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: !expanded
                ? const SizedBox(width: double.infinity, height: 0)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final subject in subjects)
                          InkWell(
                            onTap: () => onSubjectTap(subject),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 9),
                              decoration: BoxDecoration(
                                color: color.withAlpha(16),
                                borderRadius: BorderRadius.circular(10),
                                border:
                                    Border.all(color: color.withAlpha(70)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.book_outlined,
                                      size: 15, color: color),
                                  const SizedBox(width: 7),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                        maxWidth: 190),
                                    child: Text(
                                      subject.subject,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: _ink),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
