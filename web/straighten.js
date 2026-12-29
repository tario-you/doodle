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
function bounds(points) {
  let l = Infinity, t = Infinity, r = -Infinity, b = -Infinity
  for (const [x, y] of points) { l = Math.min(l, x); t = Math.min(t, y); r = Math.max(r, x); b = Math.max(b, y) }
  return { l, t, r, b, w: r - l, h: b - t, x: (l + r) / 2, y: (t + b) / 2 }
}
const around = parts => bounds(parts.flatMap(p => [[p.box.l, p.box.t], [p.box.r, p.box.b]]))
const gap = (a, b) => Math.max(a.l, b.l) - Math.min(a.r, b.r)  // below 0 when one is over the other

const size = part => Math.max(part.box.h, part.box.w * 0.6)
const turn = (letter, f) => { for (const m of letter.marks) { m.points = f(m.points); m.box = bounds(m.points) } letter.box = around(letter.marks) }

/// Marks that make one letter or sign: written close in time, and touching, or over each other like the parts of ! and =.
function letters(marks) {
  const parent = marks.map((_, i) => i), top = i => parent[i] === i ? i : (parent[i] = top(parent[i]))
  const few = marks.map(m => m.points.filter((_, i) => i % Math.ceil(m.points.length / 24) === 0 || i === m.points.length - 1))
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
    const near = all.filter(b => b !== a && b.box.x > a.box.x && size(b) < 3 * size(a) && size(a) < 3 * size(b))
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
    const run = runs.at(-1), last = run?.at(-1), H = run && Math.max(tall(run.slice(-5)), 0.7 * size(letter))
    const apart = run && gap(letter.box, last.box), on = run && letter.box.x > last.box.x - 1.5 * H
    const level = run && Math.min(letter.box.b, last.box.b) - Math.max(letter.box.t, last.box.t) > 0.3 * Math.min(letter.box.h, last.box.h)
    // The next letter of a word is beside the last one, however steep the line.
    if (run && on && (apart < 2.2 * H && off(run, [letter]) < 0.8 * H || apart < 0.8 * H && level && letter.box.x > last.box.x)) run.push(letter)
    else runs.push(Object.assign([letter], { from: order }))
    runs.at(-1).to = order++
  }
  for (;;) {
    let best = null
    for (let i = 0; i < runs.length; i++) for (let j = i + 1; j < runs.length; j++) {
      const [a, b] = runs[i].length >= runs[j].length ? [runs[i], runs[j]] : [runs[j], runs[i]]
      const H = Math.max(tall(a), Math.min(tall(b), 1.5 * tall(a)))
      const apart = Math.max(0, Math.min(...b.map(m => Math.min(...a.map(n => gap(m.box, n.box))))))
      // Written next, further along: most likely the same line. A dot or a bar may be added later, well above or below its middle.
      const next = runs[i].to + 1 === runs[j].from && around(runs[j]).x > around(runs[i]).r - H, far = off(a, b)
      if (tall(b) > 2.5 * tall(a) || !next && b.length > 2 && tall(a) > 2.5 * tall(b)) continue  // an arrow beside a word
      if (apart > (next ? 4 : 2.2) * H || far > (next ? 1 : b.length < 3 && apart < 0.8 * H ? 0.9 : 0.6) * H) continue
      const cost = (far + apart * 0.3) / H * (next ? 0.4 : 1)
      if (!best || cost < best.cost) best = { cost, i, j }
    }
    if (!best) return runs
    runs[best.i] = Object.assign([...runs[best.i], ...runs[best.j]], { from: runs[best.i].from, to: runs[best.j].to })
    runs.splice(best.j, 1)
  }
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
  for (const word of words) {
    const stands = sorted.filter(l => l.box.h > 0.45 * H).map(l => [l.box.b, word.includes(l) ? 1 : 0.6 * Math.exp(-Math.abs(gap(l.box, around(word))) / (4 * H))])
    let base = around(word).b, most = -1
    for (const [y] of stands) {
      const score = sum(stands, ([b, w]) => w * Math.exp(-(((b - y) / (0.18 * H)) ** 2)))
      if (score > most) { most = score; base = y }
    }
    for (const l of word) for (const letter of l.of) off.set(letter, base + (l.box.h > 0.45 * H && Math.abs(l.box.b - base) < 0.25 * H ? l.box.b - base : 0))
  }
  return off
}

/// How far from upright the upright strokes lean, as x over y.
function lean(marks, near = 0, reach = 0.9) {
  const parts = []
  for (const { points } of marks) for (let i = 3; i < points.length; i += 3) {
    const dx = points[i][0] - points[i - 3][0], dy = points[i][1] - points[i - 3][1], long = Math.hypot(dx, dy)
    if (Math.abs(dy) > 0.5 && Math.abs(dx / dy - near) < reach) parts.push([dx / dy, long])
  }
  return { lean: weighted(parts), ink: sum(parts, p => p[1]) }
}

/// Takes [{ id, points: [[x, y], ...] }] in the order they were written; gives back Map(id => points) for what moved.
export function straighten(strokes) {
  const drawn = strokes.map(s => ({ id: s.id, points: s.points, box: bounds(s.points) }))
  if (!drawn.length) return new Map()
  // Underlines, boxes and long arrows are drawings: far larger than the writing, or long and straight. They stay.
  const common = tall(drawn), across = m => Math.hypot(m.box.w, m.box.h)
  const long = m => m.points.reduce((n, p, i) => i ? n + Math.hypot(p[0] - m.points[i - 1][0], p[1] - m.points[i - 1][1]) : 0, 0)
  const all = letters(drawn.filter(m => size(m) < 6 * common && (across(m) < 4 * common || long(m) > 1.5 * across(m))))
  const usual = skew(all)
  for (const l of all) turn(l, p => turned(p, usual))

  const rows = []
  for (const line of lines(all)) {
    const H = median(line.map(size)), usualH = tall(all)  // small letters stand on the line as much as tall ones
    // One or two tall signs on their own are an arrow or a drawing, and dots alone are nothing to set.
    if (line.length < 3 && (sum(line, l => l.marks.length) < 3 && around(line).h > 2 * usualH || H < 0.3 * usualH) || H < 2) continue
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

  // Back to the page: lines that stand under each other turn together, so they keep their order and their places.
  const blocks = []
  for (const row of [...rows].sort((a, b) => a.box.t - b.box.t)) {
    const near = blocks.filter(block => block.some(r => -gap(r.box, row.box) > 0.3 * Math.min(r.box.w, row.box.w) && row.box.t - r.box.b < 1.3 * Math.max(r.H, row.H)))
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
  for (const row of rows) for (const m of marks(row)) out.set(m.id, m.points.map(([x, y]) => [x + row.go[0], y + row.go[1]]))
  return out
}
