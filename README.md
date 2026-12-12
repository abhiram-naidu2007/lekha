# lekha

*లేఖ (lekha): Telugu for a letter, or a piece of writing. Also the name of the app I won't shut up about.*

A notes app for people who think Electron was a mistake.

You type in it, you write in it with a pen, you scribble on PDFs from class. Then it turns your handwriting into text, in about 5 milliseconds, without sending a single byte anywhere.

## How this happened

I was buying a drawing tablet and went looking for a notes app on Linux. Every one I tried did at least one of these:

- looked like it was designed in 2009 and never told
- took two seconds to open, to show me a to-do list
- shipped an entire web browser to render that to-do list

Apple Notes and GoodNotes get this right on Apple hardware. I don't have Apple hardware. So I wrote one.

No GTK. No Qt. No Electron. lekha is written in Zig and paints every pixel itself with OpenGL ES, straight on Wayland. The whole thing is an 11 MB binary that starts in a tenth of a second. Your text editor probably takes longer to load its plugins.

## What it does

- **Writing.** Headings, lists, checklists, quotes, code, tables, pictures. Markdown works as you type (`# `, `- `, `[] `, `**bold**`), or select text and use the little format bar.
- **Pen.** Fountain, ballpoint, brush, pencil and nib, all pressure-sensitive, plus a highlighter, eraser and lasso. Hold the pen still at the end of a line and your wobbly circle becomes a real circle. Scribble over something to delete it. Strike through words to cross them out, like a civilised person.
- **Handwriting to text.** Lasso what you wrote and press Ctrl+Shift+T. A small neural network (245k numbers, 1 MB) reads it right on your CPU in 3 to 7 ms per line. No cloud, no account, no "AI assistant".
- **PDFs.** Drop one in and every page becomes part of a note you can write on. It only draws the pages you're looking at, on a separate thread, so an 80-page textbook opens before you finish blinking.
- **Charts and diagrams from text.** Bar, line, pie and friends. Flowcharts, mind maps, sequence, class, database, state, Gantt and Sankey diagrams. Paste Mermaid and it just draws. Drag boxes where you want them. Export as PNG or SVG.
- **Links.** `[[links]]`, #tags, backlinks and a graph of everything. Ctrl+click a link to read that note beside the one you're in.
- **Time travel.** lekha records how each note was written. Replay it like a video and bring back any moment, including the paragraph you deleted at 2 am.
- **Quick note.** Super+Alt+N from anywhere, type, Ctrl+Enter, gone. It's filed.
- **Tablet mode.** F11 and everything but the page disappears.

Don't read a manual. **F1** lists every feature and its key, **Ctrl+P** finds any command, and **/** on an empty line inserts stuff.

## Things I'm stubborn about

- **Fast is a feature.** 0.1 s to start, about 90 MB of memory, typing never waits for the disk. When a number gets worse, it's a bug.
- **Your notes are files.** Every note is a folder with a JSON file and its pictures, in `~/Documents/Notes`. No database, no sync service, no account. If lekha vanished tomorrow you could still read everything with `cat`.
- **Nothing leaves your machine.** Not your notes, not your handwriting, not your "analytics".
- **Undo means undo.** Ink, text, diagrams, deleted notes (they go to `.trash`).

## Building

You need Zig 0.17.1 and the usual Linux desktop libraries: Wayland, EGL, GLESv2, FreeType, HarfBuzz, xkbcommon, fontconfig, libpng, zlib and ICU.

```sh
zig build -Doptimize=ReleaseFast --prefix ~/.local
tools/get-pdfium.sh   # once: PDF support (Google's PDFium, checked against a fixed hash)
tools/get-htr.sh      # once: the handwriting model (also hash-checked)
```

Both extras are only loaded the moment you use them, so they cost nothing until then. `LEKHA_DIR` moves your notes somewhere else. Settings live in the app (Ctrl+,) and in `~/.config/lekha/settings.conf`.

## Tests

```sh
tests/run.sh               # debug build
tests/run.sh ReleaseFast
```

Every test is a small script in `tests/*.lks` that types, clicks, draws and writes by hand in an invisible window, then checks what happened. Nothing pops up on your screen, so run them whenever you like.

## Fine print

- This is a personal project I use every day, not a product. The file format can still change.
- The handwriting model is [OnlineHTR](https://github.com/PellelNitram/OnlineHTR) by Martin Lellep, an implementation of Google's paper "Fast multi-language LSTM-based online handwriting recognition" (Carbune et al., 2020). It reads English only. It was trained on IAM-OnDB, which is licensed for non-commercial research, so the same goes for the model. `get-htr.sh` downloads it from the author; it isn't stored in this repo.
- PDFs are drawn by [PDFium](https://pdfium.googlesource.com/pdfium/), using [bblanchon's builds](https://github.com/bblanchon/pdfium-binaries).
