// Bundles the page: Doodle's own code, React and the Excalidraw editor, with its fonts, into one folder that works offline.
import { build } from 'esbuild'
import { cpSync, readFileSync, rmSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url)), out = process.argv[2] ?? join(here, '../.build/page')
const prod = join(here, 'node_modules/@excalidraw/excalidraw/dist/prod')

/// The pen's three widths. Excalidraw draws an even pen line 2.8 times as wide as this number: 0.8, 1.2 and 2.5 on the page.
const widths = {
  name: 'pen widths',
  setup(b) {
    b.onLoad({ filter: /@excalidraw\/common\/dist\/prod\/index\.js$/ }, ({ path }) => {
      const theirs = '{thin:.5,medium:1,bold:2,extraBold:4}', code = readFileSync(path, 'utf8')
      if (code.split(theirs).length !== 2) throw new Error('Excalidraw changed how it keeps pen widths')
      return { contents: code.replace(theirs, '{thin:.286,medium:.429,bold:.893,extraBold:1.786}'), loader: 'js' }
    })
  },
}

rmSync(out, { recursive: true, force: true })
await build({
  entryPoints: [join(here, 'page.jsx')], outdir: out, bundle: true, splitting: true, format: 'esm', minify: true,
  jsx: 'automatic', conditions: ['production'], define: { 'process.env.NODE_ENV': '"production"', 'process.env.IS_PREACT': '"false"' },
  loader: { '.woff2': 'file' }, external: ['/fonts/*'], target: 'safari26', plugins: [widths], logLevel: 'warning',
})
cpSync(join(here, 'index.html'), join(out, 'index.html'))
cpSync(join(prod, 'fonts'), join(out, 'fonts'), { recursive: true })
