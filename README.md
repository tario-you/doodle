# Doodle

A small native Mac drawing app. Draw with:

- **Trackpad** (T): the trackpad is the page and your finger is the pen. Two fingers scroll and zoom. Esc gives the pointer back.
- **Phone**: scan the code and draw in the phone's browser, on the same Wi-Fi. Nothing to install.
- **Mouse or drawing tablet**: draw on the page. Tablets use pen pressure and the eraser tip.

1 to 4 pick a colour, E is the eraser, ⌘Z undo, ⇧⌘Z redo, ⌘⌫ clear, ⌘S export as PNG. The page saves itself.

Build: `scripts/build-app.sh` makes `dist/Doodle.app`. Test: `swift test`.

Built on [Napkin](https://github.com/alex-k03/napkin) and [perfect-freehand](https://github.com/steveruizok/perfect-freehand), both MIT.
