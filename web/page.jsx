import { useState } from 'react'
import { createRoot } from 'react-dom/client'
import {
  CaptureUpdateAction as Capture, CommandPalette, Excalidraw, FONT_FAMILY, MainMenu, applyDarkModeFilter, convertToExcalidrawElements, exportScene, getCommonBounds,
  getSceneVersion, newElementWith, restoreElements, useHandleLibrary,
} from '@excalidraw/excalidraw'
import pen from './letters/EMSDelight.svg'
import { dense, oneSize, places } from './even.js'
import { straighten } from './straighten.js'
import { letters, type } from './type.js'
import '@excalidraw/excalidraw/index.css'
import './doodle.css'

// The page is the Excalidraw editor. This file joins it to the Mac app: files, the pen's button, keys and the phone.
// The app calls window.doodle; `tell` answers.
const tell = (t, m = {}) => window.webkit?.messageHandlers.doodle.postMessage({ t, ...m })
const PENS = { black: '#1e1e1e', red: '#e03131', blue: '#1971c2', green: '#2f9e44' }  // keys 1 to 4, in this order
const WIDTHS = { thin: 0.8, medium: 1.2, bold: 2.5 }  // on the page; build.mjs sets the same three
const SCALE = 2.8  // how wide Excalidraw draws an even pen line of strokeWidth 1

let api = null, update = () => {}, dark = false
const state = () => api.getAppState()
const paper = () => state().viewBackgroundColor
const scene = (elements, captureUpdate, appState) => api.updateScene({ elements, appState, captureUpdate })
const all = () => api.getSceneElementsIncludingDeleted()

// MARK: Ink

function box(points) {
  const xs = points.map(p => p[0]), ys = points.map(p => p[1])
  return { width: Math.max(...xs) - Math.min(...xs), height: Math.max(...ys) - Math.min(...ys) }
}
/// A pen line from flat [x, y, pressure, ...] in page coordinates.
function ink(flat, color, width) {
  const points = pairs(flat, flat[0], flat[1])
  if (points.length === 1) points.push([0.0001, 0.0001])  // a dot
  return restoreElements([{
    type: 'freedraw', x: flat[0], y: flat[1], points, pressures: [], simulatePressure: true, strokeColor: color, strokeWidth: width / SCALE,
    strokeOptions: { variability: 'constant', streamline: 0.5 }, ...box(points),
  }], null)[0]
}
function pairs(flat, x, y) {
  const points = []
  for (let i = 0; i + 2 < flat.length; i += 3) points.push([flat[i] - x, flat[i + 1] - y])
  return points
}
/// A stroke of the app's first drawings. Pen lines that followed the pressure came out at three quarters of their set width.
const OLD = { black: '#1e1e1e', red: '#f0443a', blue: '#1f7bf2', green: '#22ad57', eraser: '#ffffff' }
const fromStroke = s => ink(s.points, OLD[s.ink], s.hasPressure ? s.width * 0.75 : s.width)

// MARK: Files. A drawing is an ordinary SVG that also holds its scene, so it shows in a note with or without Doodle.

let path = null, saved = '', seen = '', timer = 0, saving = Promise.resolve()
const version = () => `${getSceneVersion(all())} ${paper()}`

const LINE = 30  // what ends this close to the lowest stroke is of its line: that stroke alone may be a dot or a dash
/// Where he left off: the lowest drawing, a written line or a shape, has its middle in the middle of the window.
/// Across, what shows is centred, since the page may be wider. The end of one too tall to fit still shows.
function atTheBottom(elements, width, height) {
  const boxes = elements.map(e => getCommonBounds([e])), end = boxes.reduce((a, b) => b[3] > a[3] ? b : a)
  const last = boxes.filter(b => b[3] >= Math.min(end[1], end[3] - LINE)), top = Math.min(...last.map(b => b[1]))
  const y = Math.max((top + end[3]) / 2, end[3] - height / 2)
  const seen = boxes.filter(b => b[3] > y - height / 2)
  return { scrollX: width / 2 - (Math.min(...seen.map(b => b[0])) + Math.max(...seen.map(b => b[2]))) / 2, scrollY: height / 2 - y }
}

async function open(to, text, width, height) {  // the window's size from the Mac: the page's own is late after a change
  const data = JSON.parse(text || '[]'), old = Array.isArray(data)
  const elements = old ? data.filter(s => s.points.length > 2).map(fromStroke) : restoreElements(data.elements, null, { repairBindings: true })
  await fontsFor(elements)
  await flush()
  path = tidying = holds = null
  if (data.files) api.addFiles(Object.values(data.files))
  const view = { scrollX: 0, scrollY: 0, zoom: { value: 1 } }
  if (elements.length) Object.assign(view, atTheBottom(elements, width, height))
  scene(elements, Capture.NEVER, { ...view, viewBackgroundColor: data.background ?? '#ffffff', selectedElementIds: {}, selectedGroupIds: {} })
  await new Promise(r => setTimeout(r))
  api.history.clear()
  api.setActiveTool({ type: 'freedraw' })
  path = to
  saved = seen = version()
  phone.known.clear()
  if (phone.on) sendScene()
  // The Mac gets all of its lines now, before the first new one. Nothing is written: opening changes nothing.
  hurry = false
  saving = saving.catch(() => {}).then(() => news(to, true))
  return elements.length
}

/// Text drawn before its font is there keeps the wrong one, so the fonts come first.
const fontsFor = elements => Promise.all(elements.filter(e => e.type === 'text').map(e =>
  document.fonts.load(`20px "${Object.keys(FONT_FAMILY).find(name => FONT_FAMILY[name] === e.fontFamily)}"`, e.text).catch(() => {})))

function save() {
  clearTimeout(timer)
  timer = 0
  return saving = saving.catch(() => {}).then(async () => {
    const at = path, now = version()
    if (at === null || now === saved) return
    const lines = await news(at).catch(() => null)
    if (!lines) holds = null
    const text = lines ? null : await file()
    saved = now
    lines ? tell('lines', lines) : tell('save', { path: at, text })
  })
}
async function flush() {
  if (path === null) return
  hurry = true
  if (state().editingTextElement) document.activeElement?.blur()
  await new Promise(r => setTimeout(r))
  await save()
}
function later() {
  clearTimeout(timer)
  timer = setTimeout(() => state().cursorButton === 'down' ? later() : save(), 350)
}

// A pen line or a text stays as it was made, so the Mac gets each one once, as a picture and as the scene's JSON, and keeps them (Disk.swift).
// A save costs the lines drawn since the last, not all that were ever drawn. A drawing with anything else in it is saved whole.
const given = new Map(), mark = e => `${e.version} ${e.versionNonce}`  // given: what the Mac has, by id
let holds = null  // the drawing it has them of
let hurry = false  // the app is leaving, or opening another drawing
const plain = e => (e.type === 'freedraw' || e.type === 'text' && !e.containerId) && !e.frameId && !e.link
let touched = 0  // when the pen or the mouse last did anything
for (const t of ['pointermove', 'pointerdown', 'pointerup', 'keydown', 'wheel']) addEventListener(t, () => { touched = performance.now() }, true)
async function news(at, calm) {  // calm: only while the pen rests, for up to four seconds
  const elements = api.getSceneElements(), background = paper(), until = performance.now() + 4000
  if (!elements.length || !elements.every(plain)) return null
  let fresh = holds !== at
  if (fresh) given.clear()
  const todo = elements.filter(e => given.get(e.id) !== mark(e))
  for (let i = 0; i < todo.length; i += 12) {  // a few at a time, between frames
    if (i || calm) do await new Promise(r => setTimeout(r)); while (calm && !hurry && performance.now() - touched < 700 && performance.now() < until)
    const parts = {}, some = todo.slice(i, i + 12), marks = some.map(mark), [x, y] = getCommonBounds(some)
    const svg = await exportScene({ type: 'svg', data: { elements: some, files: {} }, config: { padding: 8, theme: 'light', canvasBackgroundColor: false, skipInliningFonts: true } })
    const drawn = [...svg.children].filter(n => n.nodeName === 'g')
    if (drawn.length !== some.length) return null
    some.forEach((e, n) => {
      parts[e.id] = [`<g transform="translate(${round(x - 8)} ${round(y - 8)})">${xml(drawn[n])}</g>`, safe(short(e))]
    })
    tell('parts', { path: at, fresh, parts })
    some.forEach((e, n) => given.set(e.id, marks[n]))  // only once the Mac has them
    holds = at
    fresh = false
  }
  const [x0, y0, x1, y1] = getCommonBounds(elements).map(round), w = round(x1 - x0 + 16), h = round(y1 - y0 + 16), from = [round(x0 - 8), round(y0 - 8)]
  const paint = background === '#ffffff' ? '' : `<rect x="${from[0]}" y="${from[1]}" width="${w}" height="${h}" fill="${background.replace(/[<>&"]/g, '')}"/>`
  const fonts = await fontsIn(elements.filter(e => e.type === 'text'))
  return {
    path: at, order: elements.map(e => e.id).join('\n'),
    head: `<svg version="1.1" xmlns="http://www.w3.org/2000/svg" viewBox="${from.join(' ')} ${w} ${h}" width="${w}" height="${h}">${fonts}${paint}`,
    middle: `${NIGHT}<metadata id="doodle">${safe({ type: 'doodle', version: 2, background, files: {} }).slice(0, -1)},"elements":[`, end: ']}</metadata>\n</svg>\n',
  }
}

/// The letters of these texts as the picture carries them, made anew only when a text has changed.
let letterSet = { of: '', style: '' }
async function fontsIn(texts) {
  const of = JSON.stringify(texts.map(e => [e.fontFamily, e.text]))
  if (of !== letterSet.of) {
    const svg = texts.length && await exportScene({ type: 'svg', data: { elements: texts, files: {} }, config: { theme: 'light', canvasBackgroundColor: false } })
    letterSet = { of, style: svg ? svg.querySelector('.style-fonts')?.outerHTML ?? '' : '' }
  }
  return letterSet.style
}

const xml = node => node.outerHTML.replaceAll('&nbsp;', '&#160;')
const round = v => Math.round(v * 100) / 100
const short = e => e.type === 'freedraw' ? { ...e, points: e.points.map(p => p.map(round)) } : e
// Escaped so that no text in the drawing can end the metadata.
const safe = data => JSON.stringify(data).replace(/[<>&]/g, c => '\\u00' + c.charCodeAt(0).toString(16))
// In a dark note the drawing turns dark the way the editor does it, and pictures keep their colours.
const NIGHT = '<style>@media(prefers-color-scheme:dark){svg{filter:invert(93%) hue-rotate(180deg)}image{filter:invert(100%) hue-rotate(180deg) saturate(1.25)}}</style>'
async function file() {
  const elements = api.getSceneElements(), background = paper(), used = new Set(elements.map(e => e.fileId))
  const files = Object.fromEntries(Object.entries(api.getFiles()).filter(([id]) => used.has(id)))
  const data = elements.length || background !== '#ffffff' ? {
    type: 'doodle', version: 2, background, files,
    elements: elements.map(short),
  } : []
  const end = `<metadata id="doodle">${safe(data)}</metadata>\n</svg>\n`
  if (!elements.length) return `<svg xmlns="http://www.w3.org/2000/svg" width="640" height="160" viewBox="0 0 640 160">\n${end}`
  const svg = await exportScene({
    type: 'svg', data: { elements, files, appState: { viewBackgroundColor: background } },
    config: { padding: 8, theme: 'light', canvasBackgroundColor: background === '#ffffff' ? false : background },
  })
  return xml(svg).replace(/<\/svg>\s*$/, () => NIGHT + end)
}

function changed() {
  if (!api || path === null) return
  const now = state()
  remember(now)
  const v = version()
  if (v !== seen) {
    seen = v
    later()
  }
  if (phone.on && now.cursorButton !== 'down') sync()
}

// MARK: Every point of the pen. The editor keeps one a frame, too few for small handwriting, so its line is given them all.

let raw = null
const onCanvas = e => e.target.classList?.contains('excalidraw__canvas')
const toPage = e => { const now = state(); return [e.clientX / now.zoom.value - now.scrollX, e.clientY / now.zoom.value - now.scrollY] }
function refine() {
  const line = state().newElement
  if (raw?.length > 1 && line?.type === 'freedraw') {
    const points = raw.map(([x, y]) => [x - line.x, y - line.y])
    api.mutateElement(line, { points, pressures: line.simulatePressure ? [] : points.map((_, i) => line.pressures[i] ?? line.pressures.at(-1) ?? 0.5), ...box(points) })
  }
}
addEventListener('pointerdown', e => { raw = api && e.button === 0 && onCanvas(e) && state().activeTool.type === 'freedraw' ? [toPage(e)] : null }, true)
addEventListener('pointermove', e => {
  if (!raw) return
  const all = e.getCoalescedEvents?.() ?? []
  for (const c of all.length ? all : [e]) {
    const p = toPage(c), last = raw.at(-1)
    if (p[0] !== last[0] || p[1] !== last[1]) raw.push(p)
  }
  requestAnimationFrame(refine)
}, true)
addEventListener('pointerup', () => { if (raw) refine(); raw = null }, true)
addEventListener('pointercancel', () => { raw = null }, true)

// The page takes the pen for the mouse. While the mouse's own button is held, the browser hides the pen's lift and touch, and
// two strokes would be joined by a line; the older mouse events still tell of them.
let pressed = false
for (const [type, to] of [['pointerdown', true], ['pointerup', false], ['pointercancel', false]]) addEventListener(type, () => { pressed = to }, true)
for (const [type, missed, was] of [['mousedown', 'pointerdown', false], ['mouseup', 'pointerup', true]]) addEventListener(type, e => {
  if (e.button || pressed !== was) return
  const { clientX, clientY, shiftKey, altKey, metaKey } = e
  e.target.dispatchEvent(new PointerEvent(missed, { clientX, clientY, shiftKey, altKey, metaKey, pointerId: 1, pointerType: 'mouse', isPrimary: true, button: 0, buttons: was ? 0 : 1, bubbles: true, cancelable: true, composed: true }))
}, true)

// MARK: Zoom. The Mac tells how far (Page.swift), and every frame goes part of the way there: all of it for a pinch, which the
// picture must stick to, a little less for two fingers, and slowly for a mouse wheel, so that its clicks run into each other.

const zoom = { left: 0, at: [0, 0], time: 0, frame: 0, rest: 0, slow: 0 }  // left: how far still to go, as a logarithm
const SLOW = { pinch: 0, fingers: 20, wheel: 85 }  // in ms
function zoomBy(kind, by, x, y) {
  if (!api || !document.elementFromPoint(x, y)?.classList.contains('excalidraw__canvas')) return
  zoom.left = Math.sign(by) === Math.sign(zoom.left) ? zoom.left + by : by  // turning back answers at once
  zoom.at = [x, y]
  zoom.slow = SLOW[kind]
  if (zoom.frame) return
  const now = performance.now(), idle = now - zoom.time > 7
  zoom.time = now
  if (kind === 'pinch' && idle) glide(now)  // at once, not a frame later
  else zoom.frame = requestAnimationFrame(glide)
}
function glide(time) {
  // A frame that comes late goes no further than two would have, so a busy Mac makes no leap.
  const now = state(), part = zoom.slow ? 1 - Math.exp(-Math.max(1, Math.min(17, time - zoom.time)) / zoom.slow) : 1
  const by = Math.abs(zoom.left) < 0.002 ? zoom.left : zoom.left * part
  const old = now.zoom.value, value = Math.max(0.1, Math.min(30, old * Math.exp(by)))
  const x = zoom.at[0] - now.offsetLeft, y = zoom.at[1] - now.offsetTop
  zoom.time = time
  zoom.left = value === old ? 0 : zoom.left - by
  // The spot under the pointer stays there. Lines are drawn sharp again once the zoom rests.
  api.updateScene({ captureUpdate: Capture.NEVER, appState: { zoom: { value }, scrollX: now.scrollX + x / value - x / old, scrollY: now.scrollY + y / value - y / old, shouldCacheIgnoreZoom: true } })
  zoom.frame = zoom.left ? requestAnimationFrame(glide) : 0
  clearTimeout(zoom.rest)
  zoom.rest = setTimeout(() => api.updateScene({ captureUpdate: Capture.NEVER, appState: { shouldCacheIgnoreZoom: false } }), 200)
}

// MARK: Pens

/// A colour for what is selected, for the shape tool in hand, or else for the pen.
function pick(color) {
  const now = state(), chosen = now.selectedElementIds
  const some = Object.keys(chosen).length > 0
  scene(some ? all().map(e => chosen[e.id] ? newElementWith(e, { strokeColor: color }) : e) : undefined,
    some ? Capture.IMMEDIATELY : Capture.EVENTUALLY, { currentItemStrokeColor: color })
  if (!some && ['eraser', 'selection', 'lasso', 'hand', 'laser', 'frame', 'image', 'embeddable'].includes(now.activeTool.type)) api.setActiveTool({ type: 'freedraw' })
}

const press = (key, code, more) => document.dispatchEvent(new KeyboardEvent('keydown', { key, code, metaKey: true, bubbles: true, cancelable: true, ...more }))
/// The Mac reads the lines and picks between words; see Reader.swift. No answer is an empty one; a full page is given longer.
const asked = new Map()
const ask = (t, list) => new Promise(done => {
  const id = `${t}${asked.size}${performance.now()}`, end = r => { clearTimeout(late); asked.delete(id); done(r ?? []) }, late = setTimeout(end, 20000 + 500 * list.length)
  asked.set(id, end)
  tell(t, { id, text: JSON.stringify(list) })  // as text, since the Mac unpacks anything else where it also takes the pen
})
let font = null, tidying = null  // tidying: puts the ink back as it was, while it is being read

/// The selected handwriting, or all of it, straightened and then typed: each line that can be read becomes text, where it was
/// and in its colour, and all text gets one font and size. Drawings, formulas and characters stay ink. One undo brings it all back.
async function tidy() {
  if (tidying) return
  const chosen = state().selectedElementIds, free = all().filter(e => ['freedraw', 'text'].includes(e.type) && !e.isDeleted && !e.locked)
  const picked = free.some(e => chosen[e.id]) ? free.filter(e => chosen[e.id]) : free
  const some = picked.filter(e => e.type === 'freedraw'), typedOnes = new Set(picked.filter(e => e.type === 'text').map(e => e.id))
  const strokes = some.map(e => {
    const cx = e.x + e.width / 2, cy = e.y + e.height / 2, cos = Math.cos(e.angle), sin = Math.sin(e.angle)
    return { id: e.id, points: e.points.map(([x, y]) => {
      const dx = e.x + x - cx, dy = e.y + y - cy
      return [cx + dx * cos - dy * sin, cy + dx * sin + dy * cos]
    }) }
  })
  const moved = straighten(strokes)
  moved.lines ??= []
  if (!moved.size && !typedOnes.size) return api.setToast({ message: 'No handwriting to type here', duration: 3000 })
  const before = all()
  scene(before.map(e => {
    const to = moved.get(e.id)
    if (!to) return e
    const [x, y] = to[0], points = to.map(p => [p[0] - x, p[1] - y])
    return newElementWith(e, { x, y, angle: 0, points, ...box(points) })
  }), Capture.EVENTUALLY)
  const at = path, was = new Map(before.map(e => [e.id, e])), now = new Map(all().map(e => [e.id, e]))
  // What was changed or erased meanwhile stays that way.
  const unchanged = () => { const live = new Map(all().map(e => [e.id, e])); return id => now.get(id) === live.get(id) }
  const back = (same = unchanged()) => scene(all().map(e => moved.has(e.id) && same(e.id) ? newElementWith(e, was.get(e.id)) : e), Capture.NEVER)
  const mine = tidying = () => { tidying = null; back() }

  const placed = new Map(strokes.map(s => [s.id, { id: s.id, points: moved.get(s.id) ?? s.points, color: was.get(s.id).strokeColor }]))
  const lines = moved.lines.filter(l => !l.characters).map(l => ({ ...l, strokes: l.ids.map(id => placed.get(id)) }))
  const inLine = new Set(moved.lines.flatMap(l => l.ids)), alone = [...placed.values()].filter(s => !inLine.has(s.id))
  const readings = lines.length ? await ask('read', lines.map(l => l.strokes.map(s => s.points))) : []
  // A small sketch of short strokes looks like a line of characters, but a page of characters has many, and a formula reads as one: a sketch keeps its shape.
  const signs = moved.lines.filter(l => l.characters), few = signs.length > 0 && signs.reduce((n, l) => n + l.ids.length, 0) < 24
  const read = few ? await ask('read', signs.map(l => l.ids.map(id => placed.get(id).points))) : []
  const sketch = new Set(few ? signs.filter((_, i) => !read[i]?.some(line => /\p{L}{3}|\p{L} ?\(/u.test(line.map(w => w.text).join(' ')))).flatMap(l => l.ids) : [])
  const texts = await type(lines, readings, alone, font ??= letters(pen), asks => ask('choose', asks))
  await fontsFor([...texts, ...all()].filter(t => t.text).map(t => ({ type: 'text', text: t.text, fontFamily: FONT_FAMILY.Nunito })))  // its widths are measured next
  if (tidying !== mine || path !== at) return
  tidying = null
  const gone = new Set(), made = [], same = unchanged()
  for (const t of texts) if (t.ids.every(same)) {
    t.ids.forEach(id => gone.add(id))
    made.push(typed(t, now.get(t.ids[0])))
  }
  const shaped = e => sketch.has(e.id) && same(e.id) ? newElementWith(e, was.get(e.id)) : e
  const done = oneLook([...all().map(e => gone.has(e.id) ? newElementWith(e, { isDeleted: true }) : shaped(e)), ...made], new Set([...typedOnes, ...made.map(e => e.id)]), new Set(some.map(e => e.id)))
  // Back and done again in one go, so one undo brings all of it back.
  back()
  const last = new Map(all().map(e => [e.id, e.version]))
  scene(done.map(e => last.has(e.id) && last.get(e.id) >= e.version && moved.has(e.id) ? newElementWith(e, { version: last.get(e.id) + 1 }) : e), Capture.IMMEDIATELY)
}
const nunito = (text, fontSize) => convertToExcalidrawElements([{ type: 'text', text, x: 0, y: 0, fontSize, fontFamily: FONT_FAMILY.Nunito }])[0]
/// The page with the text of these ids in one font and size, and without the pen's slips on top of it.
function oneLook(page, ids, strokes) {
  const live = page.filter(e => !e.isDeleted), texts = live.filter(e => ids.has(e.id)), rest = live.filter(e => e.type === 'text' && !ids.has(e.id))
  if (!texts.length) return page
  const old = texts.filter(e => all().some(o => o.id === e.id)), size = oneSize(texts.map(e => e.fontSize), (rest.length ? rest : old).map(e => e.fontSize))
  const on = (e, t) => e.x > t.x && e.y > t.y && e.x + e.width < t.x + t.width && e.y + e.height < t.y + t.height && Math.max(e.width, e.height) < 0.45 * t.fontSize
  const slips = new Set(live.filter(e => strokes.has(e.id) && texts.some(t => on(e, t))).map(e => e.id))
  const drawn = live.filter(e => e.points && !slips.has(e.id)).map(e => dense(e.points.map(([x, y]) => [e.x + x, e.y + y])))
  const looks = new Map(texts.map(e => { const { fontFamily, fontSize, lineHeight, width, height } = nunito(e.text, size); return [e.id, { fontFamily, fontSize, lineHeight, width, height }] }))
  const loose = texts.filter(e => !e.containerId)
  places(loose.map(e => ({ x: e.x, y: e.y, width: e.width, height: e.height, was: e.fontSize, wide: looks.get(e.id).width, tall: looks.get(e.id).height })), size, drawn)
    .forEach((at, i) => Object.assign(looks.get(loose[i].id), at))
  // A label in a shape or on an arrow stays in its middle.
  for (const e of texts) if (e.containerId) { const look = looks.get(e.id); look.x = e.x + (e.width - look.width) / 2; look.y = e.y + (e.height - look.height) / 2 }
  return page.map(e => slips.has(e.id) ? newElementWith(e, { isDeleted: true }) : looks.has(e.id) ? newElementWith(e, looks.get(e.id)) : e)
}
/// Text with its small letters as high as the written ones and on the same line, and smaller where it would run on much further.
function typed({ text, x, base, size, width, color }, like) {
  const at = fontSize => ({ ...nunito(text, fontSize), x, y: base - 0.954 * fontSize, strokeColor: color, opacity: like.opacity })
  const full = Math.max(8, Math.round(size / 0.484)), first = at(full)
  return first.width > 1.05 * width ? at(Math.max(8, Math.floor(full * Math.max(0.55, 1.05 * width / first.width)))) : first
}
const undo = () => tidying ? tidying() : press('z', 'KeyZ'), redo = () => press('z', 'KeyZ', { shiftKey: true })
const clear = () => scene(all().map(e => e.isDeleted ? e : newElementWith(e, { isDeleted: true })), Capture.IMMEDIATELY)
const exportImage = () => scene(undefined, Capture.EVENTUALLY, { openDialog: { name: 'imageExport' } })

// Doodle's own keys come before Excalidraw's, except while typing or in a dialog or menu.
window.addEventListener('keydown', e => {
  if (!api || e.isComposing || e.target.closest?.('input, textarea, select, [contenteditable=true], .cm-editor') || state().openDialog || document.querySelector('.popover, .Modal')) return
  const bare = !e.metaKey && !e.ctrlKey && !e.altKey
  const colours = state().openPopup === 'elementStroke'
  const act = bare && !e.shiftKey && { ...Object.fromEntries(Object.values(PENS).map((color, i) => [i + 1, () => pick(color)])),
    // Excalidraw opens the colours on S. S again closes them, and holding it down does not flicker them.
    s: (colours || e.repeat) && (() => e.repeat || scene(undefined, Capture.EVENTUALLY, { openPopup: null })),
    u: tidy, Escape: ui.trackpad && (() => tell('trackpad')) }[e.key]
    || bare && e.shiftKey && e.code === 'KeyT' && (() => tell('trackpad'))
    || e.metaKey && !e.shiftKey && !e.altKey && { s: exportImage, Backspace: clear, z: tidying }[e.key]
  if (!act) return
  e.preventDefault()
  e.stopImmediatePropagation()
  act()
}, true)

// What you last drew with stays for next time. The width does not: every start is at the usual one.
const KEPT = /^currentItem(?!StrokeWidthKey)|^(gridModeEnabled|objectsSnapModeEnabled|zenModeEnabled|colorTopPicks|fontTopPicks)$/
let kept = localStorage.getItem('style') ?? '{}'
function remember(now) {
  const text = JSON.stringify(Object.fromEntries(Object.entries(now).filter(([k]) => KEPT.test(k))))
  if (text !== kept) {
    localStorage.setItem('style', kept = text)
    if (phone.on) toPhone({ t: 'style', ...style() })
  }
}

// MARK: The phone. It draws in page coordinates and shows pen lines itself; everything else is a picture under them.

const phone = { on: false, known: new Map(), next: 1, live: null, flat: [], gone: null, mine: null, under: '', version: '' }
const toPhone = m => tell('phone', { m })
const shown = color => dark ? applyDarkModeFilter(color) : color
const isInk = e => e.type === 'freedraw' && e.backgroundColor === 'transparent' && e.opacity === 100 && !e.isDeleted

function style() {
  const now = state(), color = now.currentItemStrokeColor
  const name = now.activeTool.type === 'eraser' ? 'eraser' : Object.keys(PENS).find(k => PENS[k] === color) ?? color
  const colors = Object.fromEntries(Object.entries({ ...PENS, [name]: PENS[name] ?? color, eraser: paper() }).map(([k, c]) => [k, shown(c)]))
  return { colors, dark, ink: name, width: WIDTHS[now.currentItemStrokeWidthKey] ?? 1.2, sizes: Object.values(WIDTHS) }
}
function wire(e) {
  const id = phone.known.get(e.id)?.id ?? phone.next++, [x0, y0, x1, y1] = getCommonBounds([e])
  phone.known.set(e.id, { id, v: e.version })
  const cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, c = Math.cos(e.angle), s = Math.sin(e.angle)
  return { id, i: 'custom', c: shown(e.strokeColor), w: e.strokeWidth * SCALE, p: e.points.flatMap(([px, py]) => {
    const dx = e.x + px - cx, dy = e.y + py - cy
    return e.angle ? [round(cx + dx * c - dy * s), round(cy + dx * s + dy * c), 0.5] : [round(e.x + px), round(e.y + py), 0.5]
  }) }
}
function sendScene() {
  phone.known.clear()
  toPhone({ t: 'scene', version: phone.version, strokes: api.getSceneElements().filter(isInk).map(wire), ...style() })
  phone.under = ''
  sendUnder()
}
async function sendUnder() {
  const rest = api.getSceneElements().filter(e => !isInk(e)), mark = `${dark} ` + rest.map(e => e.id + e.version).join()
  if (mark === phone.under) return
  phone.under = mark
  if (!rest.length) return toPhone({ t: 'under' })
  const [x, y] = getCommonBounds(rest)
  const svg = await exportScene({ type: 'svg', data: { elements: rest, files: api.getFiles() }, config: { padding: 8, theme: dark ? 'dark' : 'light', canvasBackgroundColor: false } })
  if (mark === phone.under) toPhone({ t: 'under', svg: svg.outerHTML.replaceAll('&nbsp;', '&#160;'), x: x - 8, y: y - 8, w: +svg.getAttribute('width'), h: +svg.getAttribute('height') })
}
/// Tells the phone only what changed.
function sync() {
  if (phone.live || phone.gone) return
  const now = new Map(api.getSceneElements().filter(isInk).map(e => [e.id, e]))
  const gone = [...phone.known].filter(([id, k]) => now.get(id)?.version !== k.v)
  if (gone.length) toPhone({ t: 'gone', ids: gone.map(([, k]) => k.id) })
  for (const [id] of gone) phone.known.delete(id)
  for (const e of now.values()) if (!phone.known.has(e.id)) toPhone({ t: 'add', stroke: wire(e), mine: e.id === phone.mine })
  phone.mine = null
  clearTimeout(phone.timer)
  phone.timer = setTimeout(sendUnder, 200)
}
const put = (e, capture) => scene([...all().filter(o => o.id !== e.id), e], capture)

function heard(m) {
  switch (m.t) {
    case 'begin':
      if (m.ink === 'eraser') { phone.gone = []; return }
      phone.flat = [...m.p]
      phone.live = ink(m.p, PENS[m.ink] ?? m.ink, m.w ?? 1.2)
      return put(phone.live, Capture.EVENTUALLY)
    case 'move': {
      if (!phone.live) return
      phone.flat.push(...m.p)
      const points = pairs(phone.flat.concat(m.q?.length === 3 ? m.q : []), phone.live.x, phone.live.y)
      return put(phone.live = newElementWith(phone.live, { points, ...box(points) }), Capture.EVENTUALLY)
    }
    case 'erase': {
      const ids = new Set(m.ids), hit = new Set([...phone.known].filter(([, k]) => ids.has(k.id)).map(([id]) => id))
      if (!phone.gone || !hit.size) return
      phone.gone.push(...api.getSceneElements().filter(e => hit.has(e.id)))
      for (const id of hit) phone.known.delete(id)
      return scene(all().map(e => hit.has(e.id) ? newElementWith(e, { isDeleted: true }) : e), Capture.EVENTUALLY)
    }
    case 'end':
      if (phone.live) {
        const points = pairs(phone.flat, phone.live.x, phone.live.y)
        if (points.length === 1) points.push([0.0001, 0.0001])
        const done = newElementWith(phone.live, { points, ...box(points) })
        phone.mine = done.id
        phone.live = phone.gone = null
        put(done, Capture.IMMEDIATELY)
      } else if (phone.gone) {
        const gone = new Set(phone.gone.map(e => e.id))
        phone.gone = null
        // Back and gone again in one go, so one undo brings all of them back.
        scene(all().map(e => gone.has(e.id) ? newElementWith(e, { isDeleted: false }) : e), Capture.NEVER)
        scene(all().map(e => gone.has(e.id) ? newElementWith(e, { isDeleted: true }) : e), Capture.IMMEDIATELY)
      }
      return
    case 'cancel':
      if (phone.live) { const id = phone.live.id; phone.live = null; scene(all().filter(e => e.id !== id), Capture.EVENTUALLY) }
      if (phone.gone) {
        const back = new Set(phone.gone.map(e => e.id))
        phone.gone = null
        scene(all().map(e => back.has(e.id) ? newElementWith(e, { isDeleted: false }) : e), Capture.EVENTUALLY)
      }
      return
    case 'ink': return m.ink === 'eraser' ? api.setActiveTool({ type: 'eraser' }) : pick(PENS[m.ink] ?? m.ink)
    case 'width': {
      const key = Object.keys(WIDTHS).find(k => WIDTHS[k] === m.width)
      if (key) scene(undefined, Capture.EVENTUALLY, { currentItemStrokeWidthKey: key })
      return
    }
    case 'undo': return undo()
  }
}

// MARK: The editor

let ui = { theme: 'light', choice: 'system', trackpad: false, phone: false, lag: '' }
/// From the app: light or dark, and which of its inputs are on.
function status(now) {
  ui = { ...ui, ...now }
  const turned = dark !== (ui.theme === 'dark')
  dark = ui.theme === 'dark'
  document.documentElement.style.setProperty('--paper', shown('#ffffff'))
  const joined = ui.phone && !phone.on
  phone.on = ui.phone
  update(ui)
  if (turned && phone.on && !joined) sendScene()
}

const library = {
  load: () => fetch('/library.json').then(r => r.ok ? r.json() : null).catch(() => null),
  save: ({ libraryItems }) => { tell('library', { text: JSON.stringify({ libraryItems }) }) },
}
const icon = d => <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{d}</svg>

function Page() {
  const [now, set] = useState(ui), [ready, setReady] = useState(null)
  update = set
  useHandleLibrary({ excalidrawAPI: ready, adapter: library })
  const { DefaultItems: Item } = MainMenu
  return <Excalidraw
    theme={now.theme} autoFocus handleKeyboardGlobally libraryReturnUrl="doodle://library" aiEnabled={false}
    initialData={{ appState: { ...JSON.parse(kept), currentItemStrokeWidthKey: 'medium', activeTool: { type: 'freedraw' } } }}
    onExcalidrawAPI={a => { api = a; window.excalidraw = a }}
    onInitialize={a => { setReady(a); tell('ready') }}
    onChange={changed}
    onScrollChange={(x, y, zoom) => tell('view', { x, y, zoom: zoom.value })}
    UIOptions={{ canvasActions: { toggleTheme: true, saveToActiveFile: false } }}
    renderTopRightUI={() => <div className="inputs">
      <button type="button" title="Draw on the trackpad (Shift+T)" aria-label="Draw on the trackpad" aria-pressed={now.trackpad} onClick={() => tell('trackpad')}>
        {icon(<><rect x="3" y="4" width="18" height="16" rx="3" /><path d="M8 15c2-6 4 2 8-6" /></>)}</button>
      <button type="button" title={now.phone ? `Phone connected${now.lag ? ': ' + now.lag : ''}` : 'Draw on your phone'} aria-label="Draw on your phone" aria-pressed={now.phone}
        onClick={e => { const r = e.currentTarget.getBoundingClientRect(); tell('code', { x: r.x, y: r.y, w: r.width, h: r.height }) }}>
        {icon(<><rect x="7" y="3" width="10" height="18" rx="2.5" /><path d="M11 18h2" /></>)}</button>
    </div>}>
    <MainMenu>
      <Item.LoadScene /><Item.Export /><Item.SaveAsImage /><Item.CommandPalette /><Item.SearchMenu /><Item.Help /><Item.ClearCanvas />
      <MainMenu.Separator />
      <Item.Preferences />
      <Item.ToggleTheme allowSystemTheme theme={now.choice} onSelect={choice => tell('theme', { choice })} />
      <Item.ChangeCanvasBackground />
    </MainMenu>
    <CommandPalette />
  </Excalidraw>
}

window.doodle = {
  get busy() { return !!tidying },
  open, flush, status, zoom: zoomBy, undo, redo, clear, exportImage, heard, tidy,
  answer: (id, r) => { asked.get(id)?.(JSON.parse(r)) },
  whole: file,
  again: at => { saving = saving.catch(() => {}).then(async () => { holds = null; if (path === at) tell('save', { path: at, text: await file() }) }) },
  scene: v => { phone.version = v; sendScene() },
  library: hash => { location.hash = hash },
  colorKey: color => Object.values(PENS).indexOf(color) + 1 || null,
}
createRoot(document.getElementById('root')).render(<Page />)
