# lekha

lekha is the notes app I wrote for myself. It runs on Linux, and you can type and write with a pen on the same page.

![A note in lekha with text, a checklist, a flowchart and some handwriting](docs/screenshot.png)

## Why it exists

I was getting a drawing tablet and went looking for somewhere to write with it. I tried most of the notes apps on Linux. Some were lovely but took a couple of seconds to open, which is long enough to forget what you were about to write down. Some were fast but felt like filling in a tax form. A few shipped an entire web browser to show me a to-do list, which is a lot of browser for three checkboxes.

I'd seen how good this can feel on an iPad with GoodNotes or Procreate, and I wanted that on my laptop. So I started building it, and slowly it turned into the app I now keep my notes in.

It's written in Zig and draws everything itself with OpenGL, straight on Wayland. That's the main reason it starts in about a thirtieth of a second. The name is Telugu: లేఖ means a letter, or something written by hand.

## What you can do with it

Type like you would anywhere else. Headings, lists, checklists, quotes, code and tables are all there, and Markdown shortcuts like `# ` or `**bold**` work while you type. Select some text and a small bar appears with the formatting buttons. Right-click anything and you'll get the options that make sense for that thing. Misspelt words get a dotted red line, and right-clicking one offers fixes, using the Hunspell dictionary that's already on most Linux systems. Text can be coloured, headings fold away with the little arrow next to them, `Ctrl+Shift+O` jumps to any heading in the note, ticked checklist items can move to the bottom of their list, and Ctrl and the plus key zooms in (a pinch on the trackpad does too). You can write on one continuous page, switch to separate A4 sheets (`Ctrl+Shift+Enter` for a new page), or turn on the infinite 2D canvas in Settings and pan sideways with a trackpad swipe, Shift+wheel, or middle-drag.

Maths works the way it does on most of the internet: type `$$ ` for a formula on its own line, or put `$x^2$` inside a sentence. It's typeset properly, fractions and square roots and all, with the STIX Two Math font that comes inside the app.

Pick up the pen and write wherever you like on the page. It feels pressure, and there are five pens plus a highlighter. If you hold the pen still at the end of a line, your wobbly circle becomes a proper circle. Scribble over something to delete it, or draw a line through words to cross them out. When you stop for a second, a small chip above your writing shows what it thinks you wrote, and tapping it swaps the ink for text. Lasso something and press Ctrl+Shift+T if you'd rather choose yourself. It does well with neat handwriting. Doctor's-prescription handwriting, less so. Search finds words in your handwriting too, even the ones you never converted.

Lasso some ink to move it, scale it from a corner or turn it with the knob on top (hold Shift while dragging for a rectangle). Selected shapes can be filled in from `Ctrl+P`, and `Draw axes` lets you drag out x and y axes with arrows and tick marks. Drawing layers let you add, hide, switch, merge and delete layers (saved with the note and preserved in `.xopp`), floating 2D text boxes can be dragged and resized anywhere on the canvas, and reusable ink stamps live in the Stickers & Elements panel. Draw a few boxes and arrows, lasso them and press Ctrl+Shift+D, and they become a proper flowchart with your handwriting as the labels. Drag in the thin strip at the left edge to make room in the middle of a page. Hold Alt to erase without switching tools, and Ctrl+click any ink to pick up its colour and pen, like the eyedropper in Procreate.

Press `Ctrl+Shift+A` or click the mic button in the header to record audio alongside the note. Recordings save next to the note as `.opus` files. During playback, ink you wrote later stays faint and fills in as the audio reaches it, and tapping a stroke in text mode jumps straight to when you wrote it. Recordings can be scrubbed, switched or deleted right from the playback bar.

Drop a PDF in and you can write on its pages, which is exactly what I wanted for lecture slides. You can select, copy, highlight and search (`Ctrl+F`) the text right on those PDF pages, follow internal or web links inside the PDF, fill out interactive PDF form fields, browse its outline bookmarks and page thumbnails (with page duplicate, reorder and delete in Separate A4 pages mode), and when you export the note back to PDF, the imported PDF pages stay vector rather than turning into bitmaps. Xournal++ files open and export too (including layers). When you're done, any note exports as a PDF with real text you can select (filled shapes stay filled), or prints. The Export button also writes PNG pictures, Markdown and Xournal++, and lets you pick the paper, the margins and which pages. F5 makes the note fill the screen with a laser pointer, for when you have to explain it to someone.

Charts and diagrams are written as a few lines of plain text and drawn while you type, a bit like Mermaid. Flowcharts, mind maps, sequence, class, database and Gantt diagrams all work. You can drag the boxes around afterwards and export any of it as a PNG or SVG.

Notes link to each other with `[[double brackets]]` and #tags, there's a graph of everything, and Ctrl+click on a link opens that note beside the one you're in. lekha also remembers how each note was written, so you can replay it and bring back the paragraph you deleted at 2 am and regretted at 9. Deleted notes wait in Recently Deleted for 30 days, like on a phone.

You don't need to read any of this, honestly. F1 shows every feature and its key, Ctrl+P finds any command by name, and if you don't like a key you can change it in `~/.config/lekha/keys.conf`.

## How fast it is

I measured these on my laptop, an Intel Core i5-13420H using its built-in graphics, with the release build:

| | |
|---|---|
| Opening the app, until the first frame | 30 ms |
| Memory with a note open | about 93 MB |
| Typing, key press to pixels, in a 2,000-paragraph note | 2.9 ms |
| Scrolling that note, one frame | 0.7 ms |
| Reading one line of handwriting | 3 to 7 ms |
| Drawing one PDF page | 8 to 30 ms |

It isn't all good news. About 44 MB of that memory is a library the Intel graphics driver insists on loading, and I haven't found a way around it. The graph view is the slowest part: it's smooth up to around 500 notes, but with 2,000 notes each frame takes about 20 ms, because every link is a line the GPU has to draw.

## Installing

You'll need Zig 0.17.1 and the usual desktop libraries: Wayland, EGL, GLESv2, FreeType, HarfBuzz, xkbcommon, fontconfig, libpng, zlib and ICU. PDF export loads `libcairo2` at runtime, audio recording and playback load `libopus`, `libogg` and PulseAudio or PipeWire at runtime, and optional `pdflatex` or `typst` binaries are used if you ask to render a block externally.

```sh
zig build -Doptimize=ReleaseFast --prefix ~/.local
tools/get-pdfium.sh   # if you want PDFs
tools/get-htr.sh      # if you want handwriting to text
```

The two scripts download PDFium and the handwriting model and check them against fixed hashes. lekha only loads them the first time you open a PDF or convert handwriting, so you can skip either one.

Your notes live in `~/Documents/Notes`, one folder per note, with the text in a JSON file and any pictures or `.opus` recordings next to it. Each stroke keeps when it was drawn, down to every point, the way Apple's PencilKit does, so replays, audio sync and handwriting reading know how you actually wrote it. There's no database, no account, and nothing leaves your computer. Set `LEKHA_DIR` if you'd like them somewhere else.

## Tests

```sh
tests/run.sh
tests/run.sh ReleaseFast
```

Each test is a short script in `tests/` that types, clicks and draws in an invisible window and then checks what happened. Nothing pops up on your screen.

## What it can't do yet

Handwriting recognition only knows English and gets about one character in sixteen wrong. Notes stay local in folders (`~/Documents/Notes` — there is no built-in cloud sync or iPad app), and the app is Linux Wayland-only. Since it's a project I work on in my spare time, the note format might still change.

I'd also love to say it's been tested with lots of tablets and trackpads. So far the pen and pan side has mostly met a mouse and headless test scripts, because real tablet hardware testing is still limited.

## Thanks

lekha borrows ideas from a lot of people's work. Apple Notes, Notability and GoodNotes showed me what a notes app should feel like, and Procreate showed how little interface a drawing app actually needs. Ink & Switch's Muse convinced me to keep modes and chrome out of the way. Steve Ruiz's perfect-freehand taught me a lot about how a stroke should start and end, and Rnote and Xournal++ proved this kind of app can be done on Linux. I read through both of their source code more than once. The selection handles, the laser, isometric paper, dashed lines, filled shapes, drawn axes and the Xournal++ import and export all started there.

Handwriting recognition uses [OnlineHTR](https://github.com/PellelNitram/OnlineHTR) by Martin Lellep, based on Google's paper on fast LSTM handwriting recognition (Carbune et al., 2020). The model was trained on the IAM-OnDB dataset, which only allows non-commercial use, so the same goes for the model. The download script fetches it from the author's page; it isn't part of this repository.

Maths is set in [STIX Two Math](https://github.com/stipub/stixfonts), under the SIL Open Font License (its licence sits next to it in `assets/fonts`).

PDFs are drawn by Google's [PDFium](https://pdfium.googlesource.com/pdfium/), using [Benoit Blanchon's builds](https://github.com/bblanchon/pdfium-binaries).
