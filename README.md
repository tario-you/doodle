# Doodle

A small native Mac drawing app. Draw with your trackpad, your phone, a mouse or a pen tablet, and keep the drawings inside your Obsidian notes.

## Draw with

- **Trackpad** (T): the whole trackpad becomes the page and one finger is the pen. Two fingers scroll and zoom. Esc gives the pointer back.
- **Phone**: press the phone button and scan the code. It opens in the phone's browser, so there is nothing to install. Both need to be on the same Wi-Fi.
  - A finger draws, like a pen. To find your place without looking down, hold **Hold to aim** with your thumb: the finger then only moves a dot on the Mac. Let go, and the next stroke starts at the dot.
  - Two fingers move and zoom the part of the page the phone shows.
- **Mouse or pen tablet**: draw on the page. A line is one width, however hard you press.
  - A Huion tablet covers just the Doodle window while Doodle is in front, and the whole screen again when it is not. It needs no driver. Made for the H640P.
  - A button on the pen's side switches to the eraser, and back to your last colour.

Four line widths, and a line keeps its width at any zoom. The eraser removes whole strokes. The page saves itself.

| Key | |
| --- | --- |
| 1 to 4 | Colour |
| E | Eraser |
| [ and ] | Thinner, thicker |
| ⌘Z, ⇧⌘Z | Undo, redo |
| ⌘⌫ | Clear the page |
| ⌘S | Export as PNG |
| ⌘0 | Scratch page |

## Install

Needs macOS 26 and Xcode 26 or later.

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

Restart Obsidian and turn on **Doodle** in Settings, Community plugins. Then run **Insert doodle** from the command palette. Click a doodle in a note to draw on it. The note updates after each stroke.

A doodle is an ordinary SVG that also holds its strokes, so it shows anywhere, with or without the plugin.

## Lag

The phone button's panel shows the time from phone to Mac. A cable should beat Wi-Fi: connect an iPhone by USB, turn on Personal Hotspot, and Doodle moves to the cable by itself. The cable path has not been tried on a real cable yet.

## Privacy

Everything stays on your Mac and your own network. The phone link is off until you first press the phone button, and only a phone that scanned the code can draw. The link is plain HTTP, so use it on a network you trust.

## Test

```sh
swift test
```

## Credits

Built from [Napkin](https://github.com/alex-k03/napkin) by Alexander Kharchenko. The ink is [perfect-freehand](https://github.com/steveruizok/perfect-freehand) by Steve Ruiz. Both are MIT, and so is this.
