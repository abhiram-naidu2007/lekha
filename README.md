# lekha

lekha is a notes app for Linux where you can type and write with a pen on the same page.

![A note in lekha with text, a checklist, a flowchart and handwriting](docs/screenshot.png)

I started it because I bought a drawing tablet and couldn't find a notes app on Linux that I wanted to open every day. The good-looking ones were slow to start. The fast ones looked like they came from 2009. Nearly all of them shipped a whole web browser to show me a to-do list.

So I wrote my own, in Zig, drawing straight to the screen with OpenGL. The name is Telugu: లేఖ means a letter, or something written.

## What it does

You type the way you'd expect. Headings, lists, checklists, quotes, code and tables are all there, and Markdown shortcuts like `# ` and `**bold**` work as you type. Select some text and a small bar shows up with the formatting buttons. Right-click anything and you get the options that make sense for whatever is under the pointer.

When you pick up the pen, it writes wherever you put it, with pressure, five brush types and a highlighter. Hold the pen still at the end of a line and a shaky circle turns into a clean one. Scribble over something to delete it. Draw a line through words to cross them out. Lasso your handwriting and press Ctrl+Shift+T to turn it into typed text.

Drop a PDF in and you can write on its pages. This is mostly how I read lecture slides now.

Charts and diagrams are written as plain text, the same way Mermaid works, and drawn as you type. Bar charts, flowcharts, mind maps, sequence, class, database and Gantt diagrams all work. You can drag the boxes around afterwards, and export any of them as PNG or SVG.

Notes link to each other with `[[double brackets]]` and #tags. There's a graph view, and Ctrl+click on a link opens that note beside the one you're reading. lekha also keeps a record of how each note was written, so you can replay it and pull back a paragraph you deleted last week.

You don't need to read anything first. F1 lists every feature with its key, and Ctrl+P finds any command by name.

## How fast

Measured on my laptop, an Intel Core i5-13420H with its built-in graphics, using the release build:

| | |
|---|---|
| Start, until the first frame is drawn | 30 ms |
| Memory with a note open | about 93 MB |
| Typing, from key press to pixels, in a 2,000-paragraph note | 2.9 ms |
| Scrolling the same note, one frame | 0.7 ms |
| Turning one line of handwriting into text | 3 to 7 ms |
| Drawing one PDF page | 8 to 30 ms |

About 44 MB of that memory is a library the Intel graphics driver loads, and lekha can't avoid it. The graph view is the slow part: it's smooth up to about 500 notes, but with 2,000 notes each frame takes around 20 ms, because every link is a line the GPU has to draw.

## Installing

You need Zig 0.17.1 and the usual Linux desktop libraries: Wayland, EGL, GLESv2, FreeType, HarfBuzz, xkbcommon, fontconfig, libpng, zlib and ICU.

```sh
zig build -Doptimize=ReleaseFast --prefix ~/.local
tools/get-pdfium.sh   # for PDFs
tools/get-htr.sh      # for handwriting recognition
```

The two scripts download PDFium and the handwriting model and check them against fixed hashes. lekha only loads them when you open a PDF or convert handwriting, so you can skip both if you don't need them.

Notes are saved in `~/Documents/Notes`, one folder per note, with the text in a JSON file and pictures next to it. There's no database and nothing goes to the internet. Set `LEKHA_DIR` if you want them somewhere else.

## Tests

```sh
tests/run.sh
tests/run.sh ReleaseFast
```

Each test is a short script in `tests/` that types, clicks and draws in an invisible window and checks the result, so you can run them while you work.

## Limits

This is my personal project, and I use it every day. It isn't a finished product, and the note format may still change.

Handwriting recognition reads English only. On the test samples it gets about 1 character in 16 wrong, and it works line by line. The model is [OnlineHTR](https://github.com/PellelNitram/OnlineHTR) by Martin Lellep, based on Google's paper on fast LSTM handwriting recognition (Carbune et al., 2020). It was trained on the IAM-OnDB dataset, which only allows non-commercial use, so the same applies to the model. The download script fetches it from the author's page; it isn't stored in this repository.

PDFs are drawn by Google's [PDFium](https://pdfium.googlesource.com/pdfium/), using [these builds](https://github.com/bblanchon/pdfium-binaries).
