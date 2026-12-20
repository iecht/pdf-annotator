# PDF Annotator

A small native macOS app for reading and marking up PDFs (Swift, AppKit, PDFKit). Annotations are written into the PDF file itself.

It started because highlights drawn by the built-in Preview app came out wrong on text inside table cells.

## Features

- Character-level text selection, including inside table cells; highlight, underline, strikethrough
- Notes typed directly on the page. Longer notes collapse to "… ＋" and open on click
- Rough hand-drawn strokes snap to lines, rectangles, triangles, circles and ellipses
- Right-click a note to keep it expanded or change its color
- Scanned pages: with the optional [PaddleOCR-VL plugin](plugins/paddleocr-vl), recognize text locally, then select, search and highlight it
- Text recognition is a plugin: install, turn off or remove it in Settings → Plugins; view the words of the current page in a side panel, or export them all as Markdown
- Page rotation, and automatic straightening of crooked scans
- Where no text is recognized, highlight by glyph shape
- Delete several highlights at once from the sidebar; settings for backups
- Thumbnails, table of contents, and a "Highlights and Notes" sidebar with grouping by page, color or type
- Interface in English or Simplified Chinese, following the system language

## Install

Download the zip from [Releases](../../releases), unzip it, and move **PDF Annotator** to Applications.

The app is ad-hoc signed and **not notarized**, so macOS blocks it the first time. Open it once, then allow it in System Settings → Privacy & Security → Open Anyway. If you prefer not to do that, build it yourself.

Requires macOS 26 or later.

## Build from source

With the Command Line Tools installed:

```sh
./build.sh
open "dist/PDF Annotator.app"
```

## Try it

[`samples/lorem-ipsum.pdf`](samples/lorem-ipsum.pdf) is two pages of placeholder text with a table. Things to check:

1. Drag across a few letters inside a table cell, then highlight them.
2. Add a short note and a long one; save, reopen, and expand the long one.
3. Draw a rough circle and a rough rectangle with the shape tool.
4. Rotate a page.

Regenerate the file with `swift samples/make-sample.swift`.

## Good to know

- Before the first overwrite of a file, the original is copied to `~/Library/Application Support/PDF Annotator/backups/`. Backups are not deleted automatically.
- New annotations record your macOS full name as their author.
- Each note also gets a hidden standard text annotation holding its full text, so other readers such as Preview can show it.
- `Sources/Sharpen.swift` relies on a private PDFKit layer class name. If a macOS update renames it, annotations only look less sharp.
- Encrypted PDFs cannot be saved.
- Source comments are in English; localization keys are Chinese strings.
