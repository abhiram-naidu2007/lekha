# lekha

lekha (లేఖ, "letter" or "writing") is the notes app I use every day. You type and write by hand on the same page, and it opens in about a tenth of a second.

I wanted something like Apple Notes or GoodNotes on Linux, but faster and without the clutter. So I wrote it from scratch in Zig. It draws itself with OpenGL ES straight on Wayland, with no toolkit in between.

## What it does

- **Writing:** headings, lists, checklists, quotes, code, tables and pictures. Markdown shortcuts work as you type.
- **Pen:** pressure, five brushes, a highlighter, an eraser and a lasso. Hold the pen still to snap a shape. Scribble over something to delete it. Strike a line through words to cross them out.
- **Charts and diagrams from plain text:** bar, line, pie and more, plus flowcharts, mind maps, sequence, class, database (ER), state, Gantt and Sankey diagrams. Paste Mermaid and it just works. Drag a box to move it, and export any chart as PNG or SVG.
- **Linking:** `[[links]]`, #tags, backlinks and a graph of every note. Ctrl+click a link to read that note beside the one you're in.
- **History:** replay how a note was written, and bring back any moment.
- **Quick note:** `lekha --capture` opens a small window from anywhere and files the note when you press Ctrl+Enter.
- **PDFs:** drop a PDF in (or run `lekha file.pdf`) and write on its pages. Only the pages on screen are drawn, on a separate thread, so even a 500-page book opens instantly.
- **Tablet mode:** F11 hides everything except the page.

You don't need to learn any of this first. Press **F1** for every feature and its key, **Ctrl+P** for every command, or **/** on an empty line to insert something.

## Building

You need Zig 0.17.1 and the development files for Wayland, EGL, GLESv2, FreeType, HarfBuzz, xkbcommon, fontconfig, libpng, zlib and ICU. For PDFs, run `tools/get-pdfium.sh` once. It downloads Google's PDFium library (checked against a fixed hash) to `~/.local/opt/pdfium`. lekha only loads it when you open a PDF.

```sh
zig build -Doptimize=ReleaseFast --prefix ~/.local
```

Your notes are plain folders and JSON files in `~/Documents/Notes`, so you can read them without lekha. Set `LEKHA_DIR` to use another folder. Settings live in `~/.config/lekha/settings.conf`, and there's a Settings page in the app too (Ctrl+,).

## Tests

```sh
tests/run.sh               # debug build
tests/run.sh ReleaseFast
```

The tests are small scripts in `tests/*.lks` that type, click and draw in a hidden window and then check the result. Nothing appears on your screen. To try one by hand:

```sh
LEKHA_DIR=$(mktemp -d) zig-out/bin/lekha --render out.png --script tests/charts.lks
```
