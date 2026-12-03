/// LaTeX-lite parsing for maths question text.
///
/// Question banks author their maths in LaTeX (`\frac{a}{b}`, `$x^2$`), so the
/// app has to understand that notation rather than print it. This file turns
/// LaTeX into a small set of segments; the PDF renderer, the measurer and the
/// HTML/Word/plain-text writers each render those segments their own way.
///
/// Everything is parsed **once, when the question is loaded**, so the preview
/// and every export format show the same thing.
library;

// ─────────────────────────────────────────────────────────────────────────────
// Segments
// ─────────────────────────────────────────────────────────────────────────────

/// One piece of a question's text.
sealed class MathSegment {
  const MathSegment();

  /// True when this piece sat inside `$...$`, so Latin letters are maths
  /// variables and should be set in italic.
  bool get isMath => false;
}

/// Ordinary text.
class MathText extends MathSegment {
  const MathText(this.text, {this.math = false});
  final String text;

  /// True when this piece sat inside `$...$`.
  final bool math;

  @override
  bool get isMath => math;

  @override
  String toString() => text;
}

/// A fraction the author asked to be typeset: `\frac{a}{b}`.
///
/// An explicit marker rather than a heuristic: `(x+2)/3` in a question bank is
/// far more often an inline division than a stacked fraction, and guessing
/// wrong silently rewrites the maths.
class MathFraction extends MathSegment {
  const MathFraction(this.numerator, this.denominator, {this.math = false});
  final String numerator;
  final String denominator;

  /// True when this piece sat inside `$...$`.
  final bool math;

  @override
  bool get isMath => math;

  @override
  String toString() => '($numerator)/($denominator)';
}

/// A super- or subscript: `x^{2}`, `a_{n}`.
class MathScript extends MathSegment {
  const MathScript(this.text, {required this.superscript, this.math = false});
  final String text;

  /// True for `^`, false for `_`.
  final bool superscript;

  /// True when this piece sat inside `$...$`.
  final bool math;

  @override
  bool get isMath => math;

  @override
  String toString() => superscript ? '^$text' : '_$text';
}

/// A square root whose radical covers the complete group, including nested
/// fractions: `\sqrt{\frac{3}{y}+4y}`.
class MathRadical extends MathSegment {
  const MathRadical(this.body, {this.math = false});
  final String body;
  final bool math;

  @override
  bool get isMath => math;

  @override
  String toString() => '√($body)';
}

// ─────────────────────────────────────────────────────────────────────────────
// Symbol table
// ─────────────────────────────────────────────────────────────────────────────

/// LaTeX commands that stand for a single character.
const Map<String, String> kLatexSymbols = {
  'times': '×', 'div': '÷', 'pm': '±', 'mp': '∓', 'cdot': '·', 'ast': '∗',
  'leq': '≤', 'le': '≤', 'geq': '≥', 'ge': '≥', 'neq': '≠', 'ne': '≠',
  'approx': '≈', 'equiv': '≡', 'propto': '∝', 'sim': '∼', 'simeq': '≃',
  'infty': '∞', 'partial': '∂', 'nabla': '∇', 'forall': '∀', 'exists': '∃',
  'in': '∈', 'notin': '∉', 'ni': '∋', 'subset': '⊂', 'subseteq': '⊆',
  'supset': '⊃', 'supseteq': '⊇', 'cup': '∪', 'cap': '∩', 'emptyset': '∅',
  'varnothing': '∅', 'circ': '∘', 'bullet': '•', 'oplus': '⊕',
  'otimes': '⊗', 'angle': '∠', 'perp': '⊥', 'parallel': '∥', 'degree': '°',
  'to': '→', 'rightarrow': '→', 'Rightarrow': '⇒', 'leftarrow': '←',
  'Leftarrow': '⇐', 'leftrightarrow': '↔', 'mapsto': '↦', 'ldots': '…',
  'dots': '…', 'cdots': '⋯', 'therefore': '∴', 'because': '∵',
  'sum': '∑', 'prod': '∏', 'int': '∫', 'alpha': 'α', 'beta': 'β',
  'gamma': 'γ', 'delta': 'δ', 'epsilon': 'ε', 'zeta': 'ζ', 'eta': 'η',
  'theta': 'θ', 'iota': 'ι', 'kappa': 'κ', 'lambda': 'λ', 'mu': 'μ',
  'nu': 'ν', 'xi': 'ξ', 'pi': 'π', 'rho': 'ρ', 'sigma': 'σ', 'tau': 'τ',
  'upsilon': 'υ', 'phi': 'φ', 'chi': 'χ', 'psi': 'ψ', 'omega': 'ω',
  'Delta': 'Δ', 'Sigma': 'Σ', 'Omega': 'Ω', 'Theta': 'Θ', 'Pi': 'Π',
  // Plain-TeX aliases that also show up in textbooks.
  'le ': '≤', 'ge ': '≥',
};

/// Commands that take one `{...}` group and mean "upright text".
const Set<String> kTextCommands = {
  'text',
  'mathrm',
  'textbf',
  'mbox',
  'operatorname'
};

/// Named math functions which should print as plain upright words instead of
/// leaking their LaTeX (`\sin`, `\log`, `\det`, ...).
const Set<String> kFunctionCommands = {
  'sin', 'cos', 'tan', 'cot', 'sec', 'csc',
  'arcsin', 'arccos', 'arctan', 'sinh', 'cosh', 'tanh',
  'log', 'ln', 'lim', 'det', 'exp', 'gcd', 'lcm', 'mod', 'max', 'min',
};

/// Commands that are pure spacing.
const Map<String, String> kSpacingCommands = {
  'quad': '   ',
  'qquad': '     ',
  ',': ' ',
  ';': '  ',
  ':': ' ',
  '!': '',
  'thinspace': ' ',
  'enspace': '  ',
};

// ─────────────────────────────────────────────────────────────────────────────
// Fractions with a ready-made glyph
// ─────────────────────────────────────────────────────────────────────────────

/// Fractions with a standard single-character glyph, keyed by `n/d`.
///
/// Used for bare `1/2` typed without LaTeX. `4/7` has no glyph and building it
/// from stacked digits looks worse, so it stays exactly as typed.
const Map<String, String> kVulgarFractions = {
  '1/2': '½',
  '1/3': '⅓',
  '2/3': '⅔',
  '1/4': '¼',
  '3/4': '¾',
  '1/5': '⅕',
  '2/5': '⅖',
  '3/5': '⅗',
  '4/5': '⅘',
  '1/6': '⅙',
  '5/6': '⅚',
  '1/8': '⅛',
  '3/8': '⅜',
  '5/8': '⅝',
  '7/8': '⅞',
};

// ─────────────────────────────────────────────────────────────────────────────
// Parser
// ─────────────────────────────────────────────────────────────────────────────

/// Parse [text] into plain text, fractions, scripts and symbols.
///
/// Tolerant by design: an unknown command or an unbalanced brace is emitted
/// literally rather than swallowing the rest of the question, because a
/// question that prints slightly wrong is recoverable and one that prints
/// nothing is not.
///
/// [allowBareSuperscript] is for the surfaces that typeset bare carets as
/// powers: the on-screen rich text and the HTML/Word writer. Question banks
/// often write `x^2` without the surrounding `$...$`. Plain-text flattening
/// keeps the historical behaviour, where a bare `^` is prose and is left
/// exactly as typed.
List<MathSegment> parseMath(
  String text, {
  bool allowBareSuperscript = false,
}) {
  if (text.isEmpty) return const [];

  // A JSON string such as `"\\frac{x}{y}"` is unfortunately accepted by
  // some decoders as form-feed + `rac` because `\f` is a valid JSON escape.
  // Recover the LaTeX command before scanning so imported spreadsheet rows do
  // not lose the leading backslash.
  text = repairJsonLatexEscapes(text);

  final out = <MathSegment>[];
  final buffer = StringBuffer();
  var math = false; // inside $...$

  void flush() {
    if (buffer.isEmpty) return;
    out.add(MathText(buffer.toString(), math: math));
    buffer.clear();
  }

  var i = 0;
  while (i < text.length) {
    final c = text[i];

    // ── escaped LaTeX commands ──────────────────────────────────────────
    if (c == r'\' && i + 1 < text.length) {
      final next = text[i + 1];

      if (next == r'\') {
        // Spreadsheet/API JSON sometimes leaves a command with two literal
        // backslashes (`\\frac`) after it has already been decoded.  Treat
        // the first slash as transport escaping when the second one starts a
        // command, otherwise `frac` is emitted as raw text and the HTML/PDF
        // preview shows `\\frac{...}{...}` instead of a stacked fraction.
        if (i + 2 < text.length && _isLetter(text[i + 2])) {
          i++;
          continue;
        }
        // `\\` is a line break in LaTeX, but in a question paper it is a path
        // separator or a set difference: `C:\\Users`, `A \\ B`. Kept as typed,
        // so the two backslashes print as two backslashes.
        buffer.write(r'\\');
        i += 2;
        continue;
      }

      // A command is a run of letters, or a single non-letter such as `\,`.
      var name = next;
      var cursor = i + 1;
      if (_isLetter(next)) {
        while (cursor < text.length && _isLetter(text[cursor])) {
          cursor++;
        }
        name = text.substring(i + 1, cursor);
      } else {
        cursor = i + 2;
      }

      switch (name) {
        case '(':
        case '[':
          // MathJax-style delimiters (`\(...\)` / `\[...\]`) are notation,
          // not visible question text.
          flush();
          math = true;
          i = cursor;
          continue;

        case ')':
        case ']':
          flush();
          math = false;
          i = cursor;
          continue;

        case 'frac':
          final numStart = _skipCommandSpaces(text, cursor);
          final num = _readGroup(text, numStart);
          if (num != null) {
            final den = _readGroup(text, _skipCommandSpaces(text, num.end));
            if (den != null) {
              flush();
              out.add(MathFraction(num.body, den.body, math: math));
              i = den.end;
              continue;
            }
          }
          buffer.write(text.substring(i, cursor));
          i = cursor;

        case 'sqrt':
          final arg = _readGroup(text, _skipCommandSpaces(text, cursor));
          if (arg != null) {
            flush();
            out.add(MathRadical(arg.body, math: math));
            i = arg.end;
          } else {
            buffer.write('√');
            i = cursor;
          }

        case 'begin':
          final env = _readGroup(text, cursor);
          if (env != null) {
            final endToken = '\\end{${env.body}}';
            final endIndex = text.indexOf(endToken, env.end);
            if (endIndex >= 0) {
              flush();
              out.add(MathText(
                _flattenMatrix(env.body, text.substring(env.end, endIndex)),
              ));
              i = endIndex + endToken.length;
              continue;
            }
          }
          buffer.write(text.substring(i, cursor));
          i = cursor;

        case 'left':
        case 'right':
          // Purely a delimiter-sizing hint; the delimiter itself is the next
          // character and is kept as ordinary text.
          i = cursor;

        case 'quad':
        case 'qquad':
        case ',':
        case ';':
        case ':':
        case '!':
          buffer.write(kSpacingCommands[name]);
          i = cursor;

        case ' ':
          // `\ ` is a space in LaTeX and a set difference in a paper:
          // `(P ∪ Q) \ (P ∩ Q)` loses its whole sign when it is read as
          // spacing, so it is written out as typed.
          buffer.write(r'\ ');
          i = cursor;

        default:
          if (kTextCommands.contains(name)) {
            final arg = _readGroup(text, cursor);
            if (arg != null) {
              flush();
              out.add(MathText(arg.body));
              i = arg.end;
            } else {
              buffer.write(text.substring(i, cursor));
              i = cursor;
            }
          } else if (kFunctionCommands.contains(name)) {
            flush();
            out.add(MathText(name));
            i = cursor;
          } else {
            final symbol = kLatexSymbols[name];
            if (symbol != null) {
              flush();
              out.add(MathText(symbol, math: true));
              i = cursor;
            } else {
              // Unknown command: keep it visible rather than losing it.
              buffer.write(text.substring(i, cursor));
              i = cursor;
            }
          }
      }
      continue;
    }

    // ── inline math delimiter ───────────────────────────────────────────
    if (c == r'$') {
      // Flush before switching, or the run inside the delimiters would be
      // tagged with the mode it left in rather than the one it was in.
      flush();
      math = !math;
      i++;
      continue;
    }

    // ── super/subscript ────────────────────────────────────────────────
    //
    // Inside `$...$` these are always scripts. Outside, `^` is only a script
    // when the rich-text caller opts in and it is attached to the next token
    // (`x^2`, `x^{n}`); a caret in prose or at the end of a line stays as
    // typed. `_` is deliberately never promoted outside maths: Bijoy encodes
    // Bengali letters with it, so treating it as a subscript there loses the
    // letter. `\frac` is not restricted this way either, because question banks
    // write it without delimiters.
    if ((c == '^' || c == '_') && i + 1 < text.length) {
      final next = text[i + 1];

      // `^\circ`, `^\pi`, ... : a single-symbol command used as a power.
      if (c == '^' && next == '\\' && i + 2 < text.length) {
        var cursor = i + 2;
        var name = text[cursor];
        if (_isLetter(name)) {
          while (cursor < text.length && _isLetter(text[cursor])) {
            cursor++;
          }
          name = text.substring(i + 2, cursor);
        } else {
          cursor++;
        }
        final symbol = kLatexSymbols[name];
        if (symbol != null) {
          flush();
          out.add(MathScript(symbol, superscript: true, math: true));
          i = cursor;
          continue;
        }
      }

      final barePower = allowBareSuperscript &&
          c == '^' &&
          next != ' ' &&
          next != '\t' &&
          next != '\r' &&
          next != '\n' &&
          next != '\\' &&
          next != '^' &&
          next != '_';
      final asScript = math || barePower;
      final arg = _readGroup(text, i + 1);
      final body = arg?.body ?? (i + 2 <= text.length ? next : '');
      if (arg != null) {
        if (asScript) {
          flush();
          out.add(MathScript(body, superscript: c == '^', math: math));
        } else {
          // Kept exactly as written, braces and all, so nothing disappears.
          buffer
            ..write(c)
            ..write('{$body}');
        }
        i = arg.end;
      } else if (i + 2 <= text.length) {
        if (asScript) {
          flush();
          out.add(MathScript(body, superscript: c == '^', math: math));
        } else {
          buffer
            ..write(c)
            ..write(body);
        }
        i += 2;
      } else {
        buffer.write(c);
        i++;
      }
      continue;
    }

    buffer.write(c);
    i++;
  }

  flush();
  return out;
}

/// Restores LaTeX commands that were decoded from a JSON string before the
/// renderer saw them. For example, JSON may turn `\frac` into form-feed +
/// `rac` because `\f` is itself a valid JSON escape.
String repairJsonLatexEscapes(String text) {
  return text
      .replaceAll('${String.fromCharCode(12)}rac', r'\frac')
      .replaceAll('${String.fromCharCode(9)}ext', r'\text')
      .replaceAll('${String.fromCharCode(10)}eq', r'\neq')
      .replaceAll('${String.fromCharCode(13)}ight', r'\right')
      .replaceAll('${String.fromCharCode(8)}eta', r'\beta');
}

bool _isLetter(String c) {
  final code = c.codeUnitAt(0);
  return (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);
}

/// Turns a simple LaTeX matrix environment into readable inline text.
///
/// Rich-text surfaces have no full TeX layout engine; showing `(2 k ; 3 6)`
/// is far more useful than printing `\begin{pmatrix}` verbatim.
String _flattenMatrix(String environment, String body) {
  final bracketed = environment.startsWith('b');
  final rows = body
      .split(RegExp(r'\\\\'))
      .map((row) => row.trim())
      .where((row) => row.isNotEmpty)
      .map((row) => row.split('&').map((cell) => cell.trim()).join('  '))
      .toList();
  final open = bracketed ? '[' : '(';
  final close = bracketed ? ']' : ')';
  return '$open ${rows.join(' ; ')} $close';
}

int _skipCommandSpaces(String text, int start) {
  var i = start;
  while (i < text.length && (text[i] == ' ' || text[i] == '\t')) {
    i++;
  }
  return i;
}

/// Read a `{...}` group at [start], honouring nesting.
///
/// Returns the inner text and the index just past the closing brace, or null
/// when there is no balanced group there.
({String body, int end})? _readGroup(String text, int start) {
  if (start >= text.length || text[start] != '{') return null;
  var depth = 0;
  final body = StringBuffer();
  for (var i = start; i < text.length; i++) {
    final c = text[i];
    if (c == '{') {
      depth++;
      if (depth == 1) continue;
    } else if (c == '}') {
      depth--;
      if (depth == 0) return (body: body.toString(), end: i + 1);
    }
    body.write(c);
  }
  return null;
}

// ─────────────────────────────────────────────────────────────────────────────
// Simple typed fractions
// ─────────────────────────────────────────────────────────────────────────────

/// A single digit over a single digit: `1/2`.
///
/// Guards keep it away from expressions that only look like a fraction:
/// `[^\d)\]]` before the numerator, so `12/3` and `(2-x)/3` are untouched, and
/// a word boundary, so `a1/2` and `x/2` are left alone.
final RegExp _simpleFraction = RegExp(r'(?<![\d)\]])\b(\d)\/(\d)\b');

/// Turn bare typed fractions into their glyph: `1/2` becomes `½`.
///
/// Only single digits on both sides are converted, and only where a glyph
/// exists, so algebraic fractions such as `(2-x)/3` and `4(x+1)/7` keep their
/// digits exactly as typed.
String normaliseTypedFractions(String text) =>
    text.replaceAllMapped(_simpleFraction, (m) {
      final glyph = kVulgarFractions['${m.group(1)}/${m.group(2)}'];
      return glyph ?? m.group(0)!;
    });

// ─────────────────────────────────────────────────────────────────────────────
// Plain-text form
// ─────────────────────────────────────────────────────────────────────────────

/// Flatten segments to plain text, for outputs that cannot typeset.
///
/// Word and the plain-text export get `(x+2)/3` and `x^2` — unambiguous and
/// editable, where a drawing would be neither.
String mathToPlainText(List<MathSegment> segments) =>
    segments.map((s) => s.toString()).join();

/// Parse and flatten in one step.
String latexToPlainText(String text) => mathToPlainText(parseMath(text));

/// True when [text] contains anything worth typesetting.
bool hasTypesetMath(String text) {
  for (final s in parseMath(text)) {
    if (s is MathFraction || s is MathScript) return true;
  }
  return false;
}
// ─────────────────────────────────────────────────────────────────────────────
// Typesetting metrics
// ─────────────────────────────────────────────────────────────────────────────
//
// Shared by the PDF renderer and the layout estimator. They live here rather
// than in pdf_column_layout so the renderer can use them without importing it,
// which would close a cycle through the measurer.

/// Size of a typeset fraction's numerator and denominator, as a fraction of
/// the surrounding font size.
const double fracFontScale = 0.72;

/// Thickness of the rule between a fraction's numerator and denominator.
const double fracRuleHeight = 0.5;

/// Space either side of a typeset fraction, so it does not touch its
/// neighbours.
const double fracPaddingX = 1.5;

/// Thickness of the bar over a radical's body.
const double radicalRuleHeight = 0.5;

/// Space either side of a radical, so it does not touch its neighbours.
const double radicalPaddingX = 1.5;

/// Size of a super/subscript, as a fraction of the surrounding font size.
const double scriptFontScale = 0.68;

/// How far a superscript rises, as a fraction of the surrounding font size.
/// Positive is up.
const double superscriptRise = 0.33;

/// How far a subscript drops.
const double subscriptDrop = 0.14;

/// How far a typeset fraction is dropped below the text baseline, as a
/// fraction of the surrounding font size.
///
/// The pdf package anchors an inline widget by its **bottom**, so with no shift
/// the whole stack floats above the line and the rule ends up level with the
/// tops of the letters. Dropping it by about half a stack puts the rule on the
/// maths axis, where a fraction belongs.
const double fracBaselineShift = 0.62;

// ─────────────────────────────────────────────────────────────────────────────
// HTML
// ─────────────────────────────────────────────────────────────────────────────

/// Render segments as HTML.
///
/// A fraction becomes nested spans with the `frac` class; the stylesheet in the
/// export supplies the stacking and the rule. Only the structural tags are
/// emitted here — the caller escapes the surrounding prose.
String mathToHtml(List<MathSegment> segments) {
  final out = StringBuffer();

  // A numerator, denominator, script or radical body was lifted out of the
  // surrounding `$...$`, so it is parsed again here. Without this a nested
  // `\frac{a}{b}` or `x^5` inside a fraction printed as raw LaTeX in the
  // HTML/Word sheets while the Flutter preview typeset it correctly.
  String nested(String value) =>
      mathToHtml(parseMath(value, allowBareSuperscript: true));

  for (final segment in segments) {
    switch (segment) {
      case MathFraction(:final numerator, :final denominator):
        out.write('<span class="frac">'
            '<span class="frac-num">${nested(numerator)}</span>'
            '<span class="frac-den">${nested(denominator)}</span>'
            '</span>');
      case MathScript(:final text, :final superscript):
        final inner = nested(text);
        out.write(superscript ? '<sup>$inner</sup>' : '<sub>$inner</sub>');
      case MathRadical(:final body, :final math):
        final inner = nested(body);
        out.write('<span class="radical${math ? ' mathv' : ''}">'
            '<span class="radical-sign">'
            '<svg viewBox="0 0 26 48" preserveAspectRatio="none">'
            '<path d="M0,30 L7,30 L11,46 L26,0" '
            'stroke="currentColor" stroke-width="1.5" fill="none" '
            'vector-effect="non-scaling-stroke" stroke-linejoin="miter"/>'
            '</svg></span>'
            '<span class="radical-body">$inner</span>'
            '</span>');
      case MathText(:final text, :final math):
        final symbols = _wrapMathSymbols(text);
        out.write(math ? '<span class="mathv">$symbols</span>' : symbols);
    }
  }
  return out.toString();
}

/// The `font-family` the `.m` class sets, so maths symbols come out of one face.
///
/// This is not a nicety. The text faces are Latin and Bengali faces, and the
/// common ones cover `∩` (U+2229) but **not** `∪` (U+222A) — Arial, Liberation
/// Sans, Times New Roman and Courier New all do exactly that. `∪` therefore fell
/// through to whatever symbol face the system happened to have, next to a `∩`
/// drawn in Arial: the union came out in a different design, size and weight
/// from the intersection right beside it. Setting both from a single maths face
/// (and one that is fetched, so it does not depend on the machine) is the same
/// split the PDF already makes by routing both to its symbol font.
const String kMathFontStack =
    "'Noto Sans Math', 'Cambria Math', 'Segoe UI Symbol', 'DejaVu Sans', sans-serif";

/// The CSS the HTML/Word exports need for the classes [mathToHtml] emits.
const String kMathCss =
    '.frac { display:inline-block; vertical-align:middle; text-align:center; margin:0 .15em; line-height:1.05; }'
    '.frac .frac-num { display:block; padding:0 .25em; border-bottom:1px solid #000; }'
    '.frac .frac-den { display:block; padding:0 .25em; }'
    '.mathv { font-style:italic; }'
    '.radical { display:inline-flex; align-items:stretch; vertical-align:middle; margin:0 .08em; }'
    '.radical-sign { display:flex; align-items:stretch; flex-shrink:0; width:.6em; }'
    '.radical-sign svg { display:block; width:100%; height:100%; }'
    '.radical-body { display:inline-block; border-top:1.5px solid currentColor; padding:.08em .12em 0 .08em; line-height:1.05; }'
    '.m { font-family: $kMathFontStack; font-style: normal; }';

/// Wrap each run of maths symbols in `<span class="m">`, which sets the face
/// they are drawn in (see [kMathFontStack]).
///
/// [text] is already HTML-escaped; symbols are never part of an entity, so the
/// remaining characters can be copied through untouched.
String _wrapMathSymbols(String text) {
  final out = StringBuffer();
  final run = StringBuffer();
  void flush() {
    if (run.isEmpty) return;
    out.write('<span class="m">$run</span>');
    run.clear();
  }

  for (final rune in text.runes) {
    if (isMathSymbol(rune)) {
      run.writeCharCode(rune);
    } else {
      flush();
      out.writeCharCode(rune);
    }
  }
  flush();
  return out.toString();
}

/// Whether [rune] is a maths symbol the text faces cannot be trusted to draw.
///
/// Covers the Unicode blocks the app's LaTeX commands and pasted questions land
/// in, plus the Latin-1 operators (`×`, `÷`, `±`) that share the problem on some
/// machines.
bool isMathSymbol(int rune) {
  if (rune >= 0x2200 && rune <= 0x22ff) return true; // Mathematical Operators
  if (rune >= 0x2a00 && rune <= 0x2aff) return true; // Supplemental Operators
  if (rune >= 0x27c0 && rune <= 0x27ef) return true; // Miscellaneous Maths A
  if (rune >= 0x2980 && rune <= 0x29ff) return true; // Miscellaneous Maths B
  if (rune >= 0x2190 && rune <= 0x21ff) return true; // Arrows
  if (rune >= 0x2070 && rune <= 0x209f) return true; // Super/subscripts
  if (rune >= 0x2100 && rune <= 0x214f) return true; // Letterlike symbols
  return const {
    0x00b0, // °
    0x00b1, // ±
    0x00b7, // ·
    0x00d7, // ×
    0x00f7, // ÷
    0x2032, // ′
    0x2033, // ″
    0x2044, // ⁄
    0x2212, // −
  }.contains(rune);
}

/// Parse and render as HTML in one step.
String latexToHtml(String text) =>
    // Question banks often write `x^2` without the surrounding `$...$`, and
    // the web/Word sheet should show it as a power just like the on-screen
    // rich text. Plain-text/PDF flattening keeps its historical literal form.
    mathToHtml(parseMath(text, allowBareSuperscript: true));
