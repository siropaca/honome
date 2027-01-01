/**
 * Checks the Swift code of the iOS app for words, colors and asset names written into it. Words
 * come from packages/copy through the String Catalog (`Text(.tabsDays)`), colors from
 * packages/design through the asset catalog (`.gold`), and colors and images by the asset
 * symbols Xcode makes (`Color.gold`, `Image(.paperGrain)`); the code outside the generated
 * folders writes none of them (docs/tech/ios.md "packages から Swift へ", apps/ios/README.md
 * "書き出す"). Runs on Node's own type stripping, with no dependencies.
 *
 *   node apps/ios/Scripts/check-literals.ts            Checks every Swift file of the app, its UI
 *                                                      tests and its package, outside the
 *                                                      generated and build folders
 *                                                      (`task check:ios:literals`, CI).
 *   node apps/ios/Scripts/check-literals.ts <file>...  Checks the given files (paths from the
 *                                                      working folder, as lefthook gives them).
 *
 * The rules. A string literal "has text" when its own text, outside its interpolations (`\(…)`)
 * and with its escapes read, holds a character that is not white space: `Text("")` and
 * `Text(verbatim: "\(a) \(b)")` have none, `Text(verbatim: "\(a) / \(b)")` has. A string inside an
 * interpolation is a literal of its own. Only string literals are findings: a name or value
 * passed in a variable is not.
 *
 * - words, in app code only (HONOME/ and Packages/<package>/Sources/ under apps/ios): every
 *   string literal whose text holds kana, kanji or a full-width character (the scripts Hiragana,
 *   Katakana and Han, U+3000–U+30FF, U+31F0–U+31FF, U+FF00–U+FFEF), wherever it is: an argument,
 *   a variable (`let t = "日々"`), a ternary (`flag ? "はい" : "いいえ"`), a default argument,
 *   `#Preview("日々")`. The app speaks only Japanese, so such a string is words for someone to
 *   see or hear. Test code (HONOMEUITests/ and Packages/<package>/Tests/) may hold them.
 * - words, in all the code: a string literal with text
 *   - as the first argument of a view or type that shows or reads it out: `Text("…")`,
 *     `Text(verbatim: "…")`, `Button("…")`, `Tab("…", …)`, `NavigationLink("…", …)`,
 *     `ShareLink("…", …)`, `ProgressView("…")`, `NSLocalizedString("…", …)` and the rest of
 *     `wordViews`, and `String(localized: "…")`;
 *   - as the first argument of a modifier: `.navigationTitle("…")`, `.navigationBarTitle("…")`,
 *     `.accessibilityLabel("…")` and the rest of `wordModifiers`;
 *     `.accessibilityAction(named: "…")`, and each string listed in
 *     `.accessibilityInputLabels(["…", "…"])`;
 *   - after the argument label `title:`, `subtitle:`, `message:`, `prompt:`, `label:`,
 *     `localizedTitle:` or `localizedSubtitle:` of any call (`UIAlertController(title: "…",
 *     message: "…", …)`, `.searchable(text: $q, prompt: "…")`);
 *   - assigned to a property that shows or reads it out (`label.text = "…"`, `.title =`,
 *     `.placeholder =`, `.accessibilityLabel =` and the rest of `wordProperties`).
 * - color: a color made from its components: `Color(red:…)`, `Color(.sRGB, red:…)`,
 *   `Color.Resolved(red:…)`, `UIColor(white:…)`, `CGColor(gray:…)`, `CIColor(red:…)`, an implicit
 *   or `self.init(red:…)` / `.init(hue:…)` / `.init(white:…)`, and `#colorLiteral(…)`.
 * - asset: a color or image named by a string literal: `Color("gold")`,
 *   `UIColor(named: "gold")`, `Image("paperGrain")`, `Image(decorative: "…")`,
 *   `UIImage(named: "…")`, `Label("…", image: "…")`. SF Symbols (`Image(systemName: "plus")`)
 *   and names that are not literals (`UIImage(named: symbol.rawValue, …)`) are fine.
 * - parts, in the app's screens only (HONOME/ outside Parts/ and Internal/): what a shared part or
 *   a value of packages/design decides, so that one role looks the same on every screen
 *   (docs/adr/0010-shared-parts.md, docs/design/parts.md): glass (`.glassEffect(`, materials), a
 *   symbol by its name (`Image(systemName:)`), a font's size or weight (`.font(.system(…))`,
 *   `.fontWeight(.semibold)`), a strength (`.opacity(0.6)`; 0 and 1 are fine), a corner
 *   (`cornerRadius: 14`; 0 is fine), a shadow, a spinner of the system, a date put into words
 *   (`DateFormatter`, `.formatted(…)`), and a tint (`.tint(.gold)`), which reaches the symbols of
 *   the menus and the words of the alerts inside it.
 *
 * Comments, the insides of strings and the insides of regex literals (`#/…/#`, and `/…/` where an
 * expression starts) are not read as code. A finding is let through when the line it starts on
 * has the comment `// check-literals: allow <reason>`; the reason is required, and the comment
 * without one is a finding of its own (kind `allow`).
 */
import { readdirSync, readFileSync, statSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

/** What a finding is about. `allow` is an allow comment without its reason. */
export type FindingKind = 'words' | 'color' | 'asset' | 'allow' | PartKind

/** What a shared part or a value of packages/design decides. */
export type PartKind =
  | 'glass'
  | 'symbol'
  | 'font'
  | 'strength'
  | 'corner'
  | 'shadow'
  | 'spinner'
  | 'date'
  | 'tint'

/** A word, a color or an asset name written into the code. */
export interface Finding {
  readonly kind: FindingKind
  /** Line, from 1. */
  readonly line: number
  /** Column, from 1. */
  readonly column: number
  /**
   * The code that was found: up to the opening quote or the first component; for a string found
   * on its own (by the kana rule, or listed in an array), the literal on one line, shortened; for
   * an allow comment, the comment.
   */
  readonly code: string
}

/** A string literal of Swift source. */
export interface StringLiteral {
  /** Where it opens (its first `#` or quote), as an index of the source. */
  readonly start: number
  /** Just past its closing. */
  readonly end: number
  /** Its own text: outside its interpolations, with its escapes read. */
  readonly text: string
}

/** A line comment of Swift source. */
export interface LineComment {
  /** Where its `//` is, as an index of the source. */
  readonly start: number
  /** The comment, from its `//` to the end of the line. */
  readonly text: string
}

/** Swift source as the scanner read it. */
export interface ScannedSwift {
  /**
   * The source of the same length, with the comments, the insides of the strings and the insides
   * of the regex literals as spaces. Line breaks, quotes and delimiters stay where they are, and
   * interpolations stay as code.
   */
  readonly masked: string
  /** The string literals, in the order they open. */
  readonly strings: readonly StringLiteral[]
  /** The line comments, in order. */
  readonly comments: readonly LineComment[]
}

/** Where the reader is in the source. */
type Context =
  | { readonly type: 'code'; readonly interpolation: boolean; depth: number }
  | {
      readonly type: 'string'
      readonly multiline: boolean
      readonly pounds: number
      readonly start: number
      text: string
    }

/** What the simple escapes of a string stand for. */
const escapes: Readonly<Record<string, string>> = {
  n: '\n',
  t: '\t',
  r: '\r',
  '0': '\0',
  '"': '"',
  "'": "'",
  '\\': '\\',
}

/** Keywords after which a `/` opens a regex literal. */
const regexKeywords = new Set(['return', 'in', 'case', 'try', 'await', 'throw'])

/** Characters after which a `/` opens a regex literal. */
const regexOpeners = new Set('([{,=:;!&|?^~+-*%<>')

/**
 * Pushes text to the mask as spaces, keeping its line breaks and its length.
 * @param out - The mask so far.
 * @param text - The text to blank out.
 */
function pushBlank(out: string[], text: string): void {
  for (const ch of text) out.push(ch === '\n' ? '\n' : ' '.repeat(ch.length))
}

/**
 * Whether the code before a bare `/` lets it open a regex literal: the last character on its
 * line that is not white space is an opening bracket, a separator or an operator, or ends one of
 * `regexKeywords`, or there is none (the line or the file starts there).
 * @param out - The mask so far, where comments and strings are already blank.
 * @returns Whether a regex literal may open.
 */
function regexMayOpen(out: readonly string[]): boolean {
  let word = ''
  for (let k = out.length - 1; k >= 0; k--) {
    const chunk = out[k] ?? ''
    for (let c = chunk.length - 1; c >= 0; c--) {
      const ch = chunk[c] ?? ''
      if (/\w/.test(ch)) {
        word = ch + word
        continue
      }
      if (word) return regexKeywords.has(word)
      if (ch === '\n') return true
      if (ch === ' ' || ch === '\t' || ch === '\r') continue
      return regexOpeners.has(ch)
    }
  }
  return word ? regexKeywords.has(word) : true
}

/** A regex literal: the lengths of its delimiters and where it ends. */
interface RegexLiteral {
  readonly opening: number
  readonly closing: number
  /** Just past its closing. */
  readonly end: number
}

/**
 * Reads the regex literal that opens at an index, if one does. An extended literal
 * (`#/…/#`, with any number of `#`) runs to the same delimiter; it may span lines when its
 * opening ends its line. A bare `/…/` opens only where an expression starts (`regexMayOpen`),
 * when the next character is not white space, `/` or `*`, and when an unescaped `/` closes it on
 * the same line; a `/` inside `[…]` does not close it, and an unbalanced `)` (as in
 * `reduce(1, /)`) means it is not one.
 * @param source - Swift source.
 * @param i - Where a `#` or `/` is, in code.
 * @param out - The mask so far.
 * @returns The literal, or undefined.
 */
function readRegex(
  source: string,
  i: number,
  out: readonly string[],
): RegexLiteral | undefined {
  const extended = /^(#+)\//.exec(source.slice(i, i + 64))
  if (extended) {
    const [opening, pounds = ''] = extended
    const closing = `/${pounds}`
    const body = i + opening.length
    const multiline = /^[ \t]*\r?\n/.test(source.slice(body, body + 64))
    for (let j = body; j < source.length; j++) {
      const ch = source[j]
      if (ch === '\n' && !multiline) return undefined
      if (ch === '\\') {
        j += 1
        if (source[j] === '\n' && !multiline) return undefined
        continue
      }
      if (source.startsWith(closing, j)) {
        return {
          opening: opening.length,
          closing: closing.length,
          end: j + closing.length,
        }
      }
    }
    return undefined
  }
  if (source[i] !== '/') return undefined
  const next = source[i + 1]
  if (next === undefined || ' \t\r\n/*'.includes(next)) return undefined
  if (!regexMayOpen(out)) return undefined
  let classDepth = 0
  let groupDepth = 0
  for (let j = i + 1; j < source.length; j++) {
    const ch = source[j]
    if (ch === '\n' || ch === '\r') return undefined
    if (ch === '\\') {
      j += 1
      if (source[j] === undefined || source[j] === '\n') return undefined
      continue
    }
    if (classDepth > 0) {
      if (ch === '[') classDepth += 1
      if (ch === ']') classDepth -= 1
      continue
    }
    if (ch === '[') classDepth = 1
    else if (ch === '(') groupDepth += 1
    else if (ch === ')') {
      groupDepth -= 1
      if (groupDepth < 0) return undefined
    } else if (ch === '/') return { opening: 1, closing: 1, end: j + 1 }
  }
  return undefined
}

/**
 * Reads Swift source: blanks out its comments and the insides of its string and regex literals,
 * and lists its string literals with their own text and its line comments. Interpolations
 * (`\(…)`) are read as code, so a string inside one is a literal of its own. A single-line string
 * ends at the end of its line even without its closing quote, so that a misread quote cannot
 * hide the rest of the file.
 * @param source - Swift source.
 * @returns The mask, the string literals and the line comments.
 */
export function scanSwift(source: string): ScannedSwift {
  const out: string[] = []
  const strings: StringLiteral[] = []
  const comments: LineComment[] = []
  const stack: Context[] = [{ type: 'code', interpolation: false, depth: 0 }]
  let i = 0
  while (i < source.length) {
    const context = stack[stack.length - 1]
    if (!context) throw new Error('the reader lost its place')
    if (context.type === 'code') {
      if (source.startsWith('//', i)) {
        const end = source.indexOf('\n', i)
        const stop = end < 0 ? source.length : end
        comments.push({ start: i, text: source.slice(i, stop) })
        pushBlank(out, source.slice(i, stop))
        i = stop
        continue
      }
      if (source.startsWith('/*', i)) {
        let depth = 0
        let j = i
        while (j < source.length) {
          if (source.startsWith('/*', j)) {
            depth += 1
            j += 2
          } else if (source.startsWith('*/', j)) {
            depth -= 1
            j += 2
            if (depth === 0) break
          } else {
            j += 1
          }
        }
        pushBlank(out, source.slice(i, j))
        i = j
        continue
      }
      const regex =
        source[i] === '#' || source[i] === '/'
          ? readRegex(source, i, out)
          : undefined
      if (regex) {
        out.push(source.slice(i, i + regex.opening))
        pushBlank(
          out,
          source.slice(i + regex.opening, regex.end - regex.closing),
        )
        out.push(source.slice(regex.end - regex.closing, regex.end))
        i = regex.end
        continue
      }
      const opening = /^(#*)("""|")/.exec(source.slice(i, i + 64))
      if (opening) {
        const [whole, pounds = '', quotes] = opening
        out.push(whole)
        stack.push({
          type: 'string',
          multiline: quotes === '"""',
          pounds: pounds.length,
          start: i,
          text: '',
        })
        i += whole.length
        continue
      }
      const ch = source[i] ?? ''
      if (context.interpolation && ch === '(') context.depth += 1
      if (context.interpolation && ch === ')') {
        if (context.depth === 0) {
          stack.pop()
          out.push(ch)
          i += 1
          continue
        }
        context.depth -= 1
      }
      out.push(ch)
      i += 1
      continue
    }
    const pounds = '#'.repeat(context.pounds)
    const escapeMark = `\\${pounds}`
    if (source.startsWith(escapeMark, i)) {
      const at = i + escapeMark.length
      const after = source[at] ?? ''
      if (after === '(') {
        pushBlank(out, escapeMark)
        out.push('(')
        i = at + 1
        stack.push({ type: 'code', interpolation: true, depth: 0 })
        continue
      }
      const unicode = /^u\{([0-9a-fA-F]{1,8})\}/.exec(source.slice(at, at + 12))
      if (unicode) {
        const point = Number.parseInt(unicode[1] ?? '', 16)
        if (point <= 0x10ffff) context.text += String.fromCodePoint(point)
        pushBlank(out, source.slice(i, at + unicode[0].length))
        i = at + unicode[0].length
        continue
      }
      // A backslash at the end of a line of a long string joins the lines.
      context.text += escapes[after] ?? (after === '\n' ? '' : after)
      pushBlank(out, source.slice(i, at + 1))
      i = at + 1
      continue
    }
    const closing = `${context.multiline ? '"""' : '"'}${pounds}`
    if (source.startsWith(closing, i)) {
      out.push(closing)
      i += closing.length
      stack.pop()
      strings.push({ start: context.start, end: i, text: context.text })
      continue
    }
    const ch = source[i] ?? ''
    if (ch === '\n' && !context.multiline) {
      stack.pop()
      out.push(ch)
      i += 1
      continue
    }
    context.text += ch
    pushBlank(out, ch)
    i += 1
  }
  strings.sort((a, b) => a.start - b.start)
  return { masked: out.join(''), strings, comments }
}

/**
 * Blanks out the comments and the insides of the string and regex literals of Swift source,
 * keeping every other character, the quotes, the delimiters and the line breaks where they are.
 * Interpolations (`\(…)`) are read as code.
 * @param source - Swift source.
 * @returns The source of the same length, with comments and literal contents as spaces.
 */
export function maskSwift(source: string): string {
  return scanSwift(source).masked
}

/** A string literal opening, as the mask leaves it; the rules capture it as `open`. */
const literal = '(?<open>#*")'

/** Views and types whose first argument is words they show or read out. */
const wordViews = [
  'Text',
  'Label',
  'Button',
  'Toggle',
  'Section',
  'TextField',
  'SecureField',
  'Link',
  'Menu',
  'Picker',
  'Stepper',
  'LabeledContent',
  'ContentUnavailableView',
  'LocalizedStringKey',
  'LocalizedStringResource',
  'Tab',
  'NavigationLink',
  'ShareLink',
  'SharePreview',
  'ProgressView',
  'DatePicker',
  'MultiDatePicker',
  'ColorPicker',
  'GroupBox',
  'DisclosureGroup',
  'ControlGroup',
  'NSLocalizedString',
]

/** Modifiers and methods whose first argument is words shown or read out. */
const wordModifiers = [
  'navigationTitle',
  'navigationSubtitle',
  'navigationBarTitle',
  'accessibilityLabel',
  'accessibilityHint',
  'accessibilityValue',
  'alert',
  'confirmationDialog',
  'help',
  'badge',
  'setTitle',
]

/** Argument labels, in any call, whose argument is words shown or read out. */
const wordLabels = [
  'title',
  'subtitle',
  'message',
  'prompt',
  'label',
  'localizedTitle',
  'localizedSubtitle',
]

/** Properties (UIKit, notifications) that hold words shown or read out. */
const wordProperties = [
  'text',
  'title',
  'subtitle',
  'body',
  'placeholder',
  'accessibilityLabel',
  'accessibilityHint',
  'accessibilityValue',
  'localizedTitle',
  'localizedSubtitle',
  'prompt',
  'message',
]

/** Types that make a color from its components. */
const colorTypes = [
  'Color\\.Resolved',
  'Color',
  'UIColor',
  'CGColor',
  'CIColor',
]

/** The labels of the first component of a color. */
const colorComponents = [
  'red',
  'hue',
  'white',
  'gray',
  'displayP3Red',
  'srgbRed',
  'genericGrayGamma2_2Gray',
  'hex',
  'rgb',
  'rgba',
]

/** A color's first component, after an optional color space (`.sRGB, `). */
const component = String.raw`\s*\(\s*(?:\.\w+\s*,\s*)?(?:${colorComponents.join('|')})\s*:`

/** A rule: what it finds, and its pattern on the mask. */
interface Rule {
  readonly kind: FindingKind
  /** A pattern that ends with `literal` finds that string, when it has text. */
  readonly pattern: RegExp
}

/** The rules that read the mask, in the order they claim a string. */
const rules: readonly Rule[] = [
  {
    kind: 'words',
    pattern: new RegExp(
      String.raw`(?<![\w.])(?:SwiftUI\.)?(?:${wordViews.join('|')})(?:\.init)?\s*\(\s*(?:verbatim\s*:\s*)?${literal}`,
      'g',
    ),
  },
  {
    kind: 'words',
    pattern: new RegExp(
      String.raw`(?<![\w.])String\s*\(\s*localized\s*:\s*${literal}`,
      'g',
    ),
  },
  {
    kind: 'words',
    pattern: new RegExp(
      String.raw`\.(?:${wordModifiers.join('|')})\s*\(\s*${literal}`,
      'g',
    ),
  },
  {
    kind: 'words',
    pattern: new RegExp(
      String.raw`\.accessibilityAction\s*\(\s*named\s*:\s*${literal}`,
      'g',
    ),
  },
  {
    kind: 'words',
    pattern: new RegExp(
      String.raw`(?<=[(,]\s*)(?:${wordLabels.join('|')})\s*:\s*${literal}`,
      'g',
    ),
  },
  {
    kind: 'words',
    pattern: new RegExp(
      String.raw`\.(?:${wordProperties.join('|')})\s*\+?=(?!=)\s*${literal}`,
      'g',
    ),
  },
  {
    kind: 'color',
    pattern: new RegExp(
      String.raw`(?<![\w.])(?:SwiftUI\.)?(?:${colorTypes.join('|')})(?:\.init)?${component}`,
      'g',
    ),
  },
  {
    kind: 'color',
    pattern: new RegExp(String.raw`(?<!Color|Resolved)\.init${component}`, 'g'),
  },
  { kind: 'color', pattern: /#colorLiteral\s*\(/g },
  {
    kind: 'asset',
    pattern: new RegExp(
      String.raw`(?<![\w.])(?:SwiftUI\.)?(?:Color|Image)(?:\.init)?\s*\(\s*(?:decorative\s*:\s*)?${literal}`,
      'g',
    ),
  },
  {
    kind: 'asset',
    pattern: new RegExp(
      String.raw`(?<![\w.])(?:UIColor|UIImage)(?:\.init)?\s*\(\s*named\s*:\s*${literal}`,
      'g',
    ),
  },
  {
    kind: 'asset',
    pattern: new RegExp(String.raw`(?<=[(,]\s*)image\s*:\s*${literal}`, 'g'),
  },
]

/** Calls whose array argument lists words read out. */
const wordLists = /\.accessibilityInputLabels\s*\(\s*\[/g

/** What the screens leave to the shared parts and to the values of packages/design. */
const partRules: readonly { kind: PartKind; pattern: RegExp }[] = [
  {
    kind: 'glass',
    pattern:
      /\.glassEffect\s*\(|\bUI(?:Glass|Blur)Effect\s*\(|\.(?:ultraThin|thin|regular|thick|ultraThick)Material\b/g,
  },
  { kind: 'symbol', pattern: /\b(?:UI)?Image\s*\(\s*systemName:/g },
  {
    kind: 'font',
    pattern:
      /\.font\s*\(\s*\.(?:system|custom)\s*\(|\bsystemFont\s*\(|\.(?:fontWeight|bold)\s*\(\s*(?:\.\w+\s*)?\)/g,
  },
  {
    kind: 'strength',
    pattern: /(?:\.opacity|\.withAlphaComponent)\s*\(\s*0?\.\d+/g,
  },
  {
    kind: 'corner',
    pattern:
      /\b(?:cornerRadius|[a-z]+(?:Leading|Trailing))\s*[:=]\s*(?!0\b(?!\.))\d/g,
  },
  { kind: 'shadow', pattern: /\.shadow\s*\(|\.shadow(?:Radius|Opacity)\s*=/g },
  {
    kind: 'spinner',
    pattern: /\bProgressView\s*\(|\bUIActivityIndicatorView\s*\(/g,
  },
  {
    kind: 'date',
    pattern: /\bDateFormatter\s*\(|\.dateFormat\b|\.formatted\s*\(/g,
  },
  { kind: 'tint', pattern: /\.tint\s*\(/g },
]

/** Kana, kanji and full-width characters: Japanese words, in an app that speaks only Japanese. */
const japanese =
  /[\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Han}　-ヿㇰ-ㇿ＀-￯]/u

/** The allow comment; what follows `allow` is its reason. */
const allowComment = /^\/\/\s*check-literals:\s*allow\b(.*)$/

/**
 * Whether a string's own text holds a character that is not white space.
 * @param text - A string literal's own text.
 * @returns Whether it has text.
 */
function hasText(text: string): boolean {
  return /[^\s\0]/u.test(text)
}

/**
 * The string literals listed directly in the array argument of the calls in `wordLists`.
 * @param masked - The mask.
 * @param literalAt - The string literals, by where they open.
 * @returns The listed literals.
 */
function listedLiterals(
  masked: string,
  literalAt: ReadonlyMap<number, StringLiteral>,
): StringLiteral[] {
  const listed: StringLiteral[] = []
  for (const match of masked.matchAll(wordLists)) {
    let depth = 0
    for (let j = match.index + match[0].length; j < masked.length; j++) {
      const found = literalAt.get(j)
      if (found) {
        if (depth === 0) listed.push(found)
        j = found.end - 1
        continue
      }
      const ch = masked[j]
      if (ch === '(' || ch === '[' || ch === '{') depth += 1
      if (ch === ')' || ch === ']' || ch === '}') {
        if (depth === 0) break
        depth -= 1
      }
    }
  }
  return listed
}

/**
 * A string literal as a finding shows it: on one line, shortened.
 * @param source - Swift source.
 * @param string - The literal.
 * @returns The excerpt.
 */
function excerpt(source: string, string: StringLiteral): string {
  const line = source.slice(string.start, string.end).replace(/\s+/g, ' ')
  return line.length > 40 ? `${line.slice(0, 40)}…` : line
}

/**
 * The indexes where the lines of a source start.
 * @param source - The source.
 * @returns The index of each line's first character.
 */
function lineStarts(source: string): number[] {
  const starts = [0]
  for (let i = 0; i < source.length; i++) {
    if (source[i] === '\n') starts.push(i + 1)
  }
  return starts
}

/**
 * The line and column of an index.
 * @param starts - The indexes where the lines start.
 * @param index - An index of the source.
 * @returns Its line and column, from 1.
 */
function position(
  starts: readonly number[],
  index: number,
): { line: number; column: number } {
  let low = 0
  let high = starts.length - 1
  while (low < high) {
    const middle = Math.ceil((low + high) / 2)
    if ((starts[middle] ?? 0) <= index) low = middle
    else high = middle - 1
  }
  return { line: low + 1, column: index - (starts[low] ?? 0) + 1 }
}

/** How to read a source. */
export interface FindOptions {
  /**
   * Whether every string literal with kana, kanji or full-width characters is words: on for app
   * code, off for test code. On by default.
   */
  readonly kanaRule?: boolean
  /**
   * Whether what the shared parts decide may not be written: on for the app's screens, off for
   * the parts themselves, the development screens, the package and the tests. Off by default.
   */
  readonly partRule?: boolean
}

/**
 * Finds the words, colors and asset names written into Swift source.
 * @param source - Swift source.
 * @param options - Whether the kana rule applies.
 * @returns The findings, in the order of the source.
 */
export function findLiterals(
  source: string,
  options: FindOptions = {},
): Finding[] {
  const { masked, strings, comments } = scanSwift(source)
  const literalAt = new Map(strings.map((s) => [s.start, s]))
  const claimed = new Set<StringLiteral>()
  const hits: { kind: FindingKind; index: number; code: string }[] = []
  for (const { kind, pattern } of rules) {
    for (const match of masked.matchAll(pattern)) {
      const code = source.slice(match.index, match.index + match[0].length)
      const open = match.groups?.open
      if (open === undefined) {
        hits.push({ kind, index: match.index, code })
        continue
      }
      const found = literalAt.get(match.index + match[0].length - open.length)
      if (!found || claimed.has(found) || !hasText(found.text)) continue
      claimed.add(found)
      hits.push({ kind, index: match.index, code })
    }
  }
  for (const found of listedLiterals(masked, literalAt)) {
    if (claimed.has(found) || !hasText(found.text)) continue
    claimed.add(found)
    hits.push({
      kind: 'words',
      index: found.start,
      code: excerpt(source, found),
    })
  }
  if (options.kanaRule ?? true) {
    for (const found of strings) {
      if (claimed.has(found) || !japanese.test(found.text)) continue
      hits.push({
        kind: 'words',
        index: found.start,
        code: excerpt(source, found),
      })
    }
  }
  if (options.partRule) {
    for (const { kind, pattern } of partRules) {
      for (const match of masked.matchAll(pattern)) {
        const end = match.index + match[0].length
        hits.push({
          kind,
          index: match.index,
          code: source.slice(match.index, end),
        })
      }
    }
  }
  const starts = lineStarts(source)
  const allowedLines = new Set<number>()
  for (const comment of comments) {
    const allow = allowComment.exec(comment.text)
    if (!allow) continue
    if (allow[1]?.trim()) allowedLines.add(position(starts, comment.start).line)
    else
      hits.push({
        kind: 'allow',
        index: comment.start,
        code: comment.text.trim(),
      })
  }
  return hits
    .map(({ kind, index, code }) => ({
      kind,
      ...position(starts, index),
      code,
    }))
    .filter((f) => f.kind === 'allow' || !allowedLines.has(f.line))
    .sort((a, b) => a.line - b.line || a.column - b.column)
}

/**
 * Whether a file is app code, where the kana rule applies: under HONOME/ or under
 * Packages/<package>/Sources/. The UI tests, the packages' tests and Package.swift are not.
 * @param path - The file's path from apps/ios.
 * @returns Whether it is app code.
 */
export function isAppCode(path: string): boolean {
  const parts = path.split(/[\\/]/)
  return (
    (parts[0] === 'HONOME' && parts.length > 1) ||
    (parts[0] === 'Packages' && parts[2] === 'Sources' && parts.length > 3)
  )
}

/**
 * Whether a file is one of the app's screens, which are put together from the shared parts: under
 * HONOME/ but not in Parts/ (the parts) or Internal/ (the development screens).
 * @param path - The file's path from apps/ios.
 * @returns Whether it is a screen.
 */
export function isScreen(path: string): boolean {
  const parts = path.split(/[\\/]/)
  return (
    parts[0] === 'HONOME' &&
    parts.length > 2 &&
    parts[1] !== 'Parts' &&
    parts[1] !== 'Internal'
  )
}

/** The folder of apps/ios. */
const iosRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..')

/** The folders of Swift code that is checked, under apps/ios. */
const checkedFolders = ['HONOME', 'HONOMEUITests', 'Packages']

/** Folders that are skipped: written by gen-ios.ts, or by the Swift Package Manager. */
const skippedFolders = new Set(['Generated', '.build', '.swiftpm'])

/**
 * Lists the Swift files under a folder, leaving out the generated and build folders.
 * @param folder - The folder.
 * @returns The files' paths.
 */
function swiftFiles(folder: string): string[] {
  return readdirSync(folder, { withFileTypes: true }).flatMap((entry) => {
    const path = join(folder, entry.name)
    if (entry.isDirectory())
      return skippedFolders.has(entry.name) ? [] : swiftFiles(path)
    return entry.name.endsWith('.swift') ? [path] : []
  })
}

/**
 * Whether a file is one to check: Swift, and not in a generated folder.
 * @param path - The file's path.
 * @returns Whether to check it.
 */
function isChecked(path: string): boolean {
  return (
    path.endsWith('.swift') &&
    !path.split(/[\\/]/).some((part) => skippedFolders.has(part))
  )
}

/** What to do about each kind of finding. */
const advice: Readonly<Record<FindingKind, string>> = {
  words:
    'words written in the code; add them to packages/copy, run `task gen:ios` and use the symbol (Text(.tabsDays))',
  color:
    'a color written in the code; add it to packages/design/src/colors.ts, run `task gen:ios` and use the asset (.gold)',
  asset:
    'an asset named by a string; use the symbol Xcode makes for it (Color.gold, Image(.paperGrain))',
  glass:
    'glass made in a screen; use RoundGlassButton or GlassPanel (HONOME/Parts)',
  symbol: 'a symbol named in a screen; use HonomeIcon (HONOME/Parts)',
  font: "a font's size or weight written in a screen; use textStyle with a token of packages/design",
  strength:
    'a strength written in a screen; use Tokens.Opacity (packages/design/src/surface.ts)',
  corner:
    'a corner written in a screen; use Tokens.Radius (packages/design/src/layout.ts)',
  shadow: 'a shadow made in a screen; use a part or Tokens.SurfaceShadow',
  spinner: 'a spinner of the system; use Spinner (HONOME/Parts)',
  date: 'a date put into words in a screen; use RecordWords (HONOME/Parts)',
  tint: 'a tint set by a screen, which reaches the menus and alerts inside it; leave it to the accent color, or color the part itself',
  allow:
    'an allow comment without its reason; write why, as in `// check-literals: allow <reason>`',
}

/**
 * Runs the check.
 * @param args - Files to check; none checks the whole app.
 * @returns The exit code.
 */
function main(args: readonly string[]): number {
  const files =
    args.length > 0
      ? args.map((a) => resolve(a)).filter(isChecked)
      : checkedFolders.flatMap((f) => swiftFiles(join(iosRoot, f)))
  let count = 0
  for (const file of files) {
    if (!statSync(file, { throwIfNoEntry: false })?.isFile()) continue
    const path = relative(iosRoot, file)
    const options = { kanaRule: isAppCode(path), partRule: isScreen(path) }
    for (const f of findLiterals(readFileSync(file, 'utf8'), options)) {
      count += 1
      console.error(
        `${relative(process.cwd(), file)}:${f.line}:${f.column}: ${advice[f.kind]}: ${f.code}`,
      )
    }
  }
  if (count === 0) {
    console.log(`check:ios:literals: ${files.length} files clean`)
    return 0
  }
  console.error(
    'check:ios:literals: a string that no one sees or hears, or a value only this screen needs, can stay, with `// check-literals: allow <reason>` on the line where it is found',
  )
  return 1
}

if (
  process.argv[1] &&
  resolve(process.argv[1]) === fileURLToPath(import.meta.url)
) {
  process.exitCode = main(process.argv.slice(2))
}
