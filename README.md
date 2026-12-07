# Nitidel

A native, lightweight, open-source macOS menu bar screenshot app. Capture, annotate, extract text with local OCR, and redact sensitive data in seconds — 100% on-device, with no subscriptions or telemetry.

![Nitidel editor showing automatic sensitive-data redaction, annotations, and gradient backdrop](docs/editor-preview.png)

## Key Features

- **Fast captures:** freehand area, clean window (with automatic backdrop), full screen, or timed delay.
- **Scrolling capture:** stitch long pages into a single image while automatically removing fixed headers and footers, with optional **Auto-scroll**.
- **Built-in editor:** arrows, rectangles, ovals, lines, highlighter, freehand drawing, text, numbered steps, spotlight, crop, blur, and 7 gradient backdrops with drop shadows ready for sharing.
- **Automatic sensitive-data redaction (`⌘R`):** detects and covers emails, phone numbers, IBANs, tokens/API keys, and IP addresses with opaque blocks before sharing.
- **Local OCR (English + Spanish):** copy text directly from any screen region or from inside the editor.
- **Menu bar productivity:** pin floating captures always on top (with adjustable zoom and opacity), pick colors in `#RRGGBB`, and browse recent captures.

## Installation

**Requirements:** macOS 14 (Sonoma) or later and an Apple Silicon Mac (M1 or newer).

1. Download `Nitidel.dmg` from the [latest Release](https://github.com/alainpiloto/nitidel/releases/latest) (a `Nitidel.zip` archive is also available).
2. Open `Nitidel.dmg` and drag **Nitidel.app** into your **Applications** folder (replace the previous version when updating). Both the disk image and app are signed with Developer ID and notarized by Apple, so it opens with a double-click.
3. **First launch:** enable permission in *System Settings › Privacy & Security › Screen & System Audio Recording › Nitidel* and reopen the app.

> To use **Auto-scroll** in scrolling captures, also enable Nitidel in *Privacy & Security › Accessibility*.

You can also download the latest release from the terminal using GitHub CLI:

```bash
gh release download --repo alainpiloto/nitidel --pattern "*.dmg" --clobber
```

## Usage & Shortcuts

### Global Shortcuts (⌃⇧ + number)

| Shortcut | Action |
|---|---|
| ⌃⇧1 | Capture an area or window (click a window for a clean capture with a backdrop) |
| ⌃⇧2 | Full screen (display under cursor) |
| ⌃⇧3 | Active window |
| ⌃⇧4 | Copy text from an area (OCR, English + Spanish) |
| ⌃⇧5 | Repeat last capture area |
| ⌃⇧6 | Pin an area on screen (always on top) |
| ⌃⇧7 | Color picker (copies `#RRGGBB`) |
| ⌃⇧8 | Full screen with a 3 s delay |
| ⌃⇧9 | Scrolling capture |

While selecting: pixel & color loupe, `⏎` full screen, `C` copy color, `Shift` square selection, `Esc` cancel.

URL scheme triggers are also supported (handy for Raycast, Alfred, or Shortcuts): `open nitidel://area` (`fullscreen`, `window`, `ocr`, `repeat`, `pin`, `color`, `delayed`, `scroll`).

### Scrolling Capture

1. Press `⌃⇧9` and drag only over the scrolling content area, excluding sidebars and toolbars.
2. Scroll down with your trackpad or mouse wheel. The floating panel shows your progress.
   - You can also click **Auto-scroll** (`A`): scrolls automatically and stops at the bottom. Requires enabling Nitidel in *Privacy & Security › Accessibility*.
3. Click **Done** (`⏎`) to open the stitched image in the editor. Press `Esc` to cancel.

Frames are stitched by detecting exact pixel shifts. Fixed top and bottom bars (headers and footers) are not duplicated. If you scroll too fast, the panel prompts you to scroll back slightly.

### Editor

Tools (key): `V` select/move · `A` arrow · `R` rectangle · `O` oval · `L` line · `H` highlighter · `F` freehand · `T` text · `B` redact/blur · `N` numbered steps · `S` spotlight · `X` crop.
`1–4` stroke width · `Shift` 45° angles / square proportions · `⌫` delete selected · arrow keys nudge 1 px (`Shift` 10 px).

With `V` (select), click an annotation to select it, `Shift` + click to add or remove items, and drag on the background for marquee selection. With a single annotation selected, resize handles appear: drag corners or edges to resize or reshape (`Shift` preserves aspect ratio), and drag arrow/line endpoints to adjust direction. Text and numbered steps scale proportionally. `⌥` + drag duplicates. Right-clicking any annotation opens a context menu with these actions, color, and stroke width.

**With annotations selected:**

| Shortcut | Action |
|---|---|
| ⌘C / ⌘X / ⌘V | Copy, cut, and paste annotations (`⌘C` with no selection copies the image) |
| ⌘A | Select all annotations |
| ⌫ | Delete selection |
| ⌘D | Duplicate |
| ⌘ + arrows | Resize 1 px (`Shift` 10 px) |
| ⌘] / ⌘[ | Bring forward / send backward (with `⌥`: to front / to back) |
| ⇧H / ⇧V / ⇧R | Flip horizontal / vertical / rotate 90° |
| Tab / ⇧Tab | Select next / previous annotation |

**General editor actions:**

| Shortcut | Action |
|---|---|
| Esc / ⏎ | Copy and close (and save if auto-save is enabled) |
| ⌘C | Copy image |
| ⌘S / ⇧⌘S | Save / Save As (PNG or JPG) |
| ⌘T | Copy text from the capture |
| ⌘R | **Redact sensitive data** with opaque blocks: emails, phone numbers, IBANs, tokens/API keys, and IPs |
| ⌘B | Gradient backdrop with shadow for sharing (7 styles) |
| ⌘P | Pin on screen |
| ⌘Z / ⇧⌘Z | Undo / Redo |
| ⌘ + drag | Drag the image directly into Slack, Mail, Finder… |

### Pinned Image

Drag to move, scroll to zoom, `⌥` + scroll to adjust opacity, double-click or `Esc` to close, right-click for the context menu.

### Menu Bar

Recent captures with thumbnails, open an image from clipboard or file, open captures folder, and preferences: auto-save (in `~/Pictures/Nitidel`, named `Captura AAAA-MM-DD a las HH.MM.SS.png`), `Esc` behavior, window capture backdrop, capture sound, launch at login, and destination folder. *(Note: the app UI is currently localized in Spanish.)*

## Privacy

Nitidel runs **100% locally** on your Mac using only native Apple frameworks (`AppKit`, `ScreenCaptureKit`, and `Vision`). It collects zero telemetry, requires no account, and never sends screenshots or OCR text off your device.

## Build from Source

Requires Xcode Command Line Tools (`xcode-select --install`), macOS 14+, and Apple Silicon (`arm64`):

```bash
git clone https://github.com/alainpiloto/nitidel.git && cd nitidel && ./build.sh --install
```

This builds in release mode, runs automated self-tests, packages `build/Nitidel.app`, `build/Nitidel.dmg`, and `build/Nitidel.zip`, and launches it from `~/Applications`. Without a local Apple signing certificate, the app is ad-hoc signed and macOS will prompt for Screen Recording permission again after each rebuild.

To run only the release build and self-test without system permissions:

```bash
swift build -c release && .build/release/Nitidel --selftest /tmp/sstest
```

The self-test exercises all annotation tools, OCR, sensitive-data redaction, editor rendering, and pixel-accurate scrolling stitch tests.

For signing, notarizing, and publishing releases, see [RELEASING.md](RELEASING.md).

## Planned Improvements

- Upward scrolling capture.
- On-screen measurement ruler.
- Optional cloud upload.

## Contributing

Bug reports, suggestions, and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for build/test instructions and contribution guidelines, and [SECURITY.md](SECURITY.md) for reporting security vulnerabilities.

## License

This project is licensed under the **Apache License 2.0**. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for details.
