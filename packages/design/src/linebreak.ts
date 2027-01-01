/**
 * Line breaking for short Japanese names (item names on slips, titles on album pages).
 * React Native breaks CJK text anywhere, which can start a line with ー or a small kana and
 * cut words in odd places. Names are short, so they are broken by hand: at spaces and 「・」
 * first, then where the script changes (kanji ↔ kana ↔ katakana ↔ latin), following the
 * kinsoku rules, and the lines are balanced.
 */

/** Characters that must not start a line. */
const noStart = new Set([
  ...'ー、。，．・：；？！）」』】〕〉》ゝゞヽヾ々〻‐–—',
  ...'ぁぃぅぇぉっゃゅょゎゕゖァィゥェォッャュョヮヵヶㇰㇱㇲㇳㇴㇵㇶㇷㇸㇹㇺㇻㇼㇽㇾㇿ',
  ...').,!?:;%',
])

/** Characters that must not end a line. */
const noEnd = new Set([...'（「『【〔〈《(['])

/** Script classes used to find natural break points. */
type Script = 'kanji' | 'hiragana' | 'katakana' | 'latin' | 'other'

/**
 * Classifies one character.
 * @param ch - Character.
 * @returns Its script class.
 */
function scriptOf(ch: string): Script {
  if (/[぀-ゟ]/.test(ch)) return 'hiragana'
  if (/[゠-ヿㇰ-ㇿｦ-ﾟ]/.test(ch)) return 'katakana'
  if (/[一-鿿㐀-䶿々〆]/.test(ch)) return 'kanji'
  if (/[A-Za-z0-9À-ɏ]/.test(ch)) return 'latin'
  return 'other'
}

/**
 * Width of a string in em: full-width characters are 1, narrow ones about half.
 * @param text - Text.
 * @returns Width in em.
 */
export function emWidth(text: string): number {
  let w = 0
  for (const ch of text) {
    if (ch === ' ') w += 0.3
    else if (/[ -~ -ɏ]/.test(ch)) w += 0.56
    else w += 1
  }
  return w
}

/**
 * Whether a line may break between two characters.
 * @param prev - Character before the break.
 * @param next - Character after the break.
 * @returns True when the break follows kinsoku.
 */
function canBreak(prev: string, next: string): boolean {
  return !noStart.has(next) && !noEnd.has(prev)
}

/**
 * How good a break between two characters looks (higher is better). 0 means not allowed.
 * In strict mode only phrase-like breaks count: after 「・」, or where the script changes in a way
 * that does not tear a particle or okurigana from its word (kana after kanji or katakana stays).
 * @param prev - Character before.
 * @param next - Character after.
 * @param strict - Allow only phrase-like breaks.
 * @returns Score.
 */
function breakScore(prev: string, next: string, strict: boolean): number {
  if (!canBreak(prev, next)) return 0
  if (prev === '・') return 4
  const a = scriptOf(prev)
  const b = scriptOf(next)
  if (a === 'latin' && b === 'latin') return 0
  if (a === b) return strict ? 0 : 1
  if (b === 'hiragana' && (a === 'kanji' || a === 'katakana'))
    return strict ? 0 : 1
  return a === 'hiragana' ? 3 : 2
}

/**
 * Splits one word (no spaces) into pieces that each fit the line, breaking where it looks best.
 * @param word - The word.
 * @param perLine - Line width in em.
 * @param strict - Allow only phrase-like breaks.
 * @returns Pieces in order, or undefined when strict breaks cannot make it fit.
 */
function splitWord(
  word: string,
  perLine: number,
  strict: boolean,
): string[] | undefined {
  const chars = [...word]
  const pieces: string[] = []
  let start = 0
  while (start < chars.length) {
    if (emWidth(chars.slice(start).join('')) <= perLine) {
      pieces.push(chars.slice(start).join(''))
      break
    }
    let best = -1
    let bestScore = 0
    let width = 0
    for (let i = start; i < chars.length - 1; i++) {
      width += emWidth(chars[i] ?? '')
      if (width > perLine) break
      const score = breakScore(chars[i] ?? '', chars[i + 1] ?? '', strict)
      // Prefer good breaks; among equals, prefer the later one (fuller line).
      if (score > 0 && score + width / perLine >= bestScore) {
        best = i
        bestScore = score + width / perLine
      }
    }
    if (best < start && strict) return undefined
    if (best < start) {
      // No allowed break fits: cut at the width, keeping a forbidden head with the line before.
      let i = start
      let w = 0
      while (i < chars.length && w + emWidth(chars[i] ?? '') <= perLine) {
        w += emWidth(chars[i] ?? '')
        i++
      }
      while (i < chars.length && noStart.has(chars[i] ?? '')) i++
      best = Math.max(start, i - 1)
    }
    pieces.push(chars.slice(start, best + 1).join(''))
    start = best + 1
  }
  return pieces
}

/** A piece of a name and whether a space came before it. */
interface Piece {
  readonly text: string
  readonly spaced: boolean
}

/**
 * Packs pieces into lines no wider than the limit.
 * @param pieces - Pieces in order.
 * @param limit - Line width in em.
 * @returns Lines.
 */
function pack(pieces: readonly Piece[], limit: number): string[] {
  const lines: string[] = []
  let line = ''
  for (const p of pieces) {
    const joined =
      line === '' ? p.text : `${line}${p.spaced ? ' ' : ''}${p.text}`
    if (line !== '' && emWidth(joined) > limit) {
      lines.push(line)
      line = p.text
    } else {
      line = joined
    }
  }
  if (line !== '') lines.push(line)
  return lines
}

/**
 * Breaks a name into balanced lines that each fit the width.
 * @param name - The name.
 * @param perLine - Line width in em (box width divided by the font size).
 * @param strict - Break only between phrases; returns undefined when that cannot fit.
 * @returns Lines, top to bottom.
 */
export function breakName(
  name: string,
  perLine: number,
  strict = false,
): string[] | undefined {
  const words = name.trim().split(/\s+/)
  const pieces: Piece[] = []
  for (const [wi, w] of words.entries()) {
    const split = splitWord(w, perLine, strict)
    if (!split) return undefined
    split.forEach((t, ti) => {
      pieces.push({ text: t, spaced: wi > 0 && ti === 0 })
    })
  }
  const greedy = pack(pieces, perLine)
  if (greedy.length < 2) return greedy
  // Balance: try narrower limits that keep the same number of lines.
  const longestPiece = Math.max(...pieces.map((p) => emWidth(p.text)))
  let best = greedy
  for (let limit = perLine - 0.5; limit >= longestPiece; limit -= 0.5) {
    const lines = pack(pieces, limit)
    if (lines.length !== greedy.length) break
    best = lines
  }
  return best
}

/** The result of fitting a name in a box. */
interface FittedName {
  readonly lines: readonly string[]
  readonly fontSize: number
  /** True when the name did not fit even at the smallest size and was cut. */
  readonly truncated: boolean
}

/**
 * Finds the largest type size at which the name fits in the box, and its lines.
 * @param name - The name.
 * @param width - Box width in points.
 * @param base - Preferred font size.
 * @param min - Smallest font size allowed.
 * @param maxLines - Lines allowed.
 * @returns Lines and size. When nothing fits, the lines are cut and end with an ellipsis.
 */
export function fitName(
  name: string,
  width: number,
  base: number,
  min: number,
  maxLines: number,
): FittedName {
  for (const strict of [true, false]) {
    for (let f = base; f >= min; f -= 0.5) {
      const lines = breakName(name, width / f, strict)
      if (lines && lines.length <= maxLines) {
        return { lines, fontSize: f, truncated: false }
      }
    }
  }
  const lines = breakName(name, width / min) ?? [name]
  const kept = lines.slice(0, maxLines)
  const last = kept[kept.length - 1] ?? ''
  const cut = [...last]
  while (cut.length > 1 && emWidth(`${cut.join('')}…`) > width / min) cut.pop()
  kept[kept.length - 1] = `${cut.join('')}…`
  return { lines: kept, fontSize: min, truncated: true }
}

// Phrase breaking for short titles (achievement names): cut after particles and commas.

/** Characters a Japanese phrase often ends with (読点, particles, a space). */
const phraseEnds = new Set([
  '、',
  ' ',
  ':',
  'は',
  'が',
  'に',
  'を',
  'で',
  'と',
  'の',
  'も',
  'へ',
  '・',
])

/**
 * Whether a character is a kanji (or 々).
 * @param ch - One character.
 * @returns True for kanji.
 */
function isKanjiChar(ch: string): boolean {
  const c = ch.codePointAt(0) ?? 0
  return (c >= 0x4e00 && c <= 0x9fff) || c === 0x3005
}

/**
 * Whether a character is hiragana.
 * @param ch - One character.
 * @returns True for hiragana.
 */
function isHiraganaChar(ch: string): boolean {
  const c = ch.codePointAt(0) ?? 0
  return c >= 0x3041 && c <= 0x309f
}

/**
 * Splits a long name line by line, filling each line and cutting after a particle, a comma or
 * a space where one is close to the end of the line (otherwise where the line is full).
 * @param chars - The characters.
 * @param maxChars - Characters per line.
 * @returns Lines.
 */
function greedyLines(chars: readonly string[], maxChars: number): string[] {
  const lines: string[] = []
  let start = 0
  while (chars.length - start > maxChars) {
    const floor = start + Math.ceil(maxChars / 2)
    const find = (test: (ch: string) => boolean) => {
      for (let i = start + maxChars; i > floor; i--) {
        if (test(chars[i - 1] ?? '')) return i
      }
      return undefined
    }
    let cut =
      find((ch) => ch === ' ' || ch === '、') ??
      find((ch) => phraseEnds.has(ch)) ??
      start + maxChars
    while (cut > start + 1 && noStart.has(chars[cut] ?? '')) cut -= 1
    lines.push(chars.slice(start, cut).join('').trimEnd())
    start = cut
  }
  lines.push(chars.slice(start).join(''))
  return lines
}

/**
 * Breaks a Japanese name between phrases (文節), so a narrow column reads "コーヒー、/ふたたび"
 * instead of leaving one character alone on the last line. A name that needs two lines is cut
 * where both halves are most even; a longer one is filled line by line.
 * @param text - The name.
 * @param maxChars - Full-width characters that fit on one line.
 * @returns The name, with line breaks where it reads best.
 */
export function phraseBreak(text: string, maxChars: number): string {
  const chars = [...text]
  if (maxChars < 2 || chars.length <= maxChars || text.includes('\n'))
    return text
  if (chars.length > maxChars * 2)
    return greedyLines(chars, maxChars).join('\n')
  let best: number | undefined
  let bestScore = Number.POSITIVE_INFINITY
  for (let i = 1; i < chars.length - 1; i++) {
    const prev = chars[i - 1] ?? ''
    const next = chars[i] ?? ''
    const strong = prev === '、' || prev === ' ' || prev === ':'
    const particle = !strong && phraseEnds.has(prev)
    const script =
      isKanjiChar(prev) && isHiraganaChar(next) && !phraseEnds.has(next)
    if (!strong && !particle && !script) continue
    if (noStart.has(next)) continue
    if (i > maxChars || chars.length - i > maxChars) continue
    const score =
      Math.abs(chars.length - 2 * i) + (strong ? -3 : particle ? 0 : 2)
    if (score < bestScore) {
      bestScore = score
      best = i
    }
  }
  if (best === undefined) return greedyLines(chars, maxChars).join('\n')
  return `${chars.slice(0, best).join('').trimEnd()}\n${chars.slice(best).join('')}`
}
