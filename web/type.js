// Turns read lines into typed ones. The Mac reads each line a few times (Reader.swift); here the words are picked that most
// readings agree on, that are real words and that look like the ink. To compare looks, words are drawn in the plain letters of
// a font made for pen plotters.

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

/// Takes a page's lines [{ H, base, strokes: [{ id, points, color }] }], the readings of each, and the strokes in no line. Gives
/// the text to type: [{ text, x, base, size, width, color, ids }], where size is how high small letters are and ids are the
/// strokes it stands for. A line without a word in it, such as a formula, is left out.
/// Where two real words are close, `choose` may say which makes sense: from [{ line, options }] to [option or null].
export async function type(page, readings, alone, font, choose = async () => []) {
  const all = page.map((line, i) => candidates(line, readings[i] ?? [], font)), lines = all.filter(Boolean)
  const few = page.filter((line, i) => !all[i] && line.strokes.length < 4).flatMap(line => line.strokes)  // quotes on their own, for one
  // A word that was read well in one place is likely in another, as slop is after non-slop.
  const seen = new Set()  // its parts
  for (const line of lines) weigh(line, seen)
  for (const line of lines) for (const w of line.tries) if (w.word && w.share > 0.75 && w.votes > 1) for (const part of lower(w).match(/[a-z']{3,}/g) ?? []) seen.add(part)
  for (const line of lines) weigh(line, seen)
  const asks = lines.flatMap(doubts), answers = asks.length ? await choose(asks.map(({ line, options }) => ({ line, options: options.map(w => w.text) }))) : []
  asks.forEach(({ options }, i) => { const w = options.find(w => w.text === answers[i]); if (w && options.every(o => w.far < o.far + 0.03)) { w.own += 0.5; w.share += 0.5 } })  // and it looks right too
  const runs = lines.flatMap(set)
  signs(runs, [...lines.flatMap(l => l.marks.filter(m => !l.used.has(m.id))), ...[...few, ...alone].map(mark)])
  return even(runs.map(typed))
}

const mark = s => ({ ...s, ...span(s.points), t: Math.min(...s.points.map(p => p[1])), b: Math.max(...s.points.map(p => p[1])) })

/// The words a line may hold, with the ink of each and how far it is from the word's look.
function candidates({ H, base, strokes }, readings, font) {
  const marks = strokes.map(mark).sort((a, b) => a.x - b.x)
  // The same word in the same place, read more than once, is one candidate.
  const words = []
  for (const line of readings) for (const w of line) {
    const text = mended(w.text), same = words.find(o => o.text === text && over(o, w) > 0.6 * (w.to - w.from))
    if (same) same.votes += w.sure
    else words.push({ ...w, text, word: w.word || text === 'i.e.', votes: w.sure })
  }
  // What is no word may be a slip of one: read or written with a letter wrong.
  for (const w of [...words]) if (!w.word) (w.slips ?? []).forEach((slip, i) => {
    if (/^[A-Z]/.test(slip) && !/^[A-Z]/.test(w.text)) return  // a name
    const text = mended(slip), votes = w.votes * 0.3 / (i + 1), same = words.find(o => o.text === text && over(o, w) > 0.6 * (w.to - w.from))
    if (same) same.votes += votes
    else words.push({ ...w, text, word: true, slip: true, votes })
  })
  for (const w of words) {
    w.made = write(w.text, font)
    w.marks = marks.filter(m => m.x > w.from - 0.2 * H && m.x < w.to + 0.2 * H)
    // A word is in one colour. What is in another beside it is not part of it.
    const colors = Map.groupBy(w.marks, m => m.color), most = [...colors].sort((a, b) => b[1].length - a[1].length)[0]
    if (colors.size > 1) w.marks = most[1]
  }
  const tries = words.filter(w => w.made && w.marks.length)
  // A formula, or not writing.
  if (readings.filter(line => line.filter(w => /[=→#⇒<>]|\(\w\)|\w\(\w/.test(w.text)).length > 0).length > 0.4 * readings.length) return null
  if (!tries.some(w => w.word && /[a-z]{3}/i.test(w.text) && w.votes > 0.4)) return null
  // A word nobody knows but nearly every reading has is the writer's own.
  for (const w of tries) if (!w.word && /^[a-z]{5,}[.,!?]?$/i.test(w.text) && w.votes > 0.6 * sum(tries.filter(o => !o.slip && over(o, w) > 0.5 * (w.to - w.from)), o => o.votes)) w.word = w.sureOf = true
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
    const weight = o => o.votes * (o.word ? 1 : 0.15) * Math.exp(-10 * (o.far - best)) * (usual(o) ? 12 : 1)
    w.share = sum(rivals.filter(o => lower(o) === lower(w)), weight) / sum(rivals, weight)
    w.own = weight(w) / sum(rivals, weight)
    w.good = w.word && (w.share > 0.68 || w.sureOf)
  }
  type.log?.(H, size / H, tries)
}

/// The places in a line where a few real words are nearly as likely, with the rest of the line around them.
function doubts({ tries }) {
  const known = tries.filter(w => w.good), asks = []
  const there = (a, b) => over(a, b) > 0.5 * Math.min(a.to - a.from, b.to - b.from)
  for (const w of tries.filter(w => w.word && !w.good && w.share > 0.2).sort((a, b) => b.share - a.share)) {
    if ([...known, ...asks.flatMap(a => a.options)].some(o => there(o, w))) continue
    const options = tries.filter(o => o.word && o.share > 0.15 && there(o, w)).sort((a, b) => b.votes - a.votes)
      .filter((o, i, all) => all.findIndex(p => lower(p) === lower(o)) === i)
    const whole = options.filter(o => !options.some(p => p !== o && lower(p).startsWith(lower(o)))).slice(0, 4)  // widely, not wide
    if (whole.length > 1) asks.push({ options: whole, at: w.from })
    else if (options.length > 1) whole[0].own += 0.5
  }
  return asks.map(({ options, at }) => ({ options, line: [...known.map(w => [w.from, w.text]), [at, '___']].sort((a, b) => a[0] - b[0]).map(w => w[1]).join(' ') }))
}

/// The line's best words, all of its ink among them if it can be, in runs: a wide gap or another colour starts a new one.
function set(line) {
  const { H, base, size, marks, tries } = line, best = [{ score: 0, words: [] }]
  for (const w of [...tries].sort((a, b) => a.to - b.to)) {
    const ids = new Set(w.marks.map(m => m.id))
    const before = best.filter(b => !b.words.some(o => o.marks.some(m => ids.has(m.id)))).reduce((a, b) => b.score > a.score ? b : a)
    const small = /^[a-z]/.test(w.text) && tries.some(o => o.word && o.to < w.from + 0.2 * H) ? 1.5 : 1  // a small letter is likelier after other words
    best.push({ score: before.score + (0.25 + w.share + 0.3 * small * w.own) * w.marks.length - 1, words: [...before.words, w] })
  }
  const words = best.reduce((a, b) => b.score > a.score ? b : a).words.sort((a, b) => a.from - b.from)
  // A capital inside a line is mostly a small letter written large.
  words.forEach((w, i) => {
    if (!i || !/^[COPSUVWXZ][a-z]/.test(w.text) || /[.!?]$/.test(words[i - 1].text)) return
    const small = w.text[0].toLowerCase() + w.text.slice(1)
    if (tries.some(o => o.text === small && over(o, w) > 0 && o.votes > 0.15 * w.votes)) words[i] = { ...w, text: small }
  })
  line.used = new Set(words.flatMap(w => w.marks.map(m => m.id)))
  const runs = []
  for (const w of words) {
    const l = Math.min(...w.marks.map(m => m.l)), r = Math.max(...w.marks.map(m => m.r)), color = w.marks[w.marks.length >> 1].color, run = runs.at(-1)
    const word = { text: w.text, l, r }, ids = w.marks.map(m => m.id)
    if (run && run.color === color && l - run.r < 3.2 * H) { run.words.push(word); run.ids.push(...ids); run.r = Math.max(run.r, r) }
    else runs.push({ words: [word], ids, l, r, base, size, color })
  }
  return runs
}

/// Quotes, brackets, dots and dashes are drawn beside words and seldom read with them, so they are told by their shape and place.
function signs(runs, marks) {
  const left = new Set(marks)
  const near = (m, reach, fits) => runs.flatMap(run => run.words.map(word => ({ run, word, off: Math.max(0, gap(m, word)) })))
    .filter(({ run, off }) => off < reach * run.size && fits(run))
    .sort((a, b) => a.off + 0.5 * Math.abs(m.b - a.run.base) - b.off - 0.5 * Math.abs(m.b - b.run.base))[0]
  const add = (at, m, text, before) => {
    at.word.text = before ? text + at.word.text : at.word.text + text
    at.run.ids.push(...m.ids)
    at.run.l = Math.min(at.run.l, m.l); at.run.r = Math.max(at.run.r, m.r)
    for (const o of m.of) left.delete(o)
  }
  // Small strokes up above the letters: the dot of an i when over a word, or the strokes of a quote.
  const high = (m, run) => m.b < run.base - 0.6 * run.size && m.t > run.base - 3.6 * run.size && m.b - m.t < 1.2 * run.size && m.r - m.l < Math.max(0.9 * (m.b - m.t), 0.5 * run.size)
  const quotes = []
  for (const m of marks) {
    const at = near(m, 2.6, run => high(m, run))
    if (!at) continue
    const pair = quotes.find(q => q.at.run === at.run && gap(q, m) < 0.8 * at.run.size && Math.abs(q.b - m.b) < 0.9 * at.run.size)
    if (pair) { pair.of.push(m); pair.ids.push(m.id); pair.l = Math.min(pair.l, m.l); pair.r = Math.max(pair.r, m.r); pair.x = (pair.l + pair.r) / 2 }
    else quotes.push({ ...m, at, of: [m], ids: [m.id] })
  }
  const inside = q => q.at.run.words.find(w => q.x > w.l && q.x < w.r)
  for (const q of quotes.filter(q => q.of.length < 2 && (inside(q) || q.b - q.t < 0.3 * q.at.run.size))) inside(q) && add({ run: q.at.run, word: inside(q) }, q, '', false)
  for (const run of runs) {
    const some = quotes.filter(q => q.at.run === run && left.has(q.of[0]) && (q.of.length > 1 || q.b - q.t >= 0.3 * run.size)).sort((a, b) => a.x - b.x)
    const closest = (q, side) => run.words.reduce((a, b) => Math.abs(b[side] - q.x) < Math.abs(a[side] - q.x) ? b : a)
    some.forEach((q, i) => {
      const next = closest(q, 'l'), last = closest(q, 'r'), opens = some.length > 1 ? i % 2 === 0 : Math.abs(next.l - q.x) < Math.abs(last.r - q.x)
      add({ run, word: opens ? next : last }, q, '"', opens)
    })
  }
  for (const m of left) {
    const h = m.b - m.t, w = m.r - m.l, [a, z] = [m.points[0], m.points.at(-1)], one = { ...m, of: [m], ids: [m.id] }
    // How far the middle of the stroke bends to the right of its ends.
    const middle = m.points.filter(p => Math.abs(p[1] - (m.t + m.b) / 2) < 0.25 * h), bend = sum(middle, p => p[0]) / (middle.length || 1) - (a[0] + z[0]) / 2
    const bracket = near(m, 1.2, run => h > 1.5 * run.size && h < 5 * run.size && w < 0.6 * h && Math.abs(bend) > 0.08 * h && m.b > run.base - 0.5 * run.size && m.b < run.base + 1.5 * run.size)
    if (bracket) {
      const opens = bend < 0, side = near(m, 1.2, run => run === bracket.run) , word = opens ? bracket.run.words.find(o => o.l > m.x - 0.4 * bracket.run.size) : bracket.run.words.findLast(o => o.r < m.x + 0.6 * bracket.run.size)
      add({ run: bracket.run, word: word ?? side.word }, one, opens ? '(' : ')', opens)
      continue
    }
    const dot = near(m, 1, run => h < 0.35 * run.size && w < 0.35 * run.size && m.b < run.base + 0.4 * run.size && m.b > run.base - 0.9 * run.size)
    if (dot) add(dot, one, dot.word.r < m.x && /\w$/.test(dot.word.text) ? '.' : '', false)
  }
}

/// A run as it is typed: the height of its letters and how wide the ink was.
const typed = ({ words, ids, l, r, base, size, color }) => ({ text: words.map(w => w.text).join(' '), x: l, base, size, width: r - l, color, ids })

/// Lines of nearly one size get one size.
function even(texts) {
  let group = []
  const close = () => { const size = median(group.map(t => t.size)); for (const t of group) t.size = size; group = [] }
  for (const t of [...texts].sort((a, b) => a.size - b.size)) {
    if (group.length && t.size > 1.35 * group[0].size) close()
    group.push(t)
  }
  close()
  // Lines right under each other keep room for their tails and tops.
  const down = [...texts].sort((a, b) => a.base - b.base)
  down.forEach((t, i) => {
    for (const o of down.slice(0, i)) {
      const need = 2.5 * Math.max(t.size, o.size), off = t.base - o.base
      if (Math.min(t.x + t.width, o.x + o.width) > Math.max(t.x, o.x) && off > 0.8 * t.size && off < need) t.base = o.base + need
    }
  })
  return texts
}
