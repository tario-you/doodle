// Straightens handwriting: finds the written lines, turns each level, stands the letters upright, sets them on one
// baseline and tidies lines that belong together. It moves the pen's own points, so it stays the writer's hand.
// Lines are found as in docstrum (O'Gorman 1993), from the angle between neighbouring letters, helped by the order in which
// they were written. Slant is the usual shear for handwriting recognition, from the direction of the upright strokes.

const median = list => { const s = [...list].sort((a, b) => a - b); return s.length ? s[s.length >> 1] : 0 }
function weighted(pairs) {  // the weighted median of [value, weight]
  const s = [...pairs].sort((a, b) => a[0] - b[0]), half = s.reduce((n, p) => n + p[1], 0) / 2
  let n = 0
  for (const [value, weight] of s) if ((n += weight) >= half) return value
  return 0
}
const sum = (list, f) => list.reduce((n, x) => n + f(x), 0)
const turned = (points, angle, [cx, cy] = [0, 0]) => {
  const c = Math.cos(angle), s = Math.sin(angle)
  return points.map(([x, y]) => [cx + (x - cx) * c + (y - cy) * s, cy - (x - cx) * s + (y - cy) * c])
}
export function bounds(points) {
  let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity
  for (const [x, y] of points) { l = Math.min(l, x); t = Math.min(t, y); r = Math.max(r, x); b = Math.max(b, y) }
  return { l, t, r, b, w: r - l, h: b - t, x: (l + r) / 2, y: (t + b) / 2 }
}
const around = parts => bounds(parts.flatMap(p => [[p.box.l, p.box.t], [p.box.r, p.box.b]]))
const gap = (a, b) => Math.max(a.l, b.l) - Math.min(a.r, b.r)  // below 0 when one is over the other

const size = part => Math.max(part.box.h, part.box.w * 0.6)
const turn = (letter, f) => { for (const m of letter.marks) { m.points = f(m.points); m.box = bounds(m.points) } letter.box = around(letter.marks); letter.done?.push(f) }

const length = points => points.reduce((n, p, i) => i ? n + Math.hypot(p[0] - points[i - 1][0], p[1] - points[i - 1][1]) : 0, 0)

/// Marks each stroke with the size of the strokes written around it, and whether they are parts of characters, as in Chinese:
/// mostly straight, and stepping back as often as on. In Latin letters and formulas both are rare.
function look(marks) {
  const straight = marks.map(({ points: p }) => length(p) < 1.15 * Math.hypot(p.at(-1)[0] - p[0][0], p.at(-1)[1] - p[0][1]))
  marks.forEach((m, i) => {
    const from = Math.max(0, Math.min(i - 12, marks.length - 24)), near = marks.slice(from, from + 24), H = median(near.map(size))
    const back = near.filter((n, j) => j && n.box.x - near[j - 1].box.x < 0.25 * H).length / Math.max(1, near.length - 1)
    m.around = H
    m.part = near.length > 5 && back + straight.slice(from, from + 24).filter(Boolean).length / near.length > 0.7
  })
}

/// Marks that make one letter or sign: written close in time, and touching, or over each other like the parts of ! and =.
function letters(marks) {
  const parent = marks.map((_, i) => i), top = i => parent[i] === i ? i : (parent[i] = top(parent[i]))
  const few = marks.map(m => m.points.filter((_, i) => i % Math.ceil(m.points.length / 24) === 0 || i === m.points.length - 1))
  // Parts of characters go by nearness, and what is written over each other stays so: a character never comes apart.
  for (let i = 0; i < marks.length; i++) for (let j = i + 1; j < marks.length; j++) {
    const a = marks[i], b = marks[j], room = j < i + 9 ? 0.5 * Math.min(Math.max(a.around, size(a)), Math.max(b.around, size(b))) : 0
    if (!a.part || !b.part || gap(a.box, b.box) >= room) continue
    // A flat bar and what is right above or under it may be further apart, as in 云.
    const wide = Math.min(a.box.w, b.box.w), bar = Math.min(a.box.h / a.box.w, b.box.h / b.box.w) < 0.25 && -gap(a.box, b.box) > 0.4 * wide
    if (Math.max(a.box.t, b.box.t) - Math.min(a.box.b, b.box.b) < (bar && j < i + 6 ? Math.max(room, 0.9 * wide) : room)) parent[top(j)] = top(i)
  }
  for (let i = 0; i < marks.length; i++) for (let j = i + 1; j < Math.min(i + 7, marks.length); j++) {
    const a = marks[i].box, b = marks[j].box, small = Math.min(size(marks[i]), size(marks[j])), large = Math.max(size(marks[i]), size(marks[j]))
    if (Math.max(gap(a, b), Math.max(a.t, b.t) - Math.min(a.b, b.b)) > 0.5 * large) continue
    let near = Infinity
    for (const p of few[i]) for (const q of few[j]) near = Math.min(near, Math.hypot(p[0] - q[0], p[1] - q[1]))
    const under = Math.max(a.t, b.t) - Math.min(a.b, b.b) > -0.2 * small, thin = Math.min(a.w, b.w) < 0.25 * large
    const over = -gap(a, b) > 0.5 * Math.min(a.w, b.w) || thin && under && gap(a, b) < 0.1 * large
    if (near < 0.1 * small + 1 && -gap(a, b) > 0.25 * Math.min(a.w, b.w) || over && near < (under ? 0.4 * large : 0.15 * large)) parent[top(j)] = top(i)
  }
  const made = new Map()
  marks.forEach((m, i) => { const at = top(i); made.has(at) ? made.get(at).push(m) : made.set(at, [m]) })
  return [...made.values()].map(marks => ({ marks, box: around(marks) }))
}

/// The height of a line's writing: its taller letters, so that dots, bars and parts of characters do not count.
const tall = line => { const s = line.map(size).sort((a, b) => a - b); return s[Math.floor(s.length * 0.65)] }

/// The slope most neighbouring letters share.
function skew(all) {
  const angles = []
  for (const a of all) {
    const s = size(a), { x, y } = a.box  // a letter further off than 12 of this one's size is never near
    const near = all.filter(b => b.box.x > x && b.box.x < x + 12 * s && Math.abs(b.box.y - y) < 12 * s && size(b) < 3 * s && s < 3 * size(b))
      .map(b => [Math.hypot(b.box.x - a.box.x, b.box.y - a.box.y) / Math.max(size(a), size(b)), b])
      .filter(([d]) => d > 0.5 && d < 4).sort((p, q) => p[0] - q[0]).slice(0, 4)
    for (const [d, b] of near) angles.push([Math.atan2(b.box.y - a.box.y, b.box.x - a.box.x), Math.min(d, 3)])
  }
  let best = 0, most = -1
  for (let deg = -40; deg <= 40; deg++) {
    const at = deg * Math.PI / 180, score = sum(angles, ([a, w]) => w * Math.exp(-(((a - at) / 0.1) ** 2)))
    if (score > most) { most = score; best = at }
  }
  return best
}

/// The slope of one line, as rise over run, from pairs of its letters far enough apart to tell: their middles and their feet.
function slope(line, H) {
  const pairs = []
  for (const a of line) for (const b of line) {
    const d = b.box.x - a.box.x
    if (d > 1.2 * H) for (const k of ['y', 'b']) pairs.push([(b.box[k] - a.box[k]) / d, Math.min(d, 12 * H)])
  }
  return Math.max(-0.35, Math.min(0.35, weighted(pairs))) * Math.min(1, around(line).w / (3 * H)) * Math.min(1, (line.length - 1) / 4)
}

/// Letters to lines: runs written one after the other along a line, then runs that continue each other.
function lines(all) {
  // How far a letter or a run is off a line, by its middle or its feet, following the line's slope where it has one.
  const off = (line, part) => {
    const x = around(part).x, near = [...line].sort((a, b) => Math.abs(a.box.x - x) - Math.abs(b.box.x - x)).slice(0, 7), H = tall(near)
    const k = near.length > 3 ? slope(near, H) : 0
    return Math.min(...['y', 'b'].map(side => Math.abs(median(part.map(l => l.box[side])) -
      median(near.slice(0, 5).map(l => l.box[side] + k * Math.max(-4 * H, Math.min(4 * H, x - l.box.x)))))))
  }
  const runs = []
  let order = 0
  for (const letter of all) {
    // The last letter, not a dot put on it.
    const run = runs.at(-1), last = run && (run.slice(-4).findLast(l => size(l) > 0.4 * tall(run.slice(-5))) ?? run.at(-1)), H = run && Math.max(tall(run.slice(-5)), 0.7 * size(letter))
    const apart = run && gap(letter.box, last.box), on = run && letter.box.x > last.box.x - 1.5 * H
    const level = run && Math.min(letter.box.b, last.box.b) - Math.max(letter.box.t, last.box.t) > 0.3 * Math.min(letter.box.h, last.box.h)
    // The next letter of a word is beside the last one, however steep the line.
    if (run && on && (apart < 2.2 * H && off(run, [letter]) < 0.8 * H || apart < 0.8 * H && level && letter.box.x > last.box.x)) run.push(letter)
    else runs.push(Object.assign([letter], { from: order }))
    runs.at(-1).to = order++
  }
  // A run's box, its height and its largest letter, worked out once.
  const facts = run => run.facts ??= { box: around(run), H: tall(run), most: Math.max(...run.map(size)) }
  // What joining two runs costs, the first one written first. Infinity: they are not one line.
  const join = (p, q) => {
    const [a, b] = p.length >= q.length ? [p, q] : [q, p], { box: A, H: Ha, most } = facts(a), { box: B, H: Hb } = facts(b)
    const H = Math.max(Ha, Math.min(Hb, 1.5 * Ha))
    // Too far above or below for any slope to reach, as most of a page is.
    if (Math.max(A.t, B.t) - Math.min(A.b, B.b) > H + 1.4 * most) return Infinity
    // Written next, further along: most likely the same line. A dot or a bar may be added later, well above or below its middle.
    const next = p.to + 1 === q.from && facts(q).box.x > facts(p).box.r - H
    if (Hb > 2.5 * Ha || !next && b.length > 2 && Ha > 2.5 * Hb) return Infinity  // an arrow beside a word
    const apart = Math.max(0, Math.min(...b.map(m => Math.min(...a.map(n => gap(m.box, n.box))))))
    if (apart > (next ? 4 : 2.2) * H) return Infinity
    const far = off(a, b)
    if (far > (next ? 1 : b.length < 3 && apart < 0.8 * H ? 0.9 : 0.6) * H) return Infinity
    // Letters over letters are two lines, however near they are.
    const full = l => size(l) > 0.4 * H
    if (b.filter(full).filter(m => a.some(n => full(n) && -gap(m.box, n.box) > 0.5 * Math.min(m.box.w, n.box.w))).length > 1) return Infinity
    return (far + apart * 0.3) / H * (next ? 0.4 : 1)
  }
  // The cheapest two are joined first, then only what they made is compared anew. Runs stay in the order they were written.
  const pair = (p, q) => ({ p, q, cost: join(p, q) }), fits = pair => pair.cost < Infinity
  let pairs = runs.flatMap((p, i) => runs.slice(i + 1).map(q => pair(p, q)).filter(fits))
  while (pairs.length) {
    const { p, q } = pairs.reduce((a, b) => (b.cost - a.cost || b.p.from - a.p.from || b.q.from - a.q.from) < 0 ? b : a)
    const made = Object.assign([...p, ...q], { from: p.from, to: q.to })
    runs[runs.indexOf(p)] = made
    runs.splice(runs.indexOf(q), 1)
    pairs = pairs.filter(o => ![o.p, o.q].some(r => r === p || r === q))
    pairs.push(...runs.filter(r => r !== made).map(r => r.from < made.from ? pair(r, made) : pair(made, r)).filter(fits))
  }
  return runs
}

/// How far each letter of a level line sits from its baseline. Words are set as one, by the height most of their feet share.
function feet(line, H) {
  // What is above each other moves as one, such as an i and its dot or the parts of a character.
  const stacks = [], words = [], off = new Map()
  for (const letter of [...line].sort((a, b) => a.box.l - b.box.l)) {
    const stack = stacks.at(-1)
    const beside = stack && Math.min(stack.box.b, letter.box.b) - Math.max(stack.box.t, letter.box.t) > 0.3 * Math.min(stack.box.h, letter.box.h)
    if (stack && !beside && -gap(stack.box, letter.box) > 0.5 * Math.min(stack.box.w, letter.box.w)) { stack.of.push(letter); stack.box = around(stack.of) }
    else stacks.push({ of: [letter], box: letter.box })
  }
  const sorted = stacks
  for (const letter of sorted) {
    const word = words.at(-1)
    word && letter.box.l - Math.max(...word.map(l => l.box.r)) < 0.7 * H ? word.push(letter) : words.push([letter])
  }
  // A word may still climb on a level line, so it is levelled by its own letters first.
  const long = word => word.filter(l => l.box.h > 0.45 * H).length > 4 && !word[0].of[0].marks[0].part
  for (const word of words) {
    const k = long(word) ? slope(word, H) : 0, x = around(word).x
    for (const l of word) { l.rise = k * (l.box.x - x); l.foot = l.box.b - l.rise }
  }
  for (const word of words) {
    const stands = sorted.filter(l => l.box.h > 0.45 * H).map(l => [l.foot, word.includes(l) ? 1 : (long(word) ? 0.1 : 0.6) * Math.exp(-Math.abs(gap(l.box, around(word))) / (4 * H))])
    let base = Math.max(...word.map(l => l.foot)), most = -1
    for (const [y] of stands) {
      const score = sum(stands, ([b, w]) => w * Math.exp(-(((b - y) / (0.18 * H)) ** 2)))
      if (score > most) { most = score; base = y }
    }
    for (const l of word) for (const letter of l.of) off.set(letter, base + l.rise + (l.box.h > 0.45 * H && Math.abs(l.foot - base) < 0.25 * H ? l.foot - base : 0))
  }
  return off
}

/// How far from upright the upright strokes lean, as x over y.
function lean(marks, near = 0, reach = 0.9) {
  const parts = []
  // In characters 丿 and 乀 lean by design, so only strokes near upright tell.
  for (const { points, part } of marks) for (let i = 3; i < points.length; i += 3) {
    const dx = points[i][0] - points[i - 3][0], dy = points[i][1] - points[i - 3][1], long = Math.hypot(dx, dy)
    if (Math.abs(dy) > 0.5 && Math.abs(dx / dy - near) < reach && !(part && Math.abs(dx / dy) > 0.35)) parts.push([dx / dy, long])
  }
  return { lean: weighted(parts), ink: sum(parts, p => p[1]) }
}

/// Takes [{ id, points: [[x, y], ...] }] in the order they were written; gives back Map(id => points) for what moved, and its lines as `lines`.
export function straighten(strokes) {
  const drawn = strokes.map(s => ({ id: s.id, points: s.points, box: bounds(s.points) }))
  if (!drawn.length) return Object.assign(new Map(), { lines: [] })
  // Underlines, boxes and long arrows are drawings: far larger than the writing, or long and straight. They stay.
  look(drawn)
  const common = tall(drawn), across = m => Math.hypot(m.box.w, m.box.h)
  const all = letters(drawn.filter(m => m.part || size(m) < 6 * common && (across(m) < 4 * common || length(m.points) > 1.5 * across(m))))
  // Characters are few and large, too few to tell a page's angle from; each of their lines still tells its own.
  const usual = 2 * drawn.filter(m => m.part).length > drawn.length ? 0 : skew(all)
  for (const l of all) turn(l, p => turned(p, usual))

  const rows = [], alone = [], usualH = tall(all)
  for (const l of all) { l.from = [l.box.x, l.box.y]; l.was = l.box; l.done = [] }
  for (const line of lines(all)) {
    const H = median(line.map(size))  // small letters stand on the line as much as tall ones
    // One or two tall signs on their own are an arrow or a drawing, and dots alone are nothing to set.
    if (line.length < 3 && (sum(line, l => l.marks.length) < 3 && around(line).h > 2 * usualH || H < 0.3 * usualH) || H < 2) { alone.push({ marks: line.flatMap(l => l.marks), box: around(line) }); continue }
    rows.push({ line, H })
  }
  for (const row of rows) {
    const { x, y } = around(row.line), angle = Math.atan(slope(row.line, row.H))
    for (const l of row.line) turn(l, p => turned(p, angle, [x, y]))
  }

  // Upright. A line leans much as the page does; one with a lot of upright ink may say so itself.
  const marks = row => row.line.flatMap(l => l.marks), every = rows.flatMap(marks)
  const page = lean(every, lean(every).lean, 0.6).lean
  for (const row of rows) {
    const own = lean(marks(row), page, 0.6), trust = Math.min(1, own.ink / (30 * row.H))
    const by = page + Math.max(-0.25, Math.min(0.25, own.lean - page)) * trust, { y } = around(row.line)
    for (const l of row.line) turn(l, p => p.map(([px, py]) => [px - (py - y) * by, py]))
  }

  // One baseline.
  for (const row of rows) {
    const off = feet(row.line, row.H)
    row.base = median([...off.values()])
    for (const [l, y] of off) turn(l, p => p.map(([px, py]) => [px, py - y + row.base]))
    row.box = around(row.line)
  }

  // A line goes on after a wide gap: what was written right after it, further along and not much higher or lower.
  const order = new Map(drawn.map((m, i) => [m, i]))
  for (const row of rows) { const at = marks(row).map(m => order.get(m)); row.first = Math.min(...at); row.last = Math.max(...at) }
  rows.sort((a, b) => a.first - b.first)
  for (let i = 0; i + 1 < rows.length;) {
    // A quote opens between them: it goes along with what it is on.
    const quote = i + 2 < rows.length && rows[i + 1].H < 0.6 * Math.min(rows[i].H, rows[i + 2].H) && rows[i + 1].line.length < 3 ? rows[i + 1] : null
    const a = rows[i], b = rows[quote ? i + 2 : i + 1], H = Math.max(a.H, b.H), apart = b.box.l - a.box.r
    if (b.first - a.last > 4 || apart < -H || apart > 6 * H || Math.abs(b.base - a.base) > 2.5 * H || Math.max(a.H, b.H) > 1.6 * Math.min(a.H, b.H)) { i++; continue }
    for (const l of [...b.line, ...quote?.line ?? []]) turn(l, p => p.map(([x, y]) => [x, y + a.base - b.base]))
    const line = [...a.line, ...quote?.line ?? [], ...b.line]
    rows.splice(i, quote ? 3 : 2, { line, H: median(line.map(size)), base: a.base, box: around(line), first: a.first, last: b.last })
  }

  // Back to the page: lines that stand under each other turn together, so they keep their order and their places.
  const blocks = []
  for (const row of [...rows].sort((a, b) => a.box.t - b.box.t)) {
    const near = blocks.filter(block => block.some(r => -gap(r.box, row.box) > Math.min(0.3 * Math.min(r.box.w, row.box.w), 2 * Math.max(r.H, row.H)) && row.box.t - r.box.b < 1.3 * Math.max(r.H, row.H)))
    for (const block of near) blocks.splice(blocks.indexOf(block), 1)
    blocks.push([...near.flat(), row])
  }
  for (const block of blocks) {
    const box = around(block), [[x, y]] = turned([[box.x, box.y]], -usual)
    for (const row of block) row.go = [x - box.x, y - box.y]
    // Starts that nearly line up do, and no line sits on the one above it.
    const rest = [...block].sort((a, b) => a.box.l - b.box.l)
    while (rest.length) {
      const edge = rest[0].box.l, group = []
      for (const r of rest) if (!group.length || r.box.l - edge < 1.5 * r.H && group.every(g => Math.min(g.box.b, r.box.b) - Math.max(g.box.t, r.box.t) < 0.4 * r.box.h)) group.push(r)
      const left = median(group.map(r => r.box.l))
      for (const r of group) { r.go[0] += left - r.box.l; rest.splice(rest.indexOf(r), 1) }
    }
    let above = []
    for (const row of [...block].sort((a, b) => a.base - b.base)) {
      const over = above.filter(r => -gap(r.box, row.box) > 0)
      const need = Math.max(0, ...over.map(r => r.box.b + r.go[1] + 0.35 * Math.min(r.H, row.H) - row.box.t - row.go[1]))
      row.go[1] += need
      above.push(row)
    }
  }
  const out = new Map()
  // The lines themselves, for reading them: their strokes, their letters' size, and where they stand.
  out.lines = rows.map(row => ({ ids: marks(row).map(m => m.id), H: row.H, base: row.base + row.go[1], characters: marks(row).filter(m => m.part).length > row.line.length / 2 }))
  for (const row of rows) for (const m of marks(row)) out.set(m.id, m.points.map(([x, y]) => [x + row.go[0], y + row.go[1]]))
  // A dot, a quote or an arrow on its own goes along with the letter it is nearest to.
  const set = rows.flatMap(row => row.line.map(l => ({ l, row })))
  for (const sign of alone) {
    const away = ({ l }) => Math.hypot(Math.max(0, gap(l.was, sign.box)), Math.max(0, Math.max(l.was.t, sign.box.t) - Math.min(l.was.b, sign.box.b)))
    const near = set.reduce((a, b) => a && away(a) <= away(b) ? a : b, null)
    if (!near || away(near) > 2 * near.row.H) continue
    const on = near.row.go
    if (size(sign) < near.row.H) {  // a small one turns with its line
      for (const m of sign.marks) out.set(m.id, near.l.done.reduce((p, f) => f(p), m.points).map(([x, y]) => [x + on[0], y + on[1]]))
      continue
    }
    // An arrow may point from one line to another: it goes where it has the most room, along with one or between two.
    const back = sign.marks.map(m => turned(m.points, -usual)), dots = back.flat().filter((_, i, all) => i % Math.ceil(all.length / 40) === 0)
    const by = new Map()
    for (const at of [...set].sort((a, b) => away(a) - away(b))) if (away(at) <= 2 * at.row.H && !by.has(at.row)) {
      const [x, y] = turned([at.l.from], -usual)[0]
      by.set(at.row, [at.l.box.x + at.row.go[0] - x, at.l.box.y + at.row.go[1] - y])
    }
    const [one, two = [0, 0]] = [...by.values()]
    let best = null
    for (const go of [...by.values(), [0, 0], ...[0.25, 0.5, 0.75].map(t => [one[0] + (two[0] - one[0]) * t, one[1] + (two[1] - one[1]) * t])]) {
      const room = Math.min(...set.map(({ l: { box }, row }) => Math.min(...dots.map(([x, y]) => Math.hypot(
        Math.max(0, box.l + row.go[0] - x - go[0], x + go[0] - box.r - row.go[0]), Math.max(0, box.t + row.go[1] - y - go[1], y + go[1] - box.b - row.go[1]))))))
      if (!best || room > best.room + 1) best = { room, go }
    }
    sign.marks.forEach((m, i) => out.set(m.id, back[i].map(([x, y]) => [x + best.go[0], y + best.go[1]])))
  }
  return out
}
