// Bundles the page: Doodle's own code, React and the Excalidraw editor, with its fonts, into one folder that works offline.
import { build } from 'esbuild'
import { cpSync, readFileSync, rmSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url)), out = process.argv[2] ?? join(here, '../.build/page')
const prod = join(here, 'node_modules/@excalidraw/excalidraw/dist/prod')

/// A slanted letter beside an upright one, both on a line.
const tidy = 'Fe("svg",{viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:1.6,strokeLinecap:"round",strokeLinejoin:"round","aria-hidden":!0,children:Fe("path",{d:"M3 20h18M4 16l4-11M10.5 10.5h3.5m-1.6-1.8 1.8 1.8-1.8 1.8M18.5 5v11"})})'

/// What Doodle changes in the editor. A build stops if Excalidraw's text is no longer what is expected here.
const changes = [
  // The pen's three widths. Excalidraw draws an even pen line 2.8 times as wide as this number: 0.8, 1.2 and 2.5 on the page.
  [/@excalidraw\/common\/dist\/prod\/index\.js$/, [
    ['{thin:.5,medium:1,bold:2,extraBold:4}', '{thin:.286,medium:.429,bold:.893,extraBold:1.786}'],
    // Shapes and arrows get the same three, so they match the pen.
    ['{thin:1,medium:2,bold:4,extraBold:8}', '{thin:.8,medium:1.2,bold:2.5,extraBold:5}'],
  ]],
  [/@excalidraw\/excalidraw\/dist\/prod\/index\.js$/, [
    // 1 to 4 pick Doodle's colours, so they are no tool's key, on its tip or in Help.
    ...['V', 'R', 'D', 'O'].flatMap((key, i) => [[`letterKey:dt.${key},numericKey:dt[${i + 1}]`, `letterKey:dt.${key}`], [`shortcuts:[mt.${key},mt[${i + 1}]]`, `shortcuts:[mt.${key}]`]]),
    // B is the pen, as in other drawing apps, and P still is. The bucket has no key.
    ['letterKey:[dt.P,dt.X]', 'letterKey:[dt.B,dt.P,dt.X]'], ['shortcuts:[mt.P,mt[7]]', 'shortcuts:[mt.B,mt.P]'],
    ['bucketfill:{icon:Eo,letterKey:dt.B}', 'bucketfill:{icon:Eo}'], ['Z(j,{label:h("toolBar.bucketfill"),shortcuts:[mt.B]}),', ''],
    ['shortcut:np.B.toLocaleUpperCase(),', ''], ['shortcut:Gh.B.toLocaleUpperCase(),', ''],
    // The hand shows its key like the others, and so do select and the pen, whose buttons open a small menu. V picks the lasso once it is chosen there.
    ['Fe(Mu,{...d,hideKeyBinding:!0})', 'Fe(Mu,{...d})'],
    ['title:Cu(a.title),"aria-label":Cu(a.title),"data-testid":n', 'keyBindingLabel:ks(a.type==="lasso"?"selection":a.type).replace("Shift+","⇧"),title:Cu(a.title),"aria-label":Cu(a.title),"data-testid":n'],
    ['checked:c===u,disabled:ut(t,u),title:Cu(u)', 'checked:c===u,disabled:ut(t,u),keyBindingLabel:ks(u)?.replace("Shift+","⇧"),title:Cu(u)'],
    // The colours show their keys too: 1 to 4 on Doodle's four, for lines, and S on the button that opens and closes them all. So blue is 3 in every shade, never S.
    ['En(f8,{theme:t,', 'En(f8,{lines:r==="elementStroke",theme:t,'],
    ['showHotKey:i=!0,excludedColors:a})', 'showHotKey:i=!0,excludedColors:a,lines:ln})'],
    ['let g=Sc[f],', 'let g=ln&&(window.doodle.colorKey(b)||Sc[f]==="s"&&3)||Sc[f],'],
    ['"data-top-pick-index":d,children:Qm("div",{className:"color-picker__button-outline"})}', '"data-top-pick-index":d,children:[Qm("div",{className:"color-picker__button-outline"},"line"),o==="elementStroke"&&window.doodle.colorKey(m)&&Qm(ls,{color:u,keyLabel:window.doodle.colorKey(m)},"key")]}'],
    ['children:m6})})]})},', 'children:m6})}),o==="elementStroke"&&qo(ls,{color:p??"#fff",keyLabel:"S"})]})},'],
    // The tidying tool, after the eraser. See tidy in page.jsx.
    // In a narrow window it is the first to go to the menu.
    ['u("eraser")&&Fe(_u,{...d}),', `u("eraser")&&Fe(_u,{...d}),u("straighten")&&Fe(re,{type:"button",icon:${tidy},keyBindingLabel:"U",title:"Turn handwriting into text \u2014 U","aria-label":"Turn handwriting into text","data-testid":"toolbar-straighten",onClick:()=>window.doodle.tidy()}),`],
    ['var fU={rectangle:4,', 'var fU={straighten:-1,rectangle:4,'],
    ['UIOptions:r,foldedTools:p})', 'UIOptions:r,foldedTools:p.filter(f=>f!=="straighten"),straighten:p.includes("straighten")})'],
    ['tUe=({app:t,activeTool:e,setAppState:o,UIOptions:r,foldedTools:n})', 'tUe=({app:t,activeTool:e,setAppState:o,UIOptions:r,foldedTools:n,straighten:st})'],
    ['Fe(ae.Item,{onSelect:()=>t.setActiveTool({type:"frame"}),icon:xo,shortcut:Gh.F', `st&&Fe(ae.Item,{onSelect:()=>window.doodle.tidy(),icon:${tidy},shortcut:"U","data-testid":"toolbar-straighten",children:"Turn handwriting into text"}),Fe(ae.Item,{onSelect:()=>t.setActiveTool({type:"frame"}),icon:xo,shortcut:Gh.F`],
  ]],
]
const ours = {
  name: "Doodle's changes",
  setup(b) {
    for (const [filter, edits] of changes) b.onLoad({ filter }, ({ path }) => {
      let contents = readFileSync(path, 'utf8')
      for (const [theirs, mine] of edits) {
        if (contents.split(theirs).length !== 2) throw new Error(`Excalidraw changed: ${theirs}`)
        contents = contents.replace(theirs, mine)
      }
      return { contents, loader: 'js' }
    })
  },
}

rmSync(out, { recursive: true, force: true })
await build({
  entryPoints: [join(here, 'page.jsx')], outdir: out, bundle: true, splitting: true, format: 'esm', minify: true,
  jsx: 'automatic', conditions: ['production'], define: { 'process.env.NODE_ENV': '"production"', 'process.env.IS_PREACT': '"false"' },
  loader: { '.woff2': 'file', '.svg': 'text' }, external: ['/fonts/*'], target: 'safari26', plugins: [ours], logLevel: 'warning',
})
cpSync(join(here, 'index.html'), join(out, 'index.html'))
cpSync(join(prod, 'fonts'), join(out, 'fonts'), { recursive: true })
