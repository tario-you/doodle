// Writes read words again in clean letters, with the pen's own kind of line. The letters are a font made for pen plotters,
// so each is a few lines down its middle. A word is only written again when it looks like the ink it stands for.

const sum = (list, f) => list.reduce((n, x) => n + f(x), 0)
const median = list => [...list].sort((a, b) => a - b)[list.length >> 1] ?? 0
const span = points => { let l = Infinity, r = -Infinity; for (const [x] of points) { l = Math.min(l, x); r = Math.max(r, x) } return { l, r, x: (l + r) / 2 } }

/// The font's letters: how wide, and their lines, with the baseline at 0 and small letters 1 high.
export function letters(svg) {
  const at = (tag, name) => tag.match(new RegExp(`\\b${name}="([^"]*)"`))?.[1], made = new Map()
  const plain = t => t.replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16))).replace(/&(\w+);/g, (_, n) => ({ apos: "'", quot: '"', lt: '<', gt: '>', amp: '&' })[n])
  for (const [tag] of svg.matchAll(/<glyph [^>]*>/g)) {
    const lines = []
    for (const [, step, rest] of (at(tag, 'd') ?? '').matchAll(/([MLC])([^MLC]*)/g)) {
      const v = rest.trim().split(/[\s,]+/).map(Number)
      if (step === 'M') lines.push([[v[0], v[1]]])
      else if (step === 'L') lines.at(-1).push([v[0], v[1]])
      else {
        const [x, y] = lines.at(-1).at(-1)
        for (let i = 1; i <= 8; i++) { const t = i / 8, u = 1 - t; lines.at(-1).push([0, 1].map(k => u ** 3 * [x, y][k] + 3 * u * u * t * v[k] + 3 * u * t * t * v[2 + k] + t ** 3 * v[4 + k])) }
      }
    }
    made.set(plain(at(tag, 'unicode') ?? ''), { width: +at(tag, 'horiz-adv-x'), lines })
  }
  const x = -Math.min(...made.get('x').lines.flat().map(p => -p[1]))
  for (const g of made.values()) { g.width /= x; g.lines = g.lines.map(l => l.map(([px, py]) => [px / x, -py / x])) }
  return made
}

/// A word's lines, from x = 0. Undefined when the font lacks one of its letters.
function write(text, font) {
  const lines = []
  let x = 0
  for (const c of text.replace(/[’‘]/g, "'").replace(/[“”]/g, '"')) {
    const g = font.get(c)
    if (!g) return
    for (const l of g.lines) lines.push(l.map(([px, py]) => [x + px, py]))
    x += g.width
  }
  const { l, r } = span(lines.flat())
  return lines.length ? { lines: lines.map(line => line.map(([px, py]) => [px - l, py])), width: r - l } : undefined
}

/// What a word looks like from left to right: for each narrow column with ink, how much is at each height.
const HIGH = 11
function columns(lines, height, base) {
  const made = new Map()
  for (const line of lines) for (let i = 0; i < line.length; i++) {
    const [ax, ay] = line[Math.max(0, i - 1)], [bx, by] = line[i], n = Math.ceil(Math.hypot(bx - ax, by - ay) / (0.06 * height)) || 1
    for (let k = 1; k <= n; k++) {
      const at = Math.floor((ax + (bx - ax) * k / n) / height / 0.12), y = ((ay + (by - ay) * k / n - base) / height + 2.2) * 3
      if (!made.has(at)) made.set(at, new Float32Array(HIGH))
      for (let j = Math.max(0, Math.floor(y) - 1); j <= Math.min(HIGH - 1, Math.floor(y) + 1); j++) made.get(at)[j] = Math.max(made.get(at)[j], 1 - Math.abs(j + 0.5 - y) / 1.5)
    }
  }
  return [...made].sort((a, b) => a[0] - b[0]).map(c => c[1])
}
/// How far two words' looks are apart, when each may be stretched along the line as handwriting is.
function apart(a, b) {
  if (!a.length || !b.length) return Infinity
  let last = null
  for (let i = 0; i < a.length; i++) {
    const now = new Float32Array(b.length)
    for (let j = 0; j < b.length; j++) {
      let d = 0, ink = 0
      for (let k = 0; k < HIGH; k++) { d += Math.abs(a[i][k] - b[j][k]); ink += Math.max(a[i][k], b[j][k]) }
      d /= Math.max(ink, 1)
      const before = i || j ? Math.min(i && j ? last[j - 1] : Infinity, i ? last[j] + 0.15 : Infinity, j ? now[j - 1] + 0.15 : Infinity) : 0
      now[j] = d + before
    }
    last = now
  }
  return last.at(-1) / Math.max(a.length, b.length)
}

/// Quotes stay as they are drawn. The reader's usual slips: small and capital letters mixed up inside a word, as in SloP, and an i without its dot.
const mended = t => (/[a-z]/.test(t) && /.[A-Z]/.test(t) ? t[0] + t.slice(1).toLowerCase() : t).replace(/^['"“”‘’]+(?=\w)|["“”]+$/g, '').replace(/^([l1I|]\.?|i)e\.$|^[l1I|]\.e$/, 'i.e.')
const lower = w => w.text.toLowerCase()

/// Takes a page's lines [{ H, base, strokes: [{ id, points }] }] and the readings of each, and gives the words to write again:
/// { words: [{ text, ids, lines }], moves: [[id, by]] }. What cannot be read for sure is in no word and stays as it was written;
/// it only moves along to make room.
/// Where two real words are close, `choose` may say which makes sense: from [{ line, options }] to [option or null].
export async function neat(page, readings, font, choose = async () => []) {
  const lines = page.map((line, i) => candidates(line, readings[i] ?? [], font)).filter(Boolean)
  // A word that was read well in one place is likely in another, as slop is after non-slop.
  const seen = new Set()  // its parts
  for (const line of lines) weigh(line, seen)
  for (const line of lines) for (const w of line.tries) if (w.word && w.share > 0.75 && w.votes > 1) for (const part of lower(w).match(/[a-z']{3,}/g) ?? []) seen.add(part)
  for (const line of lines) weigh(line, seen)
  const asks = lines.flatMap(doubts), answers = asks.length ? await choose(asks.map(({ line, options }) => ({ line, options: options.map(w => w.text) }))) : []
  asks.forEach(({ options }, i) => { const w = options.find(w => w.text === answers[i]); if (w && options.every(o => w.far <= o.far)) w.good = 0.1 })  // and it looks right too
  const done = lines.map(set)
  return { words: done.flatMap(d => d.words), moves: new Map(done.flatMap(d => d.moves)) }
}

/// The words a line may hold, with the ink of each and how far it is from the word's look.
function candidates({ H, base, strokes }, readings, font) {
  const marks = strokes.map(s => ({ ...s, ...span(s.points), t: Math.min(...s.points.map(p => p[1])), b: Math.max(...s.points.map(p => p[1])) })).sort((a, b) => a.x - b.x)
  // The same word in the same place, read more than once, is one candidate.
  const words = []
  for (const line of readings) for (const w of line) {
    const text = mended(w.text), same = words.find(o => o.text === text && over(o, w) > 0.6 * (w.to - w.from))
    if (same) same.votes += w.sure
    else words.push({ ...w, text, word: w.word || text === 'i.e.', votes: w.sure })
  }
  for (const w of words) {
    w.made = write(w.text, font)
    w.marks = marks.filter(m => m.x > w.from - 0.2 * H && m.x < w.to + 0.2 * H)
  }
  const tries = words.filter(w => w.made && w.marks.length)
  if (!tries.some(w => w.word && /[a-z]{3}/i.test(w.text) && w.votes > 1)) return null  // a formula, or not writing
  // The size of the letters that fits this line's best-read words.
  const sure = tries.filter(w => w.word).sort((a, b) => b.votes * b.text.length - a.votes * a.text.length).slice(0, 4)
  const look = (w, size, some = w.marks) => apart(columns(some.map(m => m.points), size, base), w.looks ??= columns(w.made.lines, 1, 0))
  let size = H, least = Infinity
  for (const k of [0.65, 0.75, 0.85, 0.95, 1.05, 1.15, 1.25]) {
    const far = sum(sure, w => look(w, k * H)) * (1 + 0.3 * Math.abs(k - 0.95))
    if (far < least) { least = far; size = k * H }
  }
  for (const w of tries) {
    w.far = look(w, size)
    // A bracket or a quote beside the word is not part of it: narrow, and either from above the letters to below the line, or up above.
    for (const end of [0, -1]) {
      const m = w.marks.at(end), less = w.marks.filter(o => o !== m), letter = w.text.at(end)
      const tall = m.b - m.t > 1.5 * size && m.b > base + (/[bdfhklt1!I]/.test(letter) ? 0.3 : 0.12) * size && !/[()/fgjpqy]/.test(letter)
      const high = m.b < base - 0.9 * size && !/["'tijx!]/.test(letter) && less.every(o => gap(o, m) > 0)
      if (!less.length || m.r - m.l > 0.8 * size || !tall && !high) continue
      w.marks = less
      w.far = look(w, size)
    }
  }
  return { H, base, marks, size, tries }
}
const gap = (a, b) => Math.max(a.l, b.l) - Math.min(a.r, b.r)
const over = (a, b) => Math.min(a.to, b.to) - Math.max(a.from, b.from)

/// How far each word is ahead of all else read in its place: by its readings, then by its look, and real words before others.
function weigh({ H, size, tries }, seen) {
  for (const w of tries) {
    const rivals = tries.filter(o => over(o, w) > 0.5 * Math.min(o.to - o.from, w.to - w.from)), best = Math.min(...rivals.map(o => o.far))
    const usual = o => { const parts = lower(o).match(/[a-z']+/g); return parts?.some(p => p.length > 3) && parts.every(p => seen.has(p)) }
    const weight = o => o.votes * (o.word ? 1 : 0.15) * Math.exp(-10 * (o.far - best)) * (usual(o) ? 8 : 1)
    w.share = sum(rivals.filter(o => lower(o) === lower(w)), weight) / sum(rivals, weight)
    // A lone letter right beside it was read apart from its word, as in "nove l".
    const torn = tries.some(o => /^[a-z0-9|]$/i.test(o.text) && !o.word && over(o, w) < 0 && over(o, w) > -1.5 * H && o.votes > 0.25 * w.votes)
    w.fits = w.word && !torn && w.votes > 0.4 && w.far < (w.text.length < 2 ? 0.5 : 0.72)
    // Most of what was read here are real words, so the right one is likely among them.
    w.clear = sum(rivals.filter(o => o.word), o => o.votes) > 0.7 * sum(rivals, o => o.votes)
    // Between a small and a capital letter, small is likelier after other words.
    const small = /^[a-z]/.test(w.text) && tries.some(o => o.word && o.to < w.from + 0.2 * H) ? 2 : 1
    w.good = w.fits && w.share > 0.68 ? w.share - 0.5 + 0.2 * small * weight(w) / sum(rivals, weight) : -1
  }
  neat.log?.(H, size / H, tries)
}

/// The places in a line where two or three real words are nearly as likely, with the rest of the line around them.
function doubts({ tries }) {
  const known = tries.filter(w => w.good > 0), asks = []
  for (const w of tries.filter(w => w.fits && w.clear && w.good <= 0 && w.share > 0.3).sort((a, b) => b.share - a.share)) {
    if ([...known, ...asks.flatMap(a => a.options)].some(o => over(o, w) > 0.5 * Math.min(o.to - o.from, w.to - w.from))) continue
    const options = tries.filter(o => o.fits && o.share > 0.3 && over(o, w) > 0.5 * Math.min(o.to - o.from, w.to - w.from))
      .sort((a, b) => b.votes - a.votes).filter((o, i, all) => all.findIndex(p => lower(p) === lower(o)) === i)
    const whole = options.filter(o => !options.some(p => p !== o && lower(p).startsWith(lower(o))))  // widely, not wide
    if (options.length > 1) whole.length > 1 ? asks.push({ options: whole, at: w.from }) : whole[0].good = 0.1
  }
  return asks.map(({ options, at }) => ({ options, line: [...known.map(w => [w.from, w.text]), [at, '___']].sort((a, b) => a[0] - b[0]).map(w => w[1]).join(' ') }))
}

function set({ base, size, marks, tries }) {
  // The best words that do not share ink.
  const best = [{ score: 0, words: [] }]
  for (const w of tries.filter(w => w.good > 0).sort((a, b) => a.to - b.to)) {
    const ids = new Set(w.marks.map(m => m.id))
    const before = best.filter(b => !b.words.some(o => o.marks.some(m => ids.has(m.id)))).reduce((a, b) => b.score > a.score ? b : a)
    best.push({ score: before.score + w.good * w.marks.length, words: [...before.words, w] })
  }
  let chosen = best.reduce((a, b) => b.score > a.score ? b : a).words
  // Letters left over right beside a word belong to it, so it is only part of a longer one, as wide is of widely.
  const used = new Set(chosen.flatMap(w => w.marks.map(m => m.id)))
  const loose = marks.filter(m => !used.has(m.id) && m.b - m.t > 0.5 * size && m.b - m.t < 1.5 * size && m.b > base - 0.3 * size)
  chosen = chosen.filter(w => { const l = Math.min(...w.marks.map(m => m.l)), r = Math.max(...w.marks.map(m => m.r)); return !loose.some(m => Math.max(l - m.r, m.l - r) < 0.3 * size) })
  if (!chosen.length) return { words: [], moves: [] }
  // One size and one width for the line. Each word starts where it did, or after what comes before it; so does ink that stays.
  const fill = median(chosen.map(w => (Math.max(...w.marks.map(m => m.r)) - Math.min(...w.marks.map(m => m.l))) / w.made.width))
  size = Math.min(size, fill / 0.85)  // narrow writing gets smaller letters, so that it does not run into what is beside it
  const wide = Math.max(0.9, Math.min(1.2, fill / size))
  const taken = new Set(chosen.flatMap(w => w.marks.map(m => m.id))), items = chosen.map(w => ({ w, l: Math.min(...w.marks.map(m => m.l)), long: w.made.width * size * wide }))
  for (const m of marks) if (!taken.has(m.id)) {
    const word = items.at(-1)
    if (word?.stay && gap(m, word) < 0.5 * size) { word.stay.push(m); word.r = Math.max(word.r, m.r); word.l = Math.min(word.l, m.l) } else items.push({ stay: [m], l: m.l, r: m.r })
  }
  items.sort((a, b) => a.l - b.l)
  const words = [], moves = []
  let end = -Infinity, before = null
  items.forEach((i, n) => {
    const space = before && (before.w && i.w ? 0.8 : 0.3) * size
    if (i.stay) {
      const by = before?.w ? Math.max(0, end + space - i.l) : 0
      if (by) for (const m of i.stay) moves.push([m.id, by])
      end = Math.max(end, i.r + by)
    } else {
      const { made, marks, text } = i.w, at = before ? Math.max(i.l, end + space) : i.l
      // No further than the word went before, nor into what comes next, but never squeezed out of shape.
      const next = items.slice(n + 1).find(o => o.l > i.l + 0.5 * i.long), room = Math.min(Math.max(...marks.map(m => m.r)) + 0.3 * size, next ? next.l - (next.w ? 0.8 : 0.3) * size : Infinity) - at
      const across = size * Math.min(wide, Math.max(0.85, room / (made.width * size)))
      end = at + made.width * across
      words.push({ text, ids: marks.map(m => m.id), lines: made.lines.map(l => dense(l.map(([x, y]) => [at + x * across, base + y * size]), 0.08 * size)) })
    }
    before = i
  })
  return { words, moves }
}

/// The same line with points close together, as a pen gives them, so that the editor's smoothing keeps its shape.
function dense(line, step) {
  const made = [line[0]]
  for (let i = 1; i < line.length; i++) {
    const [ax, ay] = line[i - 1], [bx, by] = line[i], n = Math.ceil(Math.hypot(bx - ax, by - ay) / step) || 1
    for (let k = 1; k <= n; k++) made.push([ax + (bx - ax) * k / n, ay + (by - ay) * k / n])
  }
  return made
}
