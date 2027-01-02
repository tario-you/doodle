<div align="center">

<img src="icon.png" width="96" alt="">

# Doodle

**Draw on your Mac with a pen tablet, your trackpad or your phone.**<br>
All of [Excalidraw](https://github.com/excalidraw/excalidraw)'s tools, offline, with every drawing living inside your Obsidian notes.

[Install](#install) · [Draw with](#draw-with) · [Handwriting to text](#handwriting-to-text) · [Obsidian](#obsidian) · [Keys](#keys)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" width="900" alt="The Doodle window: a pen tablet, a trackpad and a phone draw a cat in Doodle, and the cat shows in an Obsidian note">
</picture>

</div>

## Handwriting to text

Press <kbd>U</kbd>. Each written line becomes text where it was, in its own colour, all in one font and size. Drawings keep their shape.

<table>
<tr><td align="center"><b>Before</b></td><td align="center"><b>After <kbd>U</kbd></b></td></tr>
<tr><td>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hand-dark.png">
  <img src="docs/hand-light.png" width="420" alt="A handwritten, slanted list of weekend plans beside a drawn sun">
</picture>

</td><td>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/typed-dark.png">
  <img src="docs/typed-light.png" width="420" alt="The same list as typed text, beside the same sun">
</picture>

</td></tr>
</table>

- The Mac does the reading, so nothing is sent anywhere.
- It types its best guess for every word, so messy ones can come out wrong. Double-click a line to correct it, or press <kbd>⌘Z</kbd> to have your writing back.
- Press it again on a page that is already typed to even out its text.
- Formulas, Chinese and anything not in English stay handwritten.

## Draw with

| With | How it works |
| --- | --- |
| **Pen tablet** | While Doodle is in front, the pen of a Huion tablet works like a mouse: put it down anywhere and it goes on from the pointer. Lift it off the tablet to move your hand. It needs no driver. Made for the H640P. |
| **Trackpad** <kbd>⇧T</kbd> | The whole trackpad becomes the page and one finger is the pointer, for any tool. Two fingers scroll and zoom. <kbd>Esc</kbd> gives the pointer back. |
| **Phone** | Press the phone button and scan the code. It opens in the phone's browser, so there is nothing to install. |
| **Mouse** | Every tool works with it, and <kbd>⌃</kbd> with the wheel zooms. |

Pen lines are one width however hard you press. The properties panel can turn pressure on.

<details>
<summary>More on the tablet and its buttons</summary>
<br>

Behind other windows the pen is macOS's again, or its driver's. To have it work like a mouse there too, pick Relative Mode in OpenTabletDriver.

The buttons on the pen do nothing in Doodle. The ones on the tablet type nothing in any app, from the time Doodle sees the tablet until it is unplugged. Karabiner-Elements takes keyboards before macOS does, so with it running, turn the tablet's keys off there.

</details>

### On the phone

<table>
<tr><td width="260">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/phone-dark.png">
  <img src="docs/phone-light.png" width="230" alt="Doodle in the phone browser: the drawing, four pens, an eraser, line width, undo and a Hold to aim button">
</picture>

</td><td>

**A finger draws, like a pen.** The phone has the pen and the eraser, and shows the rest of the page.

**Hold to aim** finds your place without looking down. Hold it with your thumb and the finger only moves a dot on the Mac. Let go, and the next stroke starts at the dot.

**Two fingers** move and zoom the part of the page the phone shows.

Both need to be on the same Wi-Fi. The phone button's panel shows the time from phone to Mac. A cable should be faster: connect an iPhone by USB, turn on Personal Hotspot, and Doodle moves to the cable by itself. That path has not been tried on a real cable yet.

</td></tr>
</table>

## Tools

Everything in the Excalidraw editor: pen, shapes, arrows, lines, text, sticky notes, pictures, frames, eraser, lasso, laser, bucket fill, web embeds, Mermaid diagrams, shape libraries, layers, groups, snapping, grid, find, and export to PNG, SVG or an `.excalidraw` file.

Live collaboration, share links and the AI tools need Excalidraw's own servers and are not here.

## Keys

Each tool and colour shows its key on its button.

| Key | | Key | |
| --- | --- | --- | --- |
| <kbd>1</kbd> to <kbd>4</kbd> | Black, red, blue, green | <kbd>U</kbd> | Handwriting to text |
| <kbd>S</kbd> | Open or close every colour, each with its key | <kbd>⌘Z</kbd> <kbd>⇧⌘Z</kbd> | Undo, redo |
| <kbd>B</kbd> <kbd>E</kbd> | Pen, eraser | <kbd>⌘⌫</kbd> | Clear the page |
| <kbd>V</kbd> <kbd>H</kbd> | Select, hand | <kbd>⌘S</kbd> | Export an image |
| <kbd>R</kbd> <kbd>D</kbd> <kbd>O</kbd> | Rectangle, diamond, ellipse | <kbd>⌘N</kbd> | Scratch page |
| <kbd>A</kbd> <kbd>L</kbd> | Arrow, line | <kbd>⌘/</kbd> <kbd>?</kbd> | Every command, all other keys |
| <kbd>T</kbd> <kbd>F</kbd> <kbd>K</kbd> | Text, frame, laser | | |

## Install

Needs macOS 26, Xcode 26 or later, and Node 20 or later to bundle the editor.

```sh
git clone https://github.com/tario-you/doodle.git
cd doodle
scripts/build-app.sh
cp -R dist/Doodle.app /Applications/
```

The script signs with your Apple Development certificate if you have one. Without one, macOS may ask whether to let the phone connect.

## Obsidian

```sh
mkdir -p "/path/to/vault/.obsidian/plugins/doodle"
cp obsidian/* "/path/to/vault/.obsidian/plugins/doodle/"
```

1. Restart Obsidian and turn on **Doodle** in Settings, Community plugins.
2. Run **Insert doodle** from the command palette.
3. Click a doodle in a note to draw on it. The note updates as you draw.

A doodle is an ordinary SVG that also holds its scene, so it shows anywhere, with or without the plugin.

<details>
<summary>Doodles from before Excalidraw</summary>
<br>

They open as they were. The first edit saves them in the new form, and the old file is kept in `~/Library/Application Support/Doodle/Before Excalidraw`.

</details>

## Privacy

Everything stays on your Mac and your own network. The phone link is off until you first press the phone button, and only a phone that scanned the code can draw. The link is plain HTTP, so use it on a network you trust.

## Test

```sh
node web/build.mjs && swift test
```

## Credits

The editor is [Excalidraw](https://github.com/excalidraw/excalidraw). Built from [Napkin](https://github.com/alex-k03/napkin) by Alexander Kharchenko. The phone's ink is [perfect-freehand](https://github.com/steveruizok/perfect-freehand) by Steve Ruiz. All are MIT, and so is this.
