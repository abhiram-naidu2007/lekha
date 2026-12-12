# lekha

*లేఖ: Telugu for a letter, or a piece of writing.*

lekha is my notes app. I type in it, I write in it with a pen, and I draw on PDFs from class. It opens in about a tenth of a second, which is the main reason it exists.

## Why I made it

I was getting a drawing tablet, and every notes app I tried on Linux had one of three problems. It looked like 2009, it took a second or two to open, or it needed a web browser to show me a to-do list. Apple Notes and GoodNotes get this right on a Mac or an iPad, so I set out to build that for my laptop, and make it faster.

So lekha is written from scratch in Zig. It draws every pixel itself with OpenGL ES, straight on Wayland, with no GTK, Qt or Electron in between. The whole program is about 11 MB.

## What it can do

- **Write.** Headings, lists, checklists, quotes, code, tables and pictures. Markdown works as you type: `# `, `- `, `[] `, `**bold**`.
- **Draw.** Pressure-sensitive pens (fountain, ballpoint, brush, pencil, nib), a highlighter, an eraser and a lasso. Hold the pen still at the end of a line and it snaps into a clean shape. Scribble over something to delete it. Strike through words to cross them out.
- **Mark up PDFs.** Drop a PDF in and every page becomes part of a note you can write on. Only the pages on screen get drawn, on a separate thread, so an 80-page book shows up straight away.
- **Make charts and diagrams from text.** Type a few lines and get bar, line or pie charts, flowcharts, mind maps, sequence, class, database and state diagrams, Gantt charts or Sankey flows. It reads Mermaid too. Drag the boxes around, and export any of it as PNG or SVG.
- **Link your thinking.** `[[links]]`, #tags, backlinks and a graph of every note. Ctrl+click a link to open that note beside the one you're in.
- **Rewind.** lekha records how a note was written. You can replay it like a video and bring back any moment.
- **Catch ideas fast.** Super+Alt+N opens a small quick-note window from anywhere. Ctrl+Enter files it away.
- **Get out of the way.** F11 hides everything but the page.

You don't have to learn any of it up front. **F1** shows every feature and its key, **Ctrl+P** finds any command, and **/** on an empty line inserts things.

## Things I care about

- **Fast is a feature.** It starts in about 0.1 s and uses about 90 MB of memory. Typing never waits for the disk, and saving happens on a background thread.
- **Your notes are yours.** Each note is a plain folder with a JSON file and its pictures in `~/Documents/Notes`. No database, no account, no cloud. If lekha disappeared tomorrow, your notes would still be readable.
- **No surprises.** Deleted notes go to a `.trash` folder you can restore from. Undo works on everything, ink included.

## Building it

You need Zig 0.17.1 and the development files for Wayland, EGL, GLESv2, FreeType, HarfBuzz, xkbcommon, fontconfig, libpng, zlib and ICU.

```sh
zig build -Doptimize=ReleaseFast --prefix ~/.local
tools/get-pdfium.sh        # once, for PDFs
```

`get-pdfium.sh` downloads Google's PDFium library (checked against a fixed hash) into `~/.local/opt/pdfium`. lekha only loads it when you actually open a PDF, so it costs nothing otherwise.

To keep your notes somewhere else, set `LEKHA_DIR`. Settings are in the app (Ctrl+,) and in `~/.config/lekha/settings.conf`.

## Testing it

```sh
tests/run.sh               # debug build
tests/run.sh ReleaseFast
```

Each test is a little script in `tests/*.lks` that types, clicks and draws in an invisible window, then checks what happened. Nothing ever shows up on your screen, so you can run them while you work.

## Fair warning

This is a personal project that I use every day. It isn't a product. The file format may still change, and handwriting recognition isn't finished yet.
