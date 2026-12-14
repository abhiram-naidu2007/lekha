//! lekha's state and behaviour, independent of the window system: the sidebar (search, folders,
//! notes), the page of the open note, the tool palette, editing and ink. wl.zig feeds it input;
//! main.zig can also feed it a script for headless tests.
pub const std = @import("std");
pub const app_notes = @import("app_notes.zig");
pub const app_daily = @import("app_daily.zig");
pub const app_draw = @import("app_draw.zig");
pub const app_brushes = @import("app_brushes.zig");
pub const app_color = @import("app_color.zig");
pub const app_touch = @import("app_touch.zig");
pub const app_spread = @import("app_spread.zig");
pub const app_ref = @import("app_ref.zig");
pub const app_export = @import("app_export.zig");
pub const app_props = @import("app_props.zig");
pub const app_ring = @import("app_ring.zig");
pub const app_pointer = @import("app_pointer.zig");
pub const app_keys = @import("app_keys.zig");
pub const app_pictures = @import("app_pictures.zig");
const app_graph = @import("app_graph.zig");
const app_quick = @import("app_quick.zig");
const app_panels = @import("app_panels.zig");
const app_replay = @import("app_replay.zig");
const app_lasso = @import("app_lasso.zig");
const app_find = @import("app_find.zig");
const app_tables = @import("app_tables.zig");
const app_clipboard = @import("app_clipboard.zig");
pub const c = @import("c");
pub const sys = @import("sys.zig");
pub const gl = @import("gl.zig");
pub const font = @import("font.zig");
pub const doc = @import("doc.zig");
pub const layout = @import("layout.zig");
pub const ink = @import("ink.zig");
pub const theme = @import("theme.zig");
pub const store = @import("store.zig");
pub const page_mod = @import("page.zig");
pub const vecout = @import("vecout.zig");
pub const xopp = @import("xopp.zig");
const audio = @import("audio.zig");
pub const app_audio = @import("app_audio.zig");
pub const app_more = @import("app_more.zig");
pub const icons = @import("icons.zig");
pub const fuzzy = @import("fuzzy.zig");
pub const tags_mod = @import("tags.zig");
pub const graph_mod = @import("graph.zig");
pub const chart_mod = @import("chart.zig");
pub const diagram = @import("diagram.zig");
pub const pdf_mod = @import("pdf.zig");
pub const stickers_mod = @import("stickers.zig");
const app_extras = @import("app_extras.zig");
pub const app_ink = @import("app_ink.zig");
const instance_mod = @import("instance.zig");
pub const app_read = @import("app_read.zig");
pub const htr = @import("htr.zig");
pub const spell_mod = @import("spell.zig");
pub const calc = @import("calc.zig");
pub const shapes = @import("shapes.zig");
pub const images_mod = @import("images.zig");
pub const table = @import("table.zig");
pub const tape = @import("tape.zig");
pub const settings_mod = @import("settings.zig");
pub const help = @import("help.zig");

pub const Color = theme.Color;
pub const Rect = gl.Rect;

pub const Tool = enum { text, pen, marker, eraser, lasso };

pub const brush_count = @typeInfo(doc.Tool).@"enum".field_names.len;
/// Each brush's starting width (pen, marker, ball, brush, pencil, nib).
pub const default_widths = [brush_count]f32{ 2.2, 3.5, 1.8, 3.0, 2.0, 2.4 };

pub const Mods = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    _pad: u4 = 0,
};

pub const Cursor = enum { default, text, pointer, crosshair, move, row_resize };

pub const Button = enum { left, right, middle };

/// Device that drew a stroke: pens bring pressure, the eraser end of a pen erases.
pub const PenKind = enum { pen, eraser };

/// One-line text field (search, folder names).
pub const Field = struct {
    text: std.ArrayList(u8) = .empty,
    caret: usize = 0,

    pub fn insert(f: *Field, gpa: std.mem.Allocator, s: []const u8) void {
        f.text.insertSlice(gpa, f.caret, s) catch return;
        f.caret += s.len;
    }
    pub fn backspace(f: *Field) void {
        if (f.caret == 0) return;
        var i = f.caret - 1;
        while (i > 0 and (f.text.items[i] & 0xC0) == 0x80) i -= 1;
        f.text.replaceRange(std.heap.page_allocator, i, f.caret - i, "") catch return;
        f.caret = i;
    }
    pub fn clear(f: *Field) void {
        f.text.clearRetainingCapacity();
        f.caret = 0;
    }
};

/// Everything lekha can do, by name: the command palette (Ctrl+P) lists these.
pub const Cmd = enum {
    new_note,
    delete_note,
    pin_note,
    toggle_sidebar,
    new_folder,
    find,
    find_note,
    replace,
    tool_text,
    tool_pen,
    tool_lasso,
    tool_marker,
    tool_eraser,
    h1,
    h2,
    h3,
    body,
    bullet,
    number,
    check,
    quote,
    code_block,
    toggle_checked,
    bold,
    italic,
    underline,
    strike,
    inline_code,
    highlight,
    move_up,
    move_down,
    undo,
    redo,
    select_all,
    insert_date,
    table,
    table_row,
    table_col,
    table_del_row,
    table_del_col,
    daily,
    daily_prev,
    daily_next,
    from_template,
    insert_time,
    copy_markdown,
    graph,
    local_graph,
    chart,
    chart_days,
    chart_tags,
    chart_tasks,
    diagram_flow,
    diagram_mind,
    diagram_tree,
    diagram_seq,
    diagram_timeline,
    diagram_gantt,
    diagram_sankey,
    diagram_class,
    export_chart,
    tablet,
    import_pdf,
    pdf_theme,
    read_mode,
    highlights,
    copy_highlights,
    pdf_underline,
    ink_to_text,
    edit_keys,
    zoom_in,
    zoom_out,
    zoom_reset,
    toggle_lock,
    fit_width,
    fit_page,
    color_red,
    color_orange,
    color_yellow,
    color_green,
    color_blue,
    color_purple,
    color_grey,
    color_none,
    export_pdf,
    insert_space,
    fold_section,
    laser,
    record_audio,
    play_audio,
    delete_audio,
    fill_ink,
    draw_axes,
    export_xopp,
    ticked_down,
    go_heading,
    canvas_continuous,
    canvas_pages,
    canvas_infinite,
    add_page,
    center_page,
    pdf_highlight,
    present,
    line_solid,
    ink_to_diagram,
    line_dashed,
    line_dotted,
    print,
    ink_front,
    ink_back,
    layers,
    layer_add,
    layer_next,
    layer_merge,
    layer_lock,
    layer_up,
    layer_down,
    ink_duplicate,
    ink_align_left,
    ink_align_center,
    ink_align_right,
    ink_align_top,
    ink_align_middle,
    ink_align_bottom,
    ink_spread_h,
    ink_spread_v,
    callout,
    play_speed,
    pages_panel,
    stickers,
    save_sticker,
    add_box,
    box_bg,
    box_delete,
    render_latex,
    render_typst,
    trash_open,
    trash_empty,
    sort_edited,
    sort_created,
    sort_title,
    rename_folder,
    delete_folder,
    diagram_er,
    diagram_state,
    tidy_ink,
    brush_pen,
    brush_ball,
    brush_brush,
    brush_pencil,
    brush_nib,
    replay,
    insert_menu,
    commands,
    help,
    settings,
    welcome,
    brushes,
    link_note,
    color_wheel,
    export_note,
    properties,
    copy_path,
    show_in_files,
    next_tab,
    prev_tab,
    swap_side,
    reference,
    two_page,
};

pub const commands = [_]struct { cmd: Cmd, name: []const u8, keys: []const u8 }{
    .{ .cmd = .new_note, .name = "New note", .keys = "Ctrl N" },
    .{ .cmd = .insert_menu, .name = "Insert: heading, list, table, chart…", .keys = "/ on an empty line" },
    .{ .cmd = .help, .name = "Help: every feature and key", .keys = "F1" },
    .{ .cmd = .settings, .name = "Settings", .keys = "Ctrl ," },
    .{ .cmd = .welcome, .name = "Open the Welcome note (a short tour)", .keys = "" },
    .{ .cmd = .brushes, .name = "Pen: brushes and sizes", .keys = "click the pen twice" },
    .{ .cmd = .link_note, .name = "Link to a note", .keys = "[[" },
    .{ .cmd = .properties, .name = "Note properties", .keys = "" },
    .{ .cmd = .copy_path, .name = "Copy the path of this note", .keys = "" },
    .{ .cmd = .show_in_files, .name = "Show this note in files", .keys = "" },
    .{ .cmd = .next_tab, .name = "Next tab", .keys = "Ctrl Tab" },
    .{ .cmd = .prev_tab, .name = "Previous tab", .keys = "Ctrl Shift Tab" },
    .{ .cmd = .swap_side, .name = "Swap with the note beside", .keys = "" },
    .{ .cmd = .export_note, .name = "Export: choose format, paper, margins, pages", .keys = "" },
    .{ .cmd = .reference, .name = "Reference window: keep a picture or PDF page in view", .keys = "" },
    .{ .cmd = .two_page, .name = "Two pages side by side", .keys = "D while reading" },
    .{ .cmd = .color_wheel, .name = "Ink: any colour (colour wheel)", .keys = "" },
    .{ .cmd = .find_note, .name = "Find in this note", .keys = "Ctrl F" },
    .{ .cmd = .replace, .name = "Find and replace", .keys = "Ctrl H" },
    .{ .cmd = .find, .name = "Search all notes", .keys = "Ctrl Shift F" },
    .{ .cmd = .pin_note, .name = "Pin or unpin note", .keys = "" },
    .{ .cmd = .delete_note, .name = "Move note to trash", .keys = "Ctrl Shift Del" },
    .{ .cmd = .toggle_sidebar, .name = "Show or hide notes list", .keys = "Ctrl \\" },
    .{ .cmd = .new_folder, .name = "New folder", .keys = "" },
    .{ .cmd = .tool_text, .name = "Type text", .keys = "Alt T" },
    .{ .cmd = .tool_pen, .name = "Pen", .keys = "Alt P" },
    .{ .cmd = .tool_lasso, .name = "Lasso: select ink", .keys = "Alt L" },
    .{ .cmd = .tool_marker, .name = "Highlighter", .keys = "Alt H" },
    .{ .cmd = .tool_eraser, .name = "Eraser", .keys = "Alt E" },
    .{ .cmd = .h1, .name = "Heading", .keys = "Ctrl 1" },
    .{ .cmd = .h2, .name = "Subheading", .keys = "Ctrl 2" },
    .{ .cmd = .h3, .name = "Small heading", .keys = "Ctrl 3" },
    .{ .cmd = .body, .name = "Body text", .keys = "Ctrl 0" },
    .{ .cmd = .bullet, .name = "Bulleted list", .keys = "Ctrl Shift 8" },
    .{ .cmd = .number, .name = "Numbered list", .keys = "Ctrl Shift 7" },
    .{ .cmd = .check, .name = "Checklist", .keys = "Ctrl Shift L" },
    .{ .cmd = .quote, .name = "Quote", .keys = "Ctrl Shift ." },
    .{ .cmd = .code_block, .name = "Code block", .keys = "``` space" },
    .{ .cmd = .toggle_checked, .name = "Tick or untick checklist item", .keys = "Ctrl Enter" },
    .{ .cmd = .bold, .name = "Bold", .keys = "Ctrl B" },
    .{ .cmd = .italic, .name = "Italic", .keys = "Ctrl I" },
    .{ .cmd = .underline, .name = "Underline", .keys = "Ctrl U" },
    .{ .cmd = .strike, .name = "Strikethrough", .keys = "Ctrl Shift X" },
    .{ .cmd = .inline_code, .name = "Inline code", .keys = "Ctrl E" },
    .{ .cmd = .highlight, .name = "Highlight text", .keys = "Ctrl Shift H" },
    .{ .cmd = .move_up, .name = "Move paragraph up", .keys = "Ctrl Shift Up" },
    .{ .cmd = .move_down, .name = "Move paragraph down", .keys = "Ctrl Shift Down" },
    .{ .cmd = .undo, .name = "Undo", .keys = "Ctrl Z" },
    .{ .cmd = .redo, .name = "Redo", .keys = "Ctrl Shift Z" },
    .{ .cmd = .select_all, .name = "Select all", .keys = "Ctrl A" },
    .{ .cmd = .insert_date, .name = "Insert today's date", .keys = "" },
    .{ .cmd = .table, .name = "Table", .keys = "Ctrl Alt T" },
    .{ .cmd = .table_row, .name = "Table: add a row below", .keys = "Ctrl Alt Down" },
    .{ .cmd = .table_col, .name = "Table: add a column to the right", .keys = "Ctrl Alt Right" },
    .{ .cmd = .table_del_row, .name = "Table: delete the row", .keys = "" },
    .{ .cmd = .table_del_col, .name = "Table: delete the column", .keys = "" },
    .{ .cmd = .daily, .name = "Today's note", .keys = "Ctrl Shift D" },
    .{ .cmd = .daily_prev, .name = "Previous daily note", .keys = "Alt [" },
    .{ .cmd = .daily_next, .name = "Next daily note", .keys = "Alt ]" },
    .{ .cmd = .from_template, .name = "New note from template", .keys = "Ctrl Shift N" },
    .{ .cmd = .insert_time, .name = "Insert the time", .keys = "" },
    .{ .cmd = .replay, .name = "Replay this note (its tape)", .keys = "Ctrl Shift R" },
    .{ .cmd = .brush_pen, .name = "Pen: fountain pen", .keys = "" },
    .{ .cmd = .brush_ball, .name = "Pen: ballpoint", .keys = "" },
    .{ .cmd = .brush_brush, .name = "Pen: brush pen", .keys = "" },
    .{ .cmd = .brush_pencil, .name = "Pen: pencil", .keys = "" },
    .{ .cmd = .brush_nib, .name = "Pen: calligraphy nib", .keys = "" },
    .{ .cmd = .copy_markdown, .name = "Copy note as Markdown", .keys = "" },
    .{ .cmd = .graph, .name = "Open graph view", .keys = "Ctrl G" },
    .{ .cmd = .local_graph, .name = "Graph of this note's neighbours", .keys = "Ctrl Shift G" },
    .{ .cmd = .chart, .name = "Chart: turn data into a chart", .keys = "```chart space" },
    .{ .cmd = .chart_days, .name = "Chart: days you wrote (calendar)", .keys = "" },
    .{ .cmd = .chart_tags, .name = "Chart: tags across notes", .keys = "" },
    .{ .cmd = .chart_tasks, .name = "Chart: this note's checklist progress", .keys = "" },
    .{ .cmd = .diagram_flow, .name = "Diagram: flowchart (A -> B)", .keys = "```flow space" },
    .{ .cmd = .diagram_mind, .name = "Diagram: mind map from an outline", .keys = "" },
    .{ .cmd = .diagram_tree, .name = "Diagram: tree / org chart", .keys = "" },
    .{ .cmd = .diagram_seq, .name = "Diagram: sequence of messages", .keys = "" },
    .{ .cmd = .diagram_timeline, .name = "Diagram: timeline", .keys = "" },
    .{ .cmd = .diagram_gantt, .name = "Diagram: Gantt plan", .keys = "" },
    .{ .cmd = .diagram_sankey, .name = "Diagram: Sankey flows", .keys = "" },
    .{ .cmd = .diagram_class, .name = "Diagram: classes (UML)", .keys = "" },
    .{ .cmd = .export_chart, .name = "Export this chart or diagram as PNG and SVG", .keys = "" },
    .{ .cmd = .tablet, .name = "Tablet mode: only the page, full screen", .keys = "F11" },
    .{ .cmd = .read_mode, .name = "Read: single keys, no caret", .keys = "F9" },
    .{ .cmd = .highlights, .name = "Go to a highlight", .keys = "" },
    .{ .cmd = .copy_highlights, .name = "Copy all highlights", .keys = "" },
    .{ .cmd = .pdf_underline, .name = "Underline chosen PDF text", .keys = "" },
    .{ .cmd = .pdf_theme, .name = "PDF pages: theme colours or their own", .keys = "Ctrl R" },
    .{ .cmd = .import_pdf, .name = "Import a PDF to write on, or a Xournal++ file", .keys = "" },
    .{ .cmd = .ink_to_text, .name = "Turn the lassoed handwriting into text", .keys = "Ctrl Shift T" },
    .{ .cmd = .edit_keys, .name = "Edit keyboard shortcuts", .keys = "" },
    .{ .cmd = .zoom_in, .name = "Zoom in", .keys = "Ctrl +" },
    .{ .cmd = .zoom_out, .name = "Zoom out", .keys = "Ctrl -" },
    .{ .cmd = .zoom_reset, .name = "Actual size", .keys = "Ctrl 0" },
    .{ .cmd = .toggle_lock, .name = "Lock or unlock this note", .keys = "" },
    .{ .cmd = .fit_width, .name = "Zoom: fit page width", .keys = "" },
    .{ .cmd = .fit_page, .name = "Zoom: fit whole page", .keys = "" },
    .{ .cmd = .color_red, .name = "Text colour: red", .keys = "" },
    .{ .cmd = .color_orange, .name = "Text colour: orange", .keys = "" },
    .{ .cmd = .color_yellow, .name = "Text colour: yellow", .keys = "" },
    .{ .cmd = .color_green, .name = "Text colour: green", .keys = "" },
    .{ .cmd = .color_blue, .name = "Text colour: blue", .keys = "" },
    .{ .cmd = .color_purple, .name = "Text colour: purple", .keys = "" },
    .{ .cmd = .color_grey, .name = "Text colour: grey", .keys = "" },
    .{ .cmd = .color_none, .name = "Text colour: none", .keys = "" },
    .{ .cmd = .export_pdf, .name = "Export note as PDF", .keys = "" },
    .{ .cmd = .insert_space, .name = "Insert space: drag down to make room, up to take it away", .keys = "" },
    .{ .cmd = .fold_section, .name = "Fold or unfold the section under this heading", .keys = "" },
    .{ .cmd = .laser, .name = "Laser pointer: ink that fades, for showing", .keys = "" },
    .{ .cmd = .record_audio, .name = "Record audio with this note (start or stop)", .keys = "Ctrl Shift A" },
    .{ .cmd = .play_audio, .name = "Play or pause this note's recording", .keys = "" },
    .{ .cmd = .delete_audio, .name = "Delete this note's recording", .keys = "" },
    .{ .cmd = .fill_ink, .name = "Fill the chosen shapes", .keys = "" },
    .{ .cmd = .draw_axes, .name = "Draw axes: drag out a graph's x and y axes", .keys = "" },
    .{ .cmd = .export_xopp, .name = "Export note as a Xournal++ file", .keys = "" },
    .{ .cmd = .ticked_down, .name = "Move ticked items to the bottom of their list", .keys = "" },
    .{ .cmd = .go_heading, .name = "Go to a heading in this note", .keys = "Ctrl Shift O" },
    .{ .cmd = .canvas_continuous, .name = "Canvas: continuous vertical note", .keys = "" },
    .{ .cmd = .canvas_pages, .name = "Canvas: separate A4 pages", .keys = "" },
    .{ .cmd = .canvas_infinite, .name = "Canvas: infinite 2D canvas", .keys = "" },
    .{ .cmd = .add_page, .name = "New page (insert a page break)", .keys = "Ctrl Shift Enter" },
    .{ .cmd = .center_page, .name = "Center the page horizontally", .keys = "" },
    .{ .cmd = .pdf_highlight, .name = "Highlight chosen PDF text", .keys = "" },
    .{ .cmd = .present, .name = "Present: full screen with the laser", .keys = "F5" },
    .{ .cmd = .line_solid, .name = "Pen line: solid", .keys = "" },
    .{ .cmd = .ink_to_diagram, .name = "Turn the lassoed drawing into a diagram", .keys = "Ctrl Shift D" },
    .{ .cmd = .line_dashed, .name = "Pen line: dashed", .keys = "" },
    .{ .cmd = .line_dotted, .name = "Pen line: dotted", .keys = "" },
    .{ .cmd = .print, .name = "Print note", .keys = "" },
    .{ .cmd = .ink_front, .name = "Bring chosen ink to the front", .keys = "Ctrl ]" },
    .{ .cmd = .ink_back, .name = "Send chosen ink to the back", .keys = "Ctrl [" },
    .{ .cmd = .layers, .name = "Layers: manage drawing layers", .keys = "" },
    .{ .cmd = .layer_add, .name = "Layer: add a new layer", .keys = "" },
    .{ .cmd = .layer_next, .name = "Layer: switch to next layer", .keys = "" },
    .{ .cmd = .layer_merge, .name = "Layer: merge active layer down", .keys = "" },
    .{ .cmd = .layer_lock, .name = "Layer: lock or unlock the active layer", .keys = "" },
    .{ .cmd = .layer_up, .name = "Layer: move the active layer up", .keys = "" },
    .{ .cmd = .layer_down, .name = "Layer: move the active layer down", .keys = "" },
    .{ .cmd = .ink_duplicate, .name = "Chosen ink: duplicate", .keys = "Ctrl D" },
    .{ .cmd = .ink_align_left, .name = "Chosen ink: line up left edges", .keys = "" },
    .{ .cmd = .ink_align_center, .name = "Chosen ink: line up centres", .keys = "" },
    .{ .cmd = .ink_align_right, .name = "Chosen ink: line up right edges", .keys = "" },
    .{ .cmd = .ink_align_top, .name = "Chosen ink: line up tops", .keys = "" },
    .{ .cmd = .ink_align_middle, .name = "Chosen ink: line up middles", .keys = "" },
    .{ .cmd = .ink_align_bottom, .name = "Chosen ink: line up bottoms", .keys = "" },
    .{ .cmd = .ink_spread_h, .name = "Chosen ink: space out across", .keys = "" },
    .{ .cmd = .ink_spread_v, .name = "Chosen ink: space out down", .keys = "" },
    .{ .cmd = .callout, .name = "Callout: add one, or change its kind", .keys = "" },
    .{ .cmd = .play_speed, .name = "Playback speed: 1, 1.25, 1.5 or 2 times", .keys = "" },
    .{ .cmd = .pages_panel, .name = "Pages & PDF Outline: thumbnails, reorder, bookmarks", .keys = "" },
    .{ .cmd = .stickers, .name = "Stickers & Elements: insert reusable ink stamps", .keys = "" },
    .{ .cmd = .save_sticker, .name = "Save lassoed ink as a sticker", .keys = "" },
    .{ .cmd = .add_box, .name = "Add floating 2D text box", .keys = "" },
    .{ .cmd = .box_bg, .name = "Floating text box: cycle colour tint", .keys = "" },
    .{ .cmd = .box_delete, .name = "Floating text box: delete", .keys = "" },
    .{ .cmd = .render_latex, .name = "Render LaTeX block via pdflatex", .keys = "" },
    .{ .cmd = .render_typst, .name = "Render block via Typst", .keys = "" },
    .{ .cmd = .trash_open, .name = "Recently deleted: bring a note back", .keys = "" },
    .{ .cmd = .trash_empty, .name = "Empty the trash", .keys = "" },
    .{ .cmd = .sort_edited, .name = "Sort notes by date edited", .keys = "" },
    .{ .cmd = .sort_created, .name = "Sort notes by date created", .keys = "" },
    .{ .cmd = .sort_title, .name = "Sort notes by title", .keys = "" },
    .{ .cmd = .rename_folder, .name = "Rename this folder", .keys = "" },
    .{ .cmd = .delete_folder, .name = "Delete this folder (when empty)", .keys = "" },
    .{ .cmd = .diagram_er, .name = "Diagram: database tables (ER)", .keys = "" },
    .{ .cmd = .diagram_state, .name = "Diagram: states", .keys = "" },
    .{ .cmd = .tidy_ink, .name = "Tidy last stroke into a shape", .keys = "hold the pen still" },
};

/// The quick switcher (Ctrl+O: notes) and command palette (Ctrl+P, or ">" in the switcher).
pub const Quick = struct {
    pub const Mode = enum { notes, commands, link, template, trash, headings, highlights };
    pub const Item = struct {
        /// note index, command index, or create (notes mode, a note titled like the query)
        what: union(enum) { note: usize, cmd: usize, create, gone: usize, block: usize, mark: usize },
        m: fuzzy.Match,
        /// the matched string (title or command name)
        text: []const u8,
    };
    mode: Mode,
    query: Field = .{},
    items: std.ArrayList(Item) = .empty,
    sel: usize = 0,
    scroll: usize = 0,
};

pub const Back = struct { note: usize, ctx: []u8 };
pub const AttItem = struct { ni: usize, kind: u8, name: []u8 };

/// Strokes by page cell, so the eraser and the lasso look at the few strokes near the pen
/// instead of all of them. Rebuilt when the ink or the text (which carries the ink) changes.
pub const InkGrid = struct {
    const cell: f32 = 96;
    arena: std.heap.ArenaAllocator,
    cells: std.AutoHashMapUnmanaged(u64, std.ArrayList(u32)) = .empty,
    /// strokes too big for cells (checked everywhere)
    big: std.ArrayList(u32) = .empty,
    /// the last answer of near()
    out: std.ArrayList(u32) = .empty,
    ink_v: u64 = std.math.maxInt(u64),
    v: u64 = std.math.maxInt(u64),
    width: f32 = -1,

    pub fn key(cx: i32, cy: i32) u64 {
        return (@as(u64, @as(u32, @bitCast(cx))) << 32) | @as(u32, @bitCast(cy));
    }

    pub fn cellOf(x: f32) i32 {
        return @intFromFloat(@floor(std.math.clamp(x, -1e8, 1e8) / cell));
    }

    /// Stroke indices near a page point, lowest first.
    pub fn near(g: *InkGrid, x: f32, y: f32) []const u32 {
        const l: []const u32 = if (g.cells.getPtr(key(cellOf(x), cellOf(y)))) |p| p.items else &.{};
        if (g.big.items.len == 0) return l;
        // merge the two sorted lists
        g.out.clearRetainingCapacity();
        const ar = g.arena.allocator();
        var i: usize = 0;
        var j: usize = 0;
        while (i < l.len or j < g.big.items.len) {
            const take_l = j >= g.big.items.len or (i < l.len and l[i] < g.big.items[j]);
            g.out.append(ar, if (take_l) l[i] else g.big.items[j]) catch break;
            if (take_l) i += 1 else j += 1;
        }
        return g.out.items;
    }
};

pub const PdfHit = struct { block: u32, box: pdf_mod.TextBox };

pub const PdfBm = struct { media: u64, title: []u8, page: i32, depth: u8 };

pub const PdfSel = struct {
    block: u32,
    anchor: u32,
    head: u32,
    rects: std.ArrayList(pdf_mod.TextBox) = .empty,
};

pub const Find = struct {
    query: Field = .{},
    repl: Field = .{},
    replace: bool = false,
    /// typing goes to the bar (a click in the page gives the keyboard back to the note)
    focus: bool = true,
    in_repl: bool = false,
    hits: std.ArrayList([2]u32) = .empty,
    pdf_hits: std.ArrayList(PdfHit) = .empty,
    cur: usize = 0,
    /// what the hits were found in
    version: u64 = std.math.maxInt(u64),
    qlen: usize = std.math.maxInt(usize),

    pub fn deinit(f: *Find, gpa: std.mem.Allocator) void {
        f.query.text.deinit(gpa);
        f.repl.text.deinit(gpa);
        f.hits.deinit(gpa);
        f.pdf_hits.deinit(gpa);
    }
};
pub const TagCount = struct { name: []u8, count: u32 };

pub const Clicked = struct { x: f32 = 0, y: f32 = 0, time: i64 = 0, count: u32 = 0 };

pub const Drag = enum { none, select, pdf_select, ink, erase, lasso, move_ink, move_box, resize_box, scroll_list, graph_node, graph_pan, scrub, dg_node, thumb, hthumb, pan, space, note, xform_ink, laser, shape_vertex };

pub const ShapeEdit = struct {
    id: u64,
    shape: shapes.Shape,
    pressure: f32,
    width: f32,
    until: i64,
    vi: usize = 0,
    orig: ?doc.SavedStroke = null,
    ver: u64 = 0,
};

pub const Xform = struct {
    rotate: bool,
    anchor: [2]f32,
    start: [2]f32,
    orig: std.ArrayList(doc.SavedStroke) = .empty,
    k: f32 = 1,
    ang: f32 = 0,
};

pub const DgDrag = struct { block: u32 = 0, node: u16 = 0, x0: f32 = 0, y0: f32 = 0, nx: f32 = 0, ny: f32 = 0, dx: f32 = 0, dy: f32 = 0, k: f32 = 1, moved: bool = false };

pub const Side = struct {
    d: doc.Doc,
    page: page_mod.Page,
    dir: []u8,
    scroll: f32 = 0,
};

pub var capture_mode: bool = false;

pub const Bind = struct { mods: Mods, sym: u32, cmd: Cmd, label: [40]u8 = undefined, label_len: u8 = 0 };
pub var gtrace_step: i64 = 0;
pub var gtrace_draw: i64 = 0;
pub var open_path: ?[]const u8 = null;
pub var open_new: bool = false;

pub var pick_buf: [4096]u8 = undefined;
pub var pick_len: usize = 0;
pub var pick_state = std.atomic.Value(u8).init(0);

pub fn pickThread(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    var n: usize = 0;
    if (c.popen("zenity --file-selection --title='Import a PDF, a book or a Xournal++ file' --file-filter='PDF, EPUB and Xournal++ | *.pdf *.PDF *.epub *.xopp *.xoj' 2>/dev/null", "r")) |fp| {
        n = c.fread(&pick_buf, 1, pick_buf.len, fp);
        _ = c.pclose(fp);
    }
    while (n > 0 and (pick_buf[n - 1] == '\n' or pick_buf[n - 1] == '\r')) n -= 1;
    pick_len = n;
    pick_state.store(2, .release);
    return null;
}

pub const App = struct {
    gpa: std.mem.Allocator,
    fonts: *font.Fonts,
    r: *gl.Renderer,
    th: theme.Theme,
    eng: layout.Engine,
    st: store.Store,
    page: page_mod.Page,

    width: f32 = 1200,
    height: f32 = 800,
    scale: f32 = 1,

    d: doc.Doc,
    note: ?usize = null,
    sel: doc.Sel = .{},
    goal_x: ?f32 = null,
    pending_style: ?doc.St = null,

    scroll: f32 = 0,
    scroll_target: f32 = 0,
    scroll_x: f32 = 0,
    scroll_x_target: f32 = 0,
    pan_x0: f32 = 0,
    pan_y0: f32 = 0,
    pan_sx0: f32 = 0,
    pan_sy0: f32 = 0,
    list_scroll: f32 = 0,
    pdf_sel: ?PdfSel = null,
    read: app_read.State = .{},

    tool: Tool = .text,
    color: theme.Ink = .ink,
    marker_color: theme.Ink = .yellow,
    /// the pen tool's brush, and each brush's width (indexed by doc.Tool)
    brush: doc.Tool = .pen,
    widths: [brush_count]f32 = default_widths,
    /// the brush card above the palette
    brush_card: bool = false,
    /// the colour wheel above the palette
    wheel: app_color.State = .{},
    touch: app_touch.State = .{},
    xp: app_export.State = .{},
    props_size: u64 = 0,
    /// a picture or PDF page kept in view
    ref: ?*app_ref.Ref = null,
    /// two pages side by side: the sheet a press began on, until it ends
    sheet_lock: ?usize = null,
    /// the eraser takes whole strokes (false: it cuts them like a real eraser)
    erase_whole: bool = true,
    /// a tablet pen hovers over the window (shows the nib preview)
    pen_near: bool = false,
    /// the pen's lower barrel button is held: the tip erases
    pen_btn1: bool = false,
    /// the upper barrel button is held: hovering drags the page; a press without a drag opens the ring
    pen_pan: ?struct { last_y: f32, travel: f32 } = null,
    /// the radial tool ring, centred here (screen pixels)
    ring: ?[2]f32 = null,
    /// records the open note's changes; written to its tape with each save
    tw: tape.Writer,
    /// replaying the note's tape (the page shows a past moment)
    rewind: ?*Rewind = null,
    /// when the stroke being drawn began (its drawing time goes on the tape)
    ink_started: i64 = 0,
    ink_started_wall: i64 = 0,
    /// the user's settings (Settings panel, ~/.config/lekha/settings.conf)
    cfg: settings_mod.Settings = .{},
    /// the Help sheet or Settings, over everything
    panel: Panel = .none,
    panel_scroll: f32 = 0,
    panel_max: f32 = 0,
    panel_hits: std.ArrayList(PanelHit) = .empty,
    panel_first: ?Cmd = null,
    panel_mem: u64 = 0,
    help_q: Field = .{},
    /// the Insert menu (from the + button, or "/" on an empty line)
    menu: ?Menu = null,
    /// tooltips: what the pointer rests on, and since when
    tip_key: u64 = 0,
    tip_since: i64 = 0,
    tip_wait: bool = false,
    side: ?*Side = null,
    peek_key: u64 = 0,
    peek_since: i64 = 0,
    peek_wait: bool = false,
    toast_buf: [240]u8 = undefined,
    toast_len: usize = 0,
    toast_until: i64 = 0,
    tablet: bool = false,
    presenting: bool = false,
    tablet_sidebar: bool = false,
    capture: bool = false,
    quit: bool = false,
    htr_model: ?*htr.Model = null,
    ink_dirty: bool = false,
    ctx: ?Ctx = null,
    zoom: f32 = 1,
    space_armed: bool = false,
    xf: ?Xform = null,
    recorder: ?*audio.Recorder = null,
    rec_id: u64 = 0,
    rec_t0: i64 = 0,
    track: ?audio.Track = null,
    track_idx: usize = 0,
    player: ?*audio.Player = null,
    lasso_rect: bool = false,
    axes_armed: bool = false,
    axes_from: ?[2]f32 = null,
    shape_edit: ?ShapeEdit = null,
    recent_ink: std.ArrayList(u64) = .empty,
    recent_end: i64 = 0,
    chip_n: usize = 0,
    chip_text: std.ArrayList(u8) = .empty,
    dash: u8 = 0,
    trashed: std.ArrayList(Trashed) = .empty,
    trash_purged: bool = false,
    started_ms: i64 = 0,
    laser: bool = false,
    pdf_recolor: bool = false,
    show_all_tags: bool = false,
    compact_list: bool = false,
    wc_ver: u64 = std.math.maxInt(u64),
    wc_note: ?usize = null,
    wc_cached: usize = 0,
    cur_locked: bool = false,
    att_cache: std.ArrayList(AttItem) = .empty,
    laser_pts: std.ArrayList(doc.Point) = .empty,
    laser_cuts: std.ArrayList(usize) = .empty,
    laser_last: i64 = 0,
    note_press: ?struct { ni: usize, x: f32, y: f32 } = null,
    /// the layer whose opacity slider is being dragged, and that slider
    layer_drag: ?struct { idx: u8, rc: Rect } = null,
    /// playback speed of recordings, in percent
    play_speed: u32 = 100,
    folder_edit: ?struct { fi: usize, field: Field, fresh: bool = true } = null,
    space_y0: f32 = 0,
    space_dy: f32 = 0,
    fmt_pal: bool = false,
    pinch_base: f32 = 1,
    pinch_last: f32 = 1,
    binds: std.ArrayList(Bind) = .empty,
    keys_stamp: i64 = -1,
    keys_check: i64 = 0,
    speller: spell_mod.Speller = undefined,
    speller_ready: bool = false,
    spell_due: i64 = 0,
    bar_until: i64 = 0,
    thumb_grab: f32 = 0,
    paste_wanted: bool = false,
    label_cache: std.AutoHashMapUnmanaged(u64, font.Line) = .empty,
    builder: ink.Builder,
    drag: Drag = .none,
    dgd: DgDrag = .{},
    /// modifier keys held right now (Shift while drawing rules a straight line)
    held: Mods = .{},
    /// Alt+drag on a number: the number, its place in the text and where the drag began
    scrub: struct { block: u32 = 0, start: u32 = 0, end: u32 = 0, decimals: u8 = 0, value: f64 = 0, x0: f32 = 0 } = .{},
    /// the stroke being drawn is ruled straight (Shift): no gestures, no shape snap
    ink_ruled: bool = false,
    /// pen feel from the settings, before each brush's own adjustment
    feel: [3]f32 = .{ 3.0, 0.03, 0.75 },
    erased: bool = false,
    /// lasso: the loop being drawn (page coordinates), the chosen strokes (ids), a move
    lasso_pts: std.ArrayList([2]f32) = .empty,
    ink_sel: std.ArrayList(u64) = .empty,
    ink_move: [2]f32 = .{ 0, 0 },
    lasso_last: [2]f32 = .{ 0, 0 },
    /// copied ink (points owned), relative to the copied box's corner
    ink_clip: std.ArrayList(doc.SavedStroke) = .empty,
    ink_pastes: i32 = 0,
    ink_clip_box: ?[2]f32 = null,
    ink_grid: ?InkGrid = null,
    active_box: u64 = 0,
    box_caret: u32 = 0,
    box_drag_id: u64 = 0,
    box_drag_off: [2]f32 = .{ 0, 0 },
    box_drag_orig: ?doc.NoteBox = null,
    pdf_form_focus: bool = false,
    pdf_bms: std.ArrayList(PdfBm) = .empty,
    stickers: std.ArrayList(stickers_mod.Sticker) = .empty,

    mx: f32 = 0,
    my: f32 = 0,
    clicked: Clicked = .{},

    search: Field = .{},
    search_focus: bool = false,
    folder: ?usize = null,
    visible: std.ArrayList(usize) = .empty,
    sidebar: bool = true,

    focused: bool = true,
    blink_epoch: i64 = 0,
    save_at: ?i64 = null,
    anim: bool = false,
    needs_frame: bool = true,
    title_buf: [256]u8 = undefined,
    /// text to put on the clipboard (wl.zig picks it up)
    clipboard_out: ?[]u8 = null,
    /// rich copy of the last internal copy, to paste with styles and block types
    clip_blocks: std.ArrayList(store.Meta) = .empty,
    clip_text: ?[]u8 = null,
    clip_doc: ?doc.Doc = null,
    /// the last copy was a whole paragraph (copy with nothing selected)
    clip_whole: bool = false,
    /// the note the rich copy came from (its pictures live there)
    clip_dir: ?[]u8 = null,
    live_buf: [160]u8 = undefined,
    quick: ?Quick = null,
    /// find (and replace) in the open note
    find: ?Find = null,
    /// the open note's pictures, as textures
    imgs: images_mod.Images,
    /// notes visited, for Alt+Left / Alt+Right (note directories)
    hist: std.ArrayList([]u8) = .empty,
    hist_i: usize = 0,
    tabs: std.ArrayList([]u8) = .empty,
    navigating: bool = false,
    /// notes linking here, and notes naming this one without a link
    backlinks: std.ArrayList(Back) = .empty,
    mentions: std.ArrayList(Back) = .empty,
    back_rows: std.ArrayList(struct { rc: Rect, note: usize }) = .empty,
    /// most used tags, for the sidebar
    tag_list: std.ArrayList(TagCount) = .empty,
    /// the graph view (null until first opened; kept so positions survive)
    gv: ?graph_mod.Graph = null,
    /// notebook data the chart blocks can draw
    vault: chart_mod.Vault = .{},
    vault_days: std.ArrayList([2]i32) = .empty,
    vault_tags: std.ArrayList(chart_mod.Vault.Tag) = .empty,
    graph_on: bool = false,
    /// dwell-to-snap: when the pen last moved, and whether the stroke became a shape
    ink_moved_at: i64 = 0,
    ink_last: [2]f32 = .{ 0, 0 },
    ink_shape: ?shapes.Shape = null,
    shape_pts: std.ArrayList(doc.Point) = .empty,
    gverts: std.ArrayList([2]f32) = .empty,
    gverts_hi: std.ArrayList([2]f32) = .empty,

    line: font.Line = .{},
    painter: icons.Painter,

    pub fn init(gpa: std.mem.Allocator, fonts: *font.Fonts, r: *gl.Renderer, root_in: ?[]const u8) !*App {
        var rb: [1100]u8 = undefined;
        var root = root_in;
        if (capture_mode and root == null) {
            var db: [1024]u8 = undefined;
            root = std.fmt.bufPrint(&rb, "{s}/.capture", .{store.Store.defaultRoot(&db)}) catch null;
        }
        const a = try gpa.create(App);
        errdefer gpa.destroy(a);
        a.* = .{
            .started_ms = sys.nowMs(),
            .gpa = gpa,
            .fonts = fonts,
            .r = r,
            .th = theme.load(gpa),
            .eng = .{ .gpa = gpa, .fonts = fonts },
            .st = try store.Store.init(gpa, root),
            .page = .{ .gpa = gpa },
            .d = try doc.Doc.initEmpty(gpa),
            .builder = .{ .gpa = gpa },
            .painter = .{ .gpa = gpa },
            .imgs = .{ .gpa = gpa },
            .tw = .{ .gpa = gpa },
            .cfg = settings_mod.Settings.load(gpa),
        };
        a.sidebar = a.cfg.sidebar;
        a.spell_due = sys.nowMs() + 400;
        a.applySettings(false);
        a.refilter();
        if (capture_mode) {
            a.capture = true;
            a.sidebar = false;
            if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
            return a;
        }
        app_notes.loadTabs(a);
        a.importInbox();
        if (open_path) |p| {
            a.openFile(p);
            return a;
        }
        if (open_new) {
            a.newNote();
            return a;
        }
        // a file handed over while the last window was closing
        if (a.note != null) return a;
        // the very first start (a real notes folder, still empty): the Welcome note
        if (a.visible.items.len > 0) a.open(a.visible.items[0]) else if (sys.getenv("LEKHA_DIR") == null and a.st.notes.items.len == 0) a.openWelcome() else a.newNote();
        return a;
    }

    pub fn deinit(a: *App) void {
        a.stopAudio();
        a.exitReplay(false);
        a.saveNow();
        a.keepView();
        a.read.deinit(a.gpa);
        a.closeSide();
        a.tw.deinit();
        if (a.htr_model) |m| m.deinit();
        if (a.speller_ready) a.speller.deinit();
        a.dropLabelCache();
        a.label_cache.deinit(a.gpa);
        a.binds.deinit(a.gpa);
        a.laser_pts.deinit(a.gpa);
        a.recent_ink.deinit(a.gpa);
        a.chip_text.deinit(a.gpa);
        a.clearTrashedList();
        a.trashed.deinit(a.gpa);
        a.laser_cuts.deinit(a.gpa);
        if (a.capture) a.fileCapture();
        a.panel_hits.deinit(a.gpa);
        a.help_q.text.deinit(a.gpa);
        a.d.deinit();
        a.page.deinit();
        a.eng.deinit();
        a.st.deinit();
        a.builder.deinit();
        a.visible.deinit(a.gpa);
        a.search.text.deinit(a.gpa);
        a.line.deinit(a.gpa);
        a.painter.deinit();
        a.closeQuick();
        a.clearPdfSel();
        if (a.find) |*f| f.deinit(a.gpa);
        a.imgs.deinit();
        a.lasso_pts.deinit(a.gpa);
        a.ink_sel.deinit(a.gpa);
        if (a.box_drag_orig) |bo| a.gpa.free(bo.text);
        for (a.pdf_bms.items) |bm| a.gpa.free(bm.title);
        a.pdf_bms.deinit(a.gpa);
        stickers_mod.clear(a.gpa, &a.stickers);
        a.stickers.deinit(a.gpa);
        a.clearInkClip();
        a.ink_clip.deinit(a.gpa);
        if (a.ink_grid) |*g| {
            g.cells.deinit(a.gpa);
            g.arena.deinit();
        }
        for (a.hist.items) |h| a.gpa.free(h);
        a.hist.deinit(a.gpa);
        for (a.tabs.items) |t| a.gpa.free(t);
        a.tabs.deinit(a.gpa);
        a.clearAttCache();
        a.att_cache.deinit(a.gpa);
        app_color.deinitWheel(a);
        app_export.deinitExport(a);
        a.closeRef();
        a.clearBacks();
        a.backlinks.deinit(a.gpa);
        a.mentions.deinit(a.gpa);
        a.back_rows.deinit(a.gpa);
        for (a.tag_list.items) |t| a.gpa.free(t.name);
        a.tag_list.deinit(a.gpa);
        if (a.gv) |*g| g.deinit();
        a.gverts.deinit(a.gpa);
        a.vault_days.deinit(a.gpa);
        a.shape_pts.deinit(a.gpa);
        a.vault_tags.deinit(a.gpa);
        a.gverts_hi.deinit(a.gpa);
        if (a.clipboard_out) |t| a.gpa.free(t);
        if (a.clip_dir) |t| a.gpa.free(t);
        if (a.clip_text) |t| a.gpa.free(t);
        if (a.clip_doc) |*cd| cd.deinit();
        a.gpa.destroy(a);
    }

    // ------------------------------------------------------------ units and geometry

    /// Mac points to pixels.
    pub fn u(a: *const App, v: f32) f32 {
        return v * layout.pt_px * a.scale;
    }

    pub const toggleRecord = app_audio.toggleRecord;
    pub const stopAudio = app_audio.stopAudio;
    pub const stopPlayback = app_audio.stopPlayback;
    pub const togglePause = app_audio.togglePause;
    pub const openPlayback = app_audio.openPlayback;
    pub const seekToStroke = app_audio.seekToStroke;
    pub const audioTick = app_audio.audioTick;
    pub const drawAudio = app_audio.drawAudio;
    pub const audioPress = app_audio.audioPress;
    pub const deleteRecording = app_audio.deleteCurrentRecording;
    pub const recButtonRect = app_audio.recButtonRect;
    pub const audioTrashRect = app_audio.trashRect;
    pub const audioCloseRect = app_audio.closeRect;
    pub const playMs = app_audio.playMs;
    pub const toggleFill = app_more.toggleFill;
    pub const addAxes = app_more.addAxes;
    pub const exportXopp = app_more.exportXopp;
    pub const exportXoppTo = app_more.exportXoppTo;
    pub const openExport = app_export.openExport;
    pub const isLocked = app_notes.isLocked;
    pub const dropTab = app_notes.dropTab;
    pub const retab = app_notes.retab;
    pub const stepTab = app_notes.stepTab;
    pub const swapSide = app_notes.swapSide;
    pub const tickedToBottom = app_more.tickedToBottom;
    pub const addPage = app_more.addPage;

    pub fn ioFail(a: *App, what: []const u8, e: anyerror) void {
        std.log.warn("could not {s}: {s}", .{ what, @errorName(e) });
        var mb: [160]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Could not {s} ({s})", .{ what, @errorName(e) }) catch "Could not save a file");
    }

    pub fn pageScale(a: *const App) f32 {
        return a.scale * a.zoom;
    }

    pub fn syncInk(a: *App) void {
        const want = a.zoom;
        if (a.d.ink_scale != want) a.d.rescaleInk(want / a.d.ink_scale);
        if (a.side) |s| if (s.d.ink_scale != want) s.d.rescaleInk(want / s.d.ink_scale);
        if (a.rewind) |rw| rw.rp.ink = want;
    }

    pub fn pinchBegin(a: *App) void {
        a.pinch_base = a.zoom;
        a.pinch_last = 1;
    }

    pub fn pinchZoom(a: *App, s: f32) void {
        if (!(s > 0.05)) return;
        if (a.graph_on) {
            a.graphZoom(a.mx, a.my, s / a.pinch_last);
            a.pinch_last = s;
            return;
        }
        if (a.overRef(a.mx, a.my)) {
            a.refZoom(s / a.pinch_last, a.mx, a.my);
            a.pinch_last = s;
            return;
        }
        a.setZoom(@round(a.pinch_base * s * 20) / 20, a.mx, a.my);
    }

    pub fn setZoom(a: *App, z_in: f32, ax: f32, ay: f32) void {
        const z = std.math.clamp(z_in, 0.5, 3.0);
        if (@abs(z - a.zoom) < 0.001) return;
        const o = a.pageOrigin();
        const px = ax - o[0];
        const py = ay - o[1];
        const k = z / a.zoom;
        const old_w = a.columnW();
        a.zoom = z;
        a.page.reset();
        a.syncInk();
        const new_w = a.columnW();
        const xr = a.scrollRangeX();
        a.scroll_x_target = std.math.clamp(a.scroll_x + px * (k - 1) - (new_w - old_w) * 0.5, xr[0], xr[1]);
        a.scroll_x = a.scroll_x_target;
        a.scroll_target = std.math.clamp(a.scroll + py * (k - 1), a.minScroll(), a.maxScroll());
        a.scroll = a.scroll_target;
        a.needs_frame = true;
        var mb: [40]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Zoom {d}%", .{@as(u32, @intFromFloat(@round(z * 100)))}) catch "Zoom");
    }

    pub fn sidebarW(a: *const App) f32 {
        return if (a.sidebar) @round(a.u(222)) else 0;
    }

    pub fn canvasRect(a: *const App) Rect {
        const x = a.sidebarW();
        return .{ .x = x, .y = 0, .w = a.width - x - a.sideW(), .h = a.height };
    }

    pub fn sideW(a: *const App) f32 {
        if (a.side == null) return 0;
        return @round(@min(a.u(440), (a.width - a.sidebarW()) * 0.42));
    }

    pub fn sideRect(a: *const App) Rect {
        const w = a.sideW();
        return .{ .x = a.width - w, .y = 0, .w = w, .h = a.height };
    }

    pub fn sideCloseRect(a: *const App) Rect {
        const rc = a.sideRect();
        const hh = a.headerH();
        return .{ .x = rc.x + rc.w - a.u(32), .y = (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
    }

    pub fn sidePad(a: *const App) f32 {
        return @round(a.u(22));
    }

    pub fn sideOrigin(a: *const App, s: *const Side) [2]f32 {
        const rc = a.sideRect();
        return .{ rc.x + a.sidePad(), rc.y + a.headerH() + a.u(12) - @round(s.scroll) };
    }

    pub fn noteByTitle(a: *App, t: []const u8) ?usize {
        for (a.st.notes.items, 0..) |*m, i| {
            const ti = if (a.note == i) a.d.title() else m.title;
            if (std.ascii.eqlIgnoreCase(ti, t)) return i;
        }
        return null;
    }

    pub fn openSide(a: *App, target: []const u8) void {
        const t = std.mem.trim(u8, target, " ");
        if (t.len == 0) return;
        a.openSideNote(a.noteByTitle(t) orelse return a.followLink(t));
    }

    pub fn openSideNote(a: *App, i: usize) void {
        if (a.note == i) return;
        const dir = a.st.notes.items[i].dir;
        if (a.side) |s| if (std.mem.eql(u8, s.dir, dir)) return a.closeSide();
        a.saveNow();
        const d = a.st.load(dir) catch |e| {
            std.log.err("cannot open {s}: {s}", .{ dir, @errorName(e) });
            return;
        };
        const owned = a.gpa.dupe(u8, dir) catch {
            var dd = d;
            dd.deinit();
            return;
        };
        a.closeSide();
        const s = a.gpa.create(Side) catch {
            var dd = d;
            dd.deinit();
            a.gpa.free(owned);
            return;
        };
        s.* = .{ .d = d, .page = .{ .gpa = a.gpa }, .dir = owned };
        a.side = s;
        a.needs_frame = true;
    }

    /// A copy of note `ni` in `folder`, with its pictures, PDFs and recordings, opened.
    pub fn duplicateNote(a: *App, ni: usize, folder: []const u8) void {
        const src = a.gpa.dupe(u8, a.st.notes.items[ni].dir) catch return;
        defer a.gpa.free(src);
        if (a.st.saver) |sv| sv.flush();
        var d = a.st.load(src) catch return a.say("Could not read that note");
        if (d.title().len > 0) {
            d.begin(.{}, .other);
            d.replace(0, d.blocks.items[0].len(), 0, " copy", 0) catch {};
            d.commit(.{});
            d.forgetHistory();
        }
        // written as soon as it opens (and its directory named after its title)
        d.saved_version = d.version +% 1;
        if (!a.adoptNew(d, folder)) return;
        const dst = a.st.notes.items[a.note.?].dir;
        const es = sys.listDir(a.gpa, src) catch return;
        defer sys.freeEntries(a.gpa, es);
        for (es) |e| {
            // the copy has its own note.json and starts its own tape
            if (e.dir or std.mem.eql(u8, e.name, "note.json") or std.mem.eql(u8, e.name, tape.file_name)) continue;
            var pa: [4096]u8 = undefined;
            var pb: [4096]u8 = undefined;
            const from = std.fmt.bufPrint(&pa, "{s}/{s}", .{ src, e.name }) catch continue;
            const to = std.fmt.bufPrint(&pb, "{s}/{s}", .{ dst, e.name }) catch continue;
            const data = sys.readFile(a.gpa, from, 1 << 30) catch |err| {
                a.ioFail("copy a file of the note", err);
                continue;
            };
            defer a.gpa.free(data);
            sys.writeAtomic(to, data) catch |err| a.ioFail("copy a file of the note", err);
        }
        const last: u32 = @intCast(a.d.blocks.items.len - 1);
        a.sel = doc.Sel.caret(.{ .block = last, .off = a.blk(last).len() });
        a.saveNow();
        a.refreshLinks();
        a.say("Copied the note");
    }

    pub fn closeSide(a: *App) void {
        const s = a.side orelse return;
        s.d.deinit();
        s.page.deinit();
        a.gpa.free(s.dir);
        a.gpa.destroy(s);
        a.side = null;
        a.needs_frame = true;
    }

    pub fn sideMax(a: *const App, s: *const Side) f32 {
        const vh = a.height - a.headerH() - a.u(12);
        return @max(0, s.page.height(vh) - vh);
    }

    pub fn drawSide(a: *App) void {
        const s = a.side orelse return;
        const r = a.r;
        const th = &a.th;
        const rc = a.sideRect();
        const hh = a.headerH();
        r.rect(rc.x, rc.y, rc.w, rc.h, th.mantle, 0);
        r.rect(rc.x, rc.y, 1, rc.h, th.surface1.alpha(0.8), 0);
        s.page.vault = &a.vault;
        s.page.dir = s.dir;
        s.page.sync(&a.eng, &s.d, rc.w - 2 * a.sidePad(), a.pageScale());
        s.scroll = std.math.clamp(s.scroll, 0, a.sideMax(s));
        const o = a.sideOrigin(s);
        const view: page_mod.Page.View = .{
            .ox = o[0],
            .oy = o[1],
            .y0 = rc.y + hh - o[1],
            .y1 = rc.y + rc.h - o[1],
            .clip = .{ .x = rc.x + 1, .y = rc.y + hh, .w = rc.w - 1, .h = rc.h - hh },
            .mouse = .{ a.mx, a.my },
        };
        s.page.draw(r, a.fonts, &s.d, th, view, doc.Sel.caret(.{ .block = 0, .off = 0 }), false);
        if (s.scroll > 1) r.rect(rc.x + 1, rc.y + hh - 1, rc.w - 1, 1, th.surface1.alpha(0.6), 0);
        const f = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(10.5);
        const name = s.d.title();
        const hot_title = a.my < hh and a.mx >= rc.x and a.mx < a.sideCloseRect().x;
        _ = a.text(if (name.len == 0) "Untitled" else name, rc.x + a.sidePad(), rc.y + hh * 0.5 + sz * 0.36, f, sz, if (hot_title) th.fg else th.subtext, rc.w - a.sidePad() - a.u(44));
        const cr = a.sideCloseRect();
        if (a.hover(cr)) r.rect(cr.x, cr.y, cr.w, cr.h, th.surface1.alpha(0.8), cr.w * 0.25);
        const k = a.u(6);
        const cx = cr.x + cr.w / 2;
        const cy = cr.y + cr.h / 2;
        const lw = a.u(1.5);
        var pts: std.ArrayList([2]f32) = .empty;
        defer pts.deinit(a.gpa);
        edgeQuad(&pts, a.gpa, .{ cx - k, cy - k }, .{ cx + k, cy + k }, lw);
        edgeQuad(&pts, a.gpa, .{ cx - k, cy + k }, .{ cx + k, cy - k }, lw);
        r.streamMesh(pts.items, 0, 0, 1, th.subtext, .solid);
    }

    pub fn sidePress(a: *App, x: f32, y: f32) void {
        const s = a.side orelse return;
        if (a.sideCloseRect().contains(x, y)) return a.closeSide();
        if (y < a.headerH()) {
            const i = a.noteByDir(s.dir) orelse return a.closeSide();
            a.closeSide();
            a.open(i);
            a.ensureVisible(i);
            return;
        }
        const o = a.sideOrigin(s);
        const pos = s.page.hit(&s.d, x - o[0], y - o[1]);
        const sp = linkSpan(&s.d, pos) orelse return;
        const t = a.gpa.dupe(u8, s.d.blocks.items[pos.block].text.items[sp[0]..sp[1]]) catch return;
        defer a.gpa.free(t);
        if (a.noteByTitle(t)) |i| if (a.note == i) return;
        a.openSide(t);
    }

    pub fn drawLinkPeek(a: *App) void {
        a.peek_wait = false;
        if (a.graph_on or a.tool != .text or a.panel != .none or a.menu != null or a.quick != null or a.drag != .none or a.pen_near or a.rewind != null or a.ctx != null) return;
        const cv = a.canvasRect();
        if (!cv.contains(a.mx, a.my) or a.my < a.headerH()) return;
        const p = a.toPage(a.mx, a.my);
        const pos = a.pg().hit(&a.d, p[0], p[1]);
        const sp = linkSpan(&a.d, pos) orelse {
            a.peek_key = 0;
            return;
        };
        var rects: std.ArrayList(Rect) = .empty;
        defer rects.deinit(a.gpa);
        a.pg().rangeRects(&a.d, pos.block, sp[0], sp[1], &rects, false);
        var over = false;
        for (rects.items) |rc| if (rc.contains(p[0], p[1])) {
            over = true;
        };
        if (!over) {
            a.peek_key = 0;
            return;
        }
        const pk = (@as(u64, pos.block) << 32 | sp[0]) +% 1;
        const now = sys.nowMs();
        if (pk != a.peek_key) {
            a.peek_key = pk;
            a.peek_since = now;
        }
        if (now - a.peek_since < tip_delay) {
            a.peek_wait = true;
            return;
        }
        const t = std.mem.trim(u8, a.d.blocks.items[pos.block].text.items[sp[0]..sp[1]], " ");
        const ni = a.noteByTitle(t);
        const th = &a.th;
        const r = a.r;
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const cw = a.u(260);
        const ch = a.u(62);
        var x = a.mx + a.u(14);
        var y = a.my + a.u(16);
        if (x + cw > a.width) x = a.mx - cw - a.u(14);
        if (y + ch > a.height) y = a.my - ch - a.u(14);
        const rc: Rect = .{ .x = @round(x), .y = @round(y), .w = cw, .h = ch };
        r.shadow(rc, th.crust.alpha(0.35), a.u(10), a.u(14));
        r.border(rc, th.mantle, th.surface1.alpha(0.8), 1, a.u(10));
        const head = if (ni) |i| a.noteTitle(i) else t;
        _ = a.text(head, rc.x + a.u(12), rc.y + a.u(21), f_med, a.u(11.5), th.fg, cw - a.u(24));
        const body = if (ni) |i| (if (a.st.notes.items[i].preview.len > 0) a.st.notes.items[i].preview else "Empty note") else "No note yet: click to create it";
        _ = a.text(body, rc.x + a.u(12), rc.y + a.u(41), f_reg, a.u(10.5), th.subtext, cw - a.u(24));
        if (ni != null and ni != a.note) _ = a.text("Ctrl click: open beside", rc.x + a.u(12), rc.y + a.u(56), f_reg, a.u(9.5), th.dim, cw - a.u(24));
    }

    pub fn clearAttCache(a: *App) void {
        for (a.att_cache.items) |it| a.gpa.free(it.name);
        a.att_cache.clearRetainingCapacity();
    }

    pub fn noteLocked(a: *const App, ni: usize) bool {
        if (a.note != null and a.note.? == ni) return a.cur_locked;
        if (ni >= a.st.notes.items.len) return false;
        var buf: [512]u8 = undefined;
        const p = std.fmt.bufPrint(&buf, "{s}/.locked", .{a.st.notes.items[ni].dir}) catch return false;
        return sys.exists(p);
    }

    pub fn toggleNoteLock(a: *App, ni: usize) void {
        if (ni >= a.st.notes.items.len) return;
        if (a.note == ni) a.saveNow();
        var buf: [512]u8 = undefined;
        const p = std.fmt.bufPrint(&buf, "{s}/.locked", .{a.st.notes.items[ni].dir}) catch return;
        const now_locked = if (sys.exists(p)) blk: {
            sys.removeFile(p) catch return a.say("Could not unlock the note");
            a.say("Note unlocked");
            break :blk false;
        } else blk: {
            sys.writeAtomic(p, "1") catch return a.say("Could not lock the note");
            a.say("Note locked: read only until you unlock it");
            break :blk true;
        };
        if (a.note == ni) {
            a.cur_locked = now_locked;
            a.d.locked = now_locked;
        }
        a.needs_frame = true;
    }

    pub fn headerH(a: *const App) f32 {
        return @round(a.u(34));
    }

    pub fn tabBarRect(a: *const App) ?Rect {
        if (!a.sidebar or a.tablet or a.capture or a.tabs.items.len <= 1) return null;
        return .{ .x = 0, .y = a.height - @round(a.u(28)), .w = a.sidebarW(), .h = @round(a.u(28)) };
    }

    pub fn columnW(a: *const App) f32 {
        const cv = a.canvasRect();
        // two sheets, their margins, and the gap between them
        if (a.twoUp()) return @min((cv.w - a.u(2 * 72 + 28 + 32)) / 2, a.u(640)) * a.zoom;
        return @min(cv.w - 2 * a.u(34), a.u(if (a.cfg.page == .wide) 860 else 640)) * a.zoom;
    }

    /// Screen position of page (0, 0).
    pub fn pageOrigin(a: *const App) [2]f32 {
        const cv = a.canvasRect();
        return .{ @round(cv.x + (cv.w - a.columnW()) / 2 - a.scroll_x), cv.y + a.headerH() + a.u(18) - @round(a.scroll) };
    }

    /// The page, laid out for the current document.
    /// The chart block the caret is in (0: none): only that chart shows its data.
    pub fn openChart(a: *const App) u64 {
        const bi = a.sel.head.block;
        if (bi >= a.d.blocks.items.len) return 0;
        const b = &a.d.blocks.items[bi];
        return if (b.attrs.kind == .chart) b.id else 0;
    }

    pub fn inboxPath(a: *const App, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "{s}/.inbox", .{a.st.root}) catch "";
    }

    /// Files (or "new note") that a second start of lekha left for this window.
    fn openRequests(a: *App) void {
        var pb: [1100]u8 = undefined;
        const dir = a.inboxPath(&pb);
        const entries = sys.listDir(a.gpa, dir) catch return;
        defer sys.freeEntries(a.gpa, entries);
        for (entries) |e| {
            if (e.dir or !std.mem.endsWith(u8, e.name, instance_mod.suffix)) continue;
            var fb: [1400]u8 = undefined;
            const full = std.fmt.bufPrint(&fb, "{s}/{s}", .{ dir, e.name }) catch continue;
            const ask = sys.readFile(a.gpa, full, 8192) catch continue;
            defer a.gpa.free(ask);
            // gone first: a file that cannot be opened must not come back at every start
            sys.removeFile(full) catch continue;
            a.closeQuick();
            a.closePanel();
            if (std.mem.eql(u8, ask, instance_mod.new_note)) {
                if (a.graph_on) a.closeGraph();
                a.exitReplay(false);
                a.newNote();
            } else a.openFile(ask);
        }
    }

    pub fn importInbox(a: *App) void {
        if (a.capture) return;
        a.openRequests();
        if (a.graph_on or a.rewind != null) return;
        var pb: [1100]u8 = undefined;
        const dir = a.inboxPath(&pb);
        const entries = sys.listDir(a.gpa, dir) catch return;
        defer sys.freeEntries(a.gpa, entries);
        var n: usize = 0;
        for (entries) |e| {
            if (!e.dir or !std.mem.endsWith(u8, e.name, ".lekha")) continue;
            if (n == 0) a.saveNow();
            var fb: [1400]u8 = undefined;
            const full = std.fmt.bufPrint(&fb, "{s}/{s}", .{ dir, e.name }) catch continue;
            _ = a.st.adoptDir(full) catch continue;
            if (a.note) |*i| i.* += 1;
            n += 1;
        }
        if (n == 0) return;
        a.closeQuick();
        a.refilter();
        a.refreshLinks();
        a.refreshTags();
        var mb: [200]u8 = undefined;
        const t = a.st.notes.items[0].title;
        const msg = if (n == 1) std.fmt.bufPrint(&mb, "Quick note filed: {s}", .{if (t.len > 0) t[0..@min(t.len, 80)] else "Untitled"}) catch "Quick note filed" else std.fmt.bufPrint(&mb, "{d} quick notes filed", .{n}) catch "Quick notes filed";
        a.say(msg);
    }

    pub fn fileCapture(a: *App) void {
        if (a.st.saver) |sv| sv.flush();
        const parent = std.fs.path.dirname(a.st.root) orelse return;
        var ib: [1100]u8 = undefined;
        const inbox = std.fmt.bufPrint(&ib, "{s}/.inbox", .{parent}) catch return;
        sys.makePath(inbox) catch return;
        for (a.st.notes.items) |m| {
            if (m.title.len == 0 and m.preview.len == 0 and m.strokes == 0) continue;
            const base = std.fs.path.basename(m.dir);
            var db: [1400]u8 = undefined;
            var dest = std.fmt.bufPrint(&db, "{s}/{s}", .{ inbox, base }) catch continue;
            if (sys.exists(dest)) dest = std.fmt.bufPrint(&db, "{s}/{s}-{x:0>8}.lekha", .{ inbox, base[0 .. base.len - ".lekha".len], @as(u32, @truncate(sys.newId())) }) catch continue;
            sys.rename(m.dir, dest) catch continue;
        }
    }

    pub fn requestQuit(a: *App) void {
        a.quit = true;
        a.needs_frame = true;
    }

    pub fn togglePresent(a: *App) void {
        a.presenting = !a.presenting;
        if (a.presenting != a.tablet) a.toggleTablet();
        a.laser = a.presenting;
        if (a.presenting) {
            if (a.tool == .text) a.setTool(.pen);
            a.say("Presenting: draw to point, Page Down and Space move on, Esc ends");
        } else a.setTool(.text);
        a.needs_frame = true;
    }

    pub fn presentKey(a: *App, sym: u32) bool {
        const step = a.viewH() * 0.85;
        switch (sym) {
            c.XKB_KEY_Escape, c.XKB_KEY_F5 => a.togglePresent(),
            c.XKB_KEY_Page_Down, c.XKB_KEY_space, c.XKB_KEY_Right, c.XKB_KEY_Down => a.scroll_target = std.math.clamp(a.scroll_target + step, 0, a.maxScroll()),
            c.XKB_KEY_Page_Up, c.XKB_KEY_BackSpace, c.XKB_KEY_Left, c.XKB_KEY_Up => a.scroll_target = std.math.clamp(a.scroll_target - step, 0, a.maxScroll()),
            c.XKB_KEY_j => a.scroll_target = std.math.clamp(a.scroll_target + a.u(120), 0, a.maxScroll()),
            c.XKB_KEY_k => a.scroll_target = std.math.clamp(a.scroll_target - a.u(120), 0, a.maxScroll()),
            c.XKB_KEY_d => a.scroll_target = std.math.clamp(a.scroll_target + a.viewH() * 0.5, 0, a.maxScroll()),
            c.XKB_KEY_u => a.scroll_target = std.math.clamp(a.scroll_target - a.viewH() * 0.5, 0, a.maxScroll()),
            c.XKB_KEY_g, c.XKB_KEY_Home => a.scroll_target = 0,
            c.XKB_KEY_G, c.XKB_KEY_End => a.scroll_target = a.maxScroll(),
            c.XKB_KEY_w => a.zoom = std.math.clamp((a.canvasRect().w - a.u(48)) / @max(a.page.width, 1), 0.5, 3.0),
            c.XKB_KEY_s => a.zoom = std.math.clamp((a.viewH() - a.u(40)) / (@max(a.page.width, 1) * 1.414), 0.5, 3.0),
            c.XKB_KEY_r => a.run(.pdf_theme),
            else => return false,
        }
        a.needs_frame = true;
        return true;
    }

    pub fn toggleTablet(a: *App) void {
        a.tablet = !a.tablet;
        if (a.tablet) {
            a.tablet_sidebar = a.sidebar;
            a.sidebar = false;
            a.brush_card = false;
            if (a.graph_on) a.closeGraph();
            a.say("Tablet mode: F11 or the corner button brings everything back");
        } else a.sidebar = a.tablet_sidebar;
        a.needs_frame = true;
    }

    pub fn tabletExitRect(a: *const App) Rect {
        const s = a.u(26);
        return .{ .x = a.width - s - a.u(12), .y = a.u(10), .w = s, .h = s };
    }

    pub fn drawTabletExit(a: *App) void {
        const rc = a.tabletExitRect();
        const hot = a.hover(rc);
        a.r.rect(rc.x, rc.y, rc.w, rc.h, a.th.surface1.alpha(if (hot) 0.95 else 0.45), rc.w / 2);
        const k = a.u(4.5);
        const cx = rc.x + rc.w / 2;
        const cy = rc.y + rc.h / 2;
        const lw = a.u(1.4);
        const col = a.th.subtext.alpha(if (hot) 1 else 0.7);
        a.r.rect(cx - k, cy - k, k * 0.9, lw, col, 0);
        a.r.rect(cx - k, cy - k, lw, k * 0.9, col, 0);
        a.r.rect(cx + k * 0.1, cy + k - lw, k * 0.9, lw, col, 0);
        a.r.rect(cx + k - lw, cy + k * 0.1, lw, k * 0.9, col, 0);
    }

    pub fn htrPath(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_HTR")) |p| return std.fmt.bufPrint(buf, "{s}", .{p}) catch "";
        if (sys.getenv("XDG_DATA_HOME")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/lekha/htr.bin", .{d}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/.local/share/lekha/htr.bin", .{home}) catch "";
    }

    pub fn readInk(a: *App, only: ?[]const u64, texts: *std.ArrayList([]u8), max_y_out: *f32) bool {
        if (a.htr_model == null) {
            var pb: [1024]u8 = undefined;
            a.htr_model = htr.Model.load(a.gpa, htrPath(&pb)) catch return false;
        }
        const model = a.htr_model.?;
        const Item = struct { idx: usize, top: f32, bot: f32 };
        var items: std.ArrayList(Item) = .empty;
        defer items.deinit(a.gpa);
        var max_y: f32 = -std.math.inf(f32);
        for (a.d.strokes.items, 0..) |*s, si| {
            if (s.tool == .marker or s.points.len == 0) continue;
            if (only) |o| if (std.mem.indexOfScalar(u64, o, s.id) == null) continue;
            const o = a.pg().strokeOrigin(&a.d, s);
            var top: f32 = std.math.inf(f32);
            var bot: f32 = -std.math.inf(f32);
            for (s.points) |p| {
                top = @min(top, o[1] + p.y);
                bot = @max(bot, o[1] + p.y);
            }
            max_y = @max(max_y, bot);
            items.append(a.gpa, .{ .idx = si, .top = top, .bot = bot }) catch return false;
        }
        if (items.items.len == 0) return true;
        var lines: std.ArrayList(std.ArrayList(usize)) = .empty;
        defer {
            for (lines.items) |*l| l.deinit(a.gpa);
            lines.deinit(a.gpa);
        }
        var spans: std.ArrayList([2]f32) = .empty;
        defer spans.deinit(a.gpa);
        const sorted = a.gpa.dupe(Item, items.items) catch return false;
        defer a.gpa.free(sorted);
        std.mem.sort(Item, sorted, {}, struct {
            fn lt(_: void, x: Item, y: Item) bool {
                return x.top + x.bot < y.top + y.bot;
            }
        }.lt);
        const hs = a.gpa.alloc(f32, sorted.len) catch return false;
        defer a.gpa.free(hs);
        for (sorted, 0..) |it, k| hs[k] = it.bot - it.top;
        std.mem.sort(f32, hs, {}, std.sort.asc(f32));
        const hm = @max(hs[hs.len / 2], 1);
        for (0..2) |pass| {
            for (sorted) |it| {
                const big = it.bot - it.top >= 0.5 * hm;
                if ((pass == 0) != big) continue;
                const mid = (it.top + it.bot) / 2;
                var best: ?usize = null;
                var best_d: f32 = std.math.inf(f32);
                for (spans.items, 0..) |sp, li| {
                    const dist = if (mid < sp[0]) sp[0] - mid else if (mid > sp[1]) mid - sp[1] else 0;
                    if (dist < best_d) {
                        best_d = dist;
                        best = li;
                    }
                }
                const join = if (best) |_| (if (big) best_d <= 0.5 * hm else true) else false;
                if (join) {
                    const li = best.?;
                    if (big) {
                        spans.items[li][0] = @min(spans.items[li][0], it.top);
                        spans.items[li][1] = @max(spans.items[li][1], it.bot);
                    }
                    lines.items[li].append(a.gpa, it.idx) catch return false;
                } else {
                    spans.append(a.gpa, .{ it.top, it.bot }) catch return false;
                    var l: std.ArrayList(usize) = .empty;
                    l.append(a.gpa, it.idx) catch return false;
                    lines.append(a.gpa, l) catch return false;
                }
            }
        }
        for (lines.items) |*l| {
            std.mem.sort(usize, l.items, {}, std.sort.asc(usize));
            var strokes: std.ArrayList([]const [2]f32) = .empty;
            defer {
                for (strokes.items) |s| a.gpa.free(s);
                strokes.deinit(a.gpa);
            }
            var times: std.ArrayList([2]f64) = .empty;
            defer times.deinit(a.gpa);
            var pms: std.ArrayList([]const f32) = .empty;
            defer {
                for (pms.items) |x| a.gpa.free(x);
                pms.deinit(a.gpa);
            }
            for (l.items) |si| {
                const s = &a.d.strokes.items[si];
                times.append(a.gpa, .{ @as(f64, @floatFromInt(s.t0)) / 1000, @as(f64, @floatFromInt(s.ms)) / 1000 }) catch return false;
                const pm = a.gpa.alloc(f32, s.points.len) catch return false;
                for (s.points, 0..) |p, k| pm[k] = p.t;
                pms.append(a.gpa, pm) catch {
                    a.gpa.free(pm);
                    return false;
                };
                const o = a.pg().strokeOrigin(&a.d, s);
                const pts = a.gpa.alloc([2]f32, s.points.len) catch return false;
                for (s.points, 0..) |p, k| pts[k] = .{ o[0] + p.x, o[1] + p.y };
                strokes.append(a.gpa, pts) catch {
                    a.gpa.free(pts);
                    return false;
                };
            }
            const pts = htr.fromTimedInk(a.gpa, strokes.items, times.items, pms.items) catch continue;
            defer a.gpa.free(pts);
            const txt = htr.recognize(model, a.gpa, pts) catch continue;
            if (txt.len == 0) {
                a.gpa.free(txt);
                continue;
            }
            texts.append(a.gpa, txt) catch a.gpa.free(txt);
        }
        max_y_out.* = max_y;
        return true;
    }

    pub fn indexInk(a: *App) void {
        a.ink_dirty = false;
        const i = a.note orelse return;
        var pb: [1024]u8 = undefined;
        if (!sys.exists(htrPath(&pb))) return;
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(a.gpa);
        if (a.d.strokes.items.len > 0) {
            var texts: std.ArrayList([]u8) = .empty;
            defer {
                for (texts.items) |t| a.gpa.free(t);
                texts.deinit(a.gpa);
            }
            var my: f32 = 0;
            if (!a.readInk(null, &texts, &my)) return;
            for (texts.items) |t| {
                out.appendSlice(a.gpa, t) catch return;
                out.append(a.gpa, '\n') catch return;
            }
        }
        var tb: [4096]u8 = undefined;
        const tp = std.fmt.bufPrint(&tb, "{s}/ink.txt", .{a.st.notes.items[i].dir}) catch return;
        const old = sys.readFile(a.gpa, tp, 64 << 20) catch null;
        defer if (old) |o| a.gpa.free(o);
        if (old) |o| if (std.mem.eql(u8, o, out.items)) return;
        if (old == null and out.items.len == 0) return;
        sys.writeAtomic(tp, out.items) catch return;
        a.st.refill(i, &a.d);
        a.refilter();
    }

    pub fn indexInkPub(a: *App) void {
        a.indexInk();
    }

    pub fn inkToText(a: *App) void {
        if (a.ink_sel.items.len == 0) return a.say("Circle the handwriting with the lasso first (Alt L)");
        if (!sys.exists(blk: {
            var pb: [1024]u8 = undefined;
            break :blk htrPath(&pb);
        })) return a.say("Handwriting needs its model: run tools/get-htr.sh in the lekha repo");
        var texts: std.ArrayList([]u8) = .empty;
        defer {
            for (texts.items) |t| a.gpa.free(t);
            texts.deinit(a.gpa);
        }
        const t0 = sys.nowNs();
        var max_y: f32 = 0;
        if (!a.readInk(a.ink_sel.items, &texts, &max_y)) return a.say("Handwriting needs its model: run tools/get-htr.sh in the lekha repo");
        const ms = @as(f64, @floatFromInt(sys.nowNs() - t0)) / 1e6;
        if (texts.items.len == 0) return a.say("Could not read that. Try writing a little bigger and on one line");
        const below = @min(a.pg().blockAt(max_y), @as(u32, @intCast(a.d.blocks.items.len - 1)));
        a.d.begin(a.sel, .other);
        var at = below + 1;
        for (texts.items) |t| {
            _ = a.d.insertBlock(at, .{}, t) catch break;
            at += 1;
        }
        a.sel = doc.Sel.caret(.{ .block = at - 1, .off = a.blk(at - 1).len() });
        a.d.commit(a.sel);
        a.changed();
        var mb: [200]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Read {d} line{s} in {d:.1} ms. The ink is still selected: Delete removes it", .{ texts.items.len, if (texts.items.len == 1) "" else "s", ms }) catch "Done");
    }

    pub const CtxAct = union(enum) { cmd: Cmd, style: doc.St, cut, copy, paste, copy_ink, delete_ink, open_link, open_beside, fix: u8, learn, folder_new_note, folder_new_sub, folder_rename, folder_delete, note_open_beside, note_rename, note_pin, note_lock, note_props, note_duplicate, note_copy_md, note_export_pdf, note_move_root, note_move_folder: usize, note_delete, none };
    pub const CtxItem = struct { label: []const u8, keys: []const u8 = "", act: CtxAct, gap: bool = false };
    pub const Ctx = struct { x: f32, y: f32, items: [14]CtxItem = undefined, n: usize = 0, sel: ?usize = null, link: [160]u8 = undefined, link_len: usize = 0, sugg: [5][48]u8 = undefined, sugg_n: [5]u8 = .{ 0, 0, 0, 0, 0 }, word_block: u32 = 0, word: [2]u32 = .{ 0, 0 }, ctx_target: usize = 0 };

    pub fn ctxAdd(m: *Ctx, it: CtxItem) void {
        if (m.n < m.items.len) {
            m.items[m.n] = it;
            m.n += 1;
        }
    }

    pub fn openContext(a: *App, x: f32, y: f32) void {
        if (a.graph_on or a.rewind != null or a.panel != .none) return;
        a.menu = null;
        a.closeQuick();
        var m: Ctx = .{ .x = x, .y = y };
        const S = font.Style;
        const on_page = x > a.sidebarW() and y > a.headerH() and (a.side == null or x < a.sideRect().x);
        if (x < a.sidebarW()) {
            const ft = a.foldersTop();
            const nt = a.notesTop();
            const rh = a.folderRowH();
            if (y >= ft and y < a.tagsTop()) {
                const row: usize = @intFromFloat((y - ft) / rh);
                if (row > 0 and row - 1 < a.st.folders.items.len) {
                    m.ctx_target = row - 1;
                    ctxAdd(&m, .{ .label = "New note", .act = .folder_new_note });
                    ctxAdd(&m, .{ .label = "New subfolder", .act = .folder_new_sub });
                    ctxAdd(&m, .{ .label = "Rename", .act = .folder_rename });
                    ctxAdd(&m, .{ .label = "Delete folder", .act = .folder_delete, .gap = true });
                }
            } else if (y >= nt) {
                const row: usize = @intFromFloat((y - nt + a.list_scroll) / a.noteRowH());
                if (row < a.visible.items.len) {
                    const ni = a.visible.items[row];
                    m.ctx_target = ni;
                    const pinned = a.st.notes.items[ni].pinned;
                    ctxAdd(&m, .{ .label = "Open beside", .act = .note_open_beside });
                    ctxAdd(&m, .{ .label = "Rename", .act = .note_rename });
                    ctxAdd(&m, .{ .label = if (pinned) "Unpin" else "Pin", .act = .note_pin });
                    ctxAdd(&m, .{ .label = "Duplicate", .act = .note_duplicate });
                    ctxAdd(&m, .{ .label = "Copy as Markdown", .act = .note_copy_md });
                    ctxAdd(&m, .{ .label = "Export…", .act = .note_export_pdf });
                    ctxAdd(&m, .{ .label = if (a.noteLocked(ni)) "Unlock" else "Lock", .act = .note_lock });
                    ctxAdd(&m, .{ .label = "Properties", .act = .note_props });
                    if (a.st.notes.items[ni].folder.len > 0) {
                        ctxAdd(&m, .{ .label = "Move to All Notes", .act = .note_move_root, .gap = true });
                    }
                    var mf_n: usize = 0;
                    for (a.st.folders.items, 0..) |fname, fi| {
                        if (std.mem.eql(u8, fname, a.st.notes.items[ni].folder)) continue;
                        if (mf_n >= 4) break;
                        ctxAdd(&m, .{ .label = fname, .keys = "Move to", .act = .{ .note_move_folder = fi }, .gap = mf_n == 0 and a.st.notes.items[ni].folder.len == 0 });
                        mf_n += 1;
                    }
                    ctxAdd(&m, .{ .label = "Delete", .act = .note_delete, .gap = true });
                }
            }
        } else if (a.tool == .lasso and a.ink_sel.items.len > 0) {
            ctxAdd(&m, .{ .label = "Turn into text", .keys = "Ctrl Shift T", .act = .{ .cmd = .ink_to_text } });
            ctxAdd(&m, .{ .label = "Turn into a diagram", .keys = "Ctrl Shift D", .act = .{ .cmd = .ink_to_diagram } });
            ctxAdd(&m, .{ .label = "Copy", .keys = "Ctrl C", .act = .copy_ink });
            ctxAdd(&m, .{ .label = "Delete", .keys = "Del", .act = .delete_ink });
        } else if (a.pdf_sel != null and a.pdf_sel.?.rects.items.len > 0) {
            ctxAdd(&m, .{ .label = "Copy", .keys = "Ctrl C", .act = .copy });
            ctxAdd(&m, .{ .label = "Highlight", .act = .{ .cmd = .pdf_highlight } });
        } else if (on_page) {
            const p = a.toPage(x, y);
            if (a.boxAt(p[0], p[1])) |bh| {
                a.active_box = a.d.boxes.items[bh.index].id;
                ctxAdd(&m, .{ .label = "Cycle box tint", .act = .{ .cmd = .box_bg } });
                ctxAdd(&m, .{ .label = "Delete text box", .act = .{ .cmd = .box_delete } });
            } else {
                const pos = a.pg().hit(&a.d, p[0], p[1]);
            if (a.pg().chartAt(&a.d, p[0], p[1])) |bi| {
                a.sel = doc.Sel.caret(.{ .block = bi, .off = a.blk(bi).len() });
                ctxAdd(&m, .{ .label = "Export as PNG and SVG", .act = .{ .cmd = .export_chart } });
            } else if (a.sel.empty() and a.blk(pos.block).attrs.kind == .image) {
                a.sel = doc.Sel.caret(.{ .block = pos.block, .off = 0 });
                ctxAdd(&m, .{ .label = "Keep in a reference window", .act = .{ .cmd = .reference } });
            } else if (a.sel.empty() and a.spellReady() != null and a.misspeltAt(&m, pos)) {
                for (0..5) |si| {
                    if (m.sugg_n[si] == 0) break;
                    ctxAdd(&m, .{ .label = "", .act = .{ .fix = @intCast(si) } });
                }
                if (m.n == 0) ctxAdd(&m, .{ .label = "No suggestions", .act = .none });
                ctxAdd(&m, .{ .label = "Add to dictionary", .act = .learn, .gap = true });
            } else if (a.sel.empty()) if (linkSpan(&a.d, pos)) |sp| {
                const t = a.blk(pos.block).text.items[sp[0]..sp[1]];
                const n = @min(t.len, m.link.len);
                @memcpy(m.link[0..n], t[0..n]);
                m.link_len = n;
                ctxAdd(&m, .{ .label = "Open", .act = .open_link });
                ctxAdd(&m, .{ .label = "Open beside", .keys = "Ctrl click", .act = .open_beside });
            };
            if (!a.sel.empty()) {
                ctxAdd(&m, .{ .label = "Cut", .keys = "Ctrl X", .act = .cut, .gap = m.n > 0 });
                ctxAdd(&m, .{ .label = "Copy", .keys = "Ctrl C", .act = .copy });
                ctxAdd(&m, .{ .label = "Paste", .keys = "Ctrl V", .act = .paste });
                ctxAdd(&m, .{ .label = "Bold", .keys = "Ctrl B", .act = .{ .style = S.bits(.{ .bold = true }) }, .gap = true });
                ctxAdd(&m, .{ .label = "Italic", .keys = "Ctrl I", .act = .{ .style = S.bits(.{ .italic = true }) } });
                ctxAdd(&m, .{ .label = "Mark", .keys = "Ctrl Shift H", .act = .{ .style = S.bits(.{ .highlight = true }) } });
                ctxAdd(&m, .{ .label = "Make it a link", .act = .{ .style = S.bits(.{ .link = true }) } });
            } else {
                if (m.n == 0 and a.tool == .text) a.sel = doc.Sel.caret(pos);
                ctxAdd(&m, .{ .label = "Paste", .keys = "Ctrl V", .act = .paste, .gap = m.n > 0 });
                ctxAdd(&m, .{ .label = "Insert", .keys = "/", .act = .{ .cmd = .insert_menu } });
                ctxAdd(&m, .{ .label = if (a.tool == .pen) "Type" else "Write with the pen", .keys = if (a.tool == .pen) "Alt T" else "Alt P", .act = .{ .cmd = if (a.tool == .pen) .tool_text else .tool_pen }, .gap = true });
                ctxAdd(&m, .{ .label = "Select ink", .keys = "Alt L", .act = .{ .cmd = .tool_lasso } });
                ctxAdd(&m, .{ .label = "Import a PDF", .act = .{ .cmd = .import_pdf }, .gap = true });
                ctxAdd(&m, .{ .label = "Read mode", .keys = "F9", .act = .{ .cmd = .read_mode } });
                ctxAdd(&m, .{ .label = "Focus mode", .keys = "F11", .act = .{ .cmd = .tablet } });
                ctxAdd(&m, .{ .label = if (a.note != null and a.noteLocked(a.note.?)) "Unlock note" else "Lock note", .act = .{ .cmd = .toggle_lock } });
                ctxAdd(&m, .{ .label = "Go to a highlight", .act = .{ .cmd = .highlights } });
                ctxAdd(&m, .{ .label = "PDF dark theme", .keys = "Ctrl R", .act = .{ .cmd = .pdf_theme } });
            }
            }
        } else return;
        ctxAdd(&m, .{ .label = "Undo", .keys = "Ctrl Z", .act = .{ .cmd = .undo }, .gap = true });
        a.ctx = m;
        const cm = &a.ctx.?;
        for (cm.items[0..cm.n]) |*it| switch (it.act) {
            .fix => |si| it.label = cm.sugg[si][0..cm.sugg_n[si]],
            else => {},
        };
        a.needs_frame = true;
    }

    pub fn misspeltAt(a: *App, m: *Ctx, pos: doc.Pos) bool {
        const sp = a.spellReady() orelse return false;
        const b = a.blk(pos.block);
        switch (b.attrs.kind) {
            .p, .h1, .h2, .h3, .bullet, .number, .check, .quote => {},
            else => return false,
        }
        const w = a.wordAt(pos.block, pos.off) orelse return false;
        const keep = a.sel;
        a.sel = .{ .anchor = .{ .block = 0, .off = 0 }, .head = .{ .block = 0, .off = 1 } };
        const ok_check = a.checkable(pos.block, w[0], w[1]);
        a.sel = keep;
        if (!ok_check) return false;
        if (sp.correct(b.text.items[w[0]..w[1]])) return false;
        m.word_block = pos.block;
        m.word = w;
        var outs: [5][]u8 = undefined;
        var tmp: [256]u8 = undefined;
        const n = sp.suggestions(b.text.items[w[0]..w[1]], &outs, &tmp);
        for (0..5) |i| {
            m.sugg_n[i] = 0;
            if (i < n and outs[i].len <= 48) {
                @memcpy(m.sugg[i][0..outs[i].len], outs[i]);
                m.sugg_n[i] = @intCast(outs[i].len);
            }
        }
        return true;
    }

    pub fn ctxRect(a: *const App) Rect {
        const m = a.ctx.?;
        var h: f32 = a.u(8);
        for (m.items[0..m.n]) |it| h += a.u(28) + (if (it.gap) a.u(9) else 0);
        const w = a.u(236);
        const x = @min(m.x, a.width - w - a.u(6));
        const y = if (m.y + h > a.height - a.u(6)) @max(a.u(6), m.y - h) else m.y;
        return .{ .x = @round(x), .y = @round(y), .w = w, .h = h };
    }

    pub fn ctxRowAt(a: *const App, x: f32, y: f32) ?usize {
        const rc = a.ctxRect();
        if (!rc.contains(x, y)) return null;
        var ry = rc.y + a.u(4);
        for (a.ctx.?.items[0..a.ctx.?.n], 0..) |it, i| {
            if (it.gap) ry += a.u(9);
            if (y >= ry and y < ry + a.u(28)) return i;
            ry += a.u(28);
        }
        return null;
    }

    pub fn drawContext(a: *App) void {
        const m = a.ctx orelse return;
        const rc = a.ctxRect();
        const th = &a.th;
        a.r.shadow(rc, th.crust.alpha(0.4), a.u(10), a.u(16));
        a.r.border(rc, th.mantle, th.surface1.alpha(0.9), 1, a.u(10));
        const f = a.fonts.fileForWeight(.sans, .regular);
        const sz = a.u(11.5);
        var ry = rc.y + a.u(4);
        for (m.items[0..m.n], 0..) |it, i| {
            if (it.gap) {
                a.r.rect(rc.x + a.u(10), ry + a.u(4), rc.w - a.u(20), 1, th.surface1.alpha(0.8), 0);
                ry += a.u(9);
            }
            const row: Rect = .{ .x = rc.x + a.u(4), .y = ry, .w = rc.w - a.u(8), .h = a.u(28) };
            if (m.sel == i) a.r.rectR(row, th.ink(.accent).alpha(0.22), a.u(6));
            _ = a.text(it.label, row.x + a.u(10), row.y + row.h / 2 + sz * 0.36, f, sz, th.fg, row.w - a.u(100));
            if (it.keys.len > 0) {
                const kw = a.textW(it.keys, f, a.u(10));
                _ = a.text(it.keys, row.x + row.w - kw - a.u(10), row.y + row.h / 2 + a.u(10) * 0.36, f, a.u(10), th.dim, null);
            }
            ry += a.u(28);
        }
    }

    pub fn ctxRun(a: *App, i: usize) void {
        const m = a.ctx orelse return;
        a.ctx = null;
        a.needs_frame = true;
        if (i >= m.n) return;
        switch (m.items[i].act) {
            .cmd => |cm| a.run(cm),
            .style => |mask| {
                a.toggleStyle(mask);
                a.changed();
            },
            .cut => a.cut(),
            .copy => a.copy(),
            .paste => a.paste_wanted = true,
            .copy_ink => a.copyInk(),
            .delete_ink => a.deleteInkSel(),
            .open_link => a.followLink(m.link[0..m.link_len]),
            .open_beside => a.openSide(m.link[0..m.link_len]),
            .none => {},
            .fix => |si| {
                const word = m.sugg[si][0..m.sugg_n[si]];
                if (m.word_block >= a.d.blocks.items.len) return;
                const st = a.blk(m.word_block).styles.items[m.word[0]];
                a.d.begin(a.sel, .other);
                a.d.replace(m.word_block, m.word[0], m.word[1] - m.word[0], word, st) catch {};
                a.sel = doc.Sel.caret(.{ .block = m.word_block, .off = m.word[0] + @as(u32, @intCast(word.len)) });
                a.d.commit(a.sel);
                a.changed();
            },
            .learn => if (m.word_block < a.d.blocks.items.len) {
                const t = a.blk(m.word_block).text.items;
                if (m.word[1] <= t.len) a.speller.learn(t[m.word[0]..m.word[1]]);
            },
            .folder_new_note => if (m.ctx_target < a.st.folders.items.len) {
                a.folder = m.ctx_target;
                a.refilter();
                a.newNote();
            },
            .folder_new_sub => if (m.ctx_target < a.st.folders.items.len) {
                const parent = a.st.folders.items[m.ctx_target];
                var sub_buf: [256]u8 = undefined;
                var n: usize = 0;
                const cand = while (true) : (n += 1) {
                    const s = if (n == 0)
                        std.fmt.bufPrint(&sub_buf, "{s}/New Folder", .{parent}) catch break null
                    else
                        std.fmt.bufPrint(&sub_buf, "{s}/New Folder {d}", .{ parent, n + 1 }) catch break null;
                    var taken = false;
                    for (a.st.folders.items) |f| if (std.ascii.eqlIgnoreCase(f, s)) {
                        taken = true;
                        break;
                    };
                    if (!taken) break s;
                };
                if (cand) |c_name| {
                    const cname_dup = a.gpa.dupe(u8, c_name) catch return;
                    defer a.gpa.free(cname_dup);
                    a.st.createFolder(cname_dup) catch {};
                    for (a.st.folders.items, 0..) |f, fi| if (std.mem.eql(u8, f, cname_dup)) {
                        a.folder = fi;
                        a.refilter();
                        a.startFolderEdit(fi);
                        break;
                    };
                }
            },
            .folder_rename => a.startFolderEdit(m.ctx_target),
            .folder_delete => if (m.ctx_target < a.st.folders.items.len) {
                if (a.note != null) a.saveNow();
                const fname = a.gpa.dupe(u8, a.st.folders.items[m.ctx_target]) catch return;
                defer a.gpa.free(fname);
                // moveNote also keeps the open note's history and back list pointing at it
                for (0..a.st.notes.items.len) |ni| {
                    if (app_notes.inFolder(a.st.notes.items[ni].folder, fname)) a.moveNote(ni, "");
                }
                a.folder = null;
                // the folders nested in it first, the deepest (the longest name) before the rest
                while (true) {
                    var pick: ?usize = null;
                    for (a.st.folders.items, 0..) |f, k| {
                        if (app_notes.inFolder(f, fname) and (pick == null or f.len > a.st.folders.items[pick.?].len)) pick = k;
                    }
                    a.st.deleteFolder(pick orelse break) catch {
                        a.refilter();
                        return a.say("Could not delete the folder: something else is in it");
                    };
                }
                a.refilter();
                a.refreshTags();
                a.say("Folder deleted. Its notes are in All Notes");
            },
            .note_open_beside => if (m.ctx_target < a.st.notes.items.len) {
                a.openSideNote(m.ctx_target);
            },
            .note_rename => if (m.ctx_target < a.st.notes.items.len) {
                if (a.note != m.ctx_target) a.open(m.ctx_target);
                a.tool = .text;
                if (a.d.blocks.items.len > 0) {
                    a.sel = .{ .anchor = .{ .block = 0, .off = 0 }, .head = .{ .block = 0, .off = a.blk(0).len() } };
                    a.scroll_target = 0;
                }
            },
            .note_pin => a.pinAt(m.ctx_target),
            .note_lock => a.toggleNoteLock(m.ctx_target),
            .note_props => if (m.ctx_target < a.st.notes.items.len) {
                if (a.note != m.ctx_target) a.open(m.ctx_target);
                a.run(.properties);
            },
            .note_duplicate => if (m.ctx_target < a.st.notes.items.len) {
                if (a.note == m.ctx_target) a.saveNow();
                const folder_dup = a.gpa.dupe(u8, a.st.notes.items[m.ctx_target].folder) catch return;
                defer a.gpa.free(folder_dup);
                a.duplicateNote(m.ctx_target, folder_dup);
            },
            .note_copy_md => if (m.ctx_target < a.st.notes.items.len) {
                if (a.note != m.ctx_target) a.open(m.ctx_target);
                a.run(.copy_markdown);
            },
            .note_export_pdf => if (m.ctx_target < a.st.notes.items.len) {
                if (a.note != m.ctx_target) a.open(m.ctx_target);
                a.run(.export_note);
            },
            .note_move_root => if (m.ctx_target < a.st.notes.items.len) {
                if (a.note == m.ctx_target) a.saveNow();
                a.st.moveToFolder(m.ctx_target, "") catch {};
                a.refilter();
                a.refreshTags();
            },
            .note_move_folder => |fi| if (m.ctx_target < a.st.notes.items.len and fi < a.st.folders.items.len) {
                if (a.note == m.ctx_target) a.saveNow();
                a.st.moveToFolder(m.ctx_target, a.st.folders.items[fi]) catch {};
                a.refilter();
                a.refreshTags();
            },
            .note_delete => if (m.ctx_target < a.st.notes.items.len) {
                if (a.note != null and a.note.? == m.ctx_target) {
                    a.deleteNote();
                } else {
                    a.st.trash(m.ctx_target) catch {};
                    if (a.note) |cur| if (cur > m.ctx_target) {
                        a.note = cur - 1;
                    };
                    a.refilter();
                    a.refreshTags();
                }
            },
        }
    }

    pub fn ctxKey(a: *App, sym: u32) bool {
        if (a.ctx == null) return false;
        const cm = &a.ctx.?;
        switch (sym) {
            c.XKB_KEY_Escape => a.ctx = null,
            c.XKB_KEY_Down => cm.sel = if (cm.sel) |s| (s + 1) % cm.n else 0,
            c.XKB_KEY_Up => cm.sel = if (cm.sel) |s| (s + cm.n - 1) % cm.n else cm.n - 1,
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => if (cm.sel) |s| a.ctxRun(s),
            else => a.ctx = null,
        }
        a.needs_frame = true;
        return true;
    }

    pub fn keysPath(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_DIR")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/.keys.conf", .{d}) catch "";
        if (sys.getenv("XDG_CONFIG_HOME")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/lekha/keys.conf", .{d}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/.config/lekha/keys.conf", .{home}) catch "";
    }

    pub fn loadKeys(a: *App) void {
        var pb: [1024]u8 = undefined;
        const path = keysPath(&pb);
        const st = sys.stamp(path);
        const mt: i64 = if (st) |s| s.mtime_ns else 0;
        if (mt == a.keys_stamp) return;
        a.keys_stamp = mt;
        a.binds.clearRetainingCapacity();
        if (st == null) return;
        const data = sys.readFile(a.gpa, path, 1 << 18) catch return;
        defer a.gpa.free(data);
        var bad: u32 = 0;
        var lines = std.mem.tokenizeAny(u8, data, "\r\n");
        while (lines.next()) |raw| {
            const ln = std.mem.trim(u8, raw, " \t");
            if (ln.len == 0 or ln[0] == '#') continue;
            const eq = std.mem.indexOfScalar(u8, ln, '=') orelse {
                bad += 1;
                continue;
            };
            const name = std.mem.trim(u8, ln[0..eq], " \t");
            const chord = std.mem.trim(u8, ln[eq + 1 ..], " \t");
            const cmd = std.meta.stringToEnum(Cmd, name) orelse {
                bad += 1;
                continue;
            };
            var b: Bind = .{ .mods = .{}, .sym = 0, .cmd = cmd };
            var parts = std.mem.tokenizeAny(u8, chord, "+ ");
            while (parts.next()) |p| {
                if (std.ascii.eqlIgnoreCase(p, "ctrl") or std.ascii.eqlIgnoreCase(p, "control")) {
                    b.mods.ctrl = true;
                } else if (std.ascii.eqlIgnoreCase(p, "shift")) {
                    b.mods.shift = true;
                } else if (std.ascii.eqlIgnoreCase(p, "alt")) {
                    b.mods.alt = true;
                } else if (std.ascii.eqlIgnoreCase(p, "super") or std.ascii.eqlIgnoreCase(p, "mod")) {
                    b.mods.super = true;
                } else {
                    var zb: [64]u8 = undefined;
                    const z = std.fmt.bufPrintSentinel(&zb, "{s}", .{p}, 0) catch continue;
                    const s = c.xkb_keysym_from_name(z.ptr, c.XKB_KEYSYM_CASE_INSENSITIVE);
                    if (s != 0) b.sym = c.xkb_keysym_to_lower(s);
                }
            }
            if (b.sym == 0) {
                bad += 1;
                continue;
            }
            const n = @min(chord.len, b.label.len);
            @memcpy(b.label[0..n], chord[0..n]);
            for (b.label[0..n]) |*ch| if (ch.* == '+') {
                ch.* = ' ';
            };
            b.label_len = @intCast(n);
            a.binds.append(a.gpa, b) catch {};
        }
        if (bad > 0) {
            var mb: [120]u8 = undefined;
            a.say(std.fmt.bufPrint(&mb, "keys.conf: {d} line{s} not understood, the rest work", .{ bad, if (bad == 1) "" else "s" }) catch "keys.conf has lines lekha doesn't understand");
        }
    }

    pub fn bindFor(a: *const App, cmd: Cmd) ?[]const u8 {
        for (a.binds.items) |*b| if (b.cmd == cmd) return b.label[0..b.label_len];
        return null;
    }

    pub fn matchBind(a: *App, sym: u32, m: Mods) ?Cmd {
        if (a.binds.items.len == 0) return null;
        const ls = c.xkb_keysym_to_lower(sym);
        for (a.binds.items) |b| {
            if (b.sym == ls and b.mods.ctrl == m.ctrl and b.mods.shift == m.shift and b.mods.alt == m.alt and b.mods.super == m.super) return b.cmd;
        }
        return null;
    }

    pub fn editKeys(a: *App) void {
        var pb: [1024]u8 = undefined;
        const path = keysPath(&pb);
        if (!sys.exists(path)) {
            var out: std.ArrayList(u8) = .empty;
            defer out.deinit(a.gpa);
            out.appendSlice(a.gpa, "# lekha keyboard shortcuts. One per line: command = keys, for example\n#   bold = Ctrl+Shift+B\n# Keys are xkb names (Return, space, F5, a, comma ...) with Ctrl, Shift, Alt or Super.\n# Saved changes work at once. Every command, with its usual keys:\n#\n") catch return;
            for (commands) |cm| out.print(a.gpa, "# {s} = {s}    ({s})\n", .{ @tagName(cm.cmd), cm.keys, cm.name }) catch return;
            if (std.fs.path.dirname(path)) |d| sys.makePath(d) catch {};
            sys.writeAtomic(path, out.items) catch return a.say("Cannot write keys.conf");
        }
        var cb: [1200]u8 = undefined;
        const cmdline = std.fmt.bufPrintSentinel(&cb, "xdg-open '{s}' >/dev/null 2>&1 &", .{path}, 0) catch return;
        _ = c.system(cmdline.ptr);
        var mb: [1200]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Opened {s}. Saved changes work straight away", .{path}) catch "Opened keys.conf");
    }

    pub fn pickPdf(a: *App) void {
        if (pick_state.load(.acquire) != 0) return;
        pick_state.store(1, .release);
        var t: c.pthread_t = undefined;
        if (c.pthread_create(&t, null, pickThread, null) != 0) {
            pick_state.store(0, .release);
            return a.say("Cannot open the file picker");
        }
        _ = c.pthread_detach(t);
    }

    pub fn prefetchPages(a: *App) void {
        const i = a.note orelse return;
        const vh = a.viewH();
        const top = a.scroll - vh;
        const bot = a.scroll + 4 * vh;
        const p = &a.page;
        if (p.tops.items.len != a.d.blocks.items.len + 1) return;
        for (a.d.blocks.items, 0..) |*b, bi| {
            if (b.attrs.kind != .image or b.attrs.page == 0) continue;
            const y = a.viewY(p.tops.items[bi]);
            // side by side, the next page may be higher up again
            if (y > bot) break;
            if (y + p.tops.items[bi + 1] - p.tops.items[bi] < top) continue;
            if (y + 0 >= a.scroll and y <= a.scroll + vh) continue;
            const sz = p.imageSize(b);
            _ = a.imgs.getPage(a.st.notes.items[i].dir, b.attrs.media, b.attrs.page, @intFromFloat(@ceil(sz[0])), @intFromFloat(@ceil(sz[1])));
        }
    }

    /// A file opened from outside (file manager, terminal, zathura). A PDF that is already in a
    /// note opens that note, with the writing on it, instead of a second empty copy.
    pub fn openFile(a: *App, path: []const u8) void {
        if (std.ascii.endsWithIgnoreCase(path, ".pdf")) if (a.noteWithPdf(path)) |i| {
            if (a.graph_on) a.closeGraph();
            a.exitReplay(false);
            a.open(i);
            a.startRead();
            return a.say("Back where you left it. ? shows the keys, i edits");
        };
        if (std.ascii.endsWithIgnoreCase(path, ".epub")) if (a.noteWithBook(path)) |i| {
            a.open(i);
            a.startRead();
            return a.say("Back where you left it. ? shows the keys, i edits");
        };
        const had = a.st.notes.items.len;
        const had_pdf = a.note != null and app_read.hasPdf(a);
        a.importFile(path);
        // an empty note is used again, so the number of notes can stay the same
        if (a.st.notes.items.len != had or !had_pdf) if (a.note != null and app_read.hasPdf(a)) {
            a.startRead();
            a.say("Reading: j k d u move · f links · select to highlight · ? all keys · i to edit");
        };
        // nothing came of it (no such file, no PDFium): still show a note
        if (a.note == null) if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
    }

    /// The note that holds a copy of the PDF at `path`, byte for byte.
    fn noteWithPdf(a: *App, path: []const u8) ?usize {
        const want = sys.stamp(path) orelse return null;
        var data: ?[]u8 = null;
        defer if (data) |x| a.gpa.free(x);
        for (a.st.notes.items, 0..) |m, i| {
            const entries = sys.listDir(a.gpa, m.dir) catch continue;
            defer sys.freeEntries(a.gpa, entries);
            for (entries) |e| {
                if (e.dir or !std.mem.endsWith(u8, e.name, ".pdf")) continue;
                var fb: [4096]u8 = undefined;
                const full = std.fmt.bufPrint(&fb, "{s}/{s}", .{ m.dir, e.name }) catch continue;
                if ((sys.stamp(full) orelse continue).size != want.size) continue;
                if (data == null) data = sys.readFile(a.gpa, path, 1 << 30) catch return null;
                const have = sys.readFile(a.gpa, full, 1 << 30) catch continue;
                defer a.gpa.free(have);
                if (std.mem.eql(u8, have, data.?)) return i;
            }
        }
        return null;
    }

    pub fn importFile(a: *App, path: []const u8) void {
        if (std.ascii.endsWithIgnoreCase(path, ".xopp") or std.ascii.endsWithIgnoreCase(path, ".xoj")) return a.importXopp(path);
        if (std.ascii.endsWithIgnoreCase(path, ".epub")) return a.importEpub(path);
        a.importPdf(path);
    }

    pub fn inkOf(rgb: [3]u8) theme.Ink {
        const r: f32 = @as(f32, @floatFromInt(rgb[0])) / 255;
        const g: f32 = @as(f32, @floatFromInt(rgb[1])) / 255;
        const b: f32 = @as(f32, @floatFromInt(rgb[2])) / 255;
        const mx = @max(r, @max(g, b));
        const mn = @min(r, @min(g, b));
        if (mx - mn < 0.18) return .ink;
        var h: f32 = 0;
        if (mx == r) h = @mod((g - b) / (mx - mn), 6) else if (mx == g) h = (b - r) / (mx - mn) + 2 else h = (r - g) / (mx - mn) + 4;
        h *= 60;
        if (h < 20 or h >= 330) return .red;
        if (h < 45) return .orange;
        if (h < 70) return .yellow;
        if (h < 170) return .green;
        if (h < 260) return .blue;
        return .purple;
    }

    pub fn importXopp(a: *App, path: []const u8) void {
        const data = sys.readFile(a.gpa, path, 256 << 20) catch return a.say("Cannot read this file");
        defer a.gpa.free(data);
        var xf = xopp.parse(a.gpa, data) catch return a.say("This doesn't look like a Xournal++ file");
        defer xf.deinit();
        if (a.graph_on) a.closeGraph();
        a.exitReplay(false);
        a.newNote();
        _ = a.note orelse return;
        const base = std.fs.path.basename(path);
        const dot = std.mem.lastIndexOfScalar(u8, base, '.') orelse base.len;
        a.d.begin(a.sel, .other);
        a.d.replace(0, 0, a.blk(0).len(), base[0..dot], 0) catch {};
        var at: u32 = 1;
        for (xf.texts.items) |t| {
            var lines = std.mem.splitScalar(u8, t, '\n');
            while (lines.next()) |ln| {
                _ = a.d.insertBlock(at, .{}, std.mem.trimEnd(u8, ln, "\r")) catch break;
                at += 1;
            }
        }
        const anchor = a.d.insertBlock(at, .{}, "") catch return;
        a.d.commit(a.sel);
        const k = a.u(640) / @max(xf.page_w, 1);
        a.d.begin(a.sel, .other);
        var pts: std.ArrayList(doc.Point) = .empty;
        defer pts.deinit(a.gpa);
        for (xf.layers.items) |ln| _ = a.d.addLayer(ln) catch {};
        if (xf.layers.items.len > 0) a.d.active_layer = 0;
        for (xf.strokes.items) |s| {
            pts.clearRetainingCapacity();
            const ox = s.pts[0][0] * k;
            const oy = s.pts[0][1] * k;
            for (s.pts) |p| pts.append(a.gpa, .{ .x = p[0] * k - ox, .y = p[1] * k - oy, .p = p[2] }) catch break;
            a.d.addStroke(.{
                .id = sys.newId(),
                .block = anchor,
                .x = ox,
                .y = oy,
                .tool = if (s.highlighter) .marker else .pen,
                .color = inkOf(s.rgb),
                .width = std.math.clamp(s.width * k / (if (s.highlighter) @as(f32, 3.2) else 1), 0.6, 40),
                .points = pts.items,
                .t0 = s.ts,
                .layer = s.layer,
            }) catch {};
        }
        a.sel = doc.Sel.caret(.{ .block = 0, .off = a.blk(0).len() });
        a.d.commit(a.sel);
        a.changed();
        a.saveNow();
        var mb: [200]u8 = undefined;
        const extra: []const u8 = if (xf.pdf_background) ". Its PDF background stays behind; import that PDF on its own" else if (xf.skipped_images > 0) ". Pictures inside it were left out" else "";
        a.say(std.fmt.bufPrint(&mb, "{d} strokes from {d} page{s}{s}", .{ xf.strokes.items.len, xf.pages, if (xf.pages == 1) "" else "s", extra }) catch "Imported");
    }

    pub fn importPdf(a: *App, path: []const u8) void {
        const inf = pdf_mod.info(path) catch |e| {
            return a.say(if (e == error.NoPdfium) "PDF support needs PDFium: run tools/get-pdfium.sh in the lekha repo" else "Cannot open this PDF");
        };
        defer std.heap.c_allocator.free(inf.aspects);
        const data = sys.readFile(a.gpa, path, 1 << 30) catch return a.say("Cannot read this PDF");
        defer a.gpa.free(data);
        if (a.graph_on) a.closeGraph();
        a.exitReplay(false);
        a.newNote();
        const i = a.note orelse return;
        const id = sys.newId();
        var pb: [4096]u8 = undefined;
        const dest = images_mod.pdfName(&pb, a.st.notes.items[i].dir, id) catch return;
        sys.writeAtomic(dest, data) catch return a.say("Cannot copy the PDF into the note");
        const base = std.fs.path.basename(path);
        const stem = if (std.ascii.endsWithIgnoreCase(base, ".pdf")) base[0 .. base.len - 4] else base;
        a.d.begin(a.sel, .other);
        a.d.replace(0, 0, a.blk(0).len(), stem, 0) catch {};
        var at: u32 = 1;
        for (inf.aspects, 0..) |asp, k| {
            _ = a.d.insertBlock(at, .{ .kind = .image, .media = id, .page = @intCast(k + 1), .aspect = asp }, "") catch break;
            at += 1;
        }
        _ = a.d.insertBlock(at, .{}, "") catch {};
        a.sel = doc.Sel.caret(.{ .block = 0, .off = a.blk(0).len() });
        a.d.commit(a.sel);
        a.changed();
        a.saveNow();
        a.scroll = 0;
        a.scroll_target = 0;
        a.scroll_x = 0;
        a.scroll_x_target = 0;
        a.clearPdfSel();
        var txt: std.ArrayList(u8) = .empty;
        defer txt.deinit(a.gpa);
        if (pdf_mod.allText(a.gpa, path, &txt)) {
            if (a.note) |ni| {
                var tb: [4096]u8 = undefined;
                if (std.fmt.bufPrint(&tb, "{s}/pdf.txt", .{a.st.notes.items[ni].dir})) |tp| {
                    sys.writeAtomic(tp, txt.items) catch |e| a.ioFail("save the PDF's text for search", e);
                    a.st.refill(ni, &a.d);
                } else |_| {}
            }
        } else |_| {}
        var mb: [160]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "{d} pages. Pick the pen and write on them", .{inf.pages}) catch "PDF imported");
    }

    pub fn say(a: *App, msg: []const u8) void {
        const n = @min(msg.len, a.toast_buf.len);
        @memcpy(a.toast_buf[0..n], msg[0..n]);
        a.toast_len = n;
        a.toast_until = sys.nowMs() + 3500;
        a.needs_frame = true;
    }

    pub fn toastText(a: *const App) []const u8 {
        return if (a.toast_until > 0) a.toast_buf[0..a.toast_len] else "";
    }

    pub fn drawToast(a: *App) void {
        if (a.toast_until == 0) return;
        const f = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(11);
        const msg = a.toast_buf[0..a.toast_len];
        const w = @min(a.textW(msg, f, sz) + a.u(28), a.width - a.u(24));
        const h = a.u(32);
        const cv = a.canvasRect();
        const rc: Rect = .{ .x = @round(cv.x + (cv.w - w) / 2), .y = @round(a.height - a.u(104)), .w = @round(w), .h = h };
        a.r.shadow(rc, a.th.crust.alpha(0.35), a.u(10), a.u(14));
        a.r.border(rc, a.th.mantle, a.th.surface1.alpha(0.9), 1, a.u(10));
        _ = a.text(msg, rc.x + a.u(14), rc.y + h / 2 + sz * 0.36, f, sz, a.th.fg, w - a.u(28));
    }

    pub const fmt_items = [_]struct { label: []const u8, mask: doc.St }{
        .{ .label = "B", .mask = font.Style.bits(.{ .bold = true }) },
        .{ .label = "I", .mask = font.Style.bits(.{ .italic = true }) },
        .{ .label = "U", .mask = font.Style.bits(.{ .underline = true }) },
        .{ .label = "S", .mask = font.Style.bits(.{ .strike = true }) },
        .{ .label = "</>", .mask = font.Style.bits(.{ .code = true }) },
        .{ .label = "Mark", .mask = font.Style.bits(.{ .highlight = true }) },
        .{ .label = "[[ ]]", .mask = font.Style.bits(.{ .link = true }) },
        .{ .label = "A", .mask = 0 },
    };
    pub const swatch_n = page_mod.text_colors.len + 2;

    pub fn fmtCount(a: *App) usize {
        return if (a.fmt_pal) swatch_n else fmt_items.len;
    }

    pub fn fmtShown(a: *App) bool {
        if (a.tool != .text or a.sel.empty() or a.drag != .none or a.graph_on or a.ctx != null) return false;
        if (a.panel != .none or a.menu != null or a.quick != null or a.rewind != null or a.find != null) return false;
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        if (s0.block >= a.d.blocks.items.len or s1.block >= a.d.blocks.items.len) return false;
        const k0 = a.blk(s0.block).attrs.kind;
        return k0 != .chart and k0 != .image and k0 != .table;
    }

    pub fn fmtItemW(a: *App, i: usize) f32 {
        if (a.fmt_pal) return a.u(30);
        const f = a.fonts.fileForWeight(.sans, .semibold);
        return @max(a.u(28), a.textW(fmt_items[i].label, f, a.u(11)) + a.u(16));
    }

    pub fn fmtBarRect(a: *App) ?Rect {
        if (!a.fmtShown()) return null;
        var w: f32 = a.u(8);
        for (0..a.fmtCount()) |i| w += a.fmtItemW(i);
        const h = a.u(34);
        const cb = a.pg().caretBox(&a.d, a.sel.start());
        const o = a.originAt(cb.y);
        const ce = a.pg().caretBox(&a.d, a.sel.end());
        const cv = a.canvasRect();
        const cx = if (@abs(cb.y - ce.y) < 1) o[0] + (cb.x + ce.x) / 2 else o[0] + cb.x + a.u(60);
        var y = o[1] + cb.y - h - a.u(8);
        if (y < cv.y + a.headerH() + a.u(4)) y = o[1] + ce.y + ce.h + a.u(8);
        const x = std.math.clamp(cx - w / 2, cv.x + a.u(8), cv.x + cv.w - w - a.u(8));
        return .{ .x = @round(x), .y = @round(y), .w = @round(w), .h = h };
    }

    pub fn selHas(a: *App, mask: doc.St) bool {
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            for (b.styles.items[from..to]) |st| if (st & mask == 0) return false;
        }
        return true;
    }

    pub fn drawFmtBar(a: *App) void {
        const rc = a.fmtBarRect() orelse return;
        const r = a.r;
        const th = &a.th;
        r.shadow(.{ .x = rc.x, .y = rc.y + a.u(2), .w = rc.w, .h = rc.h }, th.crust.alpha(if (th.paper) 0.18 else 0.5), a.u(10), a.u(10));
        r.border(rc, th.surface.alpha(0.98), th.surface1.alpha(0.9), 1, a.u(10));
        const f = a.fonts.fileForWeight(.sans, .semibold);
        const sz = a.u(11);
        var x = rc.x + a.u(4);
        if (a.fmt_pal) {
            const cur = a.selColor();
            for (0..swatch_n) |i| {
                const w = a.fmtItemW(i);
                const br: Rect = .{ .x = x, .y = rc.y + a.u(4), .w = w, .h = rc.h - a.u(8) };
                if (a.hover(br)) r.rectR(br, th.surface1.alpha(0.9), a.u(7));
                const d = a.u(14);
                const cx = br.x + w / 2;
                const cy = br.y + br.h / 2;
                const idx: u3 = if (i == swatch_n - 1) 7 else @intCast(i);
                if (cur != null and cur.? == idx) r.border(.{ .x = cx - d / 2 - a.u(3), .y = cy - d / 2 - a.u(3), .w = d + a.u(6), .h = d + a.u(6) }, th.bg.alpha(0), th.fg.alpha(0.7), 1.5, (d + a.u(6)) / 2);
                if (idx == 0) {
                    r.border(.{ .x = cx - d / 2, .y = cy - d / 2, .w = d, .h = d }, th.bg.alpha(0), th.subtext, 1.5, d / 2);
                    _ = a.text("A", cx - a.textW("A", f, a.u(9)) / 2, cy + a.u(9) * 0.36, f, a.u(9), th.fg, null);
                } else r.rectR(.{ .x = cx - d / 2, .y = cy - d / 2, .w = d, .h = d }, page_mod.textColor(th, idx, th.fg), d / 2);
                x += w;
            }
            return;
        }
        for (fmt_items, 0..) |it, i| {
            if (it.mask == 0) {
                const w = a.fmtItemW(i);
                const br: Rect = .{ .x = x, .y = rc.y + a.u(4), .w = w, .h = rc.h - a.u(8) };
                if (a.hover(br)) r.rectR(br, th.surface1.alpha(0.9), a.u(7));
                const tw = a.textW(it.label, f, sz);
                const cur = a.selColor() orelse 0;
                const col = if (cur != 0) page_mod.textColor(th, cur, th.fg) else th.subtext;
                _ = a.text(it.label, br.x + (w - tw) / 2, br.y + br.h / 2 + sz * 0.36, f, sz, col, null);
                r.rect(br.x + (w - tw) / 2 - a.u(2), br.y + br.h / 2 + sz * 0.55, tw + a.u(4), a.u(2), if (cur != 0) col else th.subtext.alpha(0.6), a.u(1));
                x += w;
                continue;
            }
            const w = a.fmtItemW(i);
            const br: Rect = .{ .x = x, .y = rc.y + a.u(4), .w = w, .h = rc.h - a.u(8) };
            const on = a.selHas(it.mask);
            if (on) r.rectR(br, th.surface2.alpha(0.9), a.u(7)) else if (a.hover(br)) r.rectR(br, th.surface1.alpha(0.9), a.u(7));
            const tw = a.textW(it.label, f, sz);
            const col = if (on) th.fg else th.subtext;
            _ = a.text(it.label, br.x + (w - tw) / 2, br.y + br.h / 2 + sz * 0.36, f, sz, col, null);
            if (i == 2) r.rect(br.x + (w - tw) / 2, br.y + br.h / 2 + sz * 0.55, tw, @max(1, a.u(1)), col, 0);
            if (i == 3) r.rect(br.x + (w - tw) / 2 - a.u(1), br.y + br.h / 2 - sz * 0.05, tw + a.u(2), @max(1, a.u(1)), col, 0);
            if (i == 5) r.rect(br.x + (w - tw) / 2 - a.u(2), br.y + br.h / 2 + sz * 0.5, tw + a.u(4), a.u(3), th.marker(.yellow), a.u(1));
            x += w;
        }
    }

    pub fn fmtItemPub(a: *App, i: usize) ?[2]f32 {
        const rc = a.fmtBarRect() orelse return null;
        var bx = rc.x + a.u(4);
        for (0..a.fmtCount()) |k| {
            const w = a.fmtItemW(k);
            if (k == i) return .{ bx + w / 2, rc.y + rc.h / 2 };
            bx += w;
        }
        return null;
    }

    pub fn fmtPress(a: *App, x: f32, y: f32) bool {
        const rc = a.fmtBarRect() orelse return false;
        if (!rc.contains(x, y)) return false;
        var bx = rc.x + a.u(4);
        if (a.fmt_pal) {
            for (0..swatch_n) |i| {
                const w = a.fmtItemW(i);
                if (x >= bx and x < bx + w) {
                    a.setTextColor(if (i == swatch_n - 1) 7 else @intCast(i));
                    a.fmt_pal = false;
                    a.needs_frame = true;
                    return true;
                }
                bx += w;
            }
            return true;
        }
        for (fmt_items, 0..) |it, i| {
            const w = a.fmtItemW(i);
            if (x >= bx and x < bx + w) {
                if (it.mask == 0) {
                    a.fmt_pal = true;
                    a.needs_frame = true;
                    return true;
                }
                a.toggleStyle(it.mask);
                a.changed();
                a.needs_frame = true;
                return true;
            }
            bx += w;
        }
        return true;
    }

    pub fn exportDir(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_DIR")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/.exports", .{d}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/Pictures/Lekha", .{home}) catch "";
    }

    pub fn pdfDir(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_DIR")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/.exports", .{d}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/Documents/Lekha exports", .{home}) catch "";
    }

    pub fn exportPdf(a: *App) void {
        a.exportPdfTo(null, .{});
    }

    pub fn printNote(a: *App) void {
        var pb: [1024]u8 = undefined;
        const dir = sys.getenv("XDG_RUNTIME_DIR") orelse "/tmp";
        const p = std.fmt.bufPrintSentinel(&pb, "{s}/lekha-print.pdf", .{dir}, 0) catch return;
        if (sys.exists(p)) sys.removeFile(p) catch {};
        a.exportPdfTo(p, .{});
        if (!sys.exists(p)) return;
        if (sys.getenv("LEKHA_DIR") != null) return a.say("Sent to the printer");
        var db: [1100]u8 = undefined;
        var cb: [2400]u8 = undefined;
        const q = shellQuote(p, &db);
        const cmdline = std.fmt.bufPrintSentinel(&cb, "(command -v lp >/dev/null && lp {s} || xdg-open {s}) >/dev/null 2>&1 &", .{ q, q }, 0) catch return;
        _ = c.system(cmdline.ptr);
        a.say("Sent to the printer (or opened for printing)");
    }

    /// Where the PDF pages of the note between `top` and `next` go on page `out_page`.
    fn placePdfPages(a: *App, list: *std.ArrayList(pdf_mod.ComposePlacement), out_page: u32, top: f32, next: f32, mx: f64, my: f64, k: f64, h_pt: f64) void {
        for (a.d.blocks.items, 0..) |b, bi| {
            if (b.attrs.kind != .image or b.attrs.page == 0) continue;
            const rc = a.page.imageRect(&a.d, @intCast(bi));
            if (rc.y + rc.h <= top or rc.y >= next) continue;
            var spb: [4096]u8 = undefined;
            const sp = a.pdfPathForBlock(&spb, @intCast(bi)) orelse continue;
            const spz = a.gpa.dupeSentinel(u8, sp, 0) catch continue;
            list.append(a.gpa, .{
                .out_page = out_page,
                .src_path = spz,
                .src_page = b.attrs.page - 1,
                .x_pt = mx + k * rc.x,
                .y_bottom_pt = h_pt - (my + k * (rc.y - top) + k * rc.h),
                .w_pt = k * rc.w,
                .h_pt = k * rc.h,
            }) catch a.gpa.free(spz);
        }
    }

    pub fn exportPdfTo(a: *App, dest: ?[:0]const u8, opt: app_export.Paper) void {
        if (!vecout.available()) return a.say("PDF export needs cairo (libcairo2)");
        var db: [1024]u8 = undefined;
        const dir = pdfDir(&db);
        sys.makePath(dir) catch return a.say("Cannot make the export folder");
        var stem_b: [96]u8 = undefined;
        var sn: usize = 0;
        const name = if (a.d.title().len > 0) a.d.title() else "note";
        for (name) |ch_| {
            if (sn >= 60) break;
            if (std.ascii.isAlphanumeric(ch_) or ch_ == '-' or ch_ == '_' or ch_ >= 0x80) {
                stem_b[sn] = ch_;
                sn += 1;
            } else if ((ch_ == ' ' or ch_ == '.') and sn > 0 and stem_b[sn - 1] != ' ') {
                stem_b[sn] = ' ';
                sn += 1;
            }
        }
        while (sn > 0 and (stem_b[sn - 1] == ' ' or !std.unicode.utf8ValidateSlice(stem_b[0..sn]))) sn -= 1;
        const stem = if (sn > 0) stem_b[0..sn] else "note";
        var pb: [1300]u8 = undefined;
        var path: [:0]const u8 = dest orelse (std.fmt.bufPrintSentinel(&pb, "{s}/{s}.pdf", .{ dir, stem }, 0) catch return);
        var n: u32 = 2;
        if (dest == null) while (sys.exists(path) and n < 1000) : (n += 1) {
            path = std.fmt.bufPrintSentinel(&pb, "{s}/{s} {d}.pdf", .{ dir, stem, n }, 0) catch return;
        };
        var tb: [256]u8 = undefined;
        const title_z = std.fmt.bufPrintSentinel(&tb, "{s}", .{name[0..@min(name.len, 200)]}, 0) catch "note";

        const w_pt = opt.w;
        const h_pt = opt.h;
        const margin = opt.margin;
        const saved_zoom = a.zoom;
        const saved_paged = a.page.paged;
        a.zoom = 1;
        a.syncInk();
        const cw = a.u(640);
        a.page.caret_id = 0;
        a.page.paged = a.cfg.canvas == .pages;
        a.page.sync(&a.eng, &a.d, cw, a.scale);
        defer {
            a.zoom = saved_zoom;
            a.page.paged = saved_paged;
            a.page.pdf_overlay = false;
            a.syncInk();
            a.page.reset();
            a.needs_frame = true;
        }
        const tops = a.page.tops.items;
        var min_x: f32 = 0;
        var max_x: f32 = cw;
        var bottom: f32 = tops[tops.len - 1];
        for (a.d.strokes.items) |*s| {
            const o = a.page.strokeOrigin(&a.d, s);
            min_x = @min(min_x, o[0] + s.bounds.x);
            max_x = @max(max_x, o[0] + s.bounds.x + s.bounds.w);
            bottom = @max(bottom, o[1] + s.bounds.y + s.bounds.h);
        }
        const eff_w: f64 = @max(cw, max_x - min_x);
        const k: f64 = (w_pt - 2 * margin) / eff_w;
        const ch: f32 = @floatCast((h_pt - 2 * margin) / k);
        var has_pdf = false;
        for (a.d.blocks.items) |b| if (b.attrs.kind == .image and b.attrs.page > 0) {
            has_pdf = true;
            break;
        };
        const use_compose = has_pdf and pdf_mod.canCompose();
        var ov_pb: [1320]u8 = undefined;
        const ov_path: [:0]const u8 = if (use_compose) (std.fmt.bufPrintSentinel(&ov_pb, "{s}.ov.pdf", .{path}, 0) catch path) else path;
        const do_compose = use_compose and ov_path.ptr != path.ptr;
        a.page.pdf_overlay = do_compose;
        const out = vecout.Doc.open(a.gpa, ov_path, w_pt, h_pt, title_z, a.fonts.ftLib()) catch return a.say("Cannot write the PDF");
        const light = theme.Theme.light;
        a.r.vec = out;
        var compose_pages: std.ArrayList(pdf_mod.ComposePage) = .empty;
        defer compose_pages.deinit(a.gpa);
        var placements: std.ArrayList(pdf_mod.ComposePlacement) = .empty;
        defer {
            for (placements.items) |pl| a.gpa.free(pl.src_path);
            placements.deinit(a.gpa);
        }
        var pages: u32 = 0;
        if (a.page.paged and a.page.sheets.items.len > 0) {
            // a sheet has its own margins, so it fills the paper; a longer one is made to fit
            const sheet_w: f64 = cw + a.u(72);
            for (a.page.sheets.items, 1..) |sh, no| {
                if (!app_export.inRange(opt.range, no)) continue;
                const top = sh.y;
                const next = sh.y + sh.h;
                const ks = @min(w_pt / sheet_w, h_pt / @as(f64, sh.h));
                const mx = (w_pt - @as(f64, cw) * ks) / 2;
                const my = (h_pt - @as(f64, sh.h) * ks) / 2;
                out.beginPageAt(mx, my, ks, 0, top, cw, next - top, light.bg.alpha(0), w_pt, h_pt);
                const view: page_mod.Page.View = .{ .ox = 0, .oy = 0, .y0 = top, .y1 = next, .clip = .{ .x = -1e6, .y = -1e6, .w = 2e6, .h = 2e6 } };
                a.page.draw(a.r, a.fonts, &a.d, &light, view, doc.Sel.caret(.{ .block = 0, .off = 0 }), false);
                out.endPage();
                if (do_compose) {
                    compose_pages.append(a.gpa, .{ .w_pt = w_pt, .h_pt = h_pt }) catch {};
                    a.placePdfPages(&placements, pages, top, next, mx, my, ks, h_pt);
                }
                pages += 1;
            }
        } else {
            var top: f32 = 0;
            var no: usize = 0;
            while (top < bottom - 1 and no < 2000) {
                no += 1;
                var next = top + ch;
                {
                    const more = next < bottom;
                    var best: f32 = 0;
                    for (tops, 0..) |t, bi| {
                        if (bi < a.d.blocks.items.len and a.d.blocks.items[bi].attrs.kind == .page_break and t > top + 4 and t <= next) {
                            best = t;
                            break;
                        }
                        if (bi < a.d.blocks.items.len and a.d.blocks.items[bi].attrs.kind == .image and a.d.blocks.items[bi].attrs.page > 0 and t > top + 4 and t <= next and tops[bi + 1] > next) {
                            best = t;
                            break;
                        }
                        if (more and t > top + ch * 0.55 and t <= next) best = t;
                    }
                    if (best > 0) next = best;
                }
                if (!app_export.inRange(opt.range, no)) {
                    top = next;
                    continue;
                }
                out.beginPageAt(margin, margin, k, min_x, top, eff_w, next - top, light.bg.alpha(0), w_pt, h_pt);
                const view: page_mod.Page.View = .{ .ox = 0, .oy = 0, .y0 = top, .y1 = next, .clip = .{ .x = -1e6, .y = -1e6, .w = 2e6, .h = 2e6 } };
                a.page.draw(a.r, a.fonts, &a.d, &light, view, doc.Sel.caret(.{ .block = 0, .off = 0 }), false);
                out.endPage();
                if (do_compose) {
                    compose_pages.append(a.gpa, .{ .w_pt = w_pt, .h_pt = h_pt }) catch {};
                    a.placePdfPages(&placements, pages, top, next, margin - k * min_x, margin, k, h_pt);
                }
                pages += 1;
                top = next;
            }
        }
        a.r.vec = null;
        if (!out.close()) {
            if (do_compose) sys.removeFile(ov_path) catch {};
            return a.say("The PDF could not be finished");
        }
        if (do_compose) {
            const ok = pdf_mod.composePdf(a.gpa, ov_path, compose_pages.items, placements.items, path);
            sys.removeFile(ov_path) catch {};
            if (!ok) {
                a.page.pdf_overlay = false;
                const fallback = vecout.Doc.open(a.gpa, path, w_pt, h_pt, title_z, a.fonts.ftLib()) catch return a.say("Cannot write the PDF");
                a.r.vec = fallback;
                var top2: f32 = 0;
                var p2: u32 = 0;
                while (top2 < bottom - 1 and p2 < 2000) : (p2 += 1) {
                    var next2 = top2 + ch;
                    if (next2 < bottom) {
                        var best2: f32 = 0;
                        for (tops) |t| if (t > top2 + ch * 0.55 and t <= next2) {
                            best2 = t;
                        };
                        if (best2 > 0) next2 = best2;
                    }
                    fallback.beginPageAt(margin, margin, k, min_x, top2, eff_w, next2 - top2, light.bg.alpha(0), w_pt, h_pt);
                    const v2: page_mod.Page.View = .{ .ox = 0, .oy = 0, .y0 = top2, .y1 = next2, .clip = .{ .x = -1e6, .y = -1e6, .w = 2e6, .h = 2e6 } };
                    a.page.draw(a.r, a.fonts, &a.d, &light, v2, doc.Sel.caret(.{ .block = 0, .off = 0 }), false);
                    fallback.endPage();
                    top2 = next2;
                }
                a.r.vec = null;
                if (!fallback.close()) return a.say("The PDF could not be finished");
            }
        }
        if (dest != null) return;
        var mb: [1400]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Saved {s}.pdf ({d} page{s}) in {s}", .{ std.fs.path.stem(path), pages, if (pages == 1) "" else "s", dir }) catch "PDF saved");
        if (sys.getenv("LEKHA_DIR") == null) {
            var cb: [1500]u8 = undefined;
            const cmdline = std.fmt.bufPrintSentinel(&cb, "xdg-open {s} >/dev/null 2>&1 &", .{shellQuote(path, &db)}, 0) catch return;
            _ = c.system(cmdline.ptr);
        }
    }

    pub fn shellQuote(s: []const u8, buf: []u8) []const u8 {
        var n: usize = 0;
        if (n < buf.len) buf[n] = '\'';
        n += 1;
        for (s) |ch| {
            if (ch == '\'') {
                for ("'\\''") |q| {
                    if (n < buf.len) buf[n] = q;
                    n += 1;
                }
            } else {
                if (n < buf.len) buf[n] = ch;
                n += 1;
            }
        }
        if (n < buf.len) buf[n] = '\'';
        n += 1;
        return buf[0..@min(n, buf.len)];
    }

    pub fn exportChart(a: *App) void {
        const bi = a.sel.head.block;
        if (bi >= a.d.blocks.items.len or a.d.blocks.items[bi].attrs.kind != .chart) return a.say("Put the caret in a chart or diagram first");
        const b = &a.d.blocks.items[bi];
        const ch = a.pg().chartOf(b) orelse return a.say("This chart has nothing to draw yet");
        const rc = a.pg().chartRect(&a.d, bi);
        const s = a.pageScale() * layout.pt_px;
        const pad = @round(16 * s);
        var db: [1024]u8 = undefined;
        const dir = exportDir(&db);
        sys.makePath(dir) catch return a.say("Cannot make the export folder");
        var stem_b: [96]u8 = undefined;
        var sn: usize = 0;
        const src_name = if (ch.title.len > 0) ch.title else if (a.d.title().len > 0) a.d.title() else "chart";
        for (src_name) |ch_| {
            if (sn >= 60) break;
            if (std.ascii.isAlphanumeric(ch_) or ch_ == '-' or ch_ == '_') {
                stem_b[sn] = ch_;
                sn += 1;
            } else if ((ch_ == ' ' or ch_ == '.') and sn > 0 and stem_b[sn - 1] != '-') {
                stem_b[sn] = '-';
                sn += 1;
            }
        }
        while (sn > 0 and stem_b[sn - 1] == '-') sn -= 1;
        const stem = if (sn > 0) stem_b[0..sn] else "chart";
        var base_b: [1200]u8 = undefined;
        var base: []const u8 = std.fmt.bufPrint(&base_b, "{s}/{s}", .{ dir, stem }) catch return;
        var probe: [1300]u8 = undefined;
        var n: u32 = 2;
        while (sys.exists(std.fmt.bufPrint(&probe, "{s}.png", .{base}) catch return) and n < 1000) : (n += 1) {
            base = std.fmt.bufPrint(&base_b, "{s}/{s}-{d}", .{ dir, stem, n }) catch return;
        }
        const w = rc.w + 2 * pad;
        const h = rc.h + 2 * pad;
        var svg: gl.Svg = .{ .gpa = a.gpa };
        defer svg.deinit();
        svg.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d:.0}\" height=\"{d:.0}\" viewBox=\"0 0 {d:.2} {d:.2}\">\n", .{ w, h, w, h });
        svg.rect(0, 0, w, h, a.th.bg, 0, null, 0);
        var painter: chart_mod.Painter = .{ .gpa = a.gpa, .r = a.r, .fonts = a.fonts, .th = &a.th, .s = s, .verts = &a.page.verts, .mouse = .{ -1e9, -1e9 } };
        defer painter.deinit();
        const big: Rect = .{ .x = 0, .y = 0, .w = 1e6, .h = 1e6 };
        a.r.svg = &svg;
        painter.draw(ch, .{ .x = pad, .y = pad, .w = rc.w, .h = rc.h }, false, big);
        a.r.svg = null;
        svg.print("</svg>\n", .{});
        var pb: [1300]u8 = undefined;
        sys.writeAtomic(std.fmt.bufPrint(&pb, "{s}.svg", .{base}) catch return, svg.out.items) catch return a.say("Cannot write the SVG file");
        const k: f32 = 2;
        const pw: i32 = @intFromFloat(@ceil(w * k));
        const ph: i32 = @intFromFloat(@ceil(h * k));
        var prev: c.GLint = 0;
        c.glGetIntegerv(c.GL_FRAMEBUFFER_BINDING, &prev);
        var off = gl.Offscreen.init(pw, ph);
        defer off.deinit();
        a.r.begin(@intCast(pw), @intCast(ph));
        painter.s = s * k;
        painter.draw(ch, .{ .x = pad * k, .y = pad * k, .w = rc.w * k, .h = rc.h * k }, false, big);
        a.fonts.upload(a.r);
        a.r.flush(a.th.bg);
        const px = off.read(a.gpa) catch {
            c.glBindFramebuffer(c.GL_FRAMEBUFFER, @intCast(prev));
            return a.say("Cannot read the picture back");
        };
        defer a.gpa.free(px);
        c.glBindFramebuffer(c.GL_FRAMEBUFFER, @intCast(prev));
        a.r.begin(@intFromFloat(a.width), @intFromFloat(a.height));
        a.needs_frame = true;
        var i: usize = 3;
        while (i < px.len) : (i += 4) px[i] = 255;
        var img: c.png_image = std.mem.zeroes(c.png_image);
        img.version = c.PNG_IMAGE_VERSION;
        img.width = @intCast(pw);
        img.height = @intCast(ph);
        img.format = c.PNG_FORMAT_RGBA;
        var zb: [1300]u8 = undefined;
        const z = std.fmt.bufPrintSentinel(&zb, "{s}.png", .{base}, 0) catch return;
        if (c.png_image_write_to_file(&img, z.ptr, 0, px.ptr, 0, null) == 0) return a.say("Cannot write the PNG file");
        var mb: [1400]u8 = undefined;
        const home = sys.getenv("HOME") orelse "";
        const shown = if (home.len > 0 and std.mem.startsWith(u8, base, home)) base[home.len..] else base;
        a.say(std.fmt.bufPrint(&mb, "Saved {s}{s}.png and .svg", .{ if (shown.ptr != base.ptr) "~" else "", shown }) catch "Saved");
    }

    pub fn diagramArea(a: *App, bi: u32) ?struct { ch: *chart_mod.Chart, plot: Rect, s: f32 } {
        const b = &a.d.blocks.items[bi];
        const ch = a.pg().chartOf(b) orelse return null;
        if (ch.dg == null) return null;
        const s = a.pageScale() * layout.pt_px;
        const rc = a.pg().chartRect(&a.d, bi);
        const head = ch.headH(s);
        return .{ .ch = ch, .plot = .{ .x = rc.x, .y = rc.y + head, .w = rc.w, .h = rc.h - head }, .s = s };
    }

    pub fn diagramNodePub(a: *App, bi: u32, id: []const u8) ?[2]f32 {
        if (bi >= a.d.blocks.items.len) return null;
        const da = a.diagramArea(bi) orelse return null;
        const dg = &da.ch.dg.?;
        const k = diagram.scaleOf(dg, da.plot, da.s);
        const ox = da.plot.x + (da.plot.w - dg.w * k) / 2;
        const oy = da.plot.y + 4 * da.s;
        const o = a.originAt(oy);
        for (dg.nodes) |nd| if (std.mem.eql(u8, nd.id, id)) return .{ o[0] + ox + nd.x * k, o[1] + oy + nd.y * k };
        return null;
    }

    pub fn diagramPress(a: *App, bi: u32, p: [2]f32, mods: Mods) bool {
        const da = a.diagramArea(bi) orelse return false;
        const dg = &da.ch.dg.?;
        const ni = diagram.nodeAt(dg, da.plot, da.s, p[0], p[1]) orelse return false;
        const nd = dg.nodes[ni];
        if (mods.ctrl or a.held.ctrl) {
            const name = a.gpa.dupe(u8, if (nd.label.len > 0) nd.label else nd.id) catch return true;
            defer a.gpa.free(name);
            a.openSide(name);
            return true;
        }
        if (!diagram.pinnable(dg.kind)) return false;
        a.dgd = .{ .block = bi, .node = @intCast(ni), .x0 = a.mx, .y0 = a.my, .nx = nd.x, .ny = nd.y, .dx = nd.pin_dx, .dy = nd.pin_dy, .k = diagram.scaleOf(dg, da.plot, da.s) };
        a.drag = .dg_node;
        return true;
    }

    pub fn diagramMove(a: *App, x: f32, y: f32) void {
        const g = &a.dgd;
        if (!g.moved and @abs(x - g.x0) + @abs(y - g.y0) < 5) return;
        g.moved = true;
        const da = a.diagramArea(g.block) orelse return;
        const dg = &da.ch.dg.?;
        if (g.node >= dg.nodes.len) return;
        dg.nodes[g.node].x = g.nx + (x - g.x0) / g.k;
        dg.nodes[g.node].y = g.ny + (y - g.y0) / g.k;
        dg.nodes[g.node].moved = true;
    }

    pub fn diagramRelease(a: *App) void {
        const g = a.dgd;
        if (!g.moved) {
            a.sel = doc.Sel.caret(.{ .block = g.block, .off = a.blk(g.block).len() });
            a.pending_style = null;
            a.goal_x = null;
            a.blink_epoch = sys.nowMs();
            return;
        }
        const da = a.diagramArea(g.block) orelse return;
        const dg = &da.ch.dg.?;
        if (g.node >= dg.nodes.len) return;
        const id = dg.nodes[g.node].id;
        const dx = @round(g.dx + (a.mx - g.x0) / g.k);
        const dy = @round(g.dy + (a.my - g.y0) / g.k);
        var lb: [256]u8 = undefined;
        const line = std.fmt.bufPrint(&lb, "pin {s} {d} {d}", .{ id, dx, dy }) catch return;
        const src = a.blk(g.block).text.items;
        var at: u32 = @intCast(src.len);
        var del: u32 = 0;
        var prefix: []const u8 = "\n";
        var off: usize = 0;
        while (off <= src.len) {
            const e = std.mem.indexOfScalarPos(u8, src, off, '\n') orelse src.len;
            if (diagram.parsePin(std.mem.trim(u8, src[off..e], " \t"))) |pn| if (std.mem.eql(u8, pn.id, id)) {
                at = @intCast(off);
                del = @intCast(e - off);
                prefix = "";
                break;
            };
            off = e + 1;
        }
        var buf: [260]u8 = undefined;
        const ins = std.fmt.bufPrint(&buf, "{s}{s}", .{ prefix, line }) catch return;
        a.d.begin(a.sel, .other);
        a.d.replace(g.block, at, del, ins, 0) catch {};
        a.d.commit(a.sel);
        a.changed();
    }

    pub fn pg(a: *App) *page_mod.Page {
        a.page.open_chart = a.openChart();
        a.page.caret_id = if (a.rewind == null and a.sel.head.block < a.d.blocks.items.len) a.d.blocks.items[a.sel.head.block].id else 0;
        a.page.paged = a.cfg.canvas == .pages;
        a.syncInk();
        a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
        return &a.page;
    }

    /// Two pages side by side on or off. It needs separate pages, so it turns those on, and
    /// the place being read stays in view.
    pub fn toggleTwoPage(a: *App) void {
        const at = a.pg().blockAt(a.pageY(a.scroll + a.viewH() * 0.35));
        const on = !(a.cfg.two_page and a.cfg.canvas == .pages);
        a.cfg.two_page = on;
        if (on) a.cfg.canvas = .pages;
        a.scroll_x = 0;
        a.scroll_x_target = 0;
        a.applySettings(true);
        if (at < a.d.blocks.items.len) {
            a.scroll_target = std.math.clamp(a.viewY(a.pg().tops.items[at]) - a.u(48), a.minScroll(), a.maxScroll());
            a.scroll = a.scroll_target;
        }
        a.say(if (!on) "One page across" else if (a.twoUp()) "Two pages side by side" else "Two pages side by side: needs a wider window");
    }

    pub fn thumbRect(a: *const App) ?Rect {
        const mn = a.minScroll();
        const mx = a.maxScroll();
        const span = mx - mn;
        if (span < 1) return null;
        const cv = a.canvasRect();
        const top = cv.y + a.headerH() + a.u(4);
        const track = cv.h - a.headerH() - a.u(8);
        const vh = a.viewH();
        const th = @max(a.u(36), track * vh / (vh + span));
        const y = top + (track - th) * std.math.clamp((a.scroll - mn) / span, 0, 1);
        return .{ .x = cv.x + cv.w - a.u(11), .y = y, .w = a.u(7), .h = th };
    }

    pub fn barVisible(a: *const App) bool {
        if (a.drag == .thumb) return true;
        if (sys.nowMs() < a.bar_until) return true;
        const cv = a.canvasRect();
        return a.mx > cv.x + cv.w - a.u(22) and a.mx < cv.x + cv.w and a.my > a.headerH();
    }

    pub fn drawScrollbar(a: *App) void {
        if (a.graph_on or a.tablet) return;
        const rc = a.thumbRect() orelse return;
        if (!a.barVisible()) return;
        const near = a.drag == .thumb or (a.mx > rc.x - a.u(8) and a.mx < rc.x + rc.w + a.u(4));
        a.r.rect(rc.x, rc.y, rc.w, rc.h, a.th.fg.alpha(if (near) 0.38 else 0.2), rc.w / 2);
    }

    pub fn thumbPress(a: *App, x: f32, y: f32) bool {
        if (a.graph_on or a.tablet or !a.barVisible()) return false;
        const rc = a.thumbRect() orelse return false;
        if (x < rc.x - a.u(8) or x > rc.x + rc.w + a.u(4)) return false;
        const cv = a.canvasRect();
        const track = cv.h - a.headerH() - a.u(8);
        if (y >= rc.y and y <= rc.y + rc.h) {
            a.thumb_grab = y - rc.y;
        } else {
            a.thumb_grab = rc.h / 2;
            a.thumbMove(y, track, rc.h);
        }
        a.drag = .thumb;
        return true;
    }

    pub fn thumbMove(a: *App, y: f32, track: f32, th: f32) void {
        const top = a.canvasRect().y + a.headerH() + a.u(4);
        const f = std.math.clamp((y - a.thumb_grab - top) / @max(track - th, 1), 0, 1);
        const mn = a.minScroll();
        a.scroll_target = mn + f * (a.maxScroll() - mn);
        a.scroll = a.scroll_target;
        a.needs_frame = true;
    }

    pub fn clearPdfSel(a: *App) void {
        if (a.pdf_sel) |*ps| ps.rects.deinit(a.gpa);
        a.pdf_sel = null;
    }

    pub fn pdfPathForBlock(a: *const App, buf: []u8, bi: u32) ?[]const u8 {
        const i = a.note orelse return null;
        if (bi >= a.d.blocks.items.len) return null;
        const b = a.d.blocks.items[bi];
        if (b.attrs.kind != .image or b.attrs.page == 0) return null;
        return images_mod.pdfName(buf, a.st.notes.items[i].dir, b.attrs.media) catch null;
    }

    pub fn refreshPdfSel(a: *App) void {
        const ps = &(a.pdf_sel orelse return);
        var pb: [4096]u8 = undefined;
        const path = a.pdfPathForBlock(&pb, ps.block) orelse return;
        const lo = @min(ps.anchor, ps.head);
        const hi = @max(ps.anchor, ps.head);
        pdf_mod.textRects(a.gpa, path, a.d.blocks.items[ps.block].attrs.page - 1, lo, hi, &ps.rects);
    }

    pub fn pdfSelectedText(a: *const App) ?[]u8 {
        const ps = a.pdf_sel orelse return null;
        var pb: [4096]u8 = undefined;
        const path = a.pdfPathForBlock(&pb, ps.block) orelse return null;
        const lo = @min(ps.anchor, ps.head);
        const hi = @max(ps.anchor, ps.head);
        if (hi <= lo) return null;
        return pdf_mod.textSlice(a.gpa, path, a.d.blocks.items[ps.block].attrs.page - 1, lo, hi) catch null;
    }

    pub fn highlightPdfSel(a: *App) void {
        const ps = a.pdf_sel orelse return a.say("Select PDF text first");
        if (ps.rects.items.len == 0) return;
        const rc = a.pg().imageRect(&a.d, ps.block);
        const top = a.pg().tops.items[ps.block];
        a.d.begin(a.sel, .other);
        for (ps.rects.items) |bx| {
            const y_mid = rc.y - top + (bx.y0 + bx.y1) * 0.5 * rc.h;
            const x0 = rc.x + bx.x0 * rc.w;
            const x1 = rc.x + bx.x1 * rc.w;
            // the brush reaches 3.2 times its nominal width to each side
            const h = @max((bx.y1 - bx.y0) * rc.h * 1.1, 6) / 6.4;
            var pts = [_]doc.Point{
                .{ .x = 0, .y = 0, .p = 0.7 },
                .{ .x = @max(x1 - x0, 2), .y = 0, .p = 0.7 },
            };
            a.d.addStroke(.{
                .id = sys.newId(),
                .block = a.d.blocks.items[ps.block].id,
                .x = x0,
                .y = y_mid,
                .tool = .marker,
                .color = a.marker_color,
                .width = h,
                .points = &pts,
            }) catch {};
        }
        a.d.commit(a.sel);
        a.clearPdfSel();
        a.changed();
    }

    pub fn drawPdfSel(a: *App, v: page_mod.Page.View) void {
        const ps = a.pdf_sel orelse return;
        if (ps.rects.items.len == 0 or ps.block >= a.d.blocks.items.len) return;
        const rc = a.pg().imageRect(&a.d, ps.block);
        const col = a.th.selection();
        a.r.clip(v.clip);
        defer a.r.clip(null);
        for (ps.rects.items) |bx| {
            a.r.rect(v.ox + rc.x + bx.x0 * rc.w, v.oy + rc.y + bx.y0 * rc.h, (bx.x1 - bx.x0) * rc.w, (bx.y1 - bx.y0) * rc.h, col, 2);
        }
    }

    pub fn viewH(a: *const App) f32 {
        return a.height - a.headerH() - a.u(18);
    }

    pub fn minScroll(a: *const App) f32 {
        if (a.cfg.canvas != .infinite) return 0;
        return @min(0, a.page.ink_top - a.u(40));
    }

    pub fn maxScroll(a: *const App) f32 {
        const base = @max(0, a.contentH() - a.viewH());
        if (a.cfg.canvas == .infinite) return @max(base, a.scroll_target);
        return base;
    }

    pub fn scrollRangeX(a: *const App) [2]f32 {
        const cv = a.canvasRect();
        const col = a.columnW();
        const pad = a.u(48);
        const min_c = @min(0, a.page.ink_left);
        const max_c = @max(col, a.page.ink_right);
        const half = if (a.spread()) a.spreadStep() / 2 else 0;
        const left_ov = @max(0, (col / 2 - min_c) + half + pad - cv.w / 2);
        const right_ov = @max(0, (max_c - col / 2) + half + pad - cv.w / 2);
        if (a.cfg.canvas == .infinite) {
            const extra = cv.w * 0.85;
            return .{
                @min(-left_ov - extra, a.scroll_x_target),
                @max(right_ov + extra, a.scroll_x_target),
            };
        }
        return .{ -left_ov, right_ov };
    }

    pub fn hthumbRect(a: *const App) ?Rect {
        const xr = a.scrollRangeX();
        const span = xr[1] - xr[0];
        if (span < 2) return null;
        const cv = a.canvasRect();
        const left = cv.x + a.u(8);
        const track = cv.w - a.u(24);
        const tw = @max(a.u(36), track * cv.w / (cv.w + span));
        const f = std.math.clamp((a.scroll_x - xr[0]) / span, 0, 1);
        return .{ .x = left + (track - tw) * f, .y = cv.y + cv.h - a.u(11), .w = tw, .h = a.u(7) };
    }

    pub fn hbarVisible(a: *const App) bool {
        if (a.drag == .hthumb) return true;
        if (sys.nowMs() < a.bar_until) return true;
        const cv = a.canvasRect();
        return a.my > cv.y + cv.h - a.u(22) and a.my < cv.y + cv.h and a.mx > cv.x;
    }

    pub fn drawHScrollbar(a: *App) void {
        if (a.graph_on or a.tablet) return;
        const rc = a.hthumbRect() orelse return;
        if (!a.hbarVisible()) return;
        const near = a.drag == .hthumb or (a.my > rc.y - a.u(8) and a.my < rc.y + rc.h + a.u(4));
        a.r.rect(rc.x, rc.y, rc.w, rc.h, a.th.fg.alpha(if (near) 0.38 else 0.2), rc.h / 2);
    }

    pub fn hthumbPress(a: *App, x: f32, y: f32) bool {
        if (a.graph_on or a.tablet or !a.hbarVisible()) return false;
        const rc = a.hthumbRect() orelse return false;
        if (y < rc.y - a.u(8) or y > rc.y + rc.h + a.u(4)) return false;
        const track = a.canvasRect().w - a.u(24);
        if (x >= rc.x and x <= rc.x + rc.w) {
            a.thumb_grab = x - rc.x;
        } else {
            a.thumb_grab = rc.w / 2;
            a.hthumbMove(x, track, rc.w);
        }
        a.drag = .hthumb;
        return true;
    }

    pub fn hthumbMove(a: *App, x: f32, track: f32, tw: f32) void {
        const xr = a.scrollRangeX();
        const left = a.canvasRect().x + a.u(8);
        const f = std.math.clamp((x - a.thumb_grab - left) / @max(track - tw, 1), 0, 1);
        a.scroll_x_target = xr[0] + f * (xr[1] - xr[0]);
        a.scroll_x = a.scroll_x_target;
        a.needs_frame = true;
    }

    pub fn title(a: *App) [:0]const u8 {
        const t = a.d.title();
        const s = std.fmt.bufPrintSentinel(&a.title_buf, "{s}", .{if (a.capture) "Quick note" else if (t.len == 0) "Notes" else t[0..@min(t.len, 120)]}, 0) catch "Notes";
        return s;
    }

    // ------------------------------------------------------------ in app_notes.zig
    pub const refilter = app_notes.refilter;
    pub const refilterPub = app_notes.refilterPub;
    pub const clearBacks = app_notes.clearBacks;
    pub const refreshLinks = app_notes.refreshLinks;
    pub const refreshTags = app_notes.refreshTags;
    pub const refreshVault = app_notes.refreshVault;
    pub const followLink = app_notes.followLink;
    pub const noteByDir = app_notes.noteByDir;
    pub const pushHistory = app_notes.pushHistory;
    pub const goHistory = app_notes.goHistory;
    pub const pushTab = app_notes.pushTab;
    pub const closeTab = app_notes.closeTab;
    pub const currentFolder = app_notes.currentFolder;
    pub const saveNow = app_notes.saveNow;
    pub const open = app_notes.open;
    pub const noteIsEmpty = app_notes.noteIsEmpty;
    pub const newNote = app_notes.newNote;
    pub const adoptNew = app_notes.adoptNew;

    // ------------------------------------------------------------ in app_daily.zig
    pub const templates_folder = app_daily.templates_folder;
    pub const daily_folder = app_daily.daily_folder;
    pub const timeStr = app_daily.timeStr;
    pub const expandTemplate = app_daily.expandTemplate;
    pub const fromTemplate = app_daily.fromTemplate;
    pub const folderIndex = app_daily.folderIndex;
    pub const noteTitled = app_daily.noteTitled;
    pub const openDaily = app_daily.openDaily;
    pub const stepDaily = app_daily.stepDaily;
    pub const isDate = app_daily.isDate;
    pub const chooseTemplate = app_daily.chooseTemplate;
    pub const deleteNote = app_daily.deleteNote;
    pub const changed = app_daily.changed;

    // ------------------------------------------------------------ time

    /// Called when the event loop wakes. Returns the next deadline (ms) or null.
    pub fn tick(a: *App, now: i64) ?i64 {
        if (a.save_at) |t| if (now >= t) a.saveNow();
        var next: ?i64 = a.save_at;
        if (a.rewind) |rw| if (rw.speed != 0) {
            a.rewindPlay();
            next = if (next) |n| @min(n, now + 16) else now + 16;
        };
        if (a.imgs.poll()) a.needs_frame = true;
        if (a.ink_dirty and !a.capture) {
            const due = a.blink_epoch + 2000;
            if (a.save_at == null and a.drag == .none and a.rewind == null and now >= due) {
                a.indexInk();
            } else next = if (next) |n| @min(n, @max(due, now + 50)) else @max(due, now + 50);
        }
        a.audioTick(now, &next);
        if (a.cfg.ink_chip and a.recent_ink.items.len > 0 and a.chip_n != a.recent_ink.items.len and a.drag == .none) {
            if (now - a.recent_end >= 1200) a.readRecent() else next = if (next) |n| @min(n, a.recent_end + 1200) else a.recent_end + 1200;
        }
        if (!a.trash_purged and now - a.started_ms > 8000 and a.drag == .none) {
            a.trash_purged = true;
            a.loadTrashed(30 * std.time.ms_per_day);
            a.clearTrashedList();
        }
        if (now >= a.keys_check) {
            a.keys_check = now + 1000;
            a.loadKeys();
        }
        if (a.cfg.spell and !a.speller_ready and !a.capture and now >= a.spell_due) {
            a.speller = .{ .gpa = a.gpa };
            a.speller_ready = true;
            if (a.speller.available()) a.needs_frame = true;
        }
        if (a.imgs.busy()) next = if (next) |n| @min(n, now + 8) else now + 8;
        switch (pick_state.load(.acquire)) {
            1 => next = if (next) |n| @min(n, now + 100) else now + 100,
            2 => {
                pick_state.store(0, .release);
                if (pick_len > 0) a.importFile(pick_buf[0..pick_len]);
            },
            else => {},
        }
        if (a.toast_until > 0) {
            if (now >= a.toast_until) {
                a.toast_until = 0;
                a.needs_frame = true;
            } else next = if (next) |n| @min(n, a.toast_until) else a.toast_until;
        }
        if (a.bar_until > now) next = if (next) |n| @min(n, a.bar_until) else a.bar_until else if (a.bar_until != 0) {
            a.bar_until = 0;
            a.needs_frame = true;
        }
        if (a.peek_wait) {
            const due = a.peek_since + tip_delay;
            if (now >= due) a.needs_frame = true else next = if (next) |n| @min(n, due) else due;
        }
        if (a.tip_wait) {
            const due = a.tip_since + tip_delay;
            if (now >= due) a.needs_frame = true else next = if (next) |n| @min(n, due) else due;
        }
        // dwell-to-snap: 450 ms of rest at the end of a pen stroke
        if (a.cfg.snap and a.drag == .ink and a.builder.active and a.ink_shape == null and !a.builder.tool.under()) {
            const due = a.ink_moved_at + 450;
            if (now >= due) a.dwellSnap() else next = if (next) |n| @min(n, due) else due;
        }
        // caret blink: solid while typing, then 530 ms on / off
        if (a.focused and a.tool == .text and !a.search_focus and a.sel.empty()) {
            const phase = @divTrunc(now - a.blink_epoch, 530);
            const wake = a.blink_epoch + (phase + 1) * 530;
            if (now - a.blink_epoch < 30_000) next = if (next) |n| @min(n, wake) else wake;
        }
        return next;
    }

    pub fn caretOn(a: *App) bool {
        if (!a.focused or a.tool != .text or a.search_focus or a.read.on) return false;
        const t = sys.nowMs() - a.blink_epoch;
        if (t < 530 or t > 30_000) return true;
        return @mod(@divTrunc(t, 530), 2) == 0;
    }

    // ------------------------------------------------------------ in app_draw.zig
    pub const text = app_draw.text;
    pub const dropLabelCache = app_draw.dropLabelCache;
    pub const cachedLine = app_draw.cachedLine;
    pub const textW = app_draw.textW;
    pub const frame = app_draw.frame;
    pub const drawPaper = app_draw.drawPaper;
    pub const drawCanvas = app_draw.drawCanvas;
    pub const backRowH = app_draw.backRowH;
    pub const backHeight = app_draw.backHeight;
    pub const spellReady = app_draw.spellReady;
    pub const wordAt = app_draw.wordAt;
    pub const checkable = app_draw.checkable;
    pub const drawSpelling = app_draw.drawSpelling;
    pub const drawBacklinks = app_draw.drawBacklinks;

    // ------------------------------------------------------------ in app_graph.zig
    pub const pinsPath = app_graph.pinsPath;
    pub const savePins = app_graph.savePins;
    pub const openGraph = app_graph.openGraph;
    pub const closeGraph = app_graph.closeGraph;
    pub const rebuildGraph = app_graph.rebuildGraph;
    pub const lightGraph = app_graph.lightGraph;
    pub const graphArea = app_graph.graphArea;
    pub const toScreen = app_graph.toScreen;
    pub const graphNodePub = app_graph.graphNodePub;
    pub const toWorld = app_graph.toWorld;
    pub const nodeAt = app_graph.nodeAt;
    pub const graphMove = app_graph.graphMove;
    pub const graphPress = app_graph.graphPress;
    pub const graphRelease = app_graph.graphRelease;
    pub const graphZoom = app_graph.graphZoom;
    pub const graphKey = app_graph.graphKey;
    pub const graphButtons = app_graph.graphButtons;
    pub const edgeQuad = app_graph.edgeQuad;
    pub const drawGraph = app_graph.drawGraph;
    pub const toggleRect = app_graph.toggleRect;
    pub const newRect = app_graph.newRect;
    pub const hover = app_graph.hover;
    pub const icon = app_graph.icon;
    pub const textIcon = app_graph.textIcon;
    pub const searchRect = app_graph.searchRect;
    pub const folderRowH = app_graph.folderRowH;
    pub const filterBarTop = app_graph.filterBarTop;
    pub const foldersTop = app_graph.foldersTop;
    pub const tagsShown = app_graph.tagsShown;
    pub const tagsTop = app_graph.tagsTop;
    pub const notesHeaderTop = app_graph.notesHeaderTop;
    pub const notesTop = app_graph.notesTop;
    pub const noteRowH = app_graph.noteRowH;
    pub const drawSidebar = app_graph.drawSidebar;
    pub const livePreview = app_graph.livePreview;

    // ------------------------------------------------------------ in app_quick.zig
    pub const openQuick = app_quick.openQuick;
    pub const closeQuick = app_quick.closeQuick;
    pub const refreshQuick = app_quick.refreshQuick;
    pub const quickRowH = app_quick.quickRowH;
    pub const quick_rows = app_quick.quick_rows;
    pub const quickRect = app_quick.quickRect;
    pub const quickRowAt = app_quick.quickRowAt;
    pub const quickKey = app_quick.quickKey;
    pub const runQuick = app_quick.runQuick;
    pub const Trashed = app_quick.Trashed;
    pub const trashDir = app_quick.trashDir;
    pub const clearTrashedList = app_quick.clearTrashedList;
    pub const loadTrashed = app_quick.loadTrashed;
    pub const removeTree = app_quick.removeTree;
    pub const openTrash = app_quick.openTrash;
    pub const restoreTrashed = app_quick.restoreTrashed;
    pub const emptyTrash = app_quick.emptyTrash;
    pub const noteTitle = app_quick.noteTitle;
    pub const ensureVisible = app_quick.ensureVisible;
    pub const insertLink = app_quick.insertLink;
    pub const linkAt = app_quick.linkAt;
    pub const linkSpan = app_quick.linkSpan;
    pub const newNoteTitled = app_quick.newNoteTitled;
    pub const run = app_quick.run;
    pub const toggleChecked = app_quick.toggleChecked;
    pub const resort = app_quick.resort;
    pub const pinAt = app_quick.pinAt;
    pub const setSort = app_quick.setSort;
    pub const togglePin = app_quick.togglePin;
    pub const markdownTable = app_quick.markdownTable;
    pub const mathSource = app_quick.mathSource;
    pub const markdown = app_quick.markdown;
    pub const textHits = app_quick.textHits;
    pub const drawQuick = app_quick.drawQuick;
    pub const pal_tools = app_quick.pal_tools;
    pub const pal_colors = app_quick.pal_colors;
    pub const wheelBtnRect = app_color.wheelBtnRect;
    pub const wheelRect = app_color.wheelRect;
    pub const openWheel = app_color.openWheel;
    pub const closeWheel = app_color.closeWheel;
    pub const wheelPress = app_color.wheelPress;
    pub const wheelMove = app_color.wheelMove;
    pub const wheelRelease = app_color.wheelRelease;
    pub const wheelKey = app_color.wheelKey;
    pub const drawWheelBtn = app_color.drawWheelBtn;
    pub const drawWheel = app_color.drawWheel;
    pub const pal_blocks = app_quick.pal_blocks;
    pub const pal_block_w = app_quick.pal_block_w;
    pub const colorsInset = app_quick.colorsInset;
    pub const paletteText = app_quick.paletteText;
    pub const paletteRect = app_quick.paletteRect;
    pub const undoRect = app_quick.undoRect;
    pub const drawUndoButtons = app_quick.drawUndoButtons;
    pub const drawPalette = app_quick.drawPalette;

    // ------------------------------------------------------------ in app_brushes.zig
    pub const card_brushes = app_brushes.card_brushes;
    pub const card_sizes = app_brushes.card_sizes;
    pub const nextBrush = app_brushes.nextBrush;
    pub const shapeOrigin = app_brushes.shapeOrigin;
    pub const shapeHandleAt = app_brushes.shapeHandleAt;
    pub const startShapeEdit = app_brushes.startShapeEdit;
    pub const shapeVertexMove = app_brushes.shapeVertexMove;
    pub const endShapeEdit = app_brushes.endShapeEdit;
    pub const drawShapeHandles = app_brushes.drawShapeHandles;
    pub const pickInk = app_brushes.pickInk;
    pub const inkTool = app_brushes.inkTool;
    pub const chooseBrush = app_brushes.chooseBrush;
    pub const brushCardRect = app_brushes.brushCardRect;
    pub const brushTile = app_brushes.brushTile;
    pub const sizeDot = app_brushes.sizeDot;
    pub const sampleStroke = app_brushes.sampleStroke;
    pub const drawBrushCard = app_brushes.drawBrushCard;
    pub const brushCardClick = app_brushes.brushCardClick;

    // ------------------------------------------------------------ in app_panels.zig
    pub const HeadBtn = app_panels.HeadBtn;
    pub const head_btns = app_panels.head_btns;
    pub const pal_tips = app_panels.pal_tips;
    pub const tip_delay = app_panels.tip_delay;
    pub const zoomPillRect = app_panels.zoomPillRect;
    pub const paperPillRect = app_panels.paperPillRect;
    pub const outlinePillRect = app_panels.outlinePillRect;
    pub const exportPillRect = app_panels.exportPillRect;
    pub const layersPillRect = app_panels.layersPillRect;
    pub const stickersPillRect = app_panels.stickersPillRect;
    pub const pagesPillRect = app_panels.pagesPillRect;
    pub const dailyPillRect = app_panels.dailyPillRect;
    pub const lassoBarRect = app_lasso.lassoBarRect;
    pub const lassoBarClick = app_lasso.lassoBarClick;
    pub const sizeSliderRect = app_brushes.sizeSliderRect;
    pub const drawSizeSlider = app_brushes.drawSizeSlider;
    pub const sizeSliderClick = app_brushes.sizeSliderClick;
    pub const headBtnRect = app_panels.headBtnRect;
    pub const headPress = app_panels.headPress;
    pub const drawHeadButtons = app_panels.drawHeadButtons;
    pub const Tip = app_panels.Tip;
    pub const hoverTip = app_panels.hoverTip;
    pub const drawTips = app_panels.drawTips;
    pub const InsertItem = app_panels.InsertItem;
    pub const diagram_samples = app_panels.diagram_samples;
    pub const insert_items = app_panels.insert_items;
    pub const menu_rows = app_panels.menu_rows;
    pub const Menu = app_panels.Menu;
    pub const openMenu = app_panels.openMenu;
    pub const menuFilter = app_panels.menuFilter;
    pub const menuRect = app_panels.menuRect;
    pub const menuRowAt = app_panels.menuRowAt;
    pub const menuKey = app_panels.menuKey;
    pub const menuPress = app_panels.menuPress;
    pub const menuRun = app_panels.menuRun;
    pub const slashSync = app_panels.slashSync;
    pub const drawMenu = app_panels.drawMenu;
    pub const drawEmptyHint = app_panels.drawEmptyHint;
    pub const Panel = app_panels.Panel;
    pub const PanelAct = app_panels.PanelAct;
    pub const PanelHit = app_panels.PanelHit;
    pub const SetRow = app_panels.SetRow;
    pub const set_rows = app_panels.set_rows;
    pub const openPanel = app_panels.openPanel;
    pub const closePanel = app_panels.closePanel;
    pub const residentBytes = app_panels.residentBytes;
    pub const panelRect = app_panels.panelRect;
    pub const panelKey = app_panels.panelKey;
    pub const panelRun = app_panels.panelRun;
    pub const panelPress = app_panels.panelPress;
    pub const panelHit = app_panels.panelHit;
    pub const setSetting = app_panels.setSetting;
    pub const applySettings = app_panels.applySettings;
    pub const drawPanel = app_panels.drawPanel;
    pub const helpMatches = app_panels.helpMatches;
    pub const drawHelpBody = app_panels.drawHelpBody;
    pub const drawSettingsBody = app_panels.drawSettingsBody;
    pub const openWelcome = app_panels.openWelcome;
    pub const refreshBookmarks = app_extras.refreshBookmarks;
    pub const jumpToPdfPage = app_extras.jumpToPdfPage;
    pub const jumpToSheet = app_extras.jumpToSheet;
    pub const sheetRange = app_extras.sheetRange;
    pub const duplicateSheet = app_extras.duplicateSheet;
    pub const deleteSheet = app_extras.deleteSheet;
    pub const moveSheet = app_extras.moveSheet;
    pub const layerAdd = app_extras.layerAdd;
    pub const layerSelect = app_extras.layerSelect;
    pub const layerToggleVisible = app_extras.layerToggleVisible;
    pub const layerMergeDown = app_extras.layerMergeDown;
    pub const layerDelete = app_extras.layerDelete;
    pub const layerNext = app_extras.layerNext;
    pub const layerToggleLock = app_ink.layerToggleLock;
    pub const layerNextBlend = app_ink.layerNextBlend;
    pub const drawLayerThumb = app_ink.drawLayerThumb;
    pub const layerSlide = app_ink.layerSlide;
    pub const layerMove = app_ink.layerMove;
    pub const openAlignMenu = app_ink.openAlignMenu;

    // ------------------------------------------------------------ in app_read.zig
    pub const toggleRead = app_read.toggleRead;
    pub const importEpub = app_read.importEpub;
    pub const noteWithBook = app_read.noteWithBook;
    pub const startRead = app_read.startRead;
    pub const leaveRead = app_read.leaveRead;
    pub const keepView = app_read.keepView;
    pub const loadView = app_read.loadView;
    pub const settleRead = app_read.settleRead;
    pub const readKey = app_read.readKey;
    pub const drawRead = app_read.drawRead;
    pub const pdfBarRect = app_read.pdfBarRect;
    pub const pdfBarPress = app_read.pdfBarPress;
    pub const underlinePdfSel = app_read.underlinePdfSel;
    pub const gatherHighlights = app_read.gatherHighlights;
    pub const jumpHighlight = app_read.jumpHighlight;
    pub const copyHighlights = app_read.copyHighlights;
    pub const duplicateInk = app_ink.duplicateInk;
    pub const alignInk = app_ink.alignInk;
    pub const cycleSpeed = app_audio.cycleSpeed;
    pub const makeCallout = app_tables.makeCallout;
    pub const addFloatBox = app_extras.addFloatBox;
    pub const boxAt = app_extras.boxAt;
    pub const boxPress = app_extras.boxPress;
    pub const boxMove = app_extras.boxMove;
    pub const boxEndDrag = app_extras.boxEndDrag;
    pub const boxKey = app_extras.boxKey;
    pub const cycleBoxBg = app_extras.cycleBoxBg;
    pub const deleteActiveBox = app_extras.deleteActiveBox;
    pub const reloadStickers = app_extras.reloadStickers;
    pub const saveSelectionSticker = app_extras.saveSelectionSticker;
    pub const insertSticker = app_extras.insertSticker;
    pub const deleteSticker = app_extras.deleteSticker;
    pub const tryPdfClick = app_extras.tryPdfClick;
    pub const pdfFormKey = app_extras.pdfFormKey;
    pub const renderTexBlock = app_extras.renderTexBlock;
    pub const appendPdfInline = app_extras.appendPdfInline;

    // ------------------------------------------------------------ in app_replay.zig
    pub const Rewind = app_replay.Rewind;
    pub const reopenPub = app_replay.reopenPub;
    pub const enterReplay = app_replay.enterReplay;
    pub const exitReplay = app_replay.exitReplay;
    pub const rewindSeekPub = app_replay.rewindSeekPub;
    pub const rewindSeek = app_replay.rewindSeek;
    pub const rewindPlay = app_replay.rewindPlay;
    pub const rewindKey = app_replay.rewindKey;
    pub const rewindBarRect = app_replay.rewindBarRect;
    pub const RewindParts = app_replay.RewindParts;
    pub const rewindParts = app_replay.rewindParts;
    pub const rewindPress = app_replay.rewindPress;
    pub const rewindTrackTo = app_replay.rewindTrackTo;
    pub const drawRewindBar = app_replay.drawRewindBar;
    pub const thinLine = app_replay.thinLine;
    pub const timeLabel = app_replay.timeLabel;
    pub const drawRewindStroke = app_replay.drawRewindStroke;

    // ------------------------------------------------------------ in app_ring.zig
    pub const drawNibPreview = app_ring.drawNibPreview;
    pub const RingItem = app_ring.RingItem;
    pub const ring_outer = app_ring.ring_outer;
    pub const ringSpot = app_ring.ringSpot;
    pub const ringItem = app_ring.ringItem;
    pub const ringAt = app_ring.ringAt;
    pub const ringPress = app_ring.ringPress;
    pub const drawRing = app_ring.drawRing;

    // ------------------------------------------------------------ in app_pointer.zig
    pub const cursor = app_pointer.cursor;
    pub const pointerMove = app_pointer.pointerMove;
    pub const folderRowAt = app_pointer.folderRowAt;
    pub const dropNote = app_pointer.dropNote;
    pub const moveNote = app_pointer.moveNote;
    pub const drawNoteDrag = app_pointer.drawNoteDrag;
    pub const inGutter = app_pointer.inGutter;
    pub const insertSpace = app_pointer.insertSpace;
    pub const drawLaser = app_pointer.drawLaser;
    pub const drawSpace = app_pointer.drawSpace;
    pub const button = app_pointer.button;
    pub const paletteClick = app_pointer.paletteClick;
    pub const setTool = app_pointer.setTool;
    pub const sidebarClick = app_pointer.sidebarClick;
    pub const pinRect = app_pointer.pinRect;
    pub const startFolderEdit = app_pointer.startFolderEdit;
    pub const cancelFolderEdit = app_pointer.cancelFolderEdit;
    pub const commitFolderEdit = app_pointer.commitFolderEdit;
    pub const folderEditKey = app_pointer.folderEditKey;
    pub const makeFolder = app_pointer.makeFolder;
    pub const headingAt = app_pointer.headingAt;
    pub const toggleFold = app_pointer.toggleFold;
    pub const unfoldAround = app_pointer.unfoldAround;
    pub const drawFoldMarks = app_pointer.drawFoldMarks;
    pub const textClick = app_pointer.textClick;
    pub const extendWords = app_pointer.extendWords;
    pub const startInk = app_pointer.startInk;
    pub const inkMove = app_pointer.inkMove;
    pub const ruleInk = app_pointer.ruleInk;
    pub const dwellSnap = app_pointer.dwellSnap;
    pub const snapConnector = app_pointer.snapConnector;
    pub const TextSpan = app_pointer.TextSpan;
    pub const textUnder = app_pointer.textUnder;
    pub const strikeText = app_pointer.strikeText;
    pub const scribbleErase = app_pointer.scribbleErase;
    pub const tidyLastStroke = app_pointer.tidyLastStroke;
    pub const finishInk = app_pointer.finishInk;
    pub const addRawStrokePub = app_pointer.addRawStrokePub;
    pub const benchErase = app_pointer.benchErase;
    pub const eraseAt = app_pointer.eraseAt;
    pub const cutStroke = app_pointer.cutStroke;
    pub const startScrub = app_pointer.startScrub;
    pub const scrubMove = app_pointer.scrubMove;
    pub const endDrag = app_pointer.endDrag;
    pub const scrollBy = app_pointer.scrollBy;
    pub const penDown = app_pointer.penDown;
    pub const overCard = app_pointer.overCard;
    pub const refRect = app_ref.refRect;
    pub const openRef = app_ref.openRef;
    pub const toggleRef = app_ref.toggleRef;
    pub const closeRef = app_ref.closeRef;
    pub const refPress = app_ref.refPress;
    pub const refMove = app_ref.refMove;
    pub const refDragging = app_ref.refDragging;
    pub const refRelease = app_ref.refRelease;
    pub const overRef = app_ref.overRef;
    pub const refZoom = app_ref.refZoom;
    pub const refScroll = app_ref.refScroll;
    pub const drawRef = app_ref.drawRef;
    pub const twoUp = app_spread.twoUp;
    pub const spread = app_spread.spread;
    pub const spreadStep = app_spread.spreadStep;
    pub const originAt = app_spread.originAt;
    pub const viewY = app_spread.viewY;
    pub const pageY = app_spread.pageY;
    pub const toPage = app_spread.toPage;
    pub const holdSheet = app_spread.holdSheet;
    pub const contentH = app_spread.contentH;
    pub const drawSpread = app_spread.drawSpread;
    pub const drawPageView = app_draw.drawPageView;
    pub const touchDown = app_touch.touchDown;
    pub const touchMove = app_touch.touchMove;
    pub const touchUp = app_touch.touchUp;
    pub const touchCancel = app_touch.touchCancel;
    pub const touchTick = app_touch.touchTick;
    pub const penMove = app_pointer.penMove;
    pub const penUp = app_pointer.penUp;
    pub const penHover = app_pointer.penHover;
    pub const penLeave = app_pointer.penLeave;
    pub const penButton = app_pointer.penButton;
    pub const toggleEraser = app_pointer.toggleEraser;

    // ------------------------------------------------------------ in app_keys.zig
    pub const key = app_keys.key;
    pub const clampSel = app_keys.clampSel;
    pub const clampPos = app_keys.clampPos;
    pub const searchKey = app_keys.searchKey;

    // ------------------------------------------------------------ in app_lasso.zig
    pub const strokeBox = app_lasso.strokeBox;
    pub const inkSelBoxPub = app_lasso.inkSelBoxPub;
    pub const inkSelBox = app_lasso.inkSelBox;
    pub const overInkSel = app_lasso.overInkSel;
    pub const inkGrid = app_lasso.inkGrid;
    pub const strokeAtPage = app_lasso.strokeAtPage;
    pub const knobAt = app_lasso.knobAt;
    pub const xformPoint = app_lasso.xformPoint;
    pub const xformApply = app_lasso.xformApply;
    pub const xformEnd = app_lasso.xformEnd;
    pub const lassoPress = app_lasso.lassoPress;
    pub const lassoMove = app_lasso.lassoMove;
    pub const inside = app_lasso.inside;
    pub const finishLasso = app_lasso.finishLasso;
    pub const moveInkBy = app_lasso.moveInkBy;
    pub const finishMoveInk = app_lasso.finishMoveInk;
    pub const noteRecentInk = app_lasso.noteRecentInk;
    pub const readRecent = app_lasso.readRecent;
    pub const chipRect = app_lasso.chipRect;
    pub const drawChip = app_lasso.drawChip;
    pub const convertRecent = app_lasso.convertRecent;
    pub const chipTextPub = app_lasso.chipTextPub;
    pub const diagramFromInk = app_lasso.diagramFromInk;
    pub const setDash = app_lasso.setDash;
    pub const restackInk = app_lasso.restackInk;
    pub const deleteInkSel = app_lasso.deleteInkSel;
    pub const restyleInk = app_lasso.restyleInk;
    pub const recolorInk = app_lasso.recolorInk;
    pub const clearInkClip = app_lasso.clearInkClip;
    pub const copyInk = app_lasso.copyInk;
    pub const pasteInk = app_lasso.pasteInk;
    pub const lassoKey = app_lasso.lassoKey;
    pub const drawLasso = app_lasso.drawLasso;

    // ------------------------------------------------------------ in app_pictures.zig
    pub const pasteImage = app_pictures.pasteImage;
    pub const dropFiles = app_pictures.dropFiles;

    // ------------------------------------------------------------ in app_find.zig
    pub const openFind = app_find.openFind;
    pub const closeFind = app_find.closeFind;
    pub const findAll = app_find.findAll;
    pub const findRefresh = app_find.findRefresh;
    pub const findSelect = app_find.findSelect;
    pub const findStep = app_find.findStep;
    pub const replaceOne = app_find.replaceOne;
    pub const replaceAll = app_find.replaceAll;
    pub const findKey = app_find.findKey;
    pub const findBarRect = app_find.findBarRect;
    pub const findButtons = app_find.findButtons;
    pub const findClick = app_find.findClick;
    pub const drawFindHits = app_find.drawFindHits;
    pub const drawFindBar = app_find.drawFindBar;
    pub const blk = app_find.blk;
    pub const styleAt = app_find.styleAt;
    pub const deleteSel = app_find.deleteSel;
    pub const insertText = app_find.insertText;
    pub const markdownShortcut = app_find.markdownShortcut;
    pub const inlineMarkdown = app_find.inlineMarkdown;
    pub const enter = app_find.enter;
    pub const backspace = app_find.backspace;
    pub const deleteFwd = app_find.deleteFwd;

    // ------------------------------------------------------------ in app_tables.zig
    pub const isSep = app_tables.isSep;
    pub const tableGrid = app_tables.tableGrid;
    pub const selectCell = app_tables.selectCell;
    pub const tableTab = app_tables.tableTab;
    pub const tableAddRow = app_tables.tableAddRow;
    pub const tableEnter = app_tables.tableEnter;
    pub const tableAddCol = app_tables.tableAddCol;
    pub const tableDelRow = app_tables.tableDelRow;
    pub const tableDelCol = app_tables.tableDelCol;
    pub const makeTable = app_tables.makeTable;
    pub const asTable = app_tables.asTable;
    pub const makeChart = app_tables.makeChart;
    pub const cycleChart = app_tables.cycleChart;
    pub const setKind = app_tables.setKind;
    pub const indent = app_tables.indent;
    pub const selColor = app_tables.selColor;
    pub const setTextColor = app_tables.setTextColor;
    pub const toggleStyle = app_tables.toggleStyle;
    pub const moveTo = app_tables.moveTo;
    pub const revealCaret = app_tables.revealCaret;
    pub const vertical = app_tables.vertical;
    pub const lineEdge = app_tables.lineEdge;
    pub const horizontal = app_tables.horizontal;
    pub const editKey = app_tables.editKey;

    // ------------------------------------------------------------ in app_clipboard.zig
    pub const selectedText = app_clipboard.selectedText;
    pub const copy = app_clipboard.copy;
    pub const bringPictures = app_clipboard.bringPictures;
    pub const sweepPictures = app_clipboard.sweepPictures;
    pub const cut = app_clipboard.cut;
    pub const moveBlocks = app_clipboard.moveBlocks;
    pub const sliceDoc = app_clipboard.sliceDoc;
    pub const mermaidOf = app_clipboard.mermaidOf;
    pub const mathPaste = app_clipboard.mathPaste;
    pub const paste = app_clipboard.paste;
    pub const takeClipboard = app_clipboard.takeClipboard;
    pub const reloadTheme = app_clipboard.reloadTheme;
};

/// "12 December 2026 at 15:30" (long) or "15:30" today / "Yesterday" / "12/12/2026" (short).
pub fn formatDate(buf: []u8, ms: i64, long: bool) []const u8 {
    var t: c.time_t = @intCast(@divTrunc(ms, 1000));
    var tm: c.struct_tm = undefined;
    _ = c.localtime_r(&t, &tm);
    var now_t: c.time_t = @intCast(@divTrunc(sys.wallMs(), 1000));
    var now: c.struct_tm = undefined;
    _ = c.localtime_r(&now_t, &now);
    const months = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
    const mon: usize = @intCast(@max(0, @min(11, tm.tm_mon)));
    const day: u32 = @intCast(@max(0, tm.tm_mday));
    const hour: u32 = @intCast(@max(0, tm.tm_hour));
    const min: u32 = @intCast(@max(0, tm.tm_min));
    const year: u32 = @intCast(@max(0, tm.tm_year + 1900));
    if (long) return std.fmt.bufPrint(buf, "{d} {s} {d} at {d:0>2}:{d:0>2}", .{ day, months[mon], year, hour, min }) catch "";
    if (tm.tm_year == now.tm_year and tm.tm_yday == now.tm_yday) return std.fmt.bufPrint(buf, "{d:0>2}:{d:0>2}", .{ hour, min }) catch "";
    if (tm.tm_year == now.tm_year and tm.tm_yday + 1 == now.tm_yday) return "Yesterday";
    return std.fmt.bufPrint(buf, "{d:0>2}/{d:0>2}/{d}", .{ day, mon + 1, year }) catch "";
}
