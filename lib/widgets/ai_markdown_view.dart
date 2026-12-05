import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/math_rich_text.dart';

/// Renders the Markdown that AI models actually emit with real Flutter widgets
/// instead of dumping the raw syntax into a text bubble.
///
/// Supported blocks: ATX headings, paragraphs, bullet/numbered lists, block
/// quotes, fenced code blocks, horizontal rules and GitHub-style pipe tables.
/// Inline `**bold**`, `*italic*`, `~~strike~~`, `` `code` `` and links are
/// styled as well, and every text run still goes through [mathInlineSpans] so
/// LaTeX-lite maths keeps rendering inside table cells and list items too.
class AiMarkdownView extends StatelessWidget {
  const AiMarkdownView({
    super.key,
    required this.text,
    this.isError = false,
  });

  final String text;
  final bool isError;

  static const Color accent = Color(0xFF4F46E5);
  static const Color ink = Color(0xFF0F172A);
  static const Color line = Color(0xFFE2E8F0);
  static const double bodySize = 15;

  @override
  Widget build(BuildContext context) {
    final blocks = _parseMarkdown(text);
    if (blocks.isEmpty) return const SizedBox.shrink();

    final baseStyle = TextStyle(
      color: isError ? Colors.red.shade900 : ink,
      fontSize: bodySize,
      height: 1.5,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final block in blocks) _buildBlock(block, baseStyle),
      ],
    );
  }

  Widget _buildBlock(_MdBlock block, TextStyle baseStyle) {
    return switch (block) {
      _HeadingBlock(:final level, :final text) =>
        _buildHeading(level, text, baseStyle),
      _ParagraphBlock(:final text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: SelectableText.rich(
            TextSpan(children: inlineSpans(text, baseStyle)),
          ),
        ),
      _ListBlock(:final items) => _MarkdownList(
          items: items,
          baseStyle: baseStyle,
          isError: isError,
        ),
      _QuoteBlock(:final text) => _QuoteCard(
          text: text,
          baseStyle: baseStyle,
        ),
      _RuleBlock() => const _HorizontalRule(),
      _TableBlock(:final headers, :final rows, :final alignments) =>
        _MarkdownTable(
          headers: headers,
          rows: rows,
          alignments: alignments,
          isError: isError,
        ),
      _CodeBlockBlock(:final code, :final language) =>
        _CodeBlockCard(code: code, language: language),
    };
  }

  Widget _buildHeading(int level, String text, TextStyle baseStyle) {
    final fontSize = level == 1
        ? 19.0
        : level == 2
            ? 17.5
            : level == 3
                ? 16.0
                : 14.5;
    final style = baseStyle.copyWith(
      fontSize: fontSize,
      height: 1.35,
      fontWeight: FontWeight.w800,
      color: isError ? Colors.red.shade900 : ink,
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(0, level <= 2 ? 14 : 10, 0, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (level <= 2)
            Container(
              width: 3,
              height: fontSize + 4,
              margin: const EdgeInsets.only(right: 9, top: 2),
              decoration: BoxDecoration(
                color: AiMarkdownView.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          Expanded(
            child: SelectableText.rich(
              TextSpan(children: inlineSpans(text, style)),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Block parser
// ─────────────────────────────────────────────────────────────────────────────

sealed class _MdBlock {
  const _MdBlock();
}

class _HeadingBlock extends _MdBlock {
  const _HeadingBlock(this.level, this.text);
  final int level;
  final String text;
}

class _ParagraphBlock extends _MdBlock {
  const _ParagraphBlock(this.text);
  final String text;
}

class _ListItem {
  _ListItem(this.indent, this.marker, this.text);
  final int indent;
  final String marker;
  String text;

  bool get ordered => RegExp(r'^\d').hasMatch(marker);
}

class _ListBlock extends _MdBlock {
  const _ListBlock(this.items);
  final List<_ListItem> items;
}

class _QuoteBlock extends _MdBlock {
  const _QuoteBlock(this.text);
  final String text;
}

class _RuleBlock extends _MdBlock {
  const _RuleBlock();
}

class _TableBlock extends _MdBlock {
  const _TableBlock(this.headers, this.rows, this.alignments);
  final List<String> headers;
  final List<List<String>> rows;
  final List<TextAlign?> alignments;
}

class _CodeBlockBlock extends _MdBlock {
  const _CodeBlockBlock(this.code, this.language);
  final String code;
  final String language;
}

final RegExp _headingPattern = RegExp(r'^(#{1,6})\s+(.*)$');
final RegExp _listPattern = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$');
final RegExp _dividerCellPattern = RegExp(r'^:?-{2,}:?$');
final RegExp _rulePattern = RegExp(
  r'^\s*(?:-\s*){3,}$|^\s*(?:\*\s*){3,}$|^\s*(?:_\s*){3,}$',
);

/// Split raw model output into renderable blocks.
///
/// Kept deliberately small and tolerant: models occasionally use two dashes
/// in a table divider, forget the leading `|`, or mix CRLF line endings.
List<_MdBlock> _parseMarkdown(String raw) {
  final lines = raw.replaceAll('\r\n', '\n').split('\n');
  final blocks = <_MdBlock>[];
  final paragraph = <String>[];
  var i = 0;

  void flushParagraph() {
    if (paragraph.isEmpty) return;
    final text = paragraph.join('\n').trim();
    paragraph.clear();
    if (text.isNotEmpty) blocks.add(_ParagraphBlock(text));
  }

  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();

    if (trimmed.isEmpty) {
      flushParagraph();
      i++;
      continue;
    }

    // Fenced code — check before lists/headings so a line inside the fence is
    // never reinterpreted as Markdown syntax.
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      flushParagraph();
      final fence = trimmed.substring(0, 3);
      final language = trimmed.substring(3).trim();
      final code = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith(fence)) {
        code.add(lines[i]);
        i++;
      }
      if (i < lines.length) i++; // consume the closing fence
      blocks.add(_CodeBlockBlock(code.join('\n'), language));
      continue;
    }

    // Horizontal rule. Must run before list detection: `---` is also a list
    // marker if you only look at the first character.
    if (_rulePattern.hasMatch(trimmed)) {
      flushParagraph();
      blocks.add(const _RuleBlock());
      i++;
      continue;
    }

    // GFM pipe table: a header row immediately followed by a delimiter row.
    if (trimmed.contains('|') &&
        i + 1 < lines.length &&
        _isTableDivider(lines[i + 1])) {
      flushParagraph();
      final headers = splitTableRow(trimmed);
      final alignments = tableAlignments(lines[i + 1]);
      i += 2;
      final rows = <List<String>>[];
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          lines[i].contains('|') &&
          !_rulePattern.hasMatch(lines[i].trim())) {
        rows.add(splitTableRow(lines[i]));
        i++;
      }
      blocks.add(_TableBlock(headers, rows, alignments));
      continue;
    }

    final heading = _headingPattern.firstMatch(trimmed);
    if (heading != null) {
      flushParagraph();
      blocks.add(_HeadingBlock(
        heading.group(1)!.length,
        heading.group(2)!.trim(),
      ));
      i++;
      continue;
    }

    if (trimmed.startsWith('>')) {
      flushParagraph();
      final quote = <String>[];
      while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
        final quoted = lines[i].trimLeft();
        final offset = quoted.length > 1 && quoted[1] == ' ' ? 2 : 1;
        quote.add(quoted.substring(offset));
        i++;
      }
      blocks.add(_QuoteBlock(quote.join('\n')));
      continue;
    }

    final listStart = _listPattern.firstMatch(line);
    if (listStart != null) {
      flushParagraph();
      final items = <_ListItem>[];
      while (i < lines.length) {
        final match = _listPattern.firstMatch(lines[i]);
        if (match != null) {
          items.add(_ListItem(
            match.group(1)!.length,
            match.group(2)!,
            match.group(3)!.trim(),
          ));
          i++;
        } else if (items.isNotEmpty &&
            lines[i].trim().isNotEmpty &&
            lines[i].startsWith(RegExp(r'^\s{2,}'))) {
          // Wrapped continuation of the previous item.
          items.last.text = '${items.last.text}\n${lines[i].trim()}';
          i++;
        } else {
          break;
        }
      }
      blocks.add(_ListBlock(items));
      continue;
    }

    paragraph.add(line);
    i++;
  }

  flushParagraph();
  return blocks;
}

bool _isTableDivider(String line) {
  final cells = splitTableRow(line);
  if (cells.isEmpty) return false;
  return cells.every((cell) => _dividerCellPattern.hasMatch(cell.trim()));
}

List<TextAlign?> tableAlignments(String dividerLine) =>
    splitTableRow(dividerLine).map((cell) {
      final value = cell.trim();
      if (value.startsWith(':') && value.endsWith(':')) return TextAlign.center;
      if (value.endsWith(':')) return TextAlign.right;
      return TextAlign.left;
    }).toList();

/// Split a pipe row, keeping escaped `\|` inside a cell.
List<String> splitTableRow(String line) {
  var value = line.trim();
  if (value.startsWith('|')) value = value.substring(1);
  if (value.endsWith('|') && !value.endsWith(r'\|')) {
    value = value.substring(0, value.length - 1);
  }

  final cells = <String>[];
  final buffer = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    final char = value[i];
    if (char == r'\' && i + 1 < value.length && value[i + 1] == '|') {
      buffer.write('|');
      i++;
    } else if (char == '|') {
      cells.add(buffer.toString().trim());
      buffer.clear();
    } else {
      buffer.write(char);
    }
  }
  cells.add(buffer.toString().trim());
  return cells;
}

// ─────────────────────────────────────────────────────────────────────────────
// Inline spans
// ─────────────────────────────────────────────────────────────────────────────

/// Models frequently emit `\mathbb(R)` or even `mathbb(R)` (no backslash).
/// Both mean a plain upright set symbol, so strip the command and keep the
/// argument instead of showing raw LaTeX inside a table cell.
final RegExp _fontCommandPattern = RegExp(
  r'\\?(?:mathbb|mathbf|mathcal|mathfrak|mathsf|mathit)\s*[\(\{]([^\)}]*)[\)\}]',
);

final RegExp _inlineTokenPattern = RegExp(
  r'(`[^`\n]+`|~~[^~\n]+~~|\*\*\*[^*\n]+\*\*\*|\*\*[^*\n]+\*\*|\*[^*\n]+\*|\[[^\]\n]+\]\([^)\n]+\))',
);

String polishLatex(String raw) =>
    raw.replaceAllMapped(_fontCommandPattern, (match) => match.group(1) ?? '');

List<InlineSpan> inlineSpans(String raw, TextStyle style) {
  final text = polishLatex(raw);
  final spans = <InlineSpan>[];
  var cursor = 0;

  void appendPlain(String chunk) {
    if (chunk.isEmpty) return;
    spans.addAll(mathInlineSpans(chunk, style: style));
  }

  for (final match in _inlineTokenPattern.allMatches(text)) {
    appendPlain(text.substring(cursor, match.start));
    final token = match.group(0)!;

    if (token.startsWith('`') && token.length > 2) {
      spans.add(TextSpan(
        text: ' ${token.substring(1, token.length - 1)} ',
        style: style.copyWith(
          fontFamily: 'monospace',
          fontSize: (style.fontSize ?? AiMarkdownView.bodySize) - 1,
          backgroundColor: const Color(0xFFE2E8F0),
          color: const Color(0xFF1E293B),
        ),
      ));
    } else if (token.startsWith('~~') && token.length > 4) {
      spans.addAll(mathInlineSpans(
        token.substring(2, token.length - 2),
        style: style.copyWith(decoration: TextDecoration.lineThrough),
      ));
    } else if (token.startsWith('***') && token.length > 6) {
      spans.addAll(mathInlineSpans(
        token.substring(3, token.length - 3),
        style: style.copyWith(
          fontWeight: FontWeight.w800,
          fontStyle: FontStyle.italic,
          color: AiMarkdownView.accent,
        ),
      ));
    } else if (token.startsWith('**') && token.length > 4) {
      spans.addAll(mathInlineSpans(
        token.substring(2, token.length - 2),
        style: style.copyWith(fontWeight: FontWeight.w700),
      ));
    } else if (token.startsWith('*') && token.length > 2) {
      spans.addAll(mathInlineSpans(
        token.substring(1, token.length - 1),
        style: style.copyWith(fontStyle: FontStyle.italic),
      ));
    } else if (token.startsWith('[')) {
      final split = token.indexOf('](');
      if (split > 0) {
        spans.add(TextSpan(
          text: token.substring(1, split),
          style: style.copyWith(
            color: AiMarkdownView.accent,
            decoration: TextDecoration.underline,
          ),
        ));
      } else {
        spans.addAll(mathInlineSpans(token, style: style));
      }
    }
    cursor = match.end;
  }

  appendPlain(text.substring(cursor));
  return spans;
}

// ─────────────────────────────────────────────────────────────────────────────
// Block widgets
// ─────────────────────────────────────────────────────────────────────────────

class _MarkdownList extends StatelessWidget {
  const _MarkdownList({
    required this.items,
    required this.baseStyle,
    required this.isError,
  });

  final List<_ListItem> items;
  final TextStyle baseStyle;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in items)
            Padding(
              padding: EdgeInsets.only(
                left: (item.indent ~/ 2) * 14.0,
                top: 2,
                bottom: 2,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: item.ordered ? 24 : 18,
                    child: item.ordered
                        ? Text(
                            item.marker,
                            style: baseStyle.copyWith(
                              fontWeight: FontWeight.w800,
                              color: isError
                                  ? Colors.red.shade900
                                  : AiMarkdownView.accent,
                            ),
                          )
                        : Padding(
                            padding: const EdgeInsets.only(top: 7),
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: isError
                                    ? Colors.red.shade700
                                    : AiMarkdownView.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                  ),
                  Expanded(
                    child: SelectableText.rich(
                      TextSpan(children: inlineSpans(item.text, baseStyle)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard({required this.text, required this.baseStyle});

  final String text;
  final TextStyle baseStyle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: AiMarkdownView.accent.withOpacity(0.06),
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(10),
          bottomRight: Radius.circular(10),
        ),
        border: const Border(
          left: BorderSide(color: AiMarkdownView.accent, width: 3),
        ),
      ),
      child: SelectableText.rich(
        TextSpan(
          children: inlineSpans(
            text,
            baseStyle.copyWith(
              fontStyle: FontStyle.italic,
              color: const Color(0xFF475569),
            ),
          ),
        ),
      ),
    );
  }
}

class _HorizontalRule extends StatelessWidget {
  const _HorizontalRule();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Container(
        height: 1,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color(0x00000000),
              AiMarkdownView.line,
              Color(0x00000000),
            ],
          ),
        ),
      ),
    );
  }
}

class _MarkdownTable extends StatelessWidget {
  const _MarkdownTable({
    required this.headers,
    required this.rows,
    required this.alignments,
    required this.isError,
  });

  final List<String> headers;
  final List<List<String>> rows;
  final List<TextAlign?> alignments;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final columnCount = headers.isEmpty
        ? (rows.isEmpty ? 0 : rows.first.length)
        : headers.length;
    if (columnCount == 0) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final available =
            constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0;
        const minColumnWidth = 112.0;
        final columnWidth = (available / columnCount) > minColumnWidth
            ? available / columnCount
            : minColumnWidth;
        final tableWidth = columnWidth * columnCount;

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: available,
                  maxWidth: tableWidth > available ? tableWidth : available,
                ),
                child: Table(
                  columnWidths: {
                    for (var i = 0; i < columnCount; i++)
                      i: FixedColumnWidth(columnWidth),
                  },
                  defaultVerticalAlignment: TableCellVerticalAlignment.top,
                  border: TableBorder.all(
                    color: AiMarkdownView.line,
                    width: 1,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: Color(0xFFEEF2FF)),
                      children: [
                        for (var i = 0; i < columnCount; i++)
                          _cell(
                            i < headers.length ? headers[i] : '',
                            header: true,
                            align: i < alignments.length ? alignments[i] : null,
                          ),
                      ],
                    ),
                    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++)
                      TableRow(
                        decoration: BoxDecoration(
                          color: rowIndex.isEven
                              ? Colors.white
                              : const Color(0xFFF8FAFC),
                        ),
                        children: [
                          for (var i = 0; i < columnCount; i++)
                            _cell(
                              i < rows[rowIndex].length
                                  ? rows[rowIndex][i]
                                  : '',
                              align:
                                  i < alignments.length ? alignments[i] : null,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _cell(String content, {bool header = false, TextAlign? align}) {
    final style = TextStyle(
      color: header
          ? const Color(0xFF312E81)
          : (isError ? Colors.red.shade900 : AiMarkdownView.ink),
      fontSize: header ? 13 : 13.5,
      height: 1.4,
      fontWeight: header ? FontWeight.w800 : FontWeight.w500,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: SelectableText.rich(
        TextSpan(children: inlineSpans(content, style)),
        textAlign: align ?? TextAlign.left,
      ),
    );
  }
}

class _CodeBlockCard extends StatelessWidget {
  const _CodeBlockCard({required this.code, required this.language});

  final String code;
  final String language;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            decoration: const BoxDecoration(
              color: Color(0xFF1E293B),
              borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
            ),
            child: Row(
              children: [
                Text(
                  language.isEmpty ? 'code' : language,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF94A3B8),
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('Code copied'),
                          duration: Duration(seconds: 1),
                        ),
                      );
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.content_copy_rounded,
                          size: 13,
                          color: Color(0xFFCBD5E1),
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Copy',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.45,
                color: Color(0xFFE2E8F0),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
