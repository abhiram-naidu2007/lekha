# lekha

Notes for typing and handwriting on one page, native on Wayland. Written in Zig, drawn with OpenGL ES.

- Text with headings, lists, checklists, quotes, code, tables and pictures
- Pen and tablet first: pressure brushes, barrel buttons, shape snapping, scribble to delete
- Charts and diagrams from plain text (flowchart, mind map, sequence, Gantt, Sankey, Mermaid paste)
- Links, tags, backlinks and a graph of all notes
- Replay of how a note was written; restore any moment

Press F1 in the app for every feature and its key.

## Build

Needs Zig 0.17.1 and the development files of wayland-client, wayland-egl, EGL, GLESv2,
freetype, harfbuzz, xkbcommon, fontconfig, libpng, zlib and ICU.

    zig build -Doptimize=ReleaseFast --prefix ~/.local

Notes live in `~/Documents/Notes` (set `LEKHA_DIR` to use another folder). Settings are in
`~/.config/lekha/settings.conf`.

## Test

    tests/run.sh            # debug build
    tests/run.sh ReleaseFast

Script tests run headless: `lekha --render out.png --script tests/x.lks`.
