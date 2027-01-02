// All text of a page in one size, moved as little as it takes to stay clear of the drawing and of each other.

import { bounds } from './straighten.js'

/// The size for all of them: the one most of the text already has, or else the middle one.
export function oneSize(sizes, had) {
  const counts = [...Map.groupBy(had, s => s)].map(([size, all]) => [size, all.length]).sort((a, b) => b[1] - a[1])
  if (had.length > 1 && counts[0][1] > had.length / 2) return counts[0][0]
  return Math.round([...sizes].sort((a, b) => a - b)[sizes.length >> 1])
}

/// Where each text goes. `texts` are { x, y, width, height, was: its size now, wide, tall: its box in the new size }, `ink` the points of every line drawn.
export function places(texts, size, ink) {
  // Its small letters stay at their height, and it grows or shrinks around its middle.
  const all = texts.map(t => ({ ...t, top: t.y + 0.712 * (t.was - size) }))
  const across = (a, b) => Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x)
  // Lines right under each other are one block and keep their left edges.
  const blocks = []
  for (const t of [...all].sort((a, b) => a.y - b.y)) {
    const near = blocks.filter(b => b.some(o => across(o, t) > 0 && t.y - o.y < 1.8 * Math.max(t.was, o.was) + o.height - 1.25 * o.was))
    blocks.push([...near.flat(), t])
    for (const b of near) blocks.splice(blocks.indexOf(b), 1)
  }
  const drawn = ink.map(points => ({ points, ...bounds(points) })), done = []
  const rough = t => ({ l: t.x + (t.width - t.wide) / 2, t: t.top, r: t.x + (t.width + t.wide) / 2, b: t.top + t.tall })
  for (const block of blocks) {
    const l = Math.min(...block.map(t => t.x)), before = Math.max(...block.map(t => t.x + t.width)) - l, after = Math.max(...block.map(t => t.x + t.wide)) - l
    const middle = (before - after) / 2, others = [...done, ...all.filter(t => !t.at && !block.includes(t)).map(rough)]
    let best
    for (const [i, dx] of (block.length > 1 ? [0, middle, 2 * middle] : [middle, 0, 2 * middle]).entries()) for (const dy of [0, 0.4, -0.4, 0.8, -0.8]) {
      const set = []
      for (const t of block) {
        const box = { l: t.x + dx, t: t.top + dy * size, r: t.x + dx + t.wide }
        for (const o of set) if (Math.min(o.r, box.r) > Math.max(o.l, box.l) && box.t < o.b) box.t = o.b
        set.push({ ...box, b: box.t + t.tall })
      }
      const hits = set.reduce((n, a) => n + others.filter(o => Math.min(o.r, a.r) > Math.max(o.l, a.l) && Math.min(o.b, a.b) > Math.max(o.t, a.t)).length
        + drawn.filter(line => line.l < a.r + 0.2 * size && line.r > a.l - 0.2 * size && line.t < a.b - 0.05 * size && line.b > a.t + 0.15 * size
          && line.points.some(([x, y]) => x > a.l - 0.2 * size && x < a.r + 0.2 * size && y > a.t + 0.15 * size && y < a.b - 0.05 * size)).length, 0)
      const cost = 10 * hits + Math.abs(dy) + 0.3 * i
      if (!best || cost < best.cost) best = { cost, set }
    }
    best.set.forEach((box, i) => { block[i].at = box; done.push(box) })
  }
  return all.map(t => ({ x: t.at.l, y: t.at.t }))
}

/// A line's points close enough together that nothing fits between them.
export const dense = points => points.flatMap((p, i) => {
  const q = points[i + 1] ?? p, n = Math.ceil(Math.hypot(q[0] - p[0], q[1] - p[1]) / 3) || 1
  return Array.from({ length: n }, (_, k) => [p[0] + (q[0] - p[0]) * k / n, p[1] + (q[1] - p[1]) * k / n])
})
