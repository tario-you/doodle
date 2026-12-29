# Doodle

A Mac drawing app with all of [Excalidraw](https://github.com/excalidraw/excalidraw)'s tools. Draw with a pen tablet, your trackpad, your phone or a mouse, and keep the drawings inside your Obsidian notes.

## Tools

Everything in the Excalidraw editor: pen, shapes, arrows, lines, text, sticky notes, pictures, frames, eraser, lasso, laser, bucket fill, web embeds, Mermaid diagrams, shape libraries, layers, groups, snapping, grid, find, and export to PNG, SVG or an `.excalidraw` file. It works offline. Live collaboration, share links and the AI tools need Excalidraw's own servers and are not here.

Pen lines are one width however hard you press. The properties panel can turn pressure on.

## Draw with

- **Pen tablet**: a Huion tablet covers just the Doodle window while Doodle is in front, and the whole screen again when it is not. It needs no driver. Made for the H640P. In a tall window it covers the middle, as wide as the window; the tools above it take a key, the mouse or the trackpad.
  - The buttons on the pen do nothing in Doodle. The ones on the tablet type nothing in any app, from the time Doodle sees the tablet until it is unplugged. Karabiner-Elements takes keyboards before macOS does, so with it running, turn the tablet's keys off there.
- **Trackpad** (⇧T): the whole trackpad becomes the page and one finger is the pointer, for any tool. Two fingers scroll and zoom. Esc gives the pointer back.
- **Phone**: press the phone button and scan the code. It opens in the phone's browser, so there is nothing to install. Both need to be on the same Wi-Fi. The phone has the pen and the eraser, and shows the rest.
  - A finger draws, like a pen. To find your place without looking down, hold **Hold to aim** with your thumb: the finger then only moves a dot on the Mac. Let go, and the next stroke starts at the dot.
  - Two fingers move and zoom the part of the page the phone shows.

Each tool shows its key on its button.

| Key | |
| --- | --- |
| 1 to 4 | Black, red, blue, green |
| B, E | Pen, eraser |
| V, R, D, O, A, L, T, F, H, K | Select, rectangle, diamond, ellipse, arrow, line, text, frame, hand, laser |
| U | Tidy handwriting: the selection, or the whole page |
| ⌘Z, ⇧⌘Z | Undo, redo |
| ⌘⌫ | Clear the page |
| ⌘S | Export an image |
| ⌘/ | Every command |
| ⌘N | Scratch page |
| ? | All other keys |

U straightens handwriting and writes each word it can read again in clean letters, in the same colour and place. The Mac does the reading, so nothing is sent anywhere. A word it is not sure of stays in your own hand, straightened; so do formulas, Chinese and anything not in English. It can still misread a word now and then: ⌘Z brings your writing back. Characters written over each other stay as they are, since it cannot tell which stroke belongs to which.

The letters are [EMS Delight](https://gitlab.com/oskay/svg-fonts), a font for pen plotters under the SIL Open Font License.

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

Restart Obsidian and turn on **Doodle** in Settings, Community plugins. Then run **Insert doodle** from the command palette. Click a doodle in a note to draw on it. The note updates as you draw.

A doodle is an ordinary SVG that also holds its scene, so it shows anywhere, with or without the plugin. Doodles from before Excalidraw open as they were; the first edit saves them in the new form, and the old file is kept in `~/Library/Application Support/Doodle/Before Excalidraw`.

## Lag

The phone button's panel shows the time from phone to Mac. A cable should beat Wi-Fi: connect an iPhone by USB, turn on Personal Hotspot, and Doodle moves to the cable by itself. The cable path has not been tried on a real cable yet.

## Privacy

Everything stays on your Mac and your own network. The phone link is off until you first press the phone button, and only a phone that scanned the code can draw. The link is plain HTTP, so use it on a network you trust.

## Test

```sh
node web/build.mjs && swift test
```

## Credits

The editor is [Excalidraw](https://github.com/excalidraw/excalidraw). Built from [Napkin](https://github.com/alex-k03/napkin) by Alexander Kharchenko. The phone's ink is [perfect-freehand](https://github.com/steveruizok/perfect-freehand) by Steve Ruiz. All are MIT, and so is this.
