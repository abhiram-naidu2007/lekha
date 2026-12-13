//! lekha's state and behaviour, independent of the window system: the sidebar (search, folders,
//! notes), the page of the open note, the tool palette, editing and ink. wl.zig feeds it input;
//! main.zig can also feed it a script for headless tests.
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");
const gl = @import("gl.zig");
const font = @import("font.zig");
const doc = @import("doc.zig");
const layout = @import("layout.zig");
const ink = @import("ink.zig");
const theme = @import("theme.zig");
const store = @import("store.zig");
const page_mod = @import("page.zig");
const vecout = @import("vecout.zig");
const xopp = @import("xopp.zig");
const icons = @import("icons.zig");
const fuzzy = @import("fuzzy.zig");
const tags_mod = @import("tags.zig");
const graph_mod = @import("graph.zig");
const chart_mod = @import("chart.zig");
const diagram = @import("diagram.zig");
const pdf_mod = @import("pdf.zig");
const htr = @import("htr.zig");
const spell_mod = @import("spell.zig");
const calc = @import("calc.zig");
const shapes = @import("shapes.zig");
const images_mod = @import("images.zig");
const table = @import("table.zig");
const tape = @import("tape.zig");
const settings_mod = @import("settings.zig");
const help = @import("help.zig");

const Color = theme.Color;
const Rect = gl.Rect;

pub const Tool = enum { text, pen, marker, eraser, lasso };

const brush_count = @typeInfo(doc.Tool).@"enum".field_names.len;
/// Each brush's starting width (pen, marker, ball, brush, pencil, nib).
const default_widths = [brush_count]f32{ 2.2, 3.5, 1.8, 3.0, 2.0, 2.4 };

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
const Field = struct {
    text: std.ArrayList(u8) = .empty,
    caret: usize = 0,

    fn insert(f: *Field, gpa: std.mem.Allocator, s: []const u8) void {
        f.text.insertSlice(gpa, f.caret, s) catch return;
        f.caret += s.len;
    }
    fn backspace(f: *Field) void {
        if (f.caret == 0) return;
        var i = f.caret - 1;
        while (i > 0 and (f.text.items[i] & 0xC0) == 0x80) i -= 1;
        f.text.replaceRange(std.heap.page_allocator, i, f.caret - i, "") catch return;
        f.caret = i;
    }
    fn clear(f: *Field) void {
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
    ink_to_text,
    edit_keys,
    zoom_in,
    zoom_out,
    zoom_reset,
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
    present,
    line_solid,
    ink_to_diagram,
    line_dashed,
    line_dotted,
    print,
    ink_front,
    ink_back,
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
};

const commands = [_]struct { cmd: Cmd, name: []const u8, keys: []const u8 }{
    .{ .cmd = .new_note, .name = "New note", .keys = "Ctrl N" },
    .{ .cmd = .insert_menu, .name = "Insert: heading, list, table, chart…", .keys = "/ on an empty line" },
    .{ .cmd = .help, .name = "Help: every feature and key", .keys = "F1" },
    .{ .cmd = .settings, .name = "Settings", .keys = "Ctrl ," },
    .{ .cmd = .welcome, .name = "Open the Welcome note (a short tour)", .keys = "" },
    .{ .cmd = .brushes, .name = "Pen: brushes and sizes", .keys = "click the pen twice" },
    .{ .cmd = .link_note, .name = "Link to a note", .keys = "[[" },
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
    .{ .cmd = .import_pdf, .name = "Import a PDF to write on, or a Xournal++ file", .keys = "" },
    .{ .cmd = .ink_to_text, .name = "Turn the lassoed handwriting into text", .keys = "Ctrl Shift T" },
    .{ .cmd = .edit_keys, .name = "Edit keyboard shortcuts", .keys = "" },
    .{ .cmd = .zoom_in, .name = "Zoom in", .keys = "Ctrl +" },
    .{ .cmd = .zoom_out, .name = "Zoom out", .keys = "Ctrl -" },
    .{ .cmd = .zoom_reset, .name = "Actual size", .keys = "Ctrl 0" },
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
    .{ .cmd = .present, .name = "Present: full screen with the laser", .keys = "F5" },
    .{ .cmd = .line_solid, .name = "Pen line: solid", .keys = "" },
    .{ .cmd = .ink_to_diagram, .name = "Turn the lassoed drawing into a diagram", .keys = "Ctrl Shift D" },
    .{ .cmd = .line_dashed, .name = "Pen line: dashed", .keys = "" },
    .{ .cmd = .line_dotted, .name = "Pen line: dotted", .keys = "" },
    .{ .cmd = .print, .name = "Print note", .keys = "" },
    .{ .cmd = .ink_front, .name = "Bring chosen ink to the front", .keys = "Ctrl ]" },
    .{ .cmd = .ink_back, .name = "Send chosen ink to the back", .keys = "Ctrl [" },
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
const Quick = struct {
    const Mode = enum { notes, commands, link, template, trash };
    const Item = struct {
        /// note index, command index, or create (notes mode, a note titled like the query)
        what: union(enum) { note: usize, cmd: usize, create, gone: usize },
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

const Back = struct { note: usize, ctx: []u8 };

/// Strokes by page cell, so the eraser and the lasso look at the few strokes near the pen
/// instead of all of them. Rebuilt when the ink or the text (which carries the ink) changes.
const InkGrid = struct {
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

    fn key(cx: i32, cy: i32) u64 {
        return (@as(u64, @as(u32, @bitCast(cx))) << 32) | @as(u32, @bitCast(cy));
    }

    fn cellOf(x: f32) i32 {
        return @intFromFloat(@floor(std.math.clamp(x, -1e8, 1e8) / cell));
    }

    /// Stroke indices near a page point, lowest first.
    fn near(g: *InkGrid, x: f32, y: f32) []const u32 {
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

const Find = struct {
    query: Field = .{},
    repl: Field = .{},
    replace: bool = false,
    /// typing goes to the bar (a click in the page gives the keyboard back to the note)
    focus: bool = true,
    in_repl: bool = false,
    hits: std.ArrayList([2]u32) = .empty,
    cur: usize = 0,
    /// what the hits were found in
    version: u64 = std.math.maxInt(u64),
    qlen: usize = std.math.maxInt(usize),

    fn deinit(f: *Find, gpa: std.mem.Allocator) void {
        f.query.text.deinit(gpa);
        f.repl.text.deinit(gpa);
        f.hits.deinit(gpa);
    }
};
const TagCount = struct { name: []u8, count: u32 };

const Clicked = struct { x: f32 = 0, y: f32 = 0, time: i64 = 0, count: u32 = 0 };

const Drag = enum { none, select, ink, erase, lasso, move_ink, scroll_list, graph_node, graph_pan, scrub, dg_node, thumb, space, note, xform_ink, laser, shape_vertex };

const ShapeEdit = struct {
    id: u64,
    shape: shapes.Shape,
    pressure: f32,
    width: f32,
    until: i64,
    vi: usize = 0,
    orig: ?doc.SavedStroke = null,
    ver: u64 = 0,
};

const Xform = struct {
    rotate: bool,
    anchor: [2]f32,
    start: [2]f32,
    orig: std.ArrayList(doc.SavedStroke) = .empty,
    k: f32 = 1,
    ang: f32 = 0,
};

const DgDrag = struct { block: u32 = 0, node: u16 = 0, x0: f32 = 0, y0: f32 = 0, nx: f32 = 0, ny: f32 = 0, dx: f32 = 0, dy: f32 = 0, k: f32 = 1, moved: bool = false };

const Side = struct {
    d: doc.Doc,
    page: page_mod.Page,
    dir: []u8,
    scroll: f32 = 0,
};

pub var capture_mode: bool = false;

const Bind = struct { mods: Mods, sym: u32, cmd: Cmd, label: [40]u8 = undefined, label_len: u8 = 0 };
pub var gtrace_step: i64 = 0;
pub var gtrace_draw: i64 = 0;
pub var open_path: ?[]const u8 = null;

var pick_buf: [4096]u8 = undefined;
var pick_len: usize = 0;
var pick_state = std.atomic.Value(u8).init(0);

fn pickThread(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    var n: usize = 0;
    if (c.popen("zenity --file-selection --title='Import a PDF or Xournal++ file' --file-filter='PDF and Xournal++ | *.pdf *.PDF *.xopp *.xoj' 2>/dev/null", "r")) |fp| {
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
    list_scroll: f32 = 0,

    tool: Tool = .text,
    color: theme.Ink = .ink,
    marker_color: theme.Ink = .yellow,
    /// the pen tool's brush, and each brush's width (indexed by doc.Tool)
    brush: doc.Tool = .pen,
    widths: [brush_count]f32 = default_widths,
    /// the brush card above the palette
    brush_card: bool = false,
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
    laser_pts: std.ArrayList(doc.Point) = .empty,
    laser_cuts: std.ArrayList(usize) = .empty,
    laser_last: i64 = 0,
    note_press: ?struct { ni: usize, x: f32, y: f32 } = null,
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
        a.importInbox();
        if (open_path) |p| {
            a.importFile(p);
            return a;
        }
        // the very first start (a real notes folder, still empty): the Welcome note
        if (a.visible.items.len > 0) a.open(a.visible.items[0]) else if (sys.getenv("LEKHA_DIR") == null and a.st.notes.items.len == 0) a.openWelcome() else a.newNote();
        return a;
    }

    pub fn deinit(a: *App) void {
        a.exitReplay(false);
        a.saveNow();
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
        if (a.find) |*f| f.deinit(a.gpa);
        a.imgs.deinit();
        a.lasso_pts.deinit(a.gpa);
        a.ink_sel.deinit(a.gpa);
        a.clearInkClip();
        a.ink_clip.deinit(a.gpa);
        if (a.ink_grid) |*g| {
            g.cells.deinit(a.gpa);
            g.arena.deinit();
        }
        for (a.hist.items) |h| a.gpa.free(h);
        a.hist.deinit(a.gpa);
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

    pub fn pageScale(a: *const App) f32 {
        return a.scale * a.zoom;
    }

    fn syncInk(a: *App) void {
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
        a.setZoom(@round(a.pinch_base * s * 20) / 20, a.mx, a.my);
    }

    pub fn setZoom(a: *App, z_in: f32, ax: f32, ay: f32) void {
        const z = std.math.clamp(z_in, 0.5, 3.0);
        if (@abs(z - a.zoom) < 0.001) return;
        const o = a.pageOrigin();
        const py = ay - o[1];
        const k = z / a.zoom;
        a.zoom = z;
        a.page.reset();
        a.syncInk();
        const cv = a.canvasRect();
        _ = cv;
        _ = ax;
        a.scroll_target = @max(0, a.scroll + py * (k - 1));
        a.scroll = a.scroll_target;
        a.needs_frame = true;
        var mb: [40]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Zoom {d}%", .{@as(u32, @intFromFloat(@round(z * 100)))}) catch "Zoom");
    }

    fn sidebarW(a: *const App) f32 {
        return if (a.sidebar) @round(a.u(222)) else 0;
    }

    fn canvasRect(a: *const App) Rect {
        const x = a.sidebarW();
        return .{ .x = x, .y = 0, .w = a.width - x - a.sideW(), .h = a.height };
    }

    fn sideW(a: *const App) f32 {
        if (a.side == null) return 0;
        return @round(@min(a.u(440), (a.width - a.sidebarW()) * 0.42));
    }

    fn sideRect(a: *const App) Rect {
        const w = a.sideW();
        return .{ .x = a.width - w, .y = 0, .w = w, .h = a.height };
    }

    fn sideCloseRect(a: *const App) Rect {
        const rc = a.sideRect();
        const hh = a.headerH();
        return .{ .x = rc.x + rc.w - a.u(32), .y = (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
    }

    fn sidePad(a: *const App) f32 {
        return @round(a.u(22));
    }

    fn sideOrigin(a: *const App, s: *const Side) [2]f32 {
        const rc = a.sideRect();
        return .{ rc.x + a.sidePad(), rc.y + a.headerH() + a.u(12) - @round(s.scroll) };
    }

    fn noteByTitle(a: *App, t: []const u8) ?usize {
        for (a.st.notes.items, 0..) |*m, i| {
            const ti = if (a.note == i) a.d.title() else m.title;
            if (std.ascii.eqlIgnoreCase(ti, t)) return i;
        }
        return null;
    }

    fn openSide(a: *App, target: []const u8) void {
        const t = std.mem.trim(u8, target, " ");
        if (t.len == 0) return;
        const i = a.noteByTitle(t) orelse return a.followLink(t);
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

    fn closeSide(a: *App) void {
        const s = a.side orelse return;
        s.d.deinit();
        s.page.deinit();
        a.gpa.free(s.dir);
        a.gpa.destroy(s);
        a.side = null;
        a.needs_frame = true;
    }

    fn sideMax(a: *const App, s: *const Side) f32 {
        const vh = a.height - a.headerH() - a.u(12);
        return @max(0, s.page.height(vh) - vh);
    }

    fn drawSide(a: *App) void {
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

    fn sidePress(a: *App, x: f32, y: f32) void {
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

    fn drawLinkPeek(a: *App) void {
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

    fn headerH(a: *const App) f32 {
        return @round(a.u(34));
    }

    fn columnW(a: *const App) f32 {
        const cv = a.canvasRect();
        return @min(cv.w - 2 * a.u(34), a.u(if (a.cfg.page == .wide) 860 else 640) * a.zoom);
    }

    /// Screen position of page (0, 0).
    fn pageOrigin(a: *const App) [2]f32 {
        const cv = a.canvasRect();
        return .{ @round(cv.x + (cv.w - a.columnW()) / 2), cv.y + a.headerH() + a.u(18) - @round(a.scroll) };
    }

    /// The page, laid out for the current document.
    /// The chart block the caret is in (0: none): only that chart shows its data.
    fn openChart(a: *const App) u64 {
        const bi = a.sel.head.block;
        if (bi >= a.d.blocks.items.len) return 0;
        const b = &a.d.blocks.items[bi];
        return if (b.attrs.kind == .chart) b.id else 0;
    }

    fn inboxPath(a: *const App, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "{s}/.inbox", .{a.st.root}) catch "";
    }

    pub fn importInbox(a: *App) void {
        if (a.capture or a.graph_on or a.rewind != null) return;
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

    fn fileCapture(a: *App) void {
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

    fn togglePresent(a: *App) void {
        a.presenting = !a.presenting;
        if (a.presenting != a.tablet) a.toggleTablet();
        a.laser = a.presenting;
        if (a.presenting) {
            if (a.tool == .text) a.setTool(.pen);
            a.say("Presenting: draw to point, Page Down and Space move on, Esc ends");
        } else a.setTool(.text);
        a.needs_frame = true;
    }

    fn presentKey(a: *App, sym: u32) bool {
        const step = a.viewH() * 0.85;
        switch (sym) {
            c.XKB_KEY_Escape, c.XKB_KEY_F5 => a.togglePresent(),
            c.XKB_KEY_Page_Down, c.XKB_KEY_space, c.XKB_KEY_Right, c.XKB_KEY_Down => a.scroll_target = std.math.clamp(a.scroll_target + step, 0, a.maxScroll()),
            c.XKB_KEY_Page_Up, c.XKB_KEY_BackSpace, c.XKB_KEY_Left, c.XKB_KEY_Up => a.scroll_target = std.math.clamp(a.scroll_target - step, 0, a.maxScroll()),
            c.XKB_KEY_Home => a.scroll_target = 0,
            c.XKB_KEY_End => a.scroll_target = a.maxScroll(),
            else => return false,
        }
        a.needs_frame = true;
        return true;
    }

    fn toggleTablet(a: *App) void {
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

    fn tabletExitRect(a: *const App) Rect {
        const s = a.u(26);
        return .{ .x = a.width - s - a.u(12), .y = a.u(10), .w = s, .h = s };
    }

    fn drawTabletExit(a: *App) void {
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

    fn htrPath(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_HTR")) |p| return std.fmt.bufPrint(buf, "{s}", .{p}) catch "";
        if (sys.getenv("XDG_DATA_HOME")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/lekha/htr.bin", .{d}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/.local/share/lekha/htr.bin", .{home}) catch "";
    }

    fn readInk(a: *App, only: ?[]const u64, texts: *std.ArrayList([]u8), max_y_out: *f32) bool {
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

    fn indexInk(a: *App) void {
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

    const CtxAct = union(enum) { cmd: Cmd, style: doc.St, cut, copy, paste, copy_ink, delete_ink, open_link, open_beside, fix: u8, learn, none };
    const CtxItem = struct { label: []const u8, keys: []const u8 = "", act: CtxAct, gap: bool = false };
    pub const Ctx = struct { x: f32, y: f32, items: [14]CtxItem = undefined, n: usize = 0, sel: ?usize = null, link: [160]u8 = undefined, link_len: usize = 0, sugg: [5][48]u8 = undefined, sugg_n: [5]u8 = .{ 0, 0, 0, 0, 0 }, word_block: u32 = 0, word: [2]u32 = .{ 0, 0 } };

    fn ctxAdd(m: *Ctx, it: CtxItem) void {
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
        if (a.tool == .lasso and a.ink_sel.items.len > 0) {
            ctxAdd(&m, .{ .label = "Turn into text", .keys = "Ctrl Shift T", .act = .{ .cmd = .ink_to_text } });
            ctxAdd(&m, .{ .label = "Turn into a diagram", .keys = "Ctrl Shift D", .act = .{ .cmd = .ink_to_diagram } });
            ctxAdd(&m, .{ .label = "Copy", .keys = "Ctrl C", .act = .copy_ink });
            ctxAdd(&m, .{ .label = "Delete", .keys = "Del", .act = .delete_ink });
        } else if (on_page) {
            const p = a.toPage(x, y);
            const pos = a.pg().hit(&a.d, p[0], p[1]);
            if (a.pg().chartAt(&a.d, p[0], p[1])) |bi| {
                a.sel = doc.Sel.caret(.{ .block = bi, .off = a.blk(bi).len() });
                ctxAdd(&m, .{ .label = "Export as PNG and SVG", .act = .{ .cmd = .export_chart } });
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

    fn misspeltAt(a: *App, m: *Ctx, pos: doc.Pos) bool {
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

    fn ctxRect(a: *const App) Rect {
        const m = a.ctx.?;
        var h: f32 = a.u(8);
        for (m.items[0..m.n]) |it| h += a.u(28) + (if (it.gap) a.u(9) else 0);
        const w = a.u(236);
        const x = @min(m.x, a.width - w - a.u(6));
        const y = if (m.y + h > a.height - a.u(6)) @max(a.u(6), m.y - h) else m.y;
        return .{ .x = @round(x), .y = @round(y), .w = w, .h = h };
    }

    fn ctxRowAt(a: *const App, x: f32, y: f32) ?usize {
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

    fn drawContext(a: *App) void {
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

    fn ctxRun(a: *App, i: usize) void {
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
        }
    }

    fn ctxKey(a: *App, sym: u32) bool {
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

    fn keysPath(buf: []u8) []const u8 {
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

    fn bindFor(a: *const App, cmd: Cmd) ?[]const u8 {
        for (a.binds.items) |*b| if (b.cmd == cmd) return b.label[0..b.label_len];
        return null;
    }

    fn matchBind(a: *App, sym: u32, m: Mods) ?Cmd {
        if (a.binds.items.len == 0) return null;
        const ls = c.xkb_keysym_to_lower(sym);
        for (a.binds.items) |b| {
            if (b.sym == ls and b.mods.ctrl == m.ctrl and b.mods.shift == m.shift and b.mods.alt == m.alt and b.mods.super == m.super) return b.cmd;
        }
        return null;
    }

    fn editKeys(a: *App) void {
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

    fn pickPdf(a: *App) void {
        if (pick_state.load(.acquire) != 0) return;
        pick_state.store(1, .release);
        var t: c.pthread_t = undefined;
        if (c.pthread_create(&t, null, pickThread, null) != 0) {
            pick_state.store(0, .release);
            return a.say("Cannot open the file picker");
        }
        _ = c.pthread_detach(t);
    }

    fn prefetchPages(a: *App) void {
        const i = a.note orelse return;
        const vh = a.viewH();
        const top = a.scroll - vh;
        const bot = a.scroll + 2 * vh;
        const p = &a.page;
        if (p.tops.items.len != a.d.blocks.items.len + 1) return;
        for (a.d.blocks.items, 0..) |*b, bi| {
            if (b.attrs.kind != .image or b.attrs.page == 0) continue;
            const y = p.tops.items[bi];
            if (y > bot) break;
            if (p.tops.items[bi + 1] < top) continue;
            if (y + 0 >= a.scroll and y <= a.scroll + vh) continue;
            const sz = p.imageSize(b);
            _ = a.imgs.getPage(a.st.notes.items[i].dir, b.attrs.media, b.attrs.page, @intFromFloat(@ceil(sz[0])), @intFromFloat(@ceil(sz[1])));
        }
    }

    pub fn importFile(a: *App, path: []const u8) void {
        if (std.ascii.endsWithIgnoreCase(path, ".xopp") or std.ascii.endsWithIgnoreCase(path, ".xoj")) return a.importXopp(path);
        a.importPdf(path);
    }

    fn inkOf(rgb: [3]u8) theme.Ink {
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
        var txt: std.ArrayList(u8) = .empty;
        defer txt.deinit(a.gpa);
        if (pdf_mod.allText(a.gpa, path, &txt)) {
            if (a.note) |ni| {
                var tb: [4096]u8 = undefined;
                if (std.fmt.bufPrint(&tb, "{s}/pdf.txt", .{a.st.notes.items[ni].dir})) |tp| {
                    sys.writeAtomic(tp, txt.items) catch {};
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

    fn drawToast(a: *App) void {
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

    const fmt_items = [_]struct { label: []const u8, mask: doc.St }{
        .{ .label = "B", .mask = font.Style.bits(.{ .bold = true }) },
        .{ .label = "I", .mask = font.Style.bits(.{ .italic = true }) },
        .{ .label = "U", .mask = font.Style.bits(.{ .underline = true }) },
        .{ .label = "S", .mask = font.Style.bits(.{ .strike = true }) },
        .{ .label = "</>", .mask = font.Style.bits(.{ .code = true }) },
        .{ .label = "Mark", .mask = font.Style.bits(.{ .highlight = true }) },
        .{ .label = "[[ ]]", .mask = font.Style.bits(.{ .link = true }) },
        .{ .label = "A", .mask = 0 },
    };
    const swatch_n = page_mod.text_colors.len + 2;

    fn fmtCount(a: *App) usize {
        return if (a.fmt_pal) swatch_n else fmt_items.len;
    }

    fn fmtShown(a: *App) bool {
        if (a.tool != .text or a.sel.empty() or a.drag != .none or a.graph_on or a.ctx != null) return false;
        if (a.panel != .none or a.menu != null or a.quick != null or a.rewind != null or a.find != null) return false;
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        if (s0.block >= a.d.blocks.items.len or s1.block >= a.d.blocks.items.len) return false;
        const k0 = a.blk(s0.block).attrs.kind;
        return k0 != .chart and k0 != .image and k0 != .table;
    }

    fn fmtItemW(a: *App, i: usize) f32 {
        if (a.fmt_pal) return a.u(30);
        const f = a.fonts.fileForWeight(.sans, .semibold);
        return @max(a.u(28), a.textW(fmt_items[i].label, f, a.u(11)) + a.u(16));
    }

    fn fmtBarRect(a: *App) ?Rect {
        if (!a.fmtShown()) return null;
        var w: f32 = a.u(8);
        for (0..a.fmtCount()) |i| w += a.fmtItemW(i);
        const h = a.u(34);
        const o = a.pageOrigin();
        const cb = a.pg().caretBox(&a.d, a.sel.start());
        const ce = a.pg().caretBox(&a.d, a.sel.end());
        const cv = a.canvasRect();
        const cx = if (@abs(cb.y - ce.y) < 1) o[0] + (cb.x + ce.x) / 2 else o[0] + cb.x + a.u(60);
        var y = o[1] + cb.y - h - a.u(8);
        if (y < cv.y + a.headerH() + a.u(4)) y = o[1] + ce.y + ce.h + a.u(8);
        const x = std.math.clamp(cx - w / 2, cv.x + a.u(8), cv.x + cv.w - w - a.u(8));
        return .{ .x = @round(x), .y = @round(y), .w = @round(w), .h = h };
    }

    fn selHas(a: *App, mask: doc.St) bool {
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

    fn drawFmtBar(a: *App) void {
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

    fn fmtPress(a: *App, x: f32, y: f32) bool {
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

    fn exportDir(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_DIR")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/.exports", .{d}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/Pictures/Lekha", .{home}) catch "";
    }

    fn pdfDir(buf: []u8) []const u8 {
        if (sys.getenv("LEKHA_DIR")) |d| if (d.len > 0) return std.fmt.bufPrint(buf, "{s}/.exports", .{d}) catch "";
        const home = sys.getenv("HOME") orelse "/tmp";
        return std.fmt.bufPrint(buf, "{s}/Documents/Lekha exports", .{home}) catch "";
    }

    pub fn exportPdf(a: *App) void {
        a.exportPdfTo(null);
    }

    fn printNote(a: *App) void {
        var pb: [1024]u8 = undefined;
        const dir = sys.getenv("XDG_RUNTIME_DIR") orelse "/tmp";
        const p = std.fmt.bufPrintSentinel(&pb, "{s}/lekha-print.pdf", .{dir}, 0) catch return;
        if (sys.exists(p)) sys.removeFile(p) catch {};
        a.exportPdfTo(p);
        if (!sys.exists(p)) return;
        if (sys.getenv("LEKHA_DIR") != null) return a.say("Sent to the printer");
        var db: [1100]u8 = undefined;
        var cb: [2400]u8 = undefined;
        const q = shellQuote(p, &db);
        const cmdline = std.fmt.bufPrintSentinel(&cb, "(command -v lp >/dev/null && lp {s} || xdg-open {s}) >/dev/null 2>&1 &", .{ q, q }, 0) catch return;
        _ = c.system(cmdline.ptr);
        a.say("Sent to the printer (or opened for printing)");
    }

    fn exportPdfTo(a: *App, dest: ?[:0]const u8) void {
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

        const w_pt: f64 = 595.28;
        const h_pt: f64 = 841.89;
        const margin: f64 = 54;
        const saved_zoom = a.zoom;
        a.zoom = 1;
        a.syncInk();
        const cw = a.u(640);
        a.page.caret_id = 0;
        a.page.sync(&a.eng, &a.d, cw, a.scale);
        defer {
            a.zoom = saved_zoom;
            a.syncInk();
            a.page.reset();
            a.needs_frame = true;
        }
        const k: f64 = (w_pt - 2 * margin) / cw;
        const ch: f32 = @floatCast((h_pt - 2 * margin) / k);
        const tops = a.page.tops.items;
        var bottom: f32 = tops[tops.len - 1];
        for (a.d.strokes.items) |*s| {
            const o = a.page.strokeOrigin(&a.d, s);
            bottom = @max(bottom, o[1] + s.bounds.y + s.bounds.h);
        }
        const out = vecout.Doc.open(a.gpa, path, w_pt, h_pt, title_z, a.fonts.ftLib()) catch return a.say("Cannot write the PDF");
        const light = theme.Theme.light;
        a.r.vec = out;
        var top: f32 = 0;
        var pages: u32 = 0;
        while (top < bottom - 1 and pages < 2000) : (pages += 1) {
            var next = top + ch;
            if (next < bottom) {
                var best: f32 = 0;
                for (tops) |t| if (t > top + ch * 0.55 and t <= next) {
                    best = t;
                };
                if (best > 0) next = best;
            }
            out.beginPage(margin, k, cw, next - top, top, light.bg.alpha(0), w_pt, h_pt);
            const view: page_mod.Page.View = .{ .ox = 0, .oy = 0, .y0 = top, .y1 = next, .clip = .{ .x = -1e6, .y = -1e6, .w = 2e6, .h = 2e6 } };
            a.page.draw(a.r, a.fonts, &a.d, &light, view, doc.Sel.caret(.{ .block = 0, .off = 0 }), false);
            out.endPage();
            top = next;
        }
        a.r.vec = null;
        if (!out.close()) return a.say("The PDF could not be finished");
        if (dest != null) return;
        var mb: [1400]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Saved {s}.pdf ({d} page{s}) in {s}", .{ std.fs.path.stem(path), pages, if (pages == 1) "" else "s", dir }) catch "PDF saved");
        if (sys.getenv("LEKHA_DIR") == null) {
            var cb: [1500]u8 = undefined;
            const cmdline = std.fmt.bufPrintSentinel(&cb, "xdg-open {s} >/dev/null 2>&1 &", .{shellQuote(path, &db)}, 0) catch return;
            _ = c.system(cmdline.ptr);
        }
    }

    fn shellQuote(s: []const u8, buf: []u8) []const u8 {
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

    fn exportChart(a: *App) void {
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

    fn diagramArea(a: *App, bi: u32) ?struct { ch: *chart_mod.Chart, plot: Rect, s: f32 } {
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
        const o = a.pageOrigin();
        for (dg.nodes) |nd| if (std.mem.eql(u8, nd.id, id)) return .{ o[0] + ox + nd.x * k, o[1] + oy + nd.y * k };
        return null;
    }

    fn diagramPress(a: *App, bi: u32, p: [2]f32, mods: Mods) bool {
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

    fn diagramMove(a: *App, x: f32, y: f32) void {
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

    fn diagramRelease(a: *App) void {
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

    fn pg(a: *App) *page_mod.Page {
        a.page.open_chart = a.openChart();
        a.page.caret_id = if (a.rewind == null and a.sel.head.block < a.d.blocks.items.len) a.d.blocks.items[a.sel.head.block].id else 0;
        a.syncInk();
        a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
        return &a.page;
    }

    fn toPage(a: *const App, x: f32, y: f32) [2]f32 {
        const o = a.pageOrigin();
        return .{ x - o[0], y - o[1] };
    }

    fn thumbRect(a: *const App) ?Rect {
        const mx = a.maxScroll();
        if (mx < 1) return null;
        const cv = a.canvasRect();
        const top = cv.y + a.headerH() + a.u(4);
        const track = cv.h - a.headerH() - a.u(8);
        const vh = a.viewH();
        const th = @max(a.u(36), track * vh / (vh + mx));
        const y = top + (track - th) * std.math.clamp(a.scroll / mx, 0, 1);
        return .{ .x = cv.x + cv.w - a.u(11), .y = y, .w = a.u(7), .h = th };
    }

    fn barVisible(a: *const App) bool {
        if (a.drag == .thumb) return true;
        if (sys.nowMs() < a.bar_until) return true;
        const cv = a.canvasRect();
        return a.mx > cv.x + cv.w - a.u(22) and a.mx < cv.x + cv.w and a.my > a.headerH();
    }

    fn drawScrollbar(a: *App) void {
        if (a.graph_on or a.tablet) return;
        const rc = a.thumbRect() orelse return;
        if (!a.barVisible()) return;
        const near = a.drag == .thumb or (a.mx > rc.x - a.u(8) and a.mx < rc.x + rc.w + a.u(4));
        a.r.rect(rc.x, rc.y, rc.w, rc.h, a.th.fg.alpha(if (near) 0.38 else 0.2), rc.w / 2);
    }

    fn thumbPress(a: *App, x: f32, y: f32) bool {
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

    fn thumbMove(a: *App, y: f32, track: f32, th: f32) void {
        const top = a.canvasRect().y + a.headerH() + a.u(4);
        const f = std.math.clamp((y - a.thumb_grab - top) / @max(track - th, 1), 0, 1);
        a.scroll_target = f * a.maxScroll();
        a.scroll = a.scroll_target;
        a.needs_frame = true;
    }

    fn viewH(a: *const App) f32 {
        return a.height - a.headerH() - a.u(18);
    }

    fn maxScroll(a: *const App) f32 {
        return @max(0, a.page.height(a.viewH()) - a.viewH());
    }

    pub fn title(a: *App) [:0]const u8 {
        const t = a.d.title();
        const s = std.fmt.bufPrintSentinel(&a.title_buf, "{s}", .{if (a.capture) "Quick note" else if (t.len == 0) "Notes" else t[0..@min(t.len, 120)]}, 0) catch "Notes";
        return s;
    }

    // ------------------------------------------------------------ notes

    fn refilter(a: *App) void {
        a.visible.clearRetainingCapacity();
        for (a.st.notes.items, 0..) |*m, i| {
            if (a.folder) |f| if (!std.mem.eql(u8, m.folder, a.st.folders.items[f])) continue;
            if (a.search.text.items.len > 0 and !store.Store.matches(m, a.search.text.items)) continue;
            a.visible.append(a.gpa, i) catch {};
        }
        a.refreshLinks();
        a.refreshTags();
        a.lightGraph();
    }

    pub fn refilterPub(a: *App) void {
        a.refilter();
    }

    fn clearBacks(a: *App) void {
        for (a.backlinks.items) |bk| a.gpa.free(bk.ctx);
        for (a.mentions.items) |bk| a.gpa.free(bk.ctx);
        a.backlinks.clearRetainingCapacity();
        a.mentions.clearRetainingCapacity();
    }

    /// Backlinks (notes whose links name this note's title) and unlinked mentions (notes whose
    /// text names it as a whole word, without a link): the web of a research notebook.
    fn refreshLinks(a: *App) void {
        a.clearBacks();
        const cur = a.note orelse return;
        var low_buf: [256]u8 = undefined;
        const t = a.d.title();
        if (t.len == 0 or t.len > low_buf.len) return;
        for (t, 0..) |ch, k| low_buf[k] = std.ascii.toLower(ch);
        const low = low_buf[0..t.len];
        for (a.st.notes.items, 0..) |*m, i| {
            if (i == cur) continue;
            var linked = false;
            var it = std.mem.splitScalar(u8, m.links, '\n');
            while (it.next()) |l| {
                const tab = std.mem.indexOfScalar(u8, l, '\t') orelse continue;
                if (!std.mem.eql(u8, l[0..tab], low)) continue;
                linked = true;
                const ctx = a.gpa.dupe(u8, l[tab + 1 ..]) catch continue;
                a.backlinks.append(a.gpa, .{ .note = i, .ctx = ctx }) catch a.gpa.free(ctx);
                break;
            }
            if (linked or low.len < 3 or a.mentions.items.len >= 30) continue;
            var from: usize = 0;
            while (std.mem.indexOfPos(u8, m.search, from, low)) |at| : (from = at + 1) {
                const before_ok = at == 0 or !std.ascii.isAlphanumeric(m.search[at - 1]);
                const e = at + low.len;
                const after_ok = e >= m.search.len or !std.ascii.isAlphanumeric(m.search[e]);
                if (!(before_ok and after_ok)) continue;
                // the line around the mention, from the lower-cased search text
                var s0 = at;
                while (s0 > 0 and m.search[s0 - 1] != '\n' and at - s0 < 60) s0 -= 1;
                var s1 = e;
                while (s1 < m.search.len and m.search[s1] != '\n' and s1 - e < 80) s1 += 1;
                const ctx = a.gpa.dupe(u8, m.search[s0..s1]) catch break;
                a.mentions.append(a.gpa, .{ .note = i, .ctx = ctx }) catch a.gpa.free(ctx);
                break;
            }
        }
    }

    fn refreshTags(a: *App) void {
        for (a.tag_list.items) |tg| a.gpa.free(tg.name);
        a.tag_list.clearRetainingCapacity();
        for (a.st.notes.items) |*m| {
            var it = std.mem.splitScalar(u8, m.tags, '\n');
            outer: while (it.next()) |tg| {
                if (tg.len == 0) continue;
                for (a.tag_list.items) |*e| if (std.mem.eql(u8, e.name, tg)) {
                    e.count += 1;
                    continue :outer;
                };
                const name = a.gpa.dupe(u8, tg) catch continue;
                a.tag_list.append(a.gpa, .{ .name = name, .count = 1 }) catch a.gpa.free(name);
            }
        }
        std.sort.pdq(TagCount, a.tag_list.items, {}, struct {
            fn gt(_: void, x: TagCount, y: TagCount) bool {
                if (x.count != y.count) return x.count > y.count;
                return std.mem.lessThan(u8, x.name, y.name);
            }
        }.gt);
        a.refreshVault();
    }

    /// Days with writing (a note created or edited that day) and tag counts, for the
    /// "calendar notes" and "bar tags" charts.
    fn refreshVault(a: *App) void {
        a.vault_tags.clearRetainingCapacity();
        for (a.tag_list.items) |tg| a.vault_tags.append(a.gpa, .{ .name = tg.name, .count = tg.count }) catch {};
        a.vault_days.clearRetainingCapacity();
        for (a.st.notes.items) |m| {
            const d1 = chart_mod.dayOf(m.modified);
            a.vault_days.append(a.gpa, .{ d1, 1 }) catch {};
            if (m.created != 0) {
                const d0 = chart_mod.dayOf(m.created);
                if (d0 != d1) a.vault_days.append(a.gpa, .{ d0, 1 }) catch {};
            }
        }
        std.sort.pdq([2]i32, a.vault_days.items, {}, struct {
            fn lt(_: void, x: [2]i32, y: [2]i32) bool {
                return x[0] < y[0];
            }
        }.lt);
        // merge equal days
        var w: usize = 0;
        for (a.vault_days.items) |dc| {
            if (w > 0 and a.vault_days.items[w - 1][0] == dc[0]) {
                a.vault_days.items[w - 1][1] += dc[1];
            } else {
                a.vault_days.items[w] = dc;
                w += 1;
            }
        }
        a.vault_days.shrinkRetainingCapacity(w);
        a.vault.days = a.vault_days.items;
        a.vault.tags = a.vault_tags.items;
        a.vault.gen +%= 1;
        a.page.vault = &a.vault;
        a.page.images = &a.imgs;
        a.page.dir = if (a.note) |i| a.st.notes.items[i].dir else "";
        a.needs_frame = true;
    }

    /// Opens the note a link names (by title, ignoring case); a link to a note that does not
    /// exist yet creates it, so writing [[New idea]] and clicking it starts that note.
    fn followLink(a: *App, target: []const u8) void {
        const t = std.mem.trim(u8, target, " ");
        if (t.len == 0) return;
        for (a.st.notes.items, 0..) |*m, i| {
            const title_i = if (a.note == i) a.d.title() else m.title;
            if (std.ascii.eqlIgnoreCase(title_i, t)) {
                if (a.note != i) a.open(i);
                a.ensureVisible(a.note orelse i);
                return;
            }
        }
        a.newNoteTitled(t);
    }

    fn noteByDir(a: *App, dir: []const u8) ?usize {
        for (a.st.notes.items, 0..) |m, i| if (std.mem.eql(u8, m.dir, dir)) return i;
        return null;
    }

    /// Records the open note in the history (after the current place, dropping what was ahead).
    fn pushHistory(a: *App) void {
        const i = a.note orelse return;
        const dir = a.st.notes.items[i].dir;
        if (a.hist.items.len > 0 and std.mem.eql(u8, a.hist.items[a.hist_i], dir)) return;
        if (a.hist.items.len > 0) {
            for (a.hist.items[a.hist_i + 1 ..]) |h| a.gpa.free(h);
            a.hist.shrinkRetainingCapacity(a.hist_i + 1);
        }
        const d = a.gpa.dupe(u8, dir) catch return;
        a.hist.append(a.gpa, d) catch return a.gpa.free(d);
        if (a.hist.items.len > 200) {
            a.gpa.free(a.hist.orderedRemove(0));
        }
        a.hist_i = a.hist.items.len - 1;
    }

    /// Back (-1) or forward (+1) through the visited notes.
    pub fn goHistory(a: *App, dir: i32) void {
        // the open note may have been renamed since it was recorded
        if (a.note) |i| if (a.hist.items.len > 0) {
            const cur = a.st.notes.items[i].dir;
            if (!std.mem.eql(u8, a.hist.items[a.hist_i], cur)) {
                a.gpa.free(a.hist.items[a.hist_i]);
                a.hist.items[a.hist_i] = a.gpa.dupe(u8, cur) catch return;
            }
        };
        var k: i64 = @as(i64, @intCast(a.hist_i)) + dir;
        while (k >= 0 and k < a.hist.items.len) : (k += dir) {
            if (a.noteByDir(a.hist.items[@intCast(k)])) |ni| {
                a.hist_i = @intCast(k);
                a.navigating = true;
                a.open(ni);
                a.navigating = false;
                a.ensureVisible(ni);
                // open() recorded nothing new: we are moving inside the history
                return;
            }
        }
    }

    fn currentFolder(a: *const App) []const u8 {
        return if (a.folder) |f| a.st.folders.items[f] else "";
    }

    pub fn saveNow(a: *App) void {
        const i = a.note orelse return;
        // the page shows a moment of the tape, not the note
        if (a.rewind != null) return;
        if (!a.d.dirty()) return;
        a.d.breakTyping();
        const old_dir = a.gpa.dupe(u8, a.st.notes.items[i].dir) catch return;
        defer a.gpa.free(old_dir);
        _ = a.st.save(i, &a.d) catch |e| {
            std.log.err("save failed: {s}", .{@errorName(e)});
            return;
        };
        // the first save with a title renames the note's directory: keep the history pointing at it
        const new_dir = a.st.notes.items[i].dir;
        if (!std.mem.eql(u8, old_dir, new_dir)) {
            for (a.hist.items) |*h| if (std.mem.eql(u8, h.*, old_dir)) {
                const nd = a.gpa.dupe(u8, new_dir) catch continue;
                a.gpa.free(h.*);
                h.* = nd;
            };
        }
        a.tw.flush(new_dir, a.st.saved_hash);
        a.save_at = null;
        a.refreshLinks();
        a.refreshTags();
    }

    fn open(a: *App, index_in: usize) void {
        a.exitReplay(false);
        var index = index_in;
        if (a.note) |cur| if (cur != index and !a.capture and a.noteIsEmpty()) {
            const want = a.gpa.dupe(u8, a.st.notes.items[index].dir) catch return;
            defer a.gpa.free(want);
            a.st.trash(cur) catch {};
            a.note = null;
            a.refilter();
            index = a.noteByDir(want) orelse return;
        };
        a.saveNow();
        const m = &a.st.notes.items[index];
        if (a.side) |s| if (std.mem.eql(u8, s.dir, m.dir)) a.closeSide();
        const d = a.st.load(m.dir) catch |e| {
            std.log.err("cannot open {s}: {s}", .{ m.dir, @errorName(e) });
            return;
        };
        a.d.deinit();
        a.d = d;
        a.tw.attach(m.dir, a.st.loaded_hash);
        a.d.tape = if (a.cfg.tape) &a.tw else null;
        a.note = index;
        a.sweepPictures();
        a.page.reset();
        a.imgs.clear();
        a.scroll = 0;
        a.scroll_target = 0;
        const last: u32 = @intCast(a.d.blocks.items.len - 1);
        a.sel = doc.Sel.caret(.{ .block = last, .off = a.d.blocks.items[last].len() });
        a.goal_x = null;
        a.pending_style = null;
        a.needs_frame = true;
        if (!a.navigating) a.pushHistory();
        a.ink_dirty = a.d.strokes.items.len > 0;
        a.refreshLinks();
        if (a.graph_on) if (a.gv) |*g| {
            if (g.local) {
                g.markNear(@intCast(index));
                g.alpha = @max(g.alpha, 0.5);
                g.fitted = false;
            }
        };
    }

    fn noteIsEmpty(a: *const App) bool {
        if (a.note == null or a.d.strokes.items.len > 0 or a.d.blocks.items.len > 2) return false;
        for (a.d.blocks.items) |b| if (b.text.items.len > 0 or b.attrs.kind == .image or b.attrs.kind == .chart or b.attrs.kind == .table) return false;
        return true;
    }

    pub fn newNote(a: *App) void {
        if (a.noteIsEmpty() and a.rewind == null and !a.graph_on) {
            a.sel = .{};
            a.tool = .text;
            a.needs_frame = true;
            return;
        }
        a.saveNow();
        const d = doc.Doc.initEmpty(a.gpa) catch return;
        _ = a.adoptNew(d, a.currentFolder());
    }

    /// Makes `d` a new note in `folder` and opens it (the document is taken either way).
    fn adoptNew(a: *App, d_in: doc.Doc, folder: []const u8) bool {
        a.exitReplay(false);
        var d = d_in;
        const idx = a.st.create(folder, &d) catch |e| {
            std.log.err("cannot create a note: {s}", .{@errorName(e)});
            d.deinit();
            return false;
        };
        a.d.deinit();
        a.d = d;
        a.tw.attach(a.st.notes.items[idx].dir, null);
        a.d.tape = if (a.cfg.tape) &a.tw else null;
        a.note = idx;
        a.page.reset();
        a.imgs.clear();
        a.scroll = 0;
        a.scroll_target = 0;
        a.sel = .{};
        a.tool = .text;
        a.search.clear();
        a.search_focus = false;
        a.refilter();
        a.needs_frame = true;
        a.pushHistory();
        return true;
    }

    // ------------------------------------------------------------ daily notes and templates

    const templates_folder = "Templates";
    const daily_folder = "Daily";

    /// strftime of local time `s` seconds since the epoch.
    fn timeStr(buf: []u8, fmt: [*:0]const u8, s: i64) []u8 {
        var t: c.time_t = @intCast(s);
        var tm: c.struct_tm = undefined;
        _ = c.localtime_r(&t, &tm);
        const n = c.strftime(buf.ptr, buf.len, fmt, &tm);
        return buf[0..n];
    }

    /// {{date}} {{time}} {{weekday}} {{yesterday}} {{tomorrow}}, for the moment `ms`.
    fn expandTemplate(d: *doc.Doc, ms: i64) void {
        const s = @divTrunc(ms, 1000);
        d.begin(.{}, .other);
        for (d.blocks.items, 0..) |*b, bi| {
            var at: usize = 0;
            while (std.mem.indexOfPos(u8, b.text.items, at, "{{")) |open_at| {
                const close = std.mem.indexOfPos(u8, b.text.items, open_at + 2, "}}") orelse break;
                const name = std.mem.trim(u8, b.text.items[open_at + 2 .. close], " ");
                var vb: [64]u8 = undefined;
                const val: ?[]u8 = if (std.ascii.eqlIgnoreCase(name, "date")) timeStr(&vb, "%Y-%m-%d", s) else if (std.ascii.eqlIgnoreCase(name, "time")) timeStr(&vb, "%H:%M", s) else if (std.ascii.eqlIgnoreCase(name, "weekday")) timeStr(&vb, "%A", s) else if (std.ascii.eqlIgnoreCase(name, "yesterday")) timeStr(&vb, "%Y-%m-%d", s - 86400) else if (std.ascii.eqlIgnoreCase(name, "tomorrow")) timeStr(&vb, "%Y-%m-%d", s + 86400) else null;
                const v = val orelse {
                    at = close + 2;
                    continue;
                };
                const st = b.styles.items[open_at];
                d.replace(@intCast(bi), @intCast(open_at), @intCast(close + 2 - open_at), v, st) catch break;
                at = open_at + v.len;
            }
        }
        d.commit(.{});
        d.forgetHistory();
    }

    /// A new note in `folder` made from the template note `ti` (its pictures copied too), its
    /// title replaced by `title` when given.
    fn fromTemplate(a: *App, ti: usize, folder: []const u8, new_title: ?[]const u8, ms: i64) void {
        a.saveNow();
        const src_dir = a.gpa.dupe(u8, a.st.notes.items[ti].dir) catch return;
        defer a.gpa.free(src_dir);
        var d = a.st.load(src_dir) catch |e| {
            std.log.err("cannot read the template: {s}", .{@errorName(e)});
            return;
        };
        expandTemplate(&d, ms);
        if (new_title) |t| {
            d.begin(.{}, .other);
            d.replace(0, 0, d.blocks.items[0].len(), t, 0) catch {};
            d.commit(.{});
            d.forgetHistory();
        }
        // written as soon as it opens (and its directory named after its title)
        d.saved_version = d.version +% 1;
        if (!a.adoptNew(d, folder)) return;
        const dst = a.st.notes.items[a.note.?].dir;
        for (a.d.blocks.items) |b| if (b.attrs.kind == .image) {
            var pa: [4096]u8 = undefined;
            var pb: [4096]u8 = undefined;
            const from = images_mod.fileName(&pa, src_dir, b.attrs.media) catch continue;
            const to = images_mod.fileName(&pb, dst, b.attrs.media) catch continue;
            const data = sys.readFile(a.gpa, from, 256 << 20) catch continue;
            defer a.gpa.free(data);
            sys.writeAtomic(to, data) catch {};
        };
        // the caret goes to the end of the note, ready to write
        const last: u32 = @intCast(a.d.blocks.items.len - 1);
        a.sel = doc.Sel.caret(.{ .block = last, .off = a.blk(last).len() });
        a.saveNow();
        a.refreshLinks();
        a.ensureVisible(a.note.?);
    }

    fn folderIndex(a: *App, name: []const u8) ?usize {
        for (a.st.folders.items, 0..) |f, i| if (std.ascii.eqlIgnoreCase(f, name)) return i;
        return null;
    }

    fn noteTitled(a: *App, t: []const u8) ?usize {
        for (a.st.notes.items, 0..) |_, i| if (std.ascii.eqlIgnoreCase(a.noteTitle(i), t)) return i;
        return null;
    }

    /// Today's note ("2026-12-12" in Daily), made from Templates/Daily when there is one.
    fn openDaily(a: *App) void {
        if (a.graph_on) a.closeGraph();
        var db: [32]u8 = undefined;
        const ms = sys.wallMs();
        const today = timeStr(&db, "%Y-%m-%d", @divTrunc(ms, 1000));
        if (a.noteTitled(today)) |i| {
            if (a.note != i) a.open(i);
            a.ensureVisible(i);
            return;
        }
        if (a.folderIndex(daily_folder) == null) a.st.createFolder(daily_folder) catch return;
        const folder = a.st.folders.items[a.folderIndex(daily_folder).?];
        var tpl: ?usize = null;
        for (a.st.notes.items, 0..) |m, i| if (std.ascii.eqlIgnoreCase(m.folder, templates_folder) and std.ascii.eqlIgnoreCase(a.noteTitle(i), "Daily")) {
            tpl = i;
        };
        if (tpl) |ti| {
            a.fromTemplate(ti, folder, today, ms);
        } else {
            a.saveNow();
            var d = doc.Doc.initEmpty(a.gpa) catch return;
            d.blocks.items[0].text.appendSlice(a.gpa, today) catch {};
            d.blocks.items[0].styles.appendNTimes(a.gpa, 0, today.len) catch {};
            _ = d.insertBlock(1, .{}, "") catch {};
            d.forgetHistory();
            d.saved_version = d.version +% 1;
            if (!a.adoptNew(d, folder)) return;
            a.sel = doc.Sel.caret(.{ .block = 1, .off = 0 });
            a.saveNow();
        }
        a.folder = a.folderIndex(daily_folder);
        a.refilter();
        a.ensureVisible(a.note.?);
    }

    /// The nearest daily note before (dir < 0) or after the open one.
    fn stepDaily(a: *App, dir: i32) void {
        const cur = a.d.title();
        if (!isDate(cur)) return;
        var best: ?usize = null;
        for (a.st.notes.items, 0..) |_, i| {
            const t = a.noteTitle(i);
            if (!isDate(t) or a.note == i) continue;
            const ord = std.mem.order(u8, t, cur);
            if ((dir < 0 and ord != .lt) or (dir > 0 and ord != .gt)) continue;
            if (best) |b| {
                const o2 = std.mem.order(u8, t, a.noteTitle(b));
                if ((dir < 0 and o2 == .gt) or (dir > 0 and o2 == .lt)) best = i;
            } else best = i;
        }
        const i = best orelse return;
        a.open(i);
        a.ensureVisible(i);
    }

    fn isDate(t: []const u8) bool {
        if (t.len != 10 or t[4] != '-' or t[7] != '-') return false;
        for (t, 0..) |ch, k| if (k != 4 and k != 7 and !std.ascii.isDigit(ch)) return false;
        return true;
    }

    /// Picks a template; with none yet, starts one in Templates.
    fn chooseTemplate(a: *App) void {
        for (a.st.notes.items) |m| if (std.ascii.eqlIgnoreCase(m.folder, templates_folder)) return a.openQuick(.template);
        a.saveNow();
        if (a.folderIndex(templates_folder) == null) a.st.createFolder(templates_folder) catch return;
        const folder = a.st.folders.items[a.folderIndex(templates_folder).?];
        var d = doc.Doc.initEmpty(a.gpa) catch return;
        _ = d.insertBlock(1, .{}, "Write the template here. {{date}}, {{time}}, {{weekday}}, {{yesterday}} and {{tomorrow}} fill in when it is used. A template titled Daily shapes each day's note.") catch {};
        d.forgetHistory();
        if (!a.adoptNew(d, folder)) return;
        a.folder = a.folderIndex(templates_folder);
        a.refilter();
    }

    fn deleteNote(a: *App) void {
        const i = a.note orelse return;
        a.saveNow();
        a.st.trash(i) catch |e| {
            std.log.err("cannot move to trash: {s}", .{@errorName(e)});
            return;
        };
        a.note = null;
        a.refilter();
        if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
    }

    fn changed(a: *App) void {
        a.ink_dirty = true;
        a.save_at = sys.nowMs() + 700;
        a.needs_frame = true;
        a.blink_epoch = sys.nowMs();
        // keep the list entry fresh for the title shown in the sidebar
    }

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
        if (!a.focused or a.tool != .text or a.search_focus) return false;
        const t = sys.nowMs() - a.blink_epoch;
        if (t < 530 or t > 30_000) return true;
        return @mod(@divTrunc(t, 530), 2) == 0;
    }

    // ------------------------------------------------------------ drawing

    fn text(a: *App, s: []const u8, x: f32, baseline: f32, file: u32, size: f32, col: Color, max_w: ?f32) f32 {
        a.line.set(a.fonts, s, file, size);
        var glyphs = a.line.glyphs.items;
        if (max_w) |mw| if (a.line.width > mw) {
            glyphs = glyphs[0..a.line.fit(mw - size * 0.8)];
            a.fonts.draw(a.r, glyphs, x, baseline, col);
            var dots: font.Line = .{};
            defer dots.deinit(a.gpa);
            dots.set(a.fonts, "…", file, size);
            const end = if (glyphs.len > 0) glyphs[glyphs.len - 1].x + glyphs[glyphs.len - 1].adv else 0;
            a.fonts.draw(a.r, dots.glyphs.items, x + end, baseline, col);
            return mw;
        };
        a.fonts.draw(a.r, glyphs, x, baseline, col);
        return a.line.width;
    }

    fn dropLabelCache(a: *App) void {
        var it = a.label_cache.valueIterator();
        while (it.next()) |l| l.deinit(a.gpa);
        a.label_cache.clearRetainingCapacity();
    }

    fn cachedLine(a: *App, s: []const u8, file: u32, size: f32) ?*const font.Line {
        var h = std.hash.Wyhash.init(a.fonts.generation);
        h.update(s);
        h.update(std.mem.asBytes(&file));
        h.update(std.mem.asBytes(&size));
        const lk = h.final();
        if (a.label_cache.getPtr(lk)) |l| return l;
        if (a.label_cache.count() >= 8192) a.dropLabelCache();
        const gop = a.label_cache.getOrPut(a.gpa, lk) catch return null;
        gop.value_ptr.* = .{};
        gop.value_ptr.set(a.fonts, s, file, size);
        return gop.value_ptr;
    }

    fn textW(a: *App, s: []const u8, file: u32, size: f32) f32 {
        a.line.set(a.fonts, s, file, size);
        return a.line.width;
    }

    /// Lays out and draws one frame into the current GL target.
    pub fn frame(a: *App, w: f32, h: f32, scale: f32) void {
        a.width = w;
        a.height = h;
        a.scale = scale;
        a.needs_frame = false;
        a.anim = false;
        const r = a.r;
        r.begin(@intFromFloat(w), @intFromFloat(h));

        a.page.vault = &a.vault;
        a.page.open_chart = a.openChart();
        a.page.caret_id = if (a.rewind == null and a.sel.head.block < a.d.blocks.items.len) a.d.blocks.items[a.sel.head.block].id else 0;
        a.page.sync(&a.eng, &a.d, a.columnW(), a.pageScale());
        a.page.extra_h = a.backHeight();
        // smooth scrolling toward the target
        a.scroll_target = std.math.clamp(a.scroll_target, 0, a.maxScroll());
        if (@abs(a.scroll_target - a.scroll) > 0.5) {
            a.scroll += (a.scroll_target - a.scroll) * 0.35;
            a.anim = true;
        } else a.scroll = a.scroll_target;

        if (!a.graph_on) a.prefetchPages();
        if (a.graph_on) a.drawGraph() else a.drawCanvas();
        a.drawSide();
        if (a.sidebar) a.drawSidebar();
        if (a.rewind != null and !a.graph_on) {
            a.drawRewindBar();
        } else if (!a.graph_on) {
            a.drawNibPreview();
            if (!a.tablet) a.drawPalette();
            if (a.brush_card and !a.tablet) a.drawBrushCard();
            if (a.ring != null) a.drawRing();
        }
        if (a.tablet) a.drawTabletExit() else if (!a.capture) a.drawHeadButtons();
        if (!a.graph_on and a.find != null) a.drawFindBar();
        a.slashSync();
        if (a.menu != null) a.drawMenu();
        if (a.quick != null) a.drawQuick();
        if (a.panel != .none) a.drawPanel();
        a.drawFmtBar();
        a.drawLinkPeek();
        a.drawContext();
        a.drawChip();
        a.drawNoteDrag();
        a.drawToast();
        a.drawTips();

        a.fonts.upload(r);
        r.flush(a.th.bg);
        a.imgs.endFrame();
    }

    /// Ruled lines, dots or squares under the writing (Settings: Paper). They scroll with the
    /// page and run a little past the text column, where the pen often goes.
    fn drawPaper(a: *App, v: page_mod.Page.View) void {
        if (a.cfg.paper == .plain or a.graph_on) return;
        const r = a.r;
        const gap = a.u(26);
        const x0 = @max(v.clip.x, v.ox - a.u(40));
        const x1 = @min(v.clip.x + v.clip.w, v.ox + a.page.width + a.u(40));
        const col = a.th.surface1.alpha(if (a.th.paper) 0.9 else 0.55);
        // first line below the title: the page's own y, so lines move with it
        var py = @ceil(v.y0 / gap) * gap;
        while (py < v.y1) : (py += gap) {
            const y = @round(v.oy + py);
            switch (a.cfg.paper) {
                .lines => r.rect(x0, y, x1 - x0, 1, col, 0),
                .grid => r.rect(x0, y, x1 - x0, 1, col.alpha(0.6), 0),
                .dots => {
                    var x = v.ox + @ceil((x0 - v.ox) / gap) * gap;
                    while (x < x1) : (x += gap) r.rect(@round(x) - 1, y - 1, 2.2, 2.2, col.alpha(1.4), 1.1);
                },
                .plain, .iso_dots, .iso_grid => {},
            }
        }
        if (a.cfg.paper == .iso_dots or a.cfg.paper == .iso_grid) {
            const w = gap * 0.8660254;
            var k: i32 = @intFromFloat(@floor((x0 - v.ox) / w));
            const k1: i32 = @intFromFloat(@ceil((x1 - v.ox) / w));
            if (a.cfg.paper == .iso_dots) {
                while (k <= k1) : (k += 1) {
                    const x = v.ox + @as(f32, @floatFromInt(k)) * w;
                    const off: f32 = if (@mod(k, 2) == 0) 0 else gap / 2;
                    var yy = @floor(v.y0 / gap) * gap + off;
                    while (yy < v.y1) : (yy += gap) r.rect(@round(x) - 1, @round(v.oy + yy) - 1, 2.2, 2.2, col.alpha(1.4), 1.1);
                }
            } else {
                a.gverts.clearRetainingCapacity();
                while (k <= k1) : (k += 1) {
                    const x = v.ox + @as(f32, @floatFromInt(k)) * w;
                    a.gverts.appendSlice(a.gpa, &.{ .{ x, v.clip.y }, .{ x, v.clip.y + v.clip.h } }) catch return;
                }
                const t30: f32 = 0.57735027;
                const span = (x1 - x0) * t30;
                for ([_]f32{ 1, -1 }) |sg| {
                    var n = @floor((v.y0 - span) / gap) * gap;
                    while (n < v.y1 + span) : (n += gap) {
                        const ya = v.oy + n + sg * (x0 - v.ox) * t30;
                        const yb = v.oy + n + sg * (x1 - v.ox) * t30;
                        a.gverts.appendSlice(a.gpa, &.{ .{ x0, ya }, .{ x1, yb } }) catch return;
                    }
                }
                r.streamLines(a.gverts.items, col.alpha(0.6));
            }
        }
        if (a.cfg.paper == .grid) {
            var x = v.ox + @ceil((x0 - v.ox) / gap) * gap;
            while (x < x1) : (x += gap) r.rect(@round(x), v.clip.y, 1, v.clip.h, col.alpha(0.6), 0);
        }
    }

    fn drawCanvas(a: *App) void {
        const r = a.r;
        const cv = a.canvasRect();
        const th = &a.th;
        const o = a.pageOrigin();
        const top = cv.y + a.headerH();
        const view: page_mod.Page.View = .{
            .ox = o[0],
            .oy = o[1],
            .y0 = top - o[1],
            .y1 = cv.y + cv.h - o[1],
            .clip = .{ .x = cv.x, .y = top, .w = cv.w, .h = cv.h - top },
            .mouse = .{ a.mx, a.my },
        };
        a.drawPaper(view);
        a.drawFindHits(view);
        a.page.draw(r, a.fonts, &a.d, th, view, a.sel, a.caretOn() and a.rewind == null);
        if (a.rewind != null) a.drawRewindStroke(view);
        a.drawLasso(o);
        a.drawShapeHandles(o);
        a.drawFoldMarks(o);
        a.drawSpace(o);
        a.drawLaser(o);
        if (a.tool == .text and a.d.blocks.items[a.sel.head.block].attrs.kind == .image) {
            const rc = a.pg().imageRect(&a.d, a.sel.head.block);
            const k = a.u(2.5);
            r.clip(view.clip);
            r.border(.{ .x = o[0] + rc.x - k, .y = o[1] + rc.y - k, .w = rc.w + 2 * k, .h = rc.h + 2 * k }, th.bg.alpha(0), th.ink(.accent), a.u(2), a.u(10));
            r.clip(null);
        }

        // the stroke being drawn right now
        if (a.builder.active and a.builder.points.items.len > 0) {
            r.clip(view.clip);
            ink.mesh(a.gpa, a.builder.points.items, a.builder.width, a.builder.tool, &a.page.verts) catch {};
            const p = a.builder.origin;
            const bt = a.builder.tool;
            const paper = a.page.paperAt(&a.d, p[1] + a.builder.points.items[0].y);
            r.streamMesh(a.page.verts.items, o[0] + p[0], o[1] + p[1], 1, page_mod.paperInk(th, if (bt == .marker) a.marker_color else a.color, bt, paper), page_mod.inkFill(bt));
            r.clip(null);
        }

        a.drawSpelling(view);
        a.drawBacklinks(view);
        a.drawEmptyHint();
        a.drawScrollbar();

        // header: the note's date, quiet
        const hh = a.headerH();
        if (a.scroll > 1) r.rect(cv.x, top - 1, cv.w, 1, th.surface1.alpha(0.6), 0);
        if (a.note != null and !a.tablet) {
            const i = a.note.?;
            var buf: [64]u8 = undefined;
            const date = if (a.capture) "Quick note · Ctrl Enter or Esc files it" else formatDate(&buf, a.st.notes.items[i].modified, true);
            const f = a.fonts.fileForWeight(.sans, .regular);
            const sz = a.u(10.5);
            const tw = a.textW(date, f, sz);
            const dx = cv.x + (cv.w - tw) / 2;
            if (a.capture or dx + tw + a.u(10) < a.headBtnRect(0).x) _ = a.text(date, dx, cv.y + hh * 0.5 + sz * 0.36, f, sz, th.dim, null);
        }
        if (a.tablet or a.capture) return;
        // header buttons: sidebar toggle (left), new note (right)
        a.icon(.sidebar, cv.x + a.u(10), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.toggleRect()));
        a.icon(.compose, cv.x + cv.w - a.u(32), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.newRect()));
    }

    fn backRowH(a: *const App) f32 {
        return @round(a.u(44));
    }

    /// Height of the backlinks area under the note (0 when nothing links here).
    fn backHeight(a: *const App) f32 {
        const nb = a.backlinks.items.len;
        const nm = a.mentions.items.len;
        if (nb + nm == 0) return 0;
        var h = a.u(48);
        if (nb > 0) h += a.u(30) + @as(f32, @floatFromInt(nb)) * a.backRowH();
        if (nm > 0) h += a.u(30) + @as(f32, @floatFromInt(nm)) * a.backRowH();
        return h;
    }

    /// Notes that link here, then notes that name this one without linking: click to go.
    fn spellReady(a: *App) ?*spell_mod.Speller {
        if (!a.cfg.spell or !a.speller_ready) return null;
        if (a.speller.h == null) return null;
        return &a.speller;
    }

    fn wordAt(a: *App, bi: u32, off: u32) ?[2]u32 {
        const b = a.blk(bi);
        const t = b.text.items;
        if (off > t.len) return null;
        var s = off;
        while (s > 0 and spell_mod.isWordByte(t[s - 1])) s -= 1;
        var e = off;
        while (e < t.len and spell_mod.isWordByte(t[e])) e += 1;
        while (s < e and t[s] == '\'') s += 1;
        while (e > s and t[e - 1] == '\'') e -= 1;
        if (e <= s) return null;
        return .{ s, e };
    }

    fn checkable(a: *App, bi: u32, s: u32, e: u32) bool {
        const b = a.blk(bi);
        const t = b.text.items;
        const skip_mask = font.Style.bits(.{ .code = true, .link = true });
        for (b.styles.items[s..e]) |st| if (st & skip_mask != 0) return false;
        if (s > 0 and (t[s - 1] == '#' or t[s - 1] == '@' or t[s - 1] == '/' or t[s - 1] == '.' or t[s - 1] == '_')) return false;
        if (e < t.len and (t[e] == '/' or t[e] == '_' or (t[e] == '.' and e + 1 < t.len and std.ascii.isAlphanumeric(t[e + 1])))) return false;
        var upper: u32 = 0;
        for (t[s..e]) |ch| {
            if (std.ascii.isDigit(ch)) return false;
            if (std.ascii.isUpper(ch)) upper += 1;
        }
        if (upper > 1) return false;
        if (a.sel.empty() and a.sel.head.block == bi and a.sel.head.off >= s and a.sel.head.off <= e and a.tool == .text) return false;
        return true;
    }

    fn drawSpelling(a: *App, v: page_mod.Page.View) void {
        const sp = a.spellReady() orelse return;
        if (a.rewind != null) return;
        const p = a.pg();
        if (p.tops.items.len != a.d.blocks.items.len + 1) return;
        var rects: std.ArrayList(Rect) = .empty;
        defer rects.deinit(a.gpa);
        const col = a.th.red.alpha(0.85);
        a.r.clip(v.clip);
        defer a.r.clip(null);
        for (a.d.blocks.items, 0..) |*b, i| {
            if (p.tops.items[i + 1] < v.y0) continue;
            if (p.tops.items[i] > v.y1) break;
            switch (b.attrs.kind) {
                .p, .h1, .h2, .h3, .bullet, .number, .check, .quote => {},
                else => continue,
            }
            if (p.lay(b).fold) continue;
            const t = b.text.items;
            var k: usize = 0;
            while (k < t.len) {
                if (!spell_mod.isWordByte(t[k]) or t[k] == '\'') {
                    k += 1;
                    continue;
                }
                const w = a.wordAt(@intCast(i), @intCast(k)) orelse {
                    k += 1;
                    continue;
                };
                k = w[1] + 1;
                if (!a.checkable(@intCast(i), w[0], w[1])) continue;
                if (sp.correct(t[w[0]..w[1]])) continue;
                rects.clearRetainingCapacity();
                p.rangeRects(&a.d, @intCast(i), w[0], w[1], &rects, false);
                for (rects.items) |rc| {
                    var x = v.ox + rc.x;
                    const y = v.oy + rc.y + rc.h - a.u(2.5);
                    while (x < v.ox + rc.x + rc.w - a.u(1)) : (x += a.u(3.5)) a.r.rect(x, y, a.u(2), a.u(2), col, a.u(1));
                }
            }
        }
    }

    fn drawBacklinks(a: *App, v: page_mod.Page.View) void {
        a.back_rows.clearRetainingCapacity();
        if (a.backlinks.items.len + a.mentions.items.len == 0) return;
        const r = a.r;
        const th = &a.th;
        r.clip(v.clip);
        defer r.clip(null);
        const x = v.ox;
        const w = a.columnW();
        var y = v.oy + @max(a.page.text_h, a.page.ink_bottom) + a.u(36);
        r.rect(x, @round(y), w, 1, th.surface1.alpha(0.9), 0);
        y += a.u(12);
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_semi = a.fonts.fileForWeight(.sans, .semibold);
        const lists = [_]struct { name: []const u8, items: []const Back }{
            .{ .name = "Linked mentions", .items = a.backlinks.items },
            .{ .name = "Unlinked mentions", .items = a.mentions.items },
        };
        for (lists) |list| {
            if (list.items.len == 0) continue;
            var hb: [64]u8 = undefined;
            const head = std.fmt.bufPrint(&hb, "{s}  {d}", .{ list.name, list.items.len }) catch list.name;
            _ = a.text(head, x, y + a.u(18), f_semi, a.u(10.5), th.dim, null);
            y += a.u(30);
            for (list.items) |bk| {
                const row: Rect = .{ .x = x - a.u(8), .y = y, .w = w + a.u(16), .h = a.backRowH() - a.u(4) };
                if (y > v.clip.y + v.clip.h) break;
                if (a.hover(row)) r.rectR(row, th.surface.alpha(0.9), a.u(8));
                a.back_rows.append(a.gpa, .{ .rc = row, .note = bk.note }) catch {};
                _ = a.text(a.noteTitle(bk.note), x, y + a.u(16), f_semi, a.u(12), th.fg, w);
                _ = a.text(bk.ctx, x, y + a.u(33), f_reg, a.u(11), th.subtext, w);
                y += a.backRowH();
            }
        }
    }

    // ------------------------------------------------------------ graph view

    /// Where the graph's pins live: a file in the notes folder, so they travel with the notes.
    fn pinsPath(a: *const App, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "{s}/.graph-pins", .{a.st.root}) catch "";
    }

    fn savePins(a: *App) void {
        const g = &(a.gv orelse return);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(a.gpa);
        g.writePins(&out) catch return;
        var pb: [1024]u8 = undefined;
        sys.writeAtomic(a.pinsPath(&pb), out.items) catch {};
    }

    fn openGraph(a: *App, local: bool) void {
        a.saveNow();
        a.closeQuick();
        if (a.gv == null) {
            a.gv = .{ .gpa = a.gpa };
            var pb: [1024]u8 = undefined;
            if (sys.readFile(a.gpa, a.pinsPath(&pb), 1 << 20)) |data| {
                defer a.gpa.free(data);
                a.gv.?.readPins(data);
            } else |_| {}
        }
        const g = &a.gv.?;
        const was_local = g.local;
        g.local = local;
        a.rebuildGraph();
        if (!a.graph_on or was_local != local) g.fitted = false;
        a.graph_on = true;
        a.drag = .none;
        a.needs_frame = true;
    }

    fn closeGraph(a: *App) void {
        if (a.gv) |*g| g.keep(&a.st);
        a.graph_on = false;
        a.drag = .none;
        defer a.importInbox();
        a.needs_frame = true;
    }

    fn rebuildGraph(a: *App) void {
        const g = &a.gv.?;
        const n = a.st.notes.items.len;
        const titles = a.gpa.alloc([]u8, n) catch return;
        var made: usize = 0;
        defer {
            for (titles[0..made]) |t| a.gpa.free(t);
            a.gpa.free(titles);
        }
        for (0..n) |i| {
            const t = a.noteTitle(i);
            titles[i] = a.gpa.alloc(u8, t.len) catch return;
            made += 1;
            for (t, 0..) |ch, k| titles[i][k] = std.ascii.toLower(ch);
        }
        g.build(&a.st, @ptrCast(titles)) catch return;
        g.markNear(if (a.note) |i| @intCast(i) else null);
        a.lightGraph();
        // settle most of the layout before the first frame (about 8 ms at most), then let the
        // rest play out as a short animation
        const t0 = sys.nowNs();
        var k: u32 = 0;
        while (k < 400 and g.alpha > 0.08 and sys.nowNs() - t0 < 8_000_000) : (k += 1) _ = g.step();
    }

    /// Search dims the notes that do not match.
    fn lightGraph(a: *App) void {
        const g = if (a.gv) |*x| x else return;
        const filtering = a.search.text.items.len > 0 or a.folder != null;
        var on = a.gpa.alloc(bool, a.st.notes.items.len) catch return;
        defer a.gpa.free(on);
        @memset(on, !filtering);
        if (filtering) for (a.visible.items) |vi| {
            if (vi < on.len) on[vi] = true;
        };
        for (g.nodes.items, 0..) |*nd, i| {
            if (nd.note) |ni| {
                nd.lit = ni < on.len and on[ni];
            } else {
                nd.lit = !filtering;
                for (g.neighbours(@intCast(i))) |nb| if (g.nodes.items[nb].note) |ni| if (ni < on.len and on[ni]) {
                    nd.lit = true;
                };
            }
        }
    }

    fn graphArea(a: *const App) Rect {
        const cv = a.canvasRect();
        const hh = a.headerH();
        return .{ .x = cv.x, .y = cv.y + hh, .w = cv.w, .h = cv.h - hh };
    }

    fn toScreen(a: *const App, g: *const graph_mod.Graph, wx: f32, wy: f32) [2]f32 {
        const ar = a.graphArea();
        const k = g.zoom * a.u(1);
        return .{ (wx - g.cam_x) * k + ar.x + ar.w / 2, (wy - g.cam_y) * k + ar.y + ar.h / 2 };
    }

    pub fn graphNodePub(a: *App, name: []const u8) ?[2]f32 {
        const g = &(a.gv orelse return null);
        for (g.nodes.items) |nd| if (nd.note) |ni| if (std.mem.eql(u8, a.noteTitle(ni), name)) return a.toScreen(g, nd.x, nd.y);
        return null;
    }

    fn toWorld(a: *const App, g: *const graph_mod.Graph, sx: f32, sy: f32) [2]f32 {
        const ar = a.graphArea();
        const k = g.zoom * a.u(1);
        return .{ (sx - ar.x - ar.w / 2) / k + g.cam_x, (sy - ar.y - ar.h / 2) / k + g.cam_y };
    }

    fn nodeAt(a: *const App, x: f32, y: f32) ?u32 {
        const g = &(a.gv orelse return null);
        var best: ?u32 = null;
        var best_d: f32 = std.math.inf(f32);
        const k = g.zoom * a.u(1);
        for (g.nodes.items, 0..) |*nd, i| {
            if (!nd.near) continue;
            const p = a.toScreen(g, nd.x, nd.y);
            const d = @sqrt((p[0] - x) * (p[0] - x) + (p[1] - y) * (p[1] - y));
            const reach = @max(nd.radius() * k, a.u(5)) + a.u(4);
            if (d < reach and d < best_d) {
                best_d = d;
                best = @intCast(i);
            }
        }
        return best;
    }

    fn graphMove(a: *App, x: f32, y: f32) void {
        const g = &a.gv.?;
        const dx = x - g.last_x;
        const dy = y - g.last_y;
        g.last_x = x;
        g.last_y = y;
        switch (a.drag) {
            .graph_node => {
                g.moved += @abs(dx) + @abs(dy);
                const nd = &g.nodes.items[g.drag.?];
                const w = a.toWorld(g, x, y);
                nd.x = w[0];
                nd.y = w[1];
                if (g.moved > 3) g.alpha = @max(g.alpha, 0.25);
            },
            .graph_pan => {
                g.moved += @abs(dx) + @abs(dy);
                g.user_cam = true;
                const k = g.zoom * a.u(1);
                g.cam_x -= dx / k;
                g.cam_y -= dy / k;
            },
            else => g.hover = if (a.graphArea().contains(x, y) and x >= a.sidebarW()) a.nodeAt(x, y) else null,
        }
    }

    fn graphPress(a: *App, x: f32, y: f32) void {
        const g = &a.gv.?;
        // header switches
        for (a.graphButtons(), 0..) |rc, i| if (rc.contains(x, y)) {
            switch (i) {
                0 => a.openGraph(!g.local),
                1 => {
                    g.show_tags = !g.show_tags;
                    a.rebuildGraph();
                    g.user_cam = false;
                },
                else => g.fitted = false,
            }
            return;
        };
        if (!a.graphArea().contains(x, y)) return;
        g.last_x = x;
        g.last_y = y;
        g.moved = 0;
        if (a.nodeAt(x, y)) |ni| {
            g.drag = ni;
            g.nodes.items[ni].fixed = true;
            a.drag = .graph_node;
        } else a.drag = .graph_pan;
    }

    fn graphRelease(a: *App, mods: Mods) void {
        const g = &a.gv.?;
        const was = a.drag;
        a.drag = .none;
        if (was != .graph_node) return;
        const ni = g.drag orelse return;
        g.drag = null;
        const nd = &g.nodes.items[ni];
        // dragged somewhere: it stays there (saved); Alt+click lets it float again
        if (g.moved > 4) {
            g.pin(&a.st, ni, true);
            a.savePins();
            return;
        }
        nd.fixed = nd.pinned;
        if (mods.alt) {
            if (nd.pinned) {
                g.pin(&a.st, ni, false);
                a.savePins();
                g.alpha = @max(g.alpha, 0.3);
            }
            return;
        }
        // a click: a note opens (Ctrl keeps the graph, centred on it); a tag filters the notes
        if (nd.note) |note| {
            g.keep(&a.st);
            if (mods.ctrl) {
                if (a.note != note) a.open(note);
                g.local = true;
                g.markNear(@intCast(note));
                g.fitted = false;
                g.alpha = @max(g.alpha, 0.5);
            } else {
                a.closeGraph();
                if (a.note != note) a.open(note);
                a.ensureVisible(note);
            }
        } else if (nd.tag) |t| {
            const tag = a.gpa.dupe(u8, t) catch return;
            defer a.gpa.free(tag);
            if (std.ascii.eqlIgnoreCase(a.search.text.items, tag)) a.search.clear() else {
                a.search.clear();
                a.search.insert(a.gpa, tag);
            }
            a.refilter();
        }
    }

    fn graphZoom(a: *App, x: f32, y: f32, f: f32) void {
        const g = &a.gv.?;
        const before = a.toWorld(g, x, y);
        g.zoom = std.math.clamp(g.zoom * f, 0.08, 6);
        g.user_cam = true;
        const after = a.toWorld(g, x, y);
        g.cam_x += before[0] - after[0];
        g.cam_y += before[1] - after[1];
        a.needs_frame = true;
    }

    fn graphKey(a: *App, sym: u32, m: Mods) void {
        const g = &a.gv.?;
        if (m.ctrl or m.alt) return;
        const ar = a.graphArea();
        switch (sym) {
            c.XKB_KEY_Escape => a.closeGraph(),
            c.XKB_KEY_l => a.openGraph(!g.local),
            c.XKB_KEY_t => {
                g.show_tags = !g.show_tags;
                a.rebuildGraph();
                g.user_cam = false;
            },
            c.XKB_KEY_f, c.XKB_KEY_0 => g.fitted = false,
            c.XKB_KEY_plus, c.XKB_KEY_equal => a.graphZoom(ar.x + ar.w / 2, ar.y + ar.h / 2, 1.25),
            c.XKB_KEY_minus => a.graphZoom(ar.x + ar.w / 2, ar.y + ar.h / 2, 0.8),
            c.XKB_KEY_Return => if (a.note) |ni| {
                a.closeGraph();
                a.ensureVisible(ni);
            },
            else => {},
        }
    }

    /// "Local", "Tags" and "Fit" in the header.
    fn graphButtons(a: *App) [3]Rect {
        const cv = a.canvasRect();
        const hh = a.headerH();
        const f = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(10.5);
        const names = [_][]const u8{ "Local", "Tags", "Fit" };
        var out: [3]Rect = undefined;
        var x = a.headBtnRect(0).x - a.u(8);
        var i: usize = names.len;
        while (i > 0) {
            i -= 1;
            const w = a.textW(names[i], f, sz) + a.u(18);
            x -= w + a.u(4);
            out[i] = .{ .x = x, .y = cv.y + (hh - a.u(22)) / 2, .w = w, .h = a.u(22) };
        }
        return out;
    }

    fn edgeQuad(out: *std.ArrayList([2]f32), gpa: std.mem.Allocator, p: [2]f32, q: [2]f32, w: f32) void {
        const dx = q[0] - p[0];
        const dy = q[1] - p[1];
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 0.5) return;
        const nx = -dy / len * w / 2;
        const ny = dx / len * w / 2;
        out.appendSlice(gpa, &.{
            .{ p[0] + nx, p[1] + ny }, .{ p[0] - nx, p[1] - ny }, .{ q[0] + nx, q[1] + ny },
            .{ q[0] + nx, q[1] + ny }, .{ p[0] - nx, p[1] - ny }, .{ q[0] - nx, q[1] - ny },
        }) catch {};
    }

    fn drawGraph(a: *App) void {
        const tdraw0 = sys.nowNs();
        defer gtrace_draw += sys.nowNs() - tdraw0;
        const r = a.r;
        const th = &a.th;
        const g = &a.gv.?;
        const cv = a.canvasRect();
        const ar = a.graphArea();
        const hh = a.headerH();
        const tg0 = sys.nowNs();
        const moving = g.step();
        gtrace_step += sys.nowNs() - tg0;
        if (moving) a.anim = true;
        if (!g.fitted) {
            g.fit(ar.w / a.u(1), ar.h / a.u(1));
            g.fitted = true;
            g.user_cam = false;
        } else if (moving and !g.user_cam) g.fitSmooth(ar.w / a.u(1), ar.h / a.u(1), 0.2);
        const k = g.zoom * a.u(1);
        r.clip(ar);
        // focus: the hovered node (or the one being dragged) and its neighbours
        const focus: ?u32 = g.drag orelse g.hover;
        const lit_hi = a.gpa.alloc(bool, g.nodes.items.len) catch {
            r.clip(null);
            return;
        };
        defer a.gpa.free(lit_hi);
        @memset(lit_hi, false);
        if (focus) |f| {
            lit_hi[f] = true;
            for (g.neighbours(f)) |nb| lit_hi[nb] = true;
        }
        // edges, in two batches: quiet and focused
        a.gverts.clearRetainingCapacity();
        a.gverts_hi.clearRetainingCapacity();
        const ew = @max(1, a.u(0.8) * @min(g.zoom, 1.6));
        for (g.edges.items) |e| {
            const p = &g.nodes.items[e[0]];
            const q = &g.nodes.items[e[1]];
            if (!p.near or !q.near) continue;
            const ps = a.toScreen(g, p.x, p.y);
            const qs = a.toScreen(g, q.x, q.y);
            if (@max(ps[0], qs[0]) < ar.x or @min(ps[0], qs[0]) > ar.x + ar.w or @max(ps[1], qs[1]) < ar.y or @min(ps[1], qs[1]) > ar.y + ar.h) continue;
            const hi = focus != null and (e[0] == focus.? or e[1] == focus.?);
            if (hi) edgeQuad(&a.gverts_hi, a.gpa, ps, qs, ew * 1.6) else a.gverts.appendSlice(a.gpa, &.{ ps, qs }) catch {};
        }
        const dim_all = focus != null;
        r.streamLines(a.gverts.items, th.subtext.alpha(if (dim_all) 0.12 else 0.3));
        r.streamMesh(a.gverts_hi.items, 0, 0, 1, th.ink(.accent).alpha(0.75), .solid);
        // nodes
        for (g.nodes.items, 0..) |*nd, i| {
            if (!nd.near) continue;
            const p = a.toScreen(g, nd.x, nd.y);
            const rad = @max(nd.radius() * k, a.u(2.5));
            if (p[0] + rad < ar.x or p[0] - rad > ar.x + ar.w or p[1] + rad < ar.y or p[1] - rad > ar.y + ar.h) continue;
            var col = if (nd.note == null) th.ink(.accent) else if (nd.color == .ink) th.subtext else th.ink(nd.color);
            var alpha: f32 = 1;
            if (!nd.lit) alpha = 0.18;
            if (dim_all and !lit_hi[i]) alpha *= 0.3;
            col = col.alpha(alpha);
            const current = nd.note != null and a.note == nd.note.?;
            if (nd.note == null) {
                // tags: a hollow ring
                r.border(.{ .x = p[0] - rad, .y = p[1] - rad, .w = rad * 2, .h = rad * 2 }, th.bg, col, @max(1.5, rad * 0.3), rad);
            } else r.rect(p[0] - rad, p[1] - rad, rad * 2, rad * 2, col, rad);
            // pinned: a small pin dot above the node
            if (nd.pinned) r.rect(p[0] - a.u(1.6), p[1] - rad - a.u(4.5), a.u(3.2), a.u(3.2), th.fg.alpha(0.7 * alpha), a.u(1.6));
            if (current) {
                const rr = rad + a.u(3);
                r.border(.{ .x = p[0] - rr, .y = p[1] - rr, .w = rr * 2, .h = rr * 2 }, th.bg.alpha(0), th.ink(.accent).alpha(alpha), a.u(1.5), rr);
            }
        }
        // labels: fade in with zoom; always for the focus, its neighbours and the open note
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const zoom_alpha = std.math.clamp((g.zoom - 0.55) / 0.35, 0, 1);
        const sz = a.u(10) * std.math.clamp(g.zoom, 0.85, 1.25);
        for (g.nodes.items, 0..) |*nd, i| {
            if (!nd.near) continue;
            const current = nd.note != null and a.note == nd.note.?;
            const strong = lit_hi[i] or current;
            var alpha = if (strong) 1 else zoom_alpha;
            if (!nd.lit) alpha *= 0.3;
            if (dim_all and !lit_hi[i]) alpha *= 0.25;
            if (alpha < 0.03) continue;
            const p = a.toScreen(g, nd.x, nd.y);
            if (p[0] < ar.x - a.u(80) or p[0] > ar.x + ar.w + a.u(80) or p[1] < ar.y - a.u(20) or p[1] > ar.y + ar.h + a.u(20)) continue;
            const name = if (nd.tag) |t| t else a.noteTitle(nd.note.?);
            const label = if (name.len == 0) "Untitled" else name;
            const f = if (focus != null and focus.? == i) f_med else f_reg;
            const max_w = a.u(150);
            const rad = @max(nd.radius() * k, a.u(2.5));
            const lcol = (if (strong) th.fg else th.subtext).alpha(alpha);
            if (a.cachedLine(label, f, sz)) |ln| if (ln.width <= max_w) {
                a.fonts.draw(a.r, ln.glyphs.items, p[0] - ln.width / 2, p[1] + rad + sz * 1.25, lcol);
                continue;
            };
            const w = @min(a.textW(label, f, sz), max_w);
            _ = a.text(label, p[0] - w / 2, p[1] + rad + sz * 1.25, f, sz, lcol, max_w);
        }
        r.clip(null);

        // header
        if (true) {
            const f = a.fonts.fileForWeight(.sans, .medium);
            const sz2 = a.u(10.5);
            var cb: [64]u8 = undefined;
            var shown: usize = 0;
            for (g.nodes.items) |nd| if (nd.near and nd.note != null) {
                shown += 1;
            };
            var links: usize = 0;
            for (g.edges.items) |e| if (g.nodes.items[e[0]].near and g.nodes.items[e[1]].near and g.nodes.items[e[0]].note != null and g.nodes.items[e[1]].note != null) {
                links += 1;
            };
            const head = std.fmt.bufPrint(&cb, "{s} · {d} notes · {d} links", .{ if (g.local) "Local graph" else "Graph", shown, links }) catch "Graph";
            const tw = a.textW(head, f, sz2);
            const btns = a.graphButtons();
            const hx = cv.x + (cv.w - tw) / 2;
            if (hx + tw + a.u(10) < btns[0].x) _ = a.text(head, hx, cv.y + hh * 0.5 + sz2 * 0.36, f, sz2, th.dim, null);
            const on = [_]bool{ g.local, g.show_tags, false };
            const names = [_][]const u8{ "Local", "Tags", "Fit" };
            for (btns, 0..) |rc, i| {
                if (on[i]) r.rectR(rc, th.ink(.accent).alpha(0.18), a.u(6)) else if (a.hover(rc)) r.rectR(rc, th.surface.alpha(0.9), a.u(6));
                _ = a.text(names[i], rc.x + a.u(9), rc.y + rc.h / 2 + sz2 * 0.36, f, sz2, if (on[i]) th.ink(.accent) else th.subtext, null);
            }
            a.icon(.sidebar, cv.x + a.u(10), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.toggleRect()));
            a.icon(.compose, cv.x + cv.w - a.u(32), cv.y + (hh - a.u(22)) / 2, a.u(22), th.subtext, a.hover(a.newRect()));
        }
        // the hovered note's preview, as a card by the cursor
        if (g.hover) |hv| if (g.drag == null) if (g.nodes.items[hv].note) |ni| {
            const m = &a.st.notes.items[ni];
            if (m.preview.len > 0) {
                const cw = a.u(230);
                var x = a.mx + a.u(14);
                var y = a.my + a.u(14);
                if (x + cw > ar.x + ar.w) x = a.mx - cw - a.u(14);
                const ch = a.u(58);
                if (y + ch > ar.y + ar.h) y = a.my - ch - a.u(14);
                const rc: Rect = .{ .x = x, .y = y, .w = cw, .h = ch };
                r.shadow(rc, th.crust.alpha(0.35), a.u(10), a.u(14));
                r.border(rc, th.mantle, th.surface1.alpha(0.8), 1, a.u(10));
                _ = a.text(a.noteTitle(ni), x + a.u(12), y + a.u(20), f_med, a.u(11.5), th.fg, cw - a.u(24));
                _ = a.text(m.preview, x + a.u(12), y + a.u(40), f_reg, a.u(10.5), th.subtext, cw - a.u(24));
            }
        };
    }

    fn toggleRect(a: *const App) Rect {
        const cv = a.canvasRect();
        const hh = a.headerH();
        return .{ .x = cv.x + a.u(10), .y = cv.y + (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
    }

    fn newRect(a: *const App) Rect {
        const cv = a.canvasRect();
        const hh = a.headerH();
        return .{ .x = cv.x + cv.w - a.u(32), .y = cv.y + (hh - a.u(22)) / 2, .w = a.u(22), .h = a.u(22) };
    }

    fn hover(a: *const App, rc: Rect) bool {
        return rc.contains(a.mx, a.my);
    }

    /// A line icon centred in a square button; `inner` is the drawn size as a share of it.
    fn icon(a: *App, which: icons.Icon, x: f32, y: f32, size: f32, col: Color, hot: bool) void {
        if (hot) a.r.rect(x, y, size, size, a.th.surface1.alpha(0.8), size * 0.25);
        const inner = @round(size * 0.78);
        const o = @round((size - inner) / 2);
        a.painter.draw(a.r, which, x + o, y + o, inner, col, 1.55);
    }

    /// "Aa", the text tool.
    fn textIcon(a: *App, x: f32, y: f32, size: f32, col: Color) void {
        const f = a.fonts.fileForWeight(.sans, .semibold);
        const sz = size * 0.5;
        a.line.set(a.fonts, "Aa", f, sz);
        a.fonts.draw(a.r, a.line.glyphs.items, @round(x + (size - a.line.width) / 2), @round(y + size / 2 + sz * 0.36), col);
    }

    // sidebar geometry
    fn searchRect(a: *const App) Rect {
        return .{ .x = a.u(10), .y = a.u(10), .w = a.sidebarW() - a.u(20), .h = a.u(26) };
    }
    fn folderRowH(a: *const App) f32 {
        return @round(a.u(24));
    }
    fn foldersTop(a: *const App) f32 {
        return a.u(46);
    }
    fn tagsShown(a: *const App) usize {
        return @min(a.tag_list.items.len, 6);
    }
    fn tagsTop(a: *const App) f32 {
        return a.foldersTop() + @as(f32, @floatFromInt(a.st.folders.items.len + 2)) * a.folderRowH() + a.u(6);
    }
    fn notesTop(a: *const App) f32 {
        const n = a.tagsShown();
        const tags_h = if (n > 0) a.u(22) + @as(f32, @floatFromInt(n)) * a.folderRowH() else 0;
        return a.tagsTop() + tags_h + a.u(4);
    }
    fn noteRowH(a: *const App) f32 {
        return @round(a.u(52));
    }

    fn drawSidebar(a: *App) void {
        const r = a.r;
        const th = &a.th;
        const sw = a.sidebarW();
        r.rect(0, 0, sw, a.height, th.mantle, 0);
        r.rect(sw - 1, 0, 1, a.height, th.surface.alpha(0.9), 0);

        // search
        const sr = a.searchRect();
        r.border(sr, th.surface.alpha(0.9), if (a.search_focus) th.ink(.accent).alpha(0.7) else th.surface1.alpha(0.0), 1.2, a.u(7));
        a.icon(.search, sr.x + a.u(3), sr.y + (sr.h - a.u(20)) / 2, a.u(20), th.dim, false);
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const f_semi = a.fonts.fileForWeight(.sans, .semibold);
        const sz = a.u(11.5);
        const tx = sr.x + a.u(25);
        const base = sr.y + sr.h / 2 + sz * 0.36;
        if (a.search.text.items.len == 0) {
            _ = a.text("Search", tx, base, f_reg, sz, th.dim, null);
            if (a.search_focus) r.rect(tx, sr.y + a.u(6), 1.5, sr.h - a.u(12), th.fg, 0);
        } else {
            const w = a.text(a.search.text.items, tx, base, f_reg, sz, th.fg, sr.w - a.u(32));
            if (a.search_focus) r.rect(tx + @min(w, a.textW(a.search.text.items[0..a.search.caret], f_reg, sz)), sr.y + a.u(6), 1.5, sr.h - a.u(12), th.fg, 0);
        }

        // folders
        var y = a.foldersTop();
        const rh = a.folderRowH();
        const names_count = a.st.folders.items.len + 1;
        var i: usize = 0;
        while (i < names_count) : (i += 1) {
            const sel = if (i == 0) a.folder == null else a.folder == i - 1;
            const name = if (i == 0) "All Notes" else a.st.folders.items[i - 1];
            const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
            if (sel) r.rectR(row, th.surface1.alpha(0.85), a.u(6)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.8), a.u(6));
            a.icon(if (i == 0) .notes else .folder, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (sel) th.ink(.accent) else th.dim, false);
            if (a.folder_edit != null and i > 0 and a.folder_edit.?.fi == i - 1) {
                const fe = &a.folder_edit.?.field;
                const box: Rect = .{ .x = row.x + a.u(22), .y = y + a.u(3), .w = row.w - a.u(28), .h = rh - a.u(6) };
                r.border(box, th.bg, th.ink(.accent).alpha(0.8), 1.5, a.u(5));
                if (a.folder_edit.?.fresh and fe.text.items.len > 0) r.rect(box.x + a.u(4), box.y + a.u(4), @min(box.w - a.u(8), a.textW(fe.text.items, f_med, sz) + a.u(2)), box.h - a.u(8), th.selection(), a.u(2));
                _ = a.text(fe.text.items, box.x + a.u(5), y + rh / 2 + sz * 0.36, f_med, sz, th.fg, box.w - a.u(10));
                r.rect(box.x + a.u(5) + @min(box.w - a.u(10), a.textW(fe.text.items[0..fe.caret], f_med, sz)), box.y + a.u(4), 1.5, box.h - a.u(8), th.fg, 0);
                y += rh;
                continue;
            }
            _ = a.text(name, row.x + a.u(26), y + rh / 2 + sz * 0.36, if (sel) f_semi else f_med, sz, th.fg, row.w - a.u(60));
            var cnt: usize = 0;
            for (a.st.notes.items) |m| {
                if (i == 0 or std.mem.eql(u8, m.folder, a.st.folders.items[i - 1])) cnt += 1;
            }
            var nb: [16]u8 = undefined;
            const ns = std.fmt.bufPrint(&nb, "{d}", .{cnt}) catch "";
            const nw = a.textW(ns, f_reg, a.u(10.5));
            _ = a.text(ns, row.x + row.w - nw - a.u(8), y + rh / 2 + a.u(10.5) * 0.36, f_reg, a.u(10.5), th.dim, null);
            y += rh;
        }
        // new folder
        {
            const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
            const hot = a.hover(row);
            a.icon(.plus, row.x + a.u(4), y + (rh - a.u(18)) / 2, a.u(18), if (hot) th.subtext else th.dim, false);
            _ = a.text("New Folder", row.x + a.u(26), y + rh / 2 + sz * 0.36, f_reg, sz, if (hot) th.subtext else th.dim, null);
        }

        // the most used tags: click to list their notes
        if (a.tagsShown() > 0) {
            y = a.tagsTop();
            _ = a.text("Tags", a.u(16), y + a.u(14), f_semi, a.u(10), th.dim, null);
            y += a.u(22);
            for (a.tag_list.items[0..a.tagsShown()]) |tg| {
                const row: Rect = .{ .x = a.u(6), .y = y, .w = sw - a.u(12), .h = rh };
                const on = std.ascii.eqlIgnoreCase(a.search.text.items, tg.name);
                if (on) r.rectR(row, th.surface1.alpha(0.85), a.u(6)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.8), a.u(6));
                _ = a.text(tg.name, row.x + a.u(10), y + rh / 2 + sz * 0.36, f_med, sz, th.ink(.accent), row.w - a.u(50));
                var nb: [16]u8 = undefined;
                const ns = std.fmt.bufPrint(&nb, "{d}", .{tg.count}) catch "";
                const nw = a.textW(ns, f_reg, a.u(10.5));
                _ = a.text(ns, row.x + row.w - nw - a.u(8), y + rh / 2 + a.u(10.5) * 0.36, f_reg, a.u(10.5), th.dim, null);
                y += rh;
            }
        }

        // notes
        const nt = a.notesTop();
        r.rect(a.u(14), nt - a.u(5), sw - a.u(28), 1, th.surface.alpha(0.9), 0);
        r.clip(.{ .x = 0, .y = nt, .w = sw, .h = a.height - nt });
        const nh = a.noteRowH();
        const max_list = @max(0, @as(f32, @floatFromInt(a.visible.items.len)) * nh - (a.height - nt) + a.u(20));
        a.list_scroll = std.math.clamp(a.list_scroll, 0, max_list);
        y = nt - a.list_scroll;
        for (a.visible.items) |ni| {
            if (y + nh < nt) {
                y += nh;
                continue;
            }
            if (y > a.height) break;
            const m = &a.st.notes.items[ni];
            const sel = a.note == ni;
            const row: Rect = .{ .x = a.u(6), .y = y + 1, .w = sw - a.u(12), .h = nh - 2 };
            if (sel) r.rectR(row, th.surface1.alpha(if (a.search_focus) 0.6 else 0.9), a.u(7)) else if (a.hover(row)) r.rectR(row, th.surface.alpha(0.7), a.u(7));
            const live_title = if (sel) a.d.title() else m.title;
            const t = if (live_title.len == 0) "New Note" else live_title;
            const tsz = a.u(12);
            const pr = a.pinRect(row);
            const show_pin = m.pinned or a.hover(row);
            _ = a.text(t, row.x + a.u(10), y + a.u(19), f_semi, tsz, th.fg, row.w - a.u(20) - (if (show_pin) a.u(22) else 0));
            if (show_pin) {
                const pin_col = if (m.pinned) th.ink(.accent) else if (a.hover(pr)) th.subtext else th.dim.alpha(0.7);
                a.painter.draw(r, .pin, pr.x + a.u(1), pr.y + a.u(1), a.u(16), pin_col, 1.45);
            }
            var db: [64]u8 = undefined;
            const date = formatDate(&db, m.modified, false);
            const ssz = a.u(10.5);
            const dw = a.text(date, row.x + a.u(10), y + a.u(37), f_med, ssz, th.subtext, null);
            const live_prev = if (sel) a.livePreview() else m.preview;
            const strokes = if (sel) a.d.strokes.items.len else m.strokes;
            const prev = if (live_prev.len > 0) live_prev else if (strokes > 0) "Handwriting" else "No additional text";
            _ = a.text(prev, row.x + a.u(10) + dw + a.u(7), y + a.u(37), f_reg, ssz, th.dim, row.w - dw - a.u(30));
            y += nh;
        }
        r.clip(null);
    }

    /// The first non-empty line after the title, for the open note's list entry.
    fn livePreview(a: *App) []const u8 {
        if (a.d.blocks.items.len < 2) return "";
        for (a.d.blocks.items[1..]) |*b| {
            const t = std.mem.trim(u8, b.text.items, " \t\n");
            if (t.len == 0) continue;
            var n = @min(t.len, 160);
            while (n < t.len and n > 0 and (t[n] & 0xC0) == 0x80) n -= 1;
            // table cells and code lines read as words
            for (t[0..n], 0..) |ch, k| a.live_buf[k] = if (ch == '\n' or ch == '\t') ' ' else ch;
            return a.live_buf[0..n];
        }
        return "";
    }

    // ------------------------------------------------------------ switcher and command palette

    pub fn openQuick(a: *App, mode: Quick.Mode) void {
        a.closeQuick();
        a.quick = .{ .mode = mode };
        a.search_focus = false;
        a.refreshQuick();
        a.needs_frame = true;
    }

    fn closeQuick(a: *App) void {
        if (a.quick) |*q| {
            q.query.text.deinit(a.gpa);
            q.items.deinit(a.gpa);
        }
        a.quick = null;
        a.needs_frame = true;
    }

    fn refreshQuick(a: *App) void {
        const q = &(a.quick orelse return);
        q.items.clearRetainingCapacity();
        q.sel = 0;
        q.scroll = 0;
        var query: []const u8 = q.query.text.items;
        // ">" switches the switcher to commands, as in code editors
        if (q.mode == .notes and query.len > 0 and query[0] == '>') {
            q.mode = .commands;
            q.query.text.replaceRange(a.gpa, 0, 1, "") catch {};
            q.query.caret -|= 1;
            query = q.query.text.items;
        }
        switch (q.mode) {
            .commands => for (commands, 0..) |cm, i| {
                if (fuzzy.match(query, cm.name)) |m| q.items.append(a.gpa, .{ .what = .{ .cmd = i }, .m = m, .text = cm.name }) catch {};
            },
            .trash => for (a.trashed.items, 0..) |t, i| {
                if (fuzzy.match(query, t.title)) |fm| {
                    var mm = fm;
                    mm.score = mm.score * 64 - @as(i32, @intCast(@min(i, 63)));
                    q.items.append(a.gpa, .{ .what = .{ .gone = i }, .m = mm, .text = t.title }) catch {};
                }
            },
            .template => for (a.st.notes.items, 0..) |*m, i| {
                if (!std.ascii.eqlIgnoreCase(m.folder, templates_folder)) continue;
                const name = a.noteTitle(i);
                if (fuzzy.match(query, name)) |fm| q.items.append(a.gpa, .{ .what = .{ .note = i }, .m = fm, .text = name }) catch {};
            },
            .notes, .link => {
                for (a.st.notes.items, 0..) |*m, i| {
                    _ = m;
                    const name = a.noteTitle(i);
                    if (fuzzy.match(query, name)) |fm| {
                        var mm = fm;
                        // recent notes first when the scores tie
                        mm.score = mm.score * 64 - @as(i32, @intCast(@min(i, 63)));
                        q.items.append(a.gpa, .{ .what = .{ .note = i }, .m = mm, .text = name }) catch {};
                    }
                }
                if (std.mem.trim(u8, query, " ").len > 0) q.items.append(a.gpa, .{ .what = .create, .m = .{ .score = std.math.minInt(i32) }, .text = query }) catch {};
            },
        }
        if (query.len > 0) {
            std.sort.pdq(Quick.Item, q.items.items, {}, struct {
                fn gt(_: void, x: Quick.Item, y: Quick.Item) bool {
                    return x.m.score > y.m.score;
                }
            }.gt);
        }
    }

    fn quickRowH(a: *const App) f32 {
        return @round(a.u(30));
    }
    const quick_rows = 9;

    fn quickRect(a: *const App) Rect {
        const w = @round(@min(a.u(520), a.width - a.u(40)));
        const q = a.quick orelse return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
        const rows: f32 = @floatFromInt(@min(q.items.items.len, quick_rows));
        const h = a.u(46) + rows * a.quickRowH() + (if (rows > 0) a.u(10) else 0);
        return .{ .x = @round((a.width - w) / 2), .y = @round(@min(a.u(90), a.height * 0.12)), .w = w, .h = @round(h) };
    }

    fn quickRowAt(a: *const App, x: f32, y: f32) ?usize {
        const q = a.quick orelse return null;
        const r = a.quickRect();
        const top = r.y + a.u(46) + a.u(4);
        if (x < r.x or x > r.x + r.w or y < top) return null;
        const row: usize = @intFromFloat((y - top) / a.quickRowH());
        if (row >= @min(q.items.items.len, quick_rows)) return null;
        return q.scroll + row;
    }

    fn quickKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        const q = &a.quick.?;
        const n = q.items.items.len;
        switch (sym) {
            c.XKB_KEY_Escape => return a.closeQuick(),
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => return a.runQuick(m.shift),
            c.XKB_KEY_Up => {
                if (n > 0) q.sel = (q.sel + n - 1) % n;
            },
            c.XKB_KEY_Down, c.XKB_KEY_Tab => {
                if (n > 0) q.sel = (q.sel + 1) % n;
            },
            c.XKB_KEY_BackSpace => {
                if (q.query.text.items.len == 0 and q.mode == .commands) {
                    q.mode = .notes;
                } else if (m.ctrl) q.query.clear() else q.query.backspace();
                a.refreshQuick();
            },
            else => {
                if (m.ctrl) {
                    // Ctrl+P / Ctrl+O again switch the mode; Ctrl+N/J move like in Emacs and fzf
                    switch (sym) {
                        c.XKB_KEY_p => q.mode = .commands,
                        c.XKB_KEY_o, c.XKB_KEY_k => q.mode = .notes,
                        c.XKB_KEY_n, c.XKB_KEY_j => if (n > 0) {
                            q.sel = (q.sel + 1) % n;
                        },
                        else => {},
                    }
                    if (sym == c.XKB_KEY_p or sym == c.XKB_KEY_o or sym == c.XKB_KEY_k) a.refreshQuick();
                } else if (utf8.len > 0 and utf8[0] >= 0x20) {
                    q.query.insert(a.gpa, utf8);
                    if (q.mode == .link and std.mem.endsWith(u8, q.query.text.items, "]]")) {
                        q.query.backspace();
                        q.query.backspace();
                        return a.runQuick(true);
                    }
                    a.refreshQuick();
                }
            },
        }
        // keep the selection in view
        const qq = &a.quick.?;
        if (qq.sel < qq.scroll) qq.scroll = qq.sel;
        if (qq.sel >= qq.scroll + quick_rows) qq.scroll = qq.sel + 1 - quick_rows;
    }

    fn runQuick(a: *App, create: bool) void {
        const q = &a.quick.?;
        if (q.mode == .link) {
            // the chosen title, or what was typed, becomes a link at the caret
            var target: []const u8 = q.query.text.items;
            if (!create and q.items.items.len > 0) switch (q.items.items[q.sel].what) {
                .note => |ni| target = a.noteTitle(ni),
                else => {},
            };
            const t = a.gpa.dupe(u8, std.mem.trim(u8, target, " ")) catch return;
            defer a.gpa.free(t);
            a.closeQuick();
            if (t.len > 0) a.insertLink(t);
            return;
        }
        if (q.mode == .template) {
            if (q.items.items.len == 0) return;
            const ti = q.items.items[q.sel].what.note;
            a.closeQuick();
            const here = a.currentFolder();
            a.fromTemplate(ti, if (std.ascii.eqlIgnoreCase(here, templates_folder)) "" else here, null, sys.wallMs());
            return;
        }
        if (q.mode == .notes and (create or q.items.items.len == 0)) {
            const t = a.gpa.dupe(u8, q.query.text.items) catch return;
            defer a.gpa.free(t);
            a.closeQuick();
            if (std.mem.trim(u8, t, " ").len > 0) a.newNoteTitled(t);
            return;
        }
        if (q.items.items.len == 0) return;
        const it = q.items.items[q.sel];
        switch (it.what) {
            .note => |i| {
                a.closeQuick();
                if (a.note != i) a.open(i);
                a.ensureVisible(i);
            },
            .cmd => |i| {
                a.closeQuick();
                a.run(commands[i].cmd);
            },
            .create => {
                const t = a.gpa.dupe(u8, q.query.text.items) catch return;
                defer a.gpa.free(t);
                a.closeQuick();
                a.newNoteTitled(t);
            },
            .gone => |gi| {
                a.closeQuick();
                a.restoreTrashed(gi);
            },
        }
    }

    const Trashed = struct { dir: []u8, title: []u8, when: i64 };

    fn trashDir(a: *App, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "{s}/.trash", .{a.st.root}) catch "";
    }

    fn clearTrashedList(a: *App) void {
        for (a.trashed.items) |t| {
            a.gpa.free(t.dir);
            a.gpa.free(t.title);
        }
        a.trashed.clearRetainingCapacity();
    }

    fn loadTrashed(a: *App, purge_ms: ?i64) void {
        a.clearTrashedList();
        var tb: [4096]u8 = undefined;
        const td = a.trashDir(&tb);
        const es = sys.listDir(a.gpa, td) catch return;
        defer sys.freeEntries(a.gpa, es);
        const now = sys.wallMs();
        for (es) |e| {
            if (!e.dir or !std.mem.endsWith(u8, e.name, ".lekha")) continue;
            const dir = std.fmt.allocPrint(a.gpa, "{s}/{s}", .{ td, e.name }) catch continue;
            const st = sys.stamp(dir);
            const when: i64 = if (st) |s| @divTrunc(s.mtime_ns, std.time.ns_per_ms) else now;
            if (purge_ms) |age| if (now - when > age) {
                removeTree(a.gpa, dir);
                a.gpa.free(dir);
                continue;
            };
            const nm = a.gpa.dupe(u8, e.name[0 .. e.name.len - ".lekha".len]) catch {
                a.gpa.free(dir);
                continue;
            };
            a.trashed.append(a.gpa, .{ .dir = dir, .title = nm, .when = when }) catch {
                a.gpa.free(dir);
                a.gpa.free(nm);
            };
        }
        std.mem.sort(Trashed, a.trashed.items, {}, struct {
            fn lt(_: void, x: Trashed, y: Trashed) bool {
                return x.when > y.when;
            }
        }.lt);
    }

    fn removeTree(gpa: std.mem.Allocator, dir: []const u8) void {
        const es = sys.listDir(gpa, dir) catch return;
        defer sys.freeEntries(gpa, es);
        for (es) |e| {
            const p = std.fmt.allocPrint(gpa, "{s}/{s}", .{ dir, e.name }) catch continue;
            defer gpa.free(p);
            if (e.dir) removeTree(gpa, p) else sys.removeFile(p) catch {};
        }
        sys.removeHidden(gpa, dir);
        sys.removeDir(dir) catch {};
    }

    fn openTrash(a: *App) void {
        a.loadTrashed(null);
        if (a.trashed.items.len == 0) return a.say("Nothing in the trash");
        a.openQuick(.trash);
    }

    fn restoreTrashed(a: *App, gi: usize) void {
        if (gi >= a.trashed.items.len) return;
        a.saveNow();
        const idx = a.st.adoptDir(a.trashed.items[gi].dir) catch return a.say("Could not bring it back");
        a.refilter();
        a.open(idx);
        a.ensureVisible(idx);
        a.say("Back from the trash");
    }

    fn emptyTrash(a: *App) void {
        a.loadTrashed(0);
        a.clearTrashedList();
        a.say("Trash emptied");
    }

    fn noteTitle(a: *App, i: usize) []const u8 {
        const t = if (a.note == i) a.d.title() else a.st.notes.items[i].title;
        return if (t.len == 0) "New Note" else t;
    }

    /// The list shows the open note even when the search or folder would hide it.
    fn ensureVisible(a: *App, i: usize) void {
        for (a.visible.items) |v| if (v == i) return;
        a.folder = null;
        a.search.clear();
        a.refilter();
    }

    /// Inserts `title` at the caret as a link; typing after it is plain again.
    fn insertLink(a: *App, title_t: []const u8) void {
        const link: doc.St = font.Style.bits(.{ .link = true });
        a.setTool(.text);
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        const st = (a.styleAt(pos) & ~font.Style.bits(.{ .code = true })) | link;
        a.d.replace(pos.block, pos.off, 0, title_t, st) catch return;
        pos.off += @intCast(title_t.len);
        a.sel = doc.Sel.caret(pos);
        a.pending_style = st & ~link;
        a.changed();
    }

    /// The link under a caret position: its text, if the byte after or before is a link.
    fn linkAt(a: *App, pos: doc.Pos) ?[]const u8 {
        const sp = linkSpan(&a.d, pos) orelse return null;
        return a.blk(pos.block).text.items[sp[0]..sp[1]];
    }

    fn linkSpan(d: *const doc.Doc, pos: doc.Pos) ?[2]u32 {
        const b = &d.blocks.items[pos.block];
        const link: doc.St = font.Style.bits(.{ .link = true });
        var k = pos.off;
        if (k < b.len() and b.styles.items[k] & link != 0) {} else if (k > 0 and b.styles.items[k - 1] & link != 0) k -= 1 else return null;
        var s0 = k;
        while (s0 > 0 and b.styles.items[s0 - 1] & link != 0) s0 -= 1;
        var e = k;
        while (e < b.len() and b.styles.items[e] & link != 0) e += 1;
        return .{ s0, e };
    }

    /// A new note with a title and the caret on the line below, ready to write.
    pub fn newNoteTitled(a: *App, t: []const u8) void {
        a.newNote();
        const name = std.mem.trim(u8, t, " ");
        a.d.begin(a.sel, .other);
        a.d.replace(0, 0, 0, name, 0) catch {};
        a.d.split(0, @intCast(name.len), .{}) catch {};
        a.sel = doc.Sel.caret(.{ .block = 1, .off = 0 });
        a.d.commit(a.sel);
        a.changed();
    }

    pub fn run(a: *App, cmd: Cmd) void {
        a.needs_frame = true;
        const S = font.Style;
        switch (cmd) {
            .new_note => a.newNote(),
            .delete_note => a.deleteNote(),
            .pin_note => a.togglePin(),
            .toggle_sidebar => a.sidebar = !a.sidebar,
            .new_folder => {
                a.makeFolder();
                a.refilter();
            },
            .find_note => a.openFind(false),
            .replace => a.openFind(true),
            .find => {
                a.sidebar = true;
                a.search_focus = true;
                a.search.caret = a.search.text.items.len;
            },
            .tool_text => a.setTool(.text),
            .tool_pen => a.setTool(.pen),
            .tool_lasso => a.setTool(.lasso),
            .tool_marker => a.setTool(.marker),
            .tool_eraser => a.setTool(.eraser),
            .h1 => a.setKind(.h1),
            .h2 => a.setKind(.h2),
            .h3 => a.setKind(.h3),
            .body => a.setKind(.p),
            .bullet => a.setKind(.bullet),
            .number => a.setKind(.number),
            .check => a.setKind(.check),
            .quote => a.setKind(.quote),
            .code_block => a.setKind(.code),
            .toggle_checked => a.toggleChecked(),
            .bold => a.toggleStyle(S.bits(.{ .bold = true })),
            .italic => a.toggleStyle(S.bits(.{ .italic = true })),
            .underline => a.toggleStyle(S.bits(.{ .underline = true })),
            .strike => a.toggleStyle(S.bits(.{ .strike = true })),
            .inline_code => a.toggleStyle(S.bits(.{ .code = true })),
            .highlight => a.toggleStyle(S.bits(.{ .highlight = true })),
            .move_up => a.moveBlocks(-1),
            .move_down => a.moveBlocks(1),
            .undo => if (a.d.undoOnce()) |v| {
                a.sel = a.clampSel(v);
                a.changed();
            },
            .redo => if (a.d.redoOnce()) |v| {
                a.sel = a.clampSel(v);
                a.changed();
            },
            .select_all => {
                const last: u32 = @intCast(a.d.blocks.items.len - 1);
                a.sel = .{ .anchor = .{ .block = 0, .off = 0 }, .head = .{ .block = last, .off = a.blk(last).len() } };
            },
            .insert_date, .insert_time => {
                var buf: [32]u8 = undefined;
                var t: c.time_t = @intCast(@divTrunc(sys.wallMs(), 1000));
                var tm: c.struct_tm = undefined;
                _ = c.localtime_r(&t, &tm);
                const n = c.strftime(buf[1..].ptr, buf.len - 1, if (cmd == .insert_date) "%Y-%m-%d" else "%H:%M", &tm);
                a.setTool(.text);
                // a space between it and a word just before
                const h = a.sel.start();
                const bt = a.blk(h.block).text.items;
                const glued = h.off > 0 and !std.ascii.isWhitespace(bt[h.off - 1]) and std.mem.indexOfScalar(u8, "([{\"'", bt[h.off - 1]) == null;
                buf[0] = ' ';
                a.insertText(if (glued) buf[0 .. n + 1] else buf[1 .. n + 1]);
            },
            .graph => if (a.graph_on and !a.gv.?.local) a.closeGraph() else a.openGraph(false),
            .local_graph => if (a.graph_on and a.gv.?.local) a.closeGraph() else a.openGraph(true),
            .tidy_ink => a.tidyLastStroke(),
            .replay => a.enterReplay(),
            .insert_menu => a.openMenu(null),
            .commands => a.openQuick(.commands),
            .help => a.openPanel(.help),
            .settings => a.openPanel(.settings),
            .welcome => a.openWelcome(),
            .brushes => {
                if (a.tool != .pen) a.setTool(.pen);
                a.brush_card = true;
            },
            .link_note => {
                if (a.tool != .text) a.setTool(.text);
                a.openQuick(.link);
            },
            .brush_pen => a.chooseBrush(.pen),
            .brush_ball => a.chooseBrush(.ball),
            .brush_brush => a.chooseBrush(.brush),
            .brush_pencil => a.chooseBrush(.pencil),
            .brush_nib => a.chooseBrush(.nib),
            .table => a.makeTable(null),
            .table_row => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableAddRow(false),
            .table_col => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableAddCol(),
            .table_del_row => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableDelRow(),
            .table_del_col => if (a.blk(a.sel.head.block).attrs.kind == .table) a.tableDelCol(),
            .daily => a.openDaily(),
            .daily_prev => a.stepDaily(-1),
            .daily_next => a.stepDaily(1),
            .from_template => a.chooseTemplate(),
            .chart => a.makeChart(null),
            .chart_days => a.makeChart("calendar notes"),
            .chart_tags => a.makeChart("bar tags"),
            .chart_tasks => a.makeChart("progress tasks"),
            .diagram_flow => a.makeChart(diagram_samples[0]),
            .diagram_mind => a.makeChart(diagram_samples[1]),
            .diagram_tree => a.makeChart(diagram_samples[2]),
            .diagram_seq => a.makeChart(diagram_samples[3]),
            .diagram_timeline => a.makeChart(diagram_samples[4]),
            .diagram_gantt => a.makeChart(diagram_samples[5]),
            .diagram_sankey => a.makeChart(diagram_samples[6]),
            .diagram_class => a.makeChart(diagram_samples[7]),
            .export_chart => a.exportChart(),
            .tablet => a.toggleTablet(),
            .import_pdf => a.pickPdf(),
            .ink_to_text => a.inkToText(),
            .edit_keys => a.editKeys(),
            .zoom_in => a.setZoom(a.zoom * 1.1, a.width / 2, a.height / 2),
            .zoom_out => a.setZoom(a.zoom / 1.1, a.width / 2, a.height / 2),
            .zoom_reset => a.setZoom(1, a.width / 2, a.height / 2),
            .color_red => a.setTextColor(1),
            .color_orange => a.setTextColor(2),
            .color_yellow => a.setTextColor(3),
            .color_green => a.setTextColor(4),
            .color_blue => a.setTextColor(5),
            .color_purple => a.setTextColor(6),
            .color_grey => a.setTextColor(7),
            .color_none => a.setTextColor(0),
            .export_pdf => a.exportPdf(),
            .sort_edited => a.setSort(.edited),
            .sort_created => a.setSort(.created),
            .sort_title => a.setSort(.title),
            .rename_folder => if (a.folder) |fi| a.startFolderEdit(fi) else a.say("Pick a folder in the sidebar first"),
            .delete_folder => if (a.folder) |fi| {
                if (a.note) |i| if (a.noteIsEmpty() and std.mem.eql(u8, a.st.notes.items[i].folder, a.st.folders.items[fi])) {
                    a.st.trash(i) catch {};
                    a.note = null;
                };
                a.st.deleteFolder(fi) catch |e| return a.say(if (e == error.NotEmpty) "Move or delete its notes first" else "Could not delete the folder");
                a.folder = null;
                a.refilter();
                if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
                a.say("Folder deleted");
            } else a.say("Pick a folder in the sidebar first"),
            .trash_open => a.openTrash(),
            .present => a.togglePresent(),
            .line_solid => a.setDash(0),
            .ink_to_diagram => a.diagramFromInk(),
            .line_dashed => a.setDash(1),
            .line_dotted => a.setDash(2),
            .print => a.printNote(),
            .ink_front => a.restackInk(true),
            .ink_back => a.restackInk(false),
            .trash_empty => a.emptyTrash(),
            .laser => {
                a.laser = !a.laser;
                if (a.laser and a.tool == .text) a.setTool(.pen);
                a.say(if (a.laser) "Laser on: draw to point, it fades. Run it again to stop" else "Laser off");
            },
            .fold_section => {
                var k = a.sel.head.block;
                while (true) {
                    const kd = a.d.blocks.items[k].attrs.kind;
                    if (kd == .h1 or kd == .h2 or kd == .h3) break a.toggleFold(k);
                    if (k == 0) break a.say("Put the caret under a heading first");
                    k -= 1;
                }
            },
            .insert_space => {
                a.space_armed = true;
                a.say("Drag down from where the room should go. With an ink tool, the left margin does this too");
            },
            .diagram_er => a.makeChart(diagram_samples[8]),
            .diagram_state => a.makeChart(diagram_samples[9]),
            .copy_markdown => {
                const md = a.markdown() catch return;
                if (a.clipboard_out) |old| a.gpa.free(old);
                a.clipboard_out = md;
            },
        }
    }

    fn toggleChecked(a: *App) void {
        const bi = a.sel.head.block;
        const b = a.blk(bi);
        if (b.attrs.kind != .check) return;
        a.d.begin(a.sel, .other);
        var at = b.attrs;
        at.checked = !at.checked;
        a.d.setAttrs(bi, at);
        a.d.commit(a.sel);
        a.changed();
    }

    fn resort(a: *App) void {
        const keep: ?[*]const u8 = if (a.note) |i| a.st.notes.items[i].dir.ptr else null;
        a.st.sort();
        if (keep) |kp| for (a.st.notes.items, 0..) |m, k| if (m.dir.ptr == kp) {
            a.note = k;
        };
        a.refilter();
    }

    fn pinAt(a: *App, i: usize) void {
        if (a.note != null and a.note.? == i) return a.togglePin();
        const on = !a.st.notes.items[i].pinned;
        a.st.setPinned(i, on) catch return a.say("Could not pin that note");
        a.resort();
        a.say(if (on) "Pinned to the top" else "Unpinned");
    }

    fn setSort(a: *App, o: settings_mod.Sort) void {
        a.cfg.sort = o;
        a.applySettings(true);
        a.say(switch (o) {
            .edited => "Notes sorted by when they were edited",
            .created => "Notes sorted by when they were made",
            .title => "Notes sorted by title",
        });
    }

    fn togglePin(a: *App) void {
        const i = a.note orelse return;
        const dir = a.st.notes.items[i].dir;
        a.st.notes.items[i].pinned = !a.st.notes.items[i].pinned;
        // pinning is saved with the note
        a.d.saved_version = a.d.version -% 1;
        a.saveNow();
        a.st.sort();
        for (a.st.notes.items, 0..) |m, k| if (m.dir.ptr == dir.ptr) {
            a.note = k;
        };
        a.refilter();
    }

    /// A table as a pipe table, formulas as their values.
    fn markdownTable(a: *App, out: *std.ArrayList(u8), tt: []const u8) !void {
        var g: table.Grid = .{};
        defer g.deinit(a.gpa);
        try g.build(a.gpa, tt);
        var ev = try table.Eval.init(a.gpa, tt, &g);
        defer ev.deinit(a.gpa);
        for (0..g.rowCount()) |r| {
            if (r > 0) try out.append(a.gpa, '\n');
            try out.append(a.gpa, '|');
            for (0..g.cols) |col| {
                var vb: [64]u8 = undefined;
                const shown = if (g.at(@intCast(r), @intCast(col))) |_| table.format(&vb, ev.cell(g.rows.items[r] + col)) else "";
                try out.append(a.gpa, ' ');
                for (shown) |ch| {
                    if (ch == '|') try out.append(a.gpa, '\\');
                    try out.append(a.gpa, ch);
                }
                try out.appendSlice(a.gpa, " |");
            }
            if (r == 0) {
                try out.appendSlice(a.gpa, "\n|");
                for (0..g.cols) |_| try out.appendSlice(a.gpa, " --- |");
            }
        }
    }

    /// The note as Markdown (ink is left out: it has no Markdown form).
    fn mathSource(t: []const u8) ?[]const u8 {
        var end: usize = 0;
        while (end < t.len and t[end] != ' ' and t[end] != '\n') end += 1;
        if (chart_mod.typeOfWord(t[0..end]) != .math) return null;
        return t[end..];
    }

    fn markdown(a: *App) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(a.gpa);
        var in_code = false;
        for (a.d.blocks.items, 0..) |*b, bi| {
            const k = b.attrs.kind;
            if (in_code and k != .code) {
                try out.appendSlice(a.gpa, "```\n");
                in_code = false;
            }
            for (0..b.attrs.indent) |_| try out.appendSlice(a.gpa, "    ");
            switch (k) {
                .p => if (bi == 0 and b.len() > 0) try out.appendSlice(a.gpa, "# "),
                .h1 => try out.appendSlice(a.gpa, if (bi == 0) "# " else "## "),
                .h2 => try out.appendSlice(a.gpa, "### "),
                .h3 => try out.appendSlice(a.gpa, "#### "),
                .bullet => try out.appendSlice(a.gpa, "- "),
                .number => try out.print(a.gpa, "{d}. ", .{a.d.listNumber(@intCast(bi))}),
                .check => try out.appendSlice(a.gpa, if (b.attrs.checked) "- [x] " else "- [ ] "),
                .quote => try out.appendSlice(a.gpa, "> "),
                .code => if (!in_code) {
                    try out.appendSlice(a.gpa, "```\n");
                    in_code = true;
                },
                .chart => if (mathSource(b.text.items) == null) try out.appendSlice(a.gpa, "```chart\n"),
                .image => try out.print(a.gpa, "![{s}]({x:0>16}.png)", .{ b.text.items, b.attrs.media }),
                .table => try a.markdownTable(&out, b.text.items),
            }
            if (k == .code) {
                try out.appendSlice(a.gpa, b.text.items);
            } else if (k == .image or k == .table) {
                // written above
            } else if (k == .chart) {
                if (mathSource(b.text.items)) |src| {
                    try out.appendSlice(a.gpa, "$$\n");
                    try out.appendSlice(a.gpa, std.mem.trim(u8, src, " \n"));
                    try out.appendSlice(a.gpa, "\n$$");
                } else {
                    try out.appendSlice(a.gpa, std.mem.trimEnd(u8, b.text.items, "\n"));
                    try out.appendSlice(a.gpa, "\n```");
                }
            } else {
                // marks open and close where the style bits change
                const marks = [_]struct { bit: u8, open: []const u8, close: []const u8 }{
                    .{ .bit = 1 << 4, .open = "`", .close = "`" },
                    .{ .bit = 1 << 0, .open = "**", .close = "**" },
                    .{ .bit = 1 << 1, .open = "*", .close = "*" },
                    .{ .bit = 1 << 3, .open = "~~", .close = "~~" },
                    .{ .bit = 1 << 5, .open = "==", .close = "==" },
                    .{ .bit = 1 << 2, .open = "<u>", .close = "</u>" },
                };
                var prev: doc.St = 0;
                for (b.text.items, 0..) |ch, i| {
                    const st = b.styles.items[i];
                    if (st != prev) {
                        var mi: usize = marks.len;
                        while (mi > 0) {
                            mi -= 1;
                            if (prev & marks[mi].bit != 0 and st & marks[mi].bit == 0) try out.appendSlice(a.gpa, marks[mi].close);
                        }
                        for (marks) |mk| if (st & mk.bit != 0 and prev & mk.bit == 0) try out.appendSlice(a.gpa, mk.open);
                        prev = st;
                    }
                    try out.append(a.gpa, ch);
                }
                var mi: usize = marks.len;
                while (mi > 0) {
                    mi -= 1;
                    if (prev & marks[mi].bit != 0) try out.appendSlice(a.gpa, marks[mi].close);
                }
            }
            try out.append(a.gpa, '\n');
        }
        if (in_code) try out.appendSlice(a.gpa, "```\n");
        return out.toOwnedSlice(a.gpa);
    }

    /// Draws `s` with the bytes at `hits` in `hi` and the rest in `lo`.
    fn textHits(a: *App, s: []const u8, hits: []const u16, x: f32, baseline: f32, file: u32, size: f32, lo: Color, hi: Color, max_w: f32) void {
        a.line.set(a.fonts, s, file, size);
        const glyphs = a.line.glyphs.items[0..a.line.fit(max_w)];
        for (glyphs, 0..) |g, gi| {
            var on = false;
            for (hits) |h| if (h == g.cluster) {
                on = true;
            };
            a.fonts.draw(a.r, glyphs[gi .. gi + 1], x, baseline, if (on) hi else lo);
        }
    }

    fn drawQuick(a: *App) void {
        const q = &a.quick.?;
        const r = a.r;
        const th = &a.th;
        r.rect(0, 0, a.width, a.height, th.crust.alpha(if (th.paper) 0.12 else 0.35), 0);
        const pr = a.quickRect();
        r.shadow(.{ .x = pr.x, .y = pr.y + a.u(8), .w = pr.w, .h = pr.h }, th.crust.alpha(if (th.paper) 0.25 else 0.6), a.u(12), a.u(24));
        r.border(pr, th.mantle, th.surface2.alpha(0.7), 1, a.u(12));
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        // the query line
        const qs = a.u(14);
        const qx = pr.x + a.u(42);
        const qb = pr.y + a.u(23) + qs * 0.36;
        a.icon(switch (q.mode) {
            .commands => .search,
            .notes => .search,
            .link, .template => .notes,
            .trash => .trash,
        }, pr.x + a.u(12), pr.y + a.u(11), a.u(24), th.dim, false);
        if (q.query.text.items.len == 0) {
            const hint = switch (q.mode) {
                .commands => "Run a command…",
                .notes => "Open a note, or type a new title…",
                .link => "Link to a note…",
                .template => "Choose a template…",
                .trash => "Recently deleted: pick one to bring it back…",
            };
            _ = a.text(hint, qx, qb, f_reg, qs, th.dim, pr.w - a.u(60));
        } else _ = a.text(q.query.text.items, qx, qb, f_reg, qs, th.fg, pr.w - a.u(60));
        const cw = a.textW(q.query.text.items[0..q.query.caret], f_reg, qs);
        r.rect(@round(qx + cw), pr.y + a.u(13), 1.5 * a.scale, a.u(20), th.ink(.accent), 0);
        if (q.items.items.len == 0) return;
        r.rect(pr.x, pr.y + a.u(46), pr.w, 1, th.surface1.alpha(0.8), 0);
        // rows
        const rh = a.quickRowH();
        var y = pr.y + a.u(46) + a.u(4);
        const sz = a.u(12.5);
        const end = @min(q.items.items.len, q.scroll + quick_rows);
        for (q.items.items[q.scroll..end], q.scroll..) |it, i| {
            const row: Rect = .{ .x = pr.x + a.u(6), .y = y, .w = pr.w - a.u(12), .h = rh };
            if (i == q.sel) r.rectR(row, th.surface1.alpha(0.95), a.u(7));
            const base = y + rh / 2 + sz * 0.36;
            const tx = row.x + a.u(10);
            switch (it.what) {
                .note => |ni| {
                    // titles may be reallocated by a save while the switcher is open
                    const title_now = a.noteTitle(ni);
                    const folder = a.st.notes.items[ni].folder;
                    const fw = if (folder.len > 0) a.textW(folder, f_reg, a.u(11)) else 0;
                    a.textHits(title_now, it.m.pos[0..it.m.n], tx, base, f_med, sz, th.fg, th.ink(.accent), row.w - fw - a.u(40));
                    if (folder.len > 0) _ = a.text(folder, row.x + row.w - fw - a.u(10), base, f_reg, a.u(11), th.dim, null);
                },
                .cmd => |ci| {
                    const keys = a.bindFor(commands[ci].cmd) orelse commands[ci].keys;
                    const kw = if (keys.len > 0) a.textW(keys, f_reg, a.u(11)) else 0;
                    a.textHits(it.text, it.m.pos[0..it.m.n], tx, base, f_med, sz, th.fg, th.ink(.accent), row.w - kw - a.u(40));
                    if (keys.len > 0) _ = a.text(keys, row.x + row.w - kw - a.u(10), base, f_reg, a.u(11), th.dim, null);
                },
                .gone => |gi| {
                    const t = a.trashed.items[gi];
                    var db: [64]u8 = undefined;
                    const date = formatDate(&db, t.when, false);
                    const dw = a.textW(date, f_reg, a.u(11));
                    a.textHits(t.title, it.m.pos[0..it.m.n], tx, base, f_med, sz, th.fg, th.ink(.accent), row.w - dw - a.u(40));
                    _ = a.text(date, row.x + row.w - dw - a.u(10), base, f_reg, a.u(11), th.dim, null);
                },
                .create => {
                    a.icon(.plus, tx - a.u(4), y + (rh - a.u(20)) / 2, a.u(20), th.ink(.accent), false);
                    var buf: [200]u8 = undefined;
                    const what = if (q.mode == .link) "Link to new note" else "New note";
                    const label = std.fmt.bufPrint(&buf, "{s} “{s}”", .{ what, it.text[0..@min(it.text.len, 150)] }) catch what;
                    _ = a.text(label, tx + a.u(20), base, f_med, sz, th.fg, row.w - a.u(40));
                },
            }
            y += rh;
        }
    }

    // tool palette
    const pal_tools = [_]struct { tool: Tool, icon: ?icons.Icon }{
        .{ .tool = .text, .icon = null },
        .{ .tool = .pen, .icon = .pen },
        .{ .tool = .marker, .icon = .marker },
        .{ .tool = .eraser, .icon = .eraser },
        .{ .tool = .lasso, .icon = .lasso },
    };
    const pal_colors = [_]theme.Ink{ .ink, .red, .orange, .yellow, .green, .blue, .purple };

    const pal_blocks = [_]struct { cmd: Cmd, kind: doc.Kind, label: []const u8 }{
        .{ .cmd = .h1, .kind = .h1, .label = "H1" },
        .{ .cmd = .h2, .kind = .h2, .label = "H2" },
        .{ .cmd = .bullet, .kind = .bullet, .label = "•" },
        .{ .cmd = .number, .kind = .number, .label = "1." },
        .{ .cmd = .check, .kind = .check, .label = "" },
        .{ .cmd = .quote, .kind = .quote, .label = "“" },
        .{ .cmd = .code_block, .kind = .code, .label = "{ }" },
    };
    const pal_block_w = 26;

    fn colorsInset(a: *const App) f32 {
        const blocks_w = @as(f32, pal_blocks.len) * a.u(pal_block_w);
        const colors_w = @as(f32, pal_colors.len) * a.u(22);
        return @max(0, (blocks_w - colors_w) / 2);
    }

    fn paletteText(a: *const App) bool {
        return a.tool == .text;
    }

    fn paletteRect(a: *const App) Rect {
        const cv = a.canvasRect();
        const n_tools: f32 = pal_tools.len;
        const n_cols: f32 = pal_colors.len;
        const tail = @max(@as(f32, pal_blocks.len) * a.u(pal_block_w), n_cols * a.u(22));
        const w = a.u(8) + n_tools * a.u(30) + a.u(13) + tail + a.u(13) + 2 * a.u(30) + a.u(4);
        const h = a.u(38);
        return .{ .x = @round(cv.x + (cv.w - w) / 2), .y = @round(cv.y + cv.h - h - a.u(16)), .w = @round(w), .h = h };
    }

    fn undoRect(a: *const App, which: usize) Rect {
        const pr = a.paletteRect();
        const bs = a.u(28);
        return .{ .x = pr.x + pr.w - a.u(4) - @as(f32, @floatFromInt(2 - which)) * a.u(30), .y = pr.y + (pr.h - bs) / 2, .w = bs, .h = bs };
    }

    fn drawUndoButtons(a: *App) void {
        const pr = a.paletteRect();
        const ur = a.undoRect(0);
        a.r.rect(ur.x - a.u(7), pr.y + a.u(9), 1, pr.h - a.u(18), a.th.surface2.alpha(0.8), 0);
        for ([_]icons.Icon{ .undo, .redo }, 0..) |ic, i| {
            const rc = a.undoRect(i);
            if (a.hover(rc)) a.r.rectR(rc, a.th.surface1.alpha(0.9), rc.w / 2);
            a.icon(ic, rc.x, rc.y, rc.w, a.th.subtext, false);
        }
    }

    fn drawPalette(a: *App) void {
        defer a.drawUndoButtons();
        const r = a.r;
        const th = &a.th;
        const pr = a.paletteRect();
        r.shadow(.{ .x = pr.x, .y = pr.y + a.u(3), .w = pr.w, .h = pr.h }, th.crust.alpha(if (th.paper) 0.18 else 0.55), pr.h / 2, a.u(10));
        r.border(pr, th.surface.alpha(0.97), th.surface1.alpha(0.9), 1, pr.h / 2);
        var x = pr.x + a.u(8);
        const bs = a.u(28);
        for (pal_tools) |t| {
            const rc: Rect = .{ .x = x, .y = pr.y + (pr.h - bs) / 2, .w = bs, .h = bs };
            const on = a.tool == t.tool;
            if (on) r.rectR(rc, th.surface2.alpha(0.9), bs / 2) else if (a.hover(rc)) r.rectR(rc, th.surface1.alpha(0.9), bs / 2);
            const col = if (on) (if (t.tool == .pen) th.ink(a.color) else if (t.tool == .marker) th.ink(a.marker_color) else th.fg) else th.subtext;
            const ic_now = if (t.tool == .eraser and !a.erase_whole) icons.Icon.eraser_part else t.icon;
            if (ic_now) |ic| a.icon(ic, rc.x, rc.y, bs, col, false) else a.textIcon(rc.x, rc.y, bs, col);
            x += a.u(30);
        }
        x += a.u(4);
        r.rect(x, pr.y + a.u(9), 1, pr.h - a.u(18), th.surface2.alpha(0.8), 0);
        x += a.u(9);
        if (a.paletteText()) {
            const kind = if (a.sel.head.block < a.d.blocks.items.len) a.blk(a.sel.head.block).attrs.kind else .p;
            const f = a.fonts.fileForWeight(.sans, .semibold);
            const sz = a.u(11);
            for (pal_blocks) |pb| {
                const rc: Rect = .{ .x = x, .y = pr.y + (pr.h - bs) / 2, .w = a.u(pal_block_w) - a.u(2), .h = bs };
                const on = kind == pb.kind;
                if (on) r.rectR(rc, th.surface2.alpha(0.9), a.u(8)) else if (a.hover(rc)) r.rectR(rc, th.surface1.alpha(0.9), a.u(8));
                const col = if (on) th.fg else th.subtext;
                if (pb.label.len == 0) {
                    a.icon(.checkbox, rc.x + (rc.w - a.u(20)) / 2, rc.y + (rc.h - a.u(20)) / 2, a.u(20), col, false);
                } else {
                    const tw = a.textW(pb.label, f, sz);
                    _ = a.text(pb.label, rc.x + (rc.w - tw) / 2, rc.y + rc.h / 2 + sz * 0.36, f, sz, col, null);
                }
                x += a.u(pal_block_w);
            }
            return;
        }
        x += a.colorsInset();
        const cur = if (a.tool == .marker) a.marker_color else a.color;
        for (pal_colors) |ic| {
            const d = a.u(14);
            const rc: Rect = .{ .x = x + (a.u(22) - d) / 2, .y = pr.y + (pr.h - d) / 2, .w = d, .h = d };
            if (ic == cur and (a.tool == .pen or a.tool == .marker)) {
                r.border(rc.inset(-a.u(3)), th.surface.alpha(0), th.fg.alpha(0.85), 1.5, (d + a.u(6)) / 2);
            }
            r.rect(rc.x, rc.y, d, d, th.ink(ic), d / 2);
            x += a.u(22);
        }
    }

    // ------------------------------------------------------------ brushes

    const card_brushes = [_]struct { tool: doc.Tool, name: []const u8 }{
        .{ .tool = .pen, .name = "Fountain" },
        .{ .tool = .ball, .name = "Ballpoint" },
        .{ .tool = .brush, .name = "Brush" },
        .{ .tool = .pencil, .name = "Pencil" },
        .{ .tool = .nib, .name = "Nib" },
    };
    /// sizes on the card, as factors of the brush's default width
    const card_sizes = [_]f32{ 0.5, 0.75, 1, 1.5, 2.25 };

    fn nextBrush(t: doc.Tool) doc.Tool {
        for (card_brushes, 0..) |b, i| if (b.tool == t) return card_brushes[(i + 1) % card_brushes.len].tool;
        return .pen;
    }

    /// The brush a pen stroke made now would use.
    fn shapeOrigin(a: *App) ?[2]f32 {
        const se = a.shape_edit orelse return null;
        if ((sys.nowMs() > se.until or (se.ver != 0 and se.ver != a.d.version)) and a.drag != .shape_vertex) {
            a.shape_edit = null;
            return null;
        }
        const i = a.d.strokeIndex(se.id) orelse {
            a.shape_edit = null;
            return null;
        };
        return a.pg().strokeOrigin(&a.d, &a.d.strokes.items[i]);
    }

    fn shapeHandleAt(a: *App, px: f32, py: f32) ?usize {
        const o = a.shapeOrigin() orelse return null;
        const se = a.shape_edit.?;
        const r = a.u(10);
        for (se.shape.pts[0..se.shape.n], 0..) |q, k| if (@abs(px - (o[0] + q[0])) < r and @abs(py - (o[1] + q[1])) < r) return k;
        return null;
    }

    fn startShapeEdit(a: *App, vi: usize) void {
        const se = &a.shape_edit.?;
        const i = a.d.strokeIndex(se.id) orelse return;
        var sv = a.d.savedOf(i);
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch return;
        se.orig = sv;
        se.vi = vi;
        a.drag = .shape_vertex;
    }

    fn shapeVertexMove(a: *App, px: f32, py: f32) void {
        const o = a.shapeOrigin() orelse return;
        const se = &a.shape_edit.?;
        se.shape.pts[se.vi] = .{ px - o[0], py - o[1] };
        shapes.trace(a.gpa, se.shape, se.pressure, se.width, &a.shape_pts) catch return;
        const i = a.d.strokeIndex(se.id) orelse return;
        const s = &a.d.strokes.items[i];
        const np = a.d.gpa.dupe(doc.Point, a.shape_pts.items) catch return;
        a.d.gpa.free(s.points);
        s.points = np;
        s.computeBounds();
        s.mesh_dirty = true;
        a.d.ink_version += 1;
        se.until = sys.nowMs() + 8000;
    }

    fn endShapeEdit(a: *App) void {
        const se = &(a.shape_edit orelse return);
        const orig = se.orig orelse return;
        se.orig = null;
        defer a.gpa.free(orig.points);
        const i = a.d.strokeIndex(se.id) orelse return;
        var sv = a.d.savedOf(i);
        sv.points = a.gpa.dupe(doc.Point, sv.points) catch return;
        defer a.gpa.free(sv.points);
        const s = &a.d.strokes.items[i];
        const back = a.d.gpa.dupe(doc.Point, orig.points) catch return;
        a.d.gpa.free(s.points);
        s.points = back;
        a.d.begin(a.sel, .other);
        a.d.deleteStroke(i) catch {};
        a.d.addStroke(sv) catch {};
        a.d.commit(a.sel);
        se.ver = a.d.version;
        a.changed();
    }

    fn drawShapeHandles(a: *App, o: [2]f32) void {
        if (a.tool != .pen and a.tool != .marker) return;
        const so = a.shapeOrigin() orelse return;
        const se = a.shape_edit.?;
        const acc = a.th.ink(.accent);
        const k = a.u(9);
        for (se.shape.pts[0..se.shape.n]) |q| {
            const x = o[0] + so[0] + q[0];
            const y = o[1] + so[1] + q[1];
            a.r.border(.{ .x = x - k / 2, .y = y - k / 2, .w = k, .h = k }, a.th.bg, acc, 1.5, k / 2);
        }
        a.needs_frame = true;
    }

    fn pickInk(a: *App, i: usize) void {
        const s = a.d.strokes.items[i];
        if (s.tool == .marker) {
            a.setTool(.marker);
            a.marker_color = s.color;
        } else {
            a.setTool(.pen);
            a.brush = s.tool;
            a.color = s.color;
        }
        a.widths[@backingInt(s.tool)] = s.width / @max(a.zoom, 0.01);
        a.needs_frame = true;
        var mb: [80]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Picked {s} {s}", .{ @tagName(s.color), if (s.tool == .marker) "highlighter" else @tagName(s.tool) }) catch "Picked");
    }

    pub fn inkTool(a: *const App) doc.Tool {
        return if (a.tool == .marker) .marker else a.brush;
    }

    pub fn chooseBrush(a: *App, t: doc.Tool) void {
        // with strokes chosen by the lasso, the brush restyles them instead
        if (a.tool == .lasso and a.ink_sel.items.len > 0) {
            a.restyleInk(t, 1);
            a.needs_frame = true;
            return;
        }
        a.brush = t;
        if (a.tool != .pen) a.setTool(.pen);
        a.needs_frame = true;
    }

    fn brushCardRect(a: *const App) Rect {
        const pr = a.paletteRect();
        const w = a.u(12) + @as(f32, card_brushes.len) * a.u(76) + a.u(4);
        const h = a.u(124);
        return .{ .x = @round(pr.x + (pr.w - w) / 2), .y = @round(pr.y - h - a.u(10)), .w = @round(w), .h = h };
    }

    fn brushTile(a: *const App, i: usize) Rect {
        const cr = a.brushCardRect();
        return .{ .x = cr.x + a.u(8) + @as(f32, @floatFromInt(i)) * a.u(76), .y = cr.y + a.u(8), .w = a.u(72), .h = a.u(72) };
    }

    fn sizeDot(a: *const App, i: usize) Rect {
        const cr = a.brushCardRect();
        const step = a.u(34);
        const x0 = cr.x + (cr.w - step * @as(f32, card_sizes.len)) / 2;
        return .{ .x = x0 + @as(f32, @floatFromInt(i)) * step, .y = cr.y + a.u(86), .w = step, .h = a.u(30) };
    }

    /// A sample of brush `t` at width `w`, as page points centred on (0, 0) within a tile.
    fn sampleStroke(pts: *[24]doc.Point, scale: f32) void {
        for (pts, 0..) |*p, i| {
            const t = @as(f32, @floatFromInt(i)) / 23;
            // an S that rises and falls, pressure swelling through the middle
            p.* = .{ .x = (t - 0.5) * 54 * scale, .y = @sin(t * std.math.tau) * 10 * scale, .p = 0.45 + 0.8 * @sin(t * std.math.pi) };
        }
    }

    fn drawBrushCard(a: *App) void {
        const r = a.r;
        const th = &a.th;
        const cr = a.brushCardRect();
        r.shadow(.{ .x = cr.x, .y = cr.y + a.u(3), .w = cr.w, .h = cr.h }, th.crust.alpha(if (th.paper) 0.18 else 0.55), a.u(14), a.u(12));
        r.border(cr, th.surface.alpha(0.98), th.surface1.alpha(0.9), 1, a.u(14));
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(10.5);
        var pts: [24]doc.Point = undefined;
        sampleStroke(&pts, a.scale);
        for (card_brushes, 0..) |b, i| {
            const rc = a.brushTile(i);
            const on = a.brush == b.tool;
            if (on) r.rectR(rc, th.surface2.alpha(0.9), a.u(10)) else if (a.hover(rc)) r.rectR(rc, th.surface1.alpha(0.9), a.u(10));
            ink.mesh(a.gpa, &pts, a.widths[@backingInt(b.tool)], b.tool, &a.page.verts) catch {};
            r.streamMesh(a.page.verts.items, rc.x + rc.w / 2, rc.y + a.u(28), 1, page_mod.inkColor(th, a.color, b.tool), page_mod.inkFill(b.tool));
            const tw = a.textW(b.name, f_med, sz);
            _ = a.text(b.name, rc.x + (rc.w - tw) / 2, rc.y + rc.h - a.u(10), f_med, sz, if (on) th.fg else th.subtext, null);
        }
        const def = default_widths[@backingInt(a.brush)];
        const cur = a.widths[@backingInt(a.brush)];
        for (card_sizes, 0..) |k, i| {
            const rc = a.sizeDot(i);
            const d = @max(a.u(3), ink.reach(a.brush, def * k) * 2);
            const on = @abs(cur - def * k) < def * 0.06;
            if (on) r.rectR(rc.inset(a.u(2)), th.surface2.alpha(0.9), a.u(8)) else if (a.hover(rc)) r.rectR(rc.inset(a.u(2)), th.surface1.alpha(0.9), a.u(8));
            r.rect(rc.x + (rc.w - d) / 2, rc.y + (rc.h - d) / 2, d, d, th.ink(a.color), d / 2);
        }
    }

    fn brushCardClick(a: *App, x: f32, y: f32) void {
        for (card_brushes, 0..) |b, i| if (a.brushTile(i).contains(x, y)) return a.chooseBrush(b.tool);
        const wi = @backingInt(a.brush);
        for (card_sizes, 0..) |k, i| if (a.sizeDot(i).contains(x, y)) {
            a.widths[wi] = default_widths[wi] * k;
            a.needs_frame = true;
            return;
        };
    }

    // ------------------------------------------------------------ discoverable UI: header
    // buttons, tooltips, the Insert menu, Help, Settings, the Welcome note

    const HeadBtn = struct { cmd: Cmd, icon: icons.Icon, tip: []const u8 };
    const head_btns = [_]HeadBtn{
        .{ .cmd = .replay, .icon = .clock, .tip = "Replay how this note was written   Ctrl Shift R" },
        .{ .cmd = .graph, .icon = .graph, .tip = "Graph of your notes   Ctrl G" },
        .{ .cmd = .help, .icon = .help, .tip = "Help: every feature and key   F1" },
        .{ .cmd = .settings, .icon = .gear, .tip = "Settings   Ctrl ," },
    };
    const pal_tips = [_][]const u8{
        "Type   Alt T",
        "Pen   Alt P · click again for brushes and sizes",
        "Highlighter   Alt H",
        "Eraser   Alt E · click again: whole strokes or parts",
        "Lasso: select ink to move, recolour or copy   Alt L",
    };
    const tip_delay = 450;

    fn headBtnRect(a: *const App, i: usize) Rect {
        const nr = a.newRect();
        const k: f32 = @floatFromInt(head_btns.len - i);
        return .{ .x = nr.x - k * a.u(30), .y = nr.y, .w = nr.w, .h = nr.h };
    }

    fn headPress(a: *App, cmd: Cmd) void {
        switch (cmd) {
            .graph => if (a.graph_on) a.closeGraph() else a.run(.graph),
            .insert_menu, .replay => {
                if (a.graph_on) a.closeGraph();
                if (cmd == .insert_menu and a.menu != null) {
                    a.menu = null;
                    return;
                }
                a.run(cmd);
            },
            else => a.run(cmd),
        }
    }

    fn drawHeadButtons(a: *App) void {
        if (a.rewind != null) return;
        for (head_btns, 0..) |hb, i| {
            const rc = a.headBtnRect(i);
            const on = switch (hb.cmd) {
                .graph => a.graph_on,
                .insert_menu => a.menu != null and a.menu.?.slash == null,
                .help => a.panel == .help,
                .settings => a.panel == .settings,
                else => false,
            };
            if (on) a.r.rectR(rc, a.th.surface1.alpha(0.9), rc.w * 0.25);
            a.icon(hb.icon, rc.x, rc.y, rc.w, if (on) a.th.fg else a.th.subtext, a.hover(rc));
        }
    }

    const Tip = struct { rc: Rect, text: []const u8, above: bool };

    /// What the pointer rests on that has a name and a key to teach.
    fn hoverTip(a: *App) ?Tip {
        if (a.panel != .none or a.menu != null or a.quick != null or a.drag != .none or a.pen_near) return null;
        if (a.toggleRect().contains(a.mx, a.my)) return .{ .rc = a.toggleRect(), .text = "Notes list   Ctrl \\", .above = false };
        if (a.newRect().contains(a.mx, a.my)) return .{ .rc = a.newRect(), .text = "New note   Ctrl N", .above = false };
        if (a.rewind != null) return null;
        for (head_btns, 0..) |hb, i| {
            const rc = a.headBtnRect(i);
            if (rc.contains(a.mx, a.my)) return .{ .rc = rc, .text = hb.tip, .above = false };
        }
        if (a.graph_on) return null;
        const pr = a.paletteRect();
        if (!pr.contains(a.mx, a.my)) return null;
        const bs = a.u(28);
        for (0..pal_tools.len) |i| {
            const rc: Rect = .{ .x = pr.x + a.u(8) + @as(f32, @floatFromInt(i)) * a.u(30), .y = pr.y + (pr.h - bs) / 2, .w = bs, .h = bs };
            if (rc.contains(a.mx, a.my)) return .{ .rc = rc, .text = pal_tips[i], .above = true };
        }
        return null;
    }

    fn drawTips(a: *App) void {
        const t = a.hoverTip() orelse {
            a.tip_key = 0;
            a.tip_wait = false;
            return;
        };
        const tk: u64 = @as(u64, @intFromFloat(@max(t.rc.x, 0))) << 20 | @as(u64, @intFromFloat(@max(t.rc.y, 0)));
        const now = sys.nowMs();
        if (tk != a.tip_key) {
            a.tip_key = tk;
            a.tip_since = now;
        }
        if (now - a.tip_since < tip_delay) {
            a.tip_wait = true;
            return;
        }
        a.tip_wait = false;
        const f = a.fonts.fileForWeight(.sans, .regular);
        const sz = a.u(11);
        const w = a.textW(t.text, f, sz) + a.u(20);
        const h = a.u(26);
        var x = t.rc.x + t.rc.w / 2 - w / 2;
        x = std.math.clamp(x, a.u(6), a.width - w - a.u(6));
        const y = if (t.above) t.rc.y - h - a.u(10) else t.rc.y + t.rc.h + a.u(8);
        const rc: Rect = .{ .x = @round(x), .y = @round(y), .w = @round(w), .h = h };
        a.r.shadow(rc, a.th.crust.alpha(0.35), a.u(7), a.u(10));
        a.r.border(rc, a.th.mantle, a.th.surface1.alpha(0.9), 1, a.u(7));
        _ = a.text(t.text, rc.x + a.u(10), rc.y + h / 2 + sz * 0.36, f, sz, a.th.fg, null);
    }

    // ---- the Insert menu

    const InsertItem = struct { cmd: Cmd, name: []const u8, hint: []const u8 };
    /// What a new diagram starts with: a small example that shows the syntax.
    const diagram_samples = [_][]const u8{
        "flow Writing a note\nIdea -> Draft -> Check{Clear?}\nCheck -> Publish: yes\nCheck -> Draft: no",
        "mind\nResearch\n  Questions\n    What is known\n    What is open\n  Sources\n    Papers\n    People\n  Next steps",
        "tree\nTeam\n  Product\n    Design\n    Engineering\n  Sales\n  Support",
        "seq Sign in\nYou -> App: open\nApp -> Server: check password\nServer -> App: ok\nApp -> You: welcome",
        "timeline\n2024: Idea\n2025: First version : Ten users\n2026: Pen support",
        "gantt Project\nResearch 1w\nDesign 2w\nBuild 3w\nLaunch milestone",
        "sankey Budget\nIncome -> Rent: 1200\nIncome -> Food: 500\nIncome -> Savings: 800\nSavings -> Index fund: 600\nSavings -> Cash: 200",
        "class Shapes\nShape <|-- Circle\nShape <|-- Square\nShape : +area() float\nShape : +name str\nCircle : +radius float\nSquare : +side float",
        "er Shop\nCUSTOMER ||--o{ ORDER : places\nORDER ||--|{ LINE_ITEM : contains\nCUSTOMER {\n  int id PK\n  string name\n}\nORDER {\n  int id PK\n  date placed\n}",
        "state Door\n[*] --> Closed\nClosed --> Open : open\nOpen --> Closed : close\nClosed --> Locked : lock\nLocked --> Closed : unlock",
    };

    const insert_items = [_]InsertItem{
        .{ .cmd = .body, .name = "Text", .hint = "" },
        .{ .cmd = .h1, .name = "Heading", .hint = "# " },
        .{ .cmd = .h2, .name = "Subheading", .hint = "## " },
        .{ .cmd = .h3, .name = "Small heading", .hint = "### " },
        .{ .cmd = .check, .name = "Checklist", .hint = "[] " },
        .{ .cmd = .bullet, .name = "Bulleted list", .hint = "- " },
        .{ .cmd = .number, .name = "Numbered list", .hint = "1. " },
        .{ .cmd = .quote, .name = "Quote", .hint = "> " },
        .{ .cmd = .code_block, .name = "Code block", .hint = "``` " },
        .{ .cmd = .table, .name = "Table", .hint = "Ctrl Alt T" },
        .{ .cmd = .chart, .name = "Chart from data", .hint = "```chart " },
        .{ .cmd = .chart_days, .name = "Chart: days you wrote", .hint = "" },
        .{ .cmd = .chart_tags, .name = "Chart: your tags", .hint = "" },
        .{ .cmd = .chart_tasks, .name = "Chart: checklist progress", .hint = "" },
        .{ .cmd = .diagram_flow, .name = "Diagram: flowchart", .hint = "A -> B" },
        .{ .cmd = .diagram_mind, .name = "Diagram: mind map", .hint = "outline" },
        .{ .cmd = .diagram_tree, .name = "Diagram: tree", .hint = "outline" },
        .{ .cmd = .diagram_seq, .name = "Diagram: sequence", .hint = "" },
        .{ .cmd = .diagram_timeline, .name = "Diagram: timeline", .hint = "" },
        .{ .cmd = .diagram_gantt, .name = "Diagram: Gantt plan", .hint = "" },
        .{ .cmd = .diagram_sankey, .name = "Diagram: Sankey", .hint = "" },
        .{ .cmd = .diagram_class, .name = "Diagram: classes", .hint = "A <|-- B" },
        .{ .cmd = .diagram_er, .name = "Diagram: database tables", .hint = "A ||--o{ B" },
        .{ .cmd = .diagram_state, .name = "Diagram: states", .hint = "[*] --> A" },
        .{ .cmd = .link_note, .name = "Link to a note", .hint = "[[" },
        .{ .cmd = .insert_date, .name = "Today's date", .hint = "" },
        .{ .cmd = .insert_time, .name = "The time", .hint = "" },
        .{ .cmd = .tool_pen, .name = "Draw with the pen", .hint = "Alt P" },
        .{ .cmd = .from_template, .name = "New note from a template", .hint = "Ctrl Shift N" },
    };
    const menu_rows = 10;

    pub const Menu = struct {
        x: f32,
        y: f32,
        sel: usize = 0,
        top: usize = 0,
        /// opened by "/" here: what follows it filters the rows
        slash: ?doc.Pos = null,
        q: [32]u8 = undefined,
        qn: usize = 0,
        rows: [insert_items.len]u8 = undefined,
        n: usize = 0,
    };

    pub fn openMenu(a: *App, slash: ?doc.Pos) void {
        if (a.graph_on) a.closeGraph();
        a.ring = null;
        a.brush_card = false;
        var m: Menu = .{ .x = 0, .y = 0, .slash = slash };
        const w = a.u(280);
        if (slash) |sp| {
            const cb = a.pg().caretBox(&a.d, sp);
            const o = a.pageOrigin();
            m.x = o[0] + cb.x - a.u(10);
            m.y = o[1] + cb.y + cb.h + a.u(4);
        } else {
            const hb = a.headBtnRect(0);
            m.x = hb.x + hb.w - w;
            m.y = hb.y + hb.h + a.u(6);
        }
        m.x = std.math.clamp(m.x, a.u(6), @max(a.u(6), a.width - w - a.u(6)));
        a.menu = m;
        a.menuFilter("");
        a.needs_frame = true;
    }

    fn menuFilter(a: *App, q: []const u8) void {
        const m = &(a.menu orelse return);
        const same = q.len == m.qn and std.mem.eql(u8, q, m.q[0..m.qn]);
        if (!same) {
            m.qn = @min(q.len, m.q.len);
            @memcpy(m.q[0..m.qn], q[0..m.qn]);
            m.sel = 0;
            m.top = 0;
        }
        m.n = 0;
        var scores: [insert_items.len]i32 = undefined;
        for (insert_items, 0..) |it, i| if (fuzzy.match(m.q[0..m.qn], it.name)) |hit| {
            m.rows[m.n] = @intCast(i);
            scores[m.n] = hit.score;
            m.n += 1;
        };
        // best match first (ties keep the menu's order)
        var i: usize = 1;
        while (i < m.n) : (i += 1) {
            var j = i;
            while (j > 0 and scores[j] > scores[j - 1]) : (j -= 1) {
                std.mem.swap(i32, &scores[j], &scores[j - 1]);
                std.mem.swap(u8, &m.rows[j], &m.rows[j - 1]);
            }
        }
        if (m.sel >= m.n) m.sel = m.n -| 1;
    }

    fn menuRect(a: *const App) Rect {
        const m = a.menu.?;
        const shown: f32 = @floatFromInt(@max(1, @min(m.n, menu_rows)));
        const h = a.u(10) + shown * a.u(30);
        var y = m.y;
        if (y + h > a.height - a.u(8)) y = @max(a.u(8), a.height - h - a.u(8));
        return .{ .x = @round(m.x), .y = @round(y), .w = @round(a.u(280)), .h = @round(h) };
    }

    fn menuRowAt(a: *const App, x: f32, y: f32) ?usize {
        const m = a.menu orelse return null;
        const rc = a.menuRect();
        if (!rc.contains(x, y)) return null;
        const i: usize = @intFromFloat(@max(0, (y - rc.y - a.u(5)) / a.u(30)));
        const row = m.top + i;
        return if (row < m.n and i < menu_rows) row else null;
    }

    /// Keys while the menu is open; false lets the key edit the text (a "/" menu filters
    /// by what is typed after the "/").
    fn menuKey(a: *App, sym: u32, utf8: []const u8) bool {
        const m = &a.menu.?;
        switch (sym) {
            c.XKB_KEY_Escape => {
                a.menu = null;
                return true;
            },
            c.XKB_KEY_Up, c.XKB_KEY_Down => {
                if (m.n == 0) return true;
                m.sel = if (sym == c.XKB_KEY_Up) (m.sel + m.n - 1) % m.n else (m.sel + 1) % m.n;
                if (m.sel < m.top) m.top = m.sel;
                if (m.sel >= m.top + menu_rows) m.top = m.sel + 1 - menu_rows;
                return true;
            },
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter, c.XKB_KEY_Tab => {
                a.menuRun();
                return true;
            },
            else => {},
        }
        if (m.slash != null) return false;
        // the + menu filters as you type
        var q: [32]u8 = undefined;
        var qn = m.qn;
        @memcpy(q[0..qn], m.q[0..qn]);
        if (sym == c.XKB_KEY_BackSpace) {
            qn -|= 1;
        } else if (utf8.len == 1 and utf8[0] >= 0x20 and utf8[0] < 0x7f and qn < q.len) {
            q[qn] = utf8[0];
            qn += 1;
        } else return true;
        a.menuFilter(q[0..qn]);
        return true;
    }

    fn menuPress(a: *App, x: f32, y: f32) bool {
        if (a.menuRowAt(x, y)) |row| {
            a.menu.?.sel = row;
            a.menuRun();
            return true;
        }
        if (a.menuRect().contains(x, y)) return true;
        const was_button = a.menu.?.slash == null;
        a.menu = null;
        // a click on the + button itself only closes the menu
        return was_button and a.headBtnRect(0).contains(x, y);
    }

    fn menuRun(a: *App) void {
        const m = a.menu orelse return;
        a.menu = null;
        if (m.n == 0) return;
        const cmd = insert_items[m.rows[m.sel]].cmd;
        // the "/" and what was typed after it go
        if (m.slash) |sp| if (sp.block < a.d.blocks.items.len) {
            const b = a.blk(sp.block);
            const end = if (a.sel.head.block == sp.block) a.sel.head.off else sp.off + 1;
            if (end > sp.off and end <= b.len() and b.text.items[sp.off] == '/') {
                a.d.begin(a.sel, .other);
                a.d.replace(sp.block, sp.off, end - sp.off, "", 0) catch {};
                a.d.commit(doc.Sel.caret(sp));
                a.sel = doc.Sel.caret(sp);
                a.changed();
            }
        };
        a.run(cmd);
    }

    /// Keeps a "/" menu in step with its line: filtered by the text after the "/", closed
    /// when the caret leaves or the "/" goes.
    fn slashSync(a: *App) void {
        const m = a.menu orelse return;
        const sp = m.slash orelse return;
        const gone = a.tool != .text or sp.block >= a.d.blocks.items.len or a.sel.head.block != sp.block or !a.sel.empty();
        if (gone) {
            a.menu = null;
            return;
        }
        const b = a.blk(sp.block);
        const off = a.sel.head.off;
        if (off <= sp.off or sp.off >= b.len() or b.text.items[sp.off] != '/' or off - sp.off > 25) {
            a.menu = null;
            return;
        }
        const q = b.text.items[sp.off + 1 .. off];
        a.menuFilter(q);
        if (a.menu.?.n == 0 and q.len >= 3) a.menu = null;
    }

    fn drawMenu(a: *App) void {
        const m = a.menu.?;
        const r = a.r;
        const th = &a.th;
        const rc = a.menuRect();
        r.shadow(.{ .x = rc.x, .y = rc.y + a.u(4), .w = rc.w, .h = rc.h }, th.crust.alpha(if (th.paper) 0.2 else 0.55), a.u(10), a.u(16));
        r.border(rc, th.mantle, th.surface2.alpha(0.7), 1, a.u(10));
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const sz = a.u(12.5);
        if (m.n == 0) {
            _ = a.text("Nothing matches", rc.x + a.u(14), rc.y + a.u(5) + a.u(15) + sz * 0.36, f_reg, sz, th.dim, null);
            return;
        }
        var y = rc.y + a.u(5);
        const end = @min(m.n, m.top + menu_rows);
        for (m.top..end) |i| {
            const it = insert_items[m.rows[i]];
            const row: Rect = .{ .x = rc.x + a.u(5), .y = y, .w = rc.w - a.u(10), .h = a.u(30) };
            if (i == m.sel) r.rectR(row, th.surface1.alpha(0.95), a.u(7));
            const base = y + row.h / 2 + sz * 0.36;
            _ = a.text(it.name, row.x + a.u(10), base, f_med, sz, th.fg, row.w * 0.62);
            if (it.hint.len > 0) {
                const hs = a.u(10.5);
                const hw = a.textW(it.hint, f_reg, hs);
                _ = a.text(it.hint, row.x + row.w - hw - a.u(10), base, f_reg, hs, th.dim, null);
            }
            y += a.u(30);
        }
    }

    /// The faint line that says what to do on an empty page or an empty line.
    fn drawEmptyHint(a: *App) void {
        if (a.rewind != null or a.tool != .text or a.menu != null or a.panel != .none) return;
        const f = a.fonts.fileForWeight(.sans, .regular);
        const o = a.pageOrigin();
        const empty_note = a.d.blocks.items.len == 1 and a.d.blocks.items[0].len() == 0 and a.d.strokes.items.len == 0;
        if (empty_note) {
            const cb = a.pg().caretBox(&a.d, .{ .block = 0, .off = 0 });
            const sz = a.u(13);
            _ = a.text("Start with a title", o[0] + cb.x + a.u(6), o[1] + cb.y + cb.h * 0.72, f, sz, a.th.dim.alpha(0.75), a.columnW() - cb.x);
            return;
        }
        if (!a.sel.empty() or !a.focused) return;
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (b.len() != 0 or b.attrs.kind != .p or pos.block == 0) return;
        const cb = a.pg().caretBox(&a.d, pos);
        const sz = a.u(11.5);
        _ = a.text("/ to insert", o[0] + cb.x + a.u(8), o[1] + cb.y + cb.h * 0.72, f, sz, a.th.dim.alpha(0.55), null);
    }

    // ---- Help and Settings

    pub const Panel = enum { none, help, settings };
    const PanelAct = union(enum) { cmd: Cmd, close, search, set: [2]u8 };
    const PanelHit = struct { rc: Rect, act: PanelAct };

    const SetRow = struct { name: []const u8, title: []const u8, note: []const u8, section: []const u8 = "" };
    const set_rows = [_]SetRow{
        .{ .section = "Appearance", .name = "theme", .title = "Colours", .note = "Desktop follows your wallpaper palette" },
        .{ .name = "page", .title = "Page width", .note = "How wide the text column may grow" },
        .{ .name = "paper", .title = "Paper", .note = "Lines, dots, squares or isometric guides under the writing" },
        .{ .section = "Pen and tablet", .name = "smoothing", .title = "Smoothing", .note = "Strong irons out a shaky hand; light keeps every detail" },
        .{ .name = "pressure", .title = "Pressure feel", .note = "Soft: thick lines come easily · firm: press hard for them" },
        .{ .name = "erase_whole", .title = "Eraser takes whole strokes", .note = "Off: it removes only what it touches" },
        .{ .name = "gestures", .title = "Pen gestures", .note = "Scribble to delete · a line through words strikes them" },
        .{ .name = "snap", .title = "Snap to shapes", .note = "Hold the pen still at the end of a stroke" },
        .{ .name = "hover", .title = "Hover preview", .note = "A ring under the pen shows its size and colour" },
        .{ .name = "swap_buttons", .title = "Swap barrel buttons", .note = "Normally lower: erase · upper: tool ring, drag to scroll" },
        .{ .section = "Notes list", .name = "sidebar", .title = "Show it at start", .note = "Ctrl \\ shows or hides it any time" },
        .{ .name = "sort", .title = "Order", .note = "Pinned notes always come first" },
        .{ .section = "Writing", .name = "spell", .title = "Check spelling", .note = "Red underline for unknown words; right-click to fix" },
        .{ .name = "ink_chip", .title = "Offer handwriting as text", .note = "After you pause, a chip above the ink shows it as text; tap it to swap" },
        .{ .section = "History", .name = "tape", .title = "Keep every change", .note = "Replay a note and bring back any moment (Ctrl Shift R)" },
    };

    pub fn openPanel(a: *App, p: Panel) void {
        a.menu = null;
        a.ring = null;
        a.brush_card = false;
        if (a.quick != null) a.closeQuick();
        a.panel = p;
        a.panel_scroll = 0;
        a.help_q.clear();
        a.panel_mem = residentBytes(a.gpa);
        a.needs_frame = true;
    }

    fn closePanel(a: *App) void {
        a.panel = .none;
        a.panel_hits.clearRetainingCapacity();
        a.needs_frame = true;
    }

    fn residentBytes(gpa: std.mem.Allocator) u64 {
        const data = sys.readFile(gpa, "/proc/self/statm", 256) catch return 0;
        defer gpa.free(data);
        var it = std.mem.tokenizeScalar(u8, data, ' ');
        _ = it.next();
        const pages = std.fmt.parseInt(u64, it.next() orelse return 0, 10) catch return 0;
        return pages * 4096;
    }

    fn panelRect(a: *const App) Rect {
        const w = @min(a.width - a.u(40), a.u(660));
        const h = @min(a.height - a.u(40), a.u(740));
        return .{ .x = @round((a.width - w) / 2), .y = @round((a.height - h) / 2), .w = @round(w), .h = @round(h) };
    }

    fn panelKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        a.needs_frame = true;
        switch (sym) {
            c.XKB_KEY_Escape => return a.closePanel(),
            c.XKB_KEY_Up => a.panel_scroll = @max(0, a.panel_scroll - a.u(60)),
            c.XKB_KEY_Down => a.panel_scroll = @min(a.panel_max, a.panel_scroll + a.u(60)),
            c.XKB_KEY_Page_Up => a.panel_scroll = @max(0, a.panel_scroll - a.u(400)),
            c.XKB_KEY_Page_Down => a.panel_scroll = @min(a.panel_max, a.panel_scroll + a.u(400)),
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => if (a.panel == .help) if (a.panel_first) |cmd| a.panelRun(cmd),
            else => {
                if (m.ctrl and !m.alt and sym == c.XKB_KEY_comma) return a.openPanel(.settings);
                if (a.panel != .help or m.ctrl or m.alt) return;
                if (sym == c.XKB_KEY_BackSpace) {
                    a.help_q.backspace();
                } else if (utf8.len > 0 and utf8[0] >= 0x20 and utf8[0] != 0x7f) {
                    a.help_q.insert(a.gpa, utf8);
                } else return;
                a.panel_scroll = 0;
            },
        }
    }

    fn panelRun(a: *App, cmd: Cmd) void {
        if (cmd == .settings) return a.openPanel(.settings);
        if (cmd == .help) return a.openPanel(.help);
        a.closePanel();
        a.run(cmd);
    }

    fn panelPress(a: *App, x: f32, y: f32) void {
        if (!a.panelRect().contains(x, y)) return a.closePanel();
        for (a.panel_hits.items) |h| if (h.rc.contains(x, y)) switch (h.act) {
            .cmd => |cmd| return a.panelRun(cmd),
            .close => return a.closePanel(),
            .search => return,
            .set => |sv| return a.setSetting(sv[0], sv[1]),
        };
    }

    fn panelHit(a: *App, rc: Rect, act: PanelAct) void {
        a.panel_hits.append(a.gpa, .{ .rc = rc, .act = act }) catch {};
    }

    fn setSetting(a: *App, row: u8, val: u8) void {
        inline for (set_rows, 0..) |sr, ri| if (ri == row) {
            const T = @FieldType(settings_mod.Settings, sr.name);
            if (T == bool) {
                @field(a.cfg, sr.name) = val != 0;
            } else {
                const names = @typeInfo(T).@"enum".field_names;
                if (val < names.len) @field(a.cfg, sr.name) = std.meta.stringToEnum(T, names[val]).?;
            }
        };
        const tape_was = a.d.tape != null;
        a.applySettings(true);
        // history back on: the tape starts again from a full copy of the note
        if (a.cfg.tape and !tape_was and a.rewind == null) if (a.note) |i| {
            a.tw.attach(a.st.notes.items[i].dir, null);
            a.d.tape = &a.tw;
        };
    }

    /// Puts the settings into effect (and with `save`, writes them).
    fn applySettings(a: *App, save: bool) void {
        a.th = switch (a.cfg.theme) {
            .desktop => theme.load(a.gpa),
            .light => theme.Theme.light,
            .dark => theme.Theme.fallback,
        };
        a.erase_whole = a.cfg.erase_whole;
        const want_order: store.Order = switch (a.cfg.sort) {
            .edited => .edited,
            .created => .created,
            .title => .title,
        };
        if (a.st.order != want_order) {
            a.st.order = want_order;
            a.resort();
        }
        const sp = a.cfg.smoothingParams();
        a.feel = .{ sp[0], sp[1], a.cfg.pressureGamma() };
        a.builder.min_hz = sp[0];
        a.builder.beta = sp[1];
        a.builder.gamma = a.feel[2];
        if (a.rewind == null and !a.cfg.tape) a.d.tape = null;
        if (save) {
            a.sidebar = a.cfg.sidebar;
            a.cfg.save();
        }
        a.needs_frame = true;
    }

    fn drawPanel(a: *App) void {
        const r = a.r;
        const th = &a.th;
        a.panel_hits.clearRetainingCapacity();
        r.rect(0, 0, a.width, a.height, th.crust.alpha(if (th.paper) 0.18 else 0.45), 0);
        const pr = a.panelRect();
        r.shadow(.{ .x = pr.x, .y = pr.y + a.u(8), .w = pr.w, .h = pr.h }, th.crust.alpha(if (th.paper) 0.25 else 0.6), a.u(14), a.u(26));
        r.border(pr, th.mantle, th.surface2.alpha(0.7), 1, a.u(14));
        const f_semi = a.fonts.fileForWeight(.sans, .semibold);
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        _ = a.text(if (a.panel == .help) "Help" else "Settings", pr.x + a.u(22), pr.y + a.u(36), f_semi, a.u(17), th.fg, null);
        // close
        const cl: Rect = .{ .x = pr.x + pr.w - a.u(42), .y = pr.y + a.u(15), .w = a.u(28), .h = a.u(28) };
        if (a.hover(cl)) r.rectR(cl, th.surface1, cl.w / 2);
        const k = cl.w * 0.34;
        a.thinLine(.{ .{ cl.x + k, cl.y + k }, .{ cl.x + cl.w - k, cl.y + cl.h - k } }, th.subtext);
        a.thinLine(.{ .{ cl.x + cl.w - k, cl.y + k }, .{ cl.x + k, cl.y + cl.h - k } }, th.subtext);
        a.panelHit(cl, .close);
        const head_h = a.u(58);
        const foot_h = a.u(56);
        const body: Rect = .{ .x = pr.x, .y = pr.y + head_h, .w = pr.w, .h = pr.h - head_h - foot_h };
        r.rect(pr.x + 1, body.y, pr.w - 2, 1, th.surface1.alpha(0.9), 0);
        r.rect(pr.x + 1, body.y + body.h, pr.w - 2, 1, th.surface1.alpha(0.9), 0);
        if (a.panel == .help) {
            // the search line
            const sf: Rect = .{ .x = pr.x + a.u(86), .y = pr.y + a.u(15), .w = pr.w - a.u(86) - a.u(54), .h = a.u(28) };
            r.border(sf, th.bg, th.surface1, 1, a.u(8));
            a.icon(.search, sf.x + a.u(5), sf.y + a.u(4), a.u(20), th.dim, false);
            const qs = a.u(12);
            const qx = sf.x + a.u(30);
            const qb = sf.y + sf.h / 2 + qs * 0.36;
            if (a.help_q.text.items.len == 0) {
                _ = a.text("Type to find a feature or a key", qx, qb, f_reg, qs, th.dim, sf.w - a.u(40));
            } else _ = a.text(a.help_q.text.items, qx, qb, f_reg, qs, th.fg, sf.w - a.u(40));
            const cw = a.textW(a.help_q.text.items[0..a.help_q.caret], f_reg, qs);
            r.rect(@round(qx + cw), sf.y + a.u(6), 1.5 * a.scale, sf.h - a.u(12), th.ink(.accent), 0);
            a.panelHit(sf, .search);
        }
        r.clip(body);
        const total = if (a.panel == .help) a.drawHelpBody(body) else a.drawSettingsBody(body);
        r.clip(null);
        a.panel_max = @max(0, total - body.h);
        a.panel_scroll = @min(a.panel_scroll, a.panel_max);
        // footer
        const fy = body.y + body.h;
        if (a.panel == .help) {
            const btns = [_]struct { name: []const u8, cmd: Cmd }{
                .{ .name = "Welcome tour", .cmd = .welcome },
                .{ .name = "All commands   Ctrl P", .cmd = .commands },
                .{ .name = "Settings", .cmd = .settings },
            };
            var x = pr.x + a.u(16);
            const bs = a.u(11.5);
            for (btns) |bt| {
                const w = a.textW(bt.name, f_reg, bs) + a.u(24);
                const rc: Rect = .{ .x = x, .y = fy + (foot_h - a.u(30)) / 2, .w = w, .h = a.u(30) };
                r.rectR(rc, if (a.hover(rc)) th.surface2 else th.surface1, rc.h / 2);
                _ = a.text(bt.name, rc.x + a.u(12), rc.y + rc.h / 2 + bs * 0.36, f_reg, bs, th.fg, null);
                a.panelHit(rc, .{ .cmd = bt.cmd });
                x += w + a.u(8);
            }
        } else {
            var pb: [1024]u8 = undefined;
            var lb: [1400]u8 = undefined;
            const line1 = std.fmt.bufPrint(&lb, "Saved as you change them, in {s}", .{settings_mod.Settings.path(&pb)}) catch "";
            const sz = a.u(10.5);
            _ = a.text(line1, pr.x + a.u(22), fy + a.u(22), f_reg, sz, th.dim, pr.w - a.u(44));
            const kl = "Keyboard shortcuts…";
            const kw = a.textW(kl, f_reg, sz);
            const krc: Rect = .{ .x = pr.x + pr.w - a.u(22) - kw - a.u(8), .y = fy + a.u(8), .w = kw + a.u(16), .h = a.u(22) };
            if (a.hover(krc)) r.rectR(krc, th.surface1, a.u(6));
            _ = a.text(kl, krc.x + a.u(8), fy + a.u(22), f_reg, sz, th.ink(.accent), null);
            a.panelHit(krc, .{ .cmd = .edit_keys });
            var lb2: [1400]u8 = undefined;
            const line2 = std.fmt.bufPrint(&lb2, "{d} notes in {s} · lekha uses {d:.1} MB of memory", .{ a.st.notes.items.len, a.st.root, @as(f64, @floatFromInt(a.panel_mem)) / (1024 * 1024) }) catch "";
            _ = a.text(line2, pr.x + a.u(22), fy + a.u(40), f_reg, sz, th.dim, pr.w - a.u(44));
        }
    }

    /// Every word of the query appears in the row (what it does or how), ignoring case.
    fn helpMatches(q: []const u8, it: help.Item) bool {
        var words = std.mem.tokenizeScalar(u8, q, ' ');
        while (words.next()) |w| {
            if (std.ascii.findIgnoreCase(it.what, w) == null and std.ascii.findIgnoreCase(it.how, w) == null) return false;
        }
        return true;
    }

    /// Draws the Help rows; returns their full height.
    fn drawHelpBody(a: *App, body: Rect) f32 {
        const r = a.r;
        const th = &a.th;
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_semi = a.fonts.fileForWeight(.sans, .semibold);
        const q = a.help_q.text.items;
        const y0 = body.y + a.u(8) - a.panel_scroll;
        var y = y0;
        a.panel_first = null;
        for (help.sections) |sec| {
            var any = false;
            for (sec.items) |it| any = any or helpMatches(q, it);
            if (!any) continue;
            _ = a.text(sec.title, body.x + a.u(22), y + a.u(20), f_semi, a.u(11.5), th.ink(.accent), null);
            y += a.u(28);
            for (sec.items) |it| {
                if (!helpMatches(q, it)) continue;
                const row: Rect = .{ .x = body.x + a.u(12), .y = y, .w = body.w - a.u(24), .h = a.u(30) };
                const cmd: ?Cmd = if (it.cmd.len > 0) std.meta.stringToEnum(Cmd, it.cmd) else null;
                const visible = row.y + row.h > body.y and row.y < body.y + body.h;
                if (cmd) |cm| {
                    if (a.panel_first == null) a.panel_first = cm;
                    if (visible) {
                        if (a.hover(row) and body.contains(a.mx, a.my)) r.rectR(row, th.surface1.alpha(0.85), a.u(7));
                        a.panelHit(row, .{ .cmd = cm });
                    }
                }
                if (visible) {
                    const base = y + row.h / 2 + a.u(12) * 0.36;
                    _ = a.text(it.what, row.x + a.u(10), base, f_reg, a.u(12), th.fg, row.w * 0.56);
                    const hs = a.u(11);
                    const max_w = row.w * 0.4;
                    const hw = @min(a.textW(it.how, f_reg, hs), max_w);
                    const right = row.x + row.w - a.u(10) - (if (cmd != null) a.u(14) else 0);
                    _ = a.text(it.how, right - hw, base, f_reg, hs, th.subtext, max_w);
                    if (cmd != null) _ = a.text("›", row.x + row.w - a.u(16), base, f_reg, a.u(13), th.dim, null);
                }
                y += a.u(30);
            }
            y += a.u(10);
        }
        if (y == y0) {
            _ = a.text("Nothing here matches. The command menu (Ctrl P) lists every action.", body.x + a.u(22), y + a.u(24), f_reg, a.u(12), th.dim, body.w - a.u(44));
            y += a.u(40);
        }
        return y - y0 + a.u(8);
    }

    /// Draws the settings rows; returns their full height.
    fn drawSettingsBody(a: *App, body: Rect) f32 {
        const r = a.r;
        const th = &a.th;
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const f_semi = a.fonts.fileForWeight(.sans, .semibold);
        const y0 = body.y + a.u(6) - a.panel_scroll;
        var y = y0;
        inline for (set_rows, 0..) |sr, ri| {
            if (sr.section.len > 0) {
                y += a.u(6);
                _ = a.text(sr.section, body.x + a.u(22), y + a.u(20), f_semi, a.u(11.5), th.ink(.accent), null);
                y += a.u(28);
            }
            const row_h = a.u(50);
            const x0 = body.x + a.u(22);
            const right = body.x + body.w - a.u(22);
            _ = a.text(sr.title, x0, y + a.u(20), f_med, a.u(12.5), th.fg, body.w * 0.5);
            _ = a.text(sr.note, x0, y + a.u(37), f_reg, a.u(10.5), th.dim, body.w * 0.56);
            const v = @field(a.cfg, sr.name);
            const T = @TypeOf(v);
            const cy = y + row_h / 2 - a.u(1);
            if (T == bool) {
                const sw: Rect = .{ .x = right - a.u(40), .y = cy - a.u(11), .w = a.u(40), .h = a.u(22) };
                r.rectR(sw, if (v) th.ink(.accent) else th.surface2, sw.h / 2);
                const kd = sw.h - a.u(4);
                const kx = if (v) sw.x + sw.w - kd - a.u(2) else sw.x + a.u(2);
                r.rect(kx, sw.y + a.u(2), kd, kd, if (v) th.bg else th.fg.alpha(0.85), kd / 2);
                a.panelHit(sw.inset(-a.u(4)), .{ .set = .{ ri, if (v) 0 else 1 } });
            } else {
                const names = @typeInfo(T).@"enum".field_names;
                const fs = a.u(11.5);
                var widths: [names.len]f32 = undefined;
                var tw: f32 = 0;
                inline for (names, 0..) |nm, vi| {
                    widths[vi] = a.textW(nm, f_reg, fs) + a.u(18);
                    tw += widths[vi];
                }
                const seg: Rect = .{ .x = right - tw - a.u(4), .y = cy - a.u(13), .w = tw + a.u(4), .h = a.u(26) };
                r.rectR(seg, th.surface1, a.u(8));
                var x = seg.x + a.u(2);
                inline for (names, 0..) |nm, vi| {
                    const cell: Rect = .{ .x = x, .y = seg.y + a.u(2), .w = widths[vi], .h = seg.h - a.u(4) };
                    const on = std.mem.eql(u8, @tagName(v), nm);
                    if (on) r.rectR(cell, th.surface2, a.u(6)) else if (a.hover(cell)) r.rectR(cell, th.surface2.alpha(0.45), a.u(6));
                    // "desktop" shows as "Desktop"
                    var cap: [16]u8 = undefined;
                    const n = @min(nm.len, cap.len);
                    @memcpy(cap[0..n], nm[0..n]);
                    cap[0] = std.ascii.toUpper(cap[0]);
                    for (cap[0..n]) |*ch| if (ch.* == '_') {
                        ch.* = ' ';
                    };
                    _ = a.text(cap[0..n], cell.x + a.u(11), cell.y + cell.h / 2 + fs * 0.36, f_reg, fs, if (on) th.fg else th.subtext, null);
                    a.panelHit(cell, .{ .set = .{ ri, vi } });
                    x += widths[vi];
                }
            }
            y += row_h;
        }
        return y - y0 + a.u(10);
    }

    /// The Welcome note: opens it if it is there, else writes it as a new note.
    pub fn openWelcome(a: *App) void {
        const welcome_title = help.welcome[0][3..];
        if (a.noteTitled(welcome_title)) |i| {
            a.open(i);
            a.ensureVisible(i);
            return;
        }
        a.saveNow();
        var d = doc.Doc.initEmpty(a.gpa) catch return;
        d.begin(.{}, .other);
        var bi: u32 = 0;
        for (help.welcome, 0..) |ln, k| {
            const bar = std.mem.indexOfScalar(u8, ln, '|') orelse continue;
            const kind = std.meta.stringToEnum(doc.Kind, ln[0..bar]) orelse .p;
            const body = ln[bar + 1 ..];
            if (k == 0) {
                d.setAttrs(0, .{ .kind = kind });
                d.replace(0, 0, 0, body, 0) catch {};
            } else {
                bi += 1;
                _ = d.insertBlock(bi, .{ .kind = kind }, body) catch {};
            }
        }
        d.commit(.{});
        d.forgetHistory();
        _ = a.adoptNew(d, "");
    }

    // ------------------------------------------------------------ replay (the note's tape)

    pub const Rewind = struct {
        rp: tape.Replay,
        /// the note itself, put aside while the page shows the past
        real: doc.Doc,
        /// position on the tape, in active ms (long pauses squeezed)
        pos: i64 = 0,
        /// tape ms per wall ms; 0 is paused, negative plays backwards
        speed: f32 = 0,
        last_ns: i64 = 0,
        drag: bool = false,
        /// the stroke drawn partly during playback (event index), decoded once
        live: ?usize = null,
        live_pts: std.ArrayList(doc.Point) = .empty,
        live_s: doc.SavedStroke = undefined,
        live_ms: u32 = 0,
    };

    /// Reads the open note again from disk (tests: a new editing session).
    pub fn reopenPub(a: *App) void {
        const i = a.note orelse return;
        a.open(i);
    }

    pub fn enterReplay(a: *App) void {
        if (a.rewind != null) return;
        const i = a.note orelse return;
        a.saveNow();
        const rw = a.gpa.create(Rewind) catch return;
        rw.* = .{ .rp = undefined, .real = a.d };
        a.d = doc.Doc.init(a.gpa);
        rw.rp = tape.Replay.load(a.gpa, a.st.notes.items[i].dir, &a.d) catch {
            a.d.deinit();
            a.d = rw.real;
            a.gpa.destroy(rw);
            a.say("Nothing to replay yet. lekha starts recording as soon as you write");
            return;
        };
        rw.pos = rw.rp.length();
        a.rewind = rw;
        a.ring = null;
        a.brush_card = false;
        a.ink_sel.clearRetainingCapacity();
        a.page.reset();
        a.sel = .{};
        a.needs_frame = true;
    }

    /// Leaves replay; with `restore`, the note becomes the moment shown (one undoable change).
    pub fn exitReplay(a: *App, restore: bool) void {
        const rw = a.rewind orelse return;
        a.rewind = null;
        var moment = a.d;
        a.d = rw.real;
        rw.rp.deinit();
        rw.live_pts.deinit(a.gpa);
        a.gpa.destroy(rw);
        a.page.reset();
        if (restore and moment.blocks.items.len > 0) {
            a.d.begin(a.sel, .other);
            a.d.replaceAll(&moment) catch {};
            a.d.commit(doc.Sel.caret(.{ .block = 0, .off = 0 }));
            a.changed();
        }
        moment.deinit();
        a.sel = a.clampSel(a.sel);
        a.needs_frame = true;
    }

    pub fn rewindSeekPub(a: *App, pos: i64) void {
        a.rewindSeek(pos);
    }

    fn rewindSeek(a: *App, pos: i64) void {
        const rw = a.rewind orelse return;
        rw.pos = std.math.clamp(pos, 0, rw.rp.length());
        rw.rp.seek(rw.rp.countAt(rw.pos)) catch {};
        a.sel = a.clampSel(.{});
        a.needs_frame = true;
    }

    /// Steps playback by the wall time since the last frame.
    fn rewindPlay(a: *App) void {
        const rw = a.rewind orelse return;
        const now = sys.nowNs();
        const dt: f32 = if (rw.last_ns == 0) 16 else @as(f32, @floatFromInt(@min(now - rw.last_ns, 100 * std.time.ns_per_ms))) / std.time.ns_per_ms;
        rw.last_ns = now;
        const next = rw.pos + @as(i64, @intFromFloat(dt * rw.speed));
        a.rewindSeek(next);
        if (rw.pos >= rw.rp.length() and rw.speed > 0) rw.speed = 0;
        if (rw.pos <= 0 and rw.speed < 0) rw.speed = 0;
    }

    fn rewindKey(a: *App, sym: u32, m: Mods) void {
        const rw = a.rewind.?;
        rw.last_ns = 0;
        switch (sym) {
            c.XKB_KEY_Escape => a.exitReplay(false),
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => a.exitReplay(true),
            c.XKB_KEY_space => {
                if (rw.speed != 0) rw.speed = 0 else {
                    if (rw.pos >= rw.rp.length()) a.rewindSeek(0);
                    rw.speed = 1;
                }
            },
            c.XKB_KEY_k, c.XKB_KEY_K => rw.speed = 0,
            c.XKB_KEY_l, c.XKB_KEY_L => rw.speed = if (rw.speed <= 0) 1 else @min(rw.speed * 4, 256),
            c.XKB_KEY_j, c.XKB_KEY_J => rw.speed = if (rw.speed >= 0) -1 else @max(rw.speed * 4, -256),
            c.XKB_KEY_Left, c.XKB_KEY_Right => {
                // one change at a time (with Ctrl, ten seconds)
                rw.speed = 0;
                const k = rw.rp.countAt(rw.pos);
                const ev = rw.rp.events.items;
                if (m.ctrl) {
                    a.rewindSeek(rw.pos + @as(i64, if (sym == c.XKB_KEY_Left) -10_000 else 10_000));
                } else if (sym == c.XKB_KEY_Left) {
                    a.rewindSeek(if (k >= 2) ev[k - 2].act else 0);
                } else if (k < ev.len) a.rewindSeek(ev[k].act);
            },
            c.XKB_KEY_Home => a.rewindSeek(0),
            c.XKB_KEY_End => a.rewindSeek(rw.rp.length()),
            else => {},
        }
        a.needs_frame = true;
    }

    fn rewindBarRect(a: *const App) Rect {
        const cv = a.canvasRect();
        const w = @min(cv.w - a.u(40), a.u(720));
        const h = a.u(44);
        return .{ .x = @round(cv.x + (cv.w - w) / 2), .y = @round(cv.y + cv.h - h - a.u(16)), .w = @round(w), .h = h };
    }

    const RewindParts = struct { play: Rect, track: Rect, restore: Rect, close: Rect };

    fn rewindParts(a: *const App) RewindParts {
        const br = a.rewindBarRect();
        const bs = a.u(30);
        const cy = br.y + (br.h - bs) / 2;
        const restore_w = a.u(68);
        return .{
            .play = .{ .x = br.x + a.u(8), .y = cy, .w = bs, .h = bs },
            .track = .{ .x = br.x + a.u(150), .y = br.y + a.u(10), .w = br.w - a.u(150) - restore_w - a.u(60), .h = br.h - a.u(20) },
            .restore = .{ .x = br.x + br.w - restore_w - a.u(44), .y = cy, .w = restore_w, .h = bs },
            .close = .{ .x = br.x + br.w - a.u(38), .y = cy, .w = bs, .h = bs },
        };
    }

    fn rewindPress(a: *App, x: f32, y: f32) void {
        const rw = a.rewind.?;
        const parts = a.rewindParts();
        rw.last_ns = 0;
        if (parts.play.contains(x, y)) return a.rewindKey(c.XKB_KEY_space, .{});
        if (parts.restore.contains(x, y)) return a.exitReplay(true);
        if (parts.close.contains(x, y)) return a.exitReplay(false);
        if (parts.track.inset(-a.u(6)).contains(x, y)) {
            rw.drag = true;
            rw.speed = 0;
            a.rewindTrackTo(x);
        }
    }

    fn rewindTrackTo(a: *App, x: f32) void {
        const rw = a.rewind orelse return;
        const t = a.rewindParts().track;
        const f = std.math.clamp((x - t.x) / t.w, 0, 1);
        a.rewindSeek(@intFromFloat(f * @as(f32, @floatFromInt(rw.rp.length()))));
    }

    fn drawRewindBar(a: *App) void {
        const rw = a.rewind.?;
        const r = a.r;
        const th = &a.th;
        const br = a.rewindBarRect();
        const parts = a.rewindParts();
        r.shadow(.{ .x = br.x, .y = br.y + a.u(3), .w = br.w, .h = br.h }, th.crust.alpha(if (th.paper) 0.18 else 0.55), br.h / 2, a.u(10));
        r.border(br, th.surface.alpha(0.97), th.surface1.alpha(0.9), 1, br.h / 2);
        // play / pause
        const pl = parts.play;
        if (a.hover(pl)) r.rectR(pl, th.surface1, pl.w / 2);
        if (rw.speed != 0) {
            const bw = a.u(3.5);
            r.rect(pl.x + pl.w * 0.36 - bw / 2, pl.y + pl.h * 0.3, bw, pl.h * 0.4, th.fg, 1);
            r.rect(pl.x + pl.w * 0.64 - bw / 2, pl.y + pl.h * 0.3, bw, pl.h * 0.4, th.fg, 1);
        } else {
            const cx = pl.x + pl.w * 0.54;
            const cy = pl.y + pl.h / 2;
            const k = pl.h * 0.22;
            const tri = [_][2]f32{ .{ cx - k * 0.8, cy - k }, .{ cx - k * 0.8, cy + k }, .{ cx + k, cy } };
            r.streamMesh(&tri, 0, 0, 1, th.fg, .solid);
        }
        // when: the wall time of the moment shown
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(11);
        const k = rw.rp.countAt(rw.pos);
        var tb: [64]u8 = undefined;
        const when = if (k == 0) "start" else blk: {
            const ms = rw.rp.events.items[k - 1].t;
            break :blk timeLabel(&tb, ms);
        };
        _ = a.text(when, pl.x + pl.w + a.u(8), br.y + br.h / 2 + sz * 0.36, f_med, sz, th.subtext, a.u(100));
        // track: activity as faint bars, the part played filled, a knob at the position
        const tr = parts.track;
        const len = @max(rw.rp.length(), 1);
        const bins: usize = @intFromFloat(@max(8, @min(400, tr.w / a.u(3))));
        var counts: [400]u16 = @splat(0);
        var peak: u16 = 1;
        for (rw.rp.events.items) |e| {
            const bi: usize = @intCast(@min(bins - 1, @divTrunc(e.act * @as(i64, @intCast(bins)), len + 1)));
            counts[bi] +|= 1;
            peak = @max(peak, counts[bi]);
        }
        const bw = tr.w / @as(f32, @floatFromInt(bins));
        const played = tr.w * @as(f32, @floatFromInt(rw.pos)) / @as(f32, @floatFromInt(len));
        for (0..bins) |i| {
            if (counts[i] == 0) continue;
            const hgt = @max(a.u(2), tr.h * @sqrt(@as(f32, @floatFromInt(counts[i])) / @as(f32, @floatFromInt(peak))));
            const x = tr.x + @as(f32, @floatFromInt(i)) * bw;
            const on = x < tr.x + played;
            r.rect(x, tr.y + (tr.h - hgt) / 2, @max(1, bw - 1), hgt, if (on) th.ink(.accent).alpha(0.85) else th.subtext.alpha(0.35), 1);
        }
        const kx = tr.x + played;
        r.rect(kx - a.u(1), tr.y - a.u(3), a.u(2), tr.h + a.u(6), th.fg, 1);
        // speed, restore, close
        if (rw.speed != 0 and rw.speed != 1) {
            var sb: [16]u8 = undefined;
            const st = std.fmt.bufPrint(&sb, "{d}×", .{rw.speed}) catch "";
            _ = a.text(st, tr.x + tr.w + a.u(6), br.y + br.h / 2 + sz * 0.36, f_med, sz, th.subtext, null);
        }
        const rs = parts.restore;
        r.rectR(rs, if (a.hover(rs)) th.surface2 else th.surface1, rs.h / 2);
        const tw = a.textW("Restore", f_med, sz);
        _ = a.text("Restore", rs.x + (rs.w - tw) / 2, rs.y + rs.h / 2 + sz * 0.36, f_med, sz, th.fg, null);
        const cl = parts.close;
        if (a.hover(cl)) r.rectR(cl, th.surface1, cl.w / 2);
        const m = cl.w * 0.33;
        const xs = [_][2]f32{ .{ cl.x + m, cl.y + m }, .{ cl.x + cl.w - m, cl.y + cl.h - m } };
        const ys = [_][2]f32{ .{ cl.x + cl.w - m, cl.y + m }, .{ cl.x + m, cl.y + cl.h - m } };
        a.thinLine(xs, th.subtext);
        a.thinLine(ys, th.subtext);
    }

    fn thinLine(a: *App, ends: [2][2]f32, col: Color) void {
        const dx = ends[1][0] - ends[0][0];
        const dy = ends[1][1] - ends[0][1];
        const l = @max(@sqrt(dx * dx + dy * dy), 0.001);
        const w = a.u(0.8);
        const nx = -dy / l * w;
        const ny = dx / l * w;
        const q = [_][2]f32{
            .{ ends[0][0] + nx, ends[0][1] + ny }, .{ ends[0][0] - nx, ends[0][1] - ny }, .{ ends[1][0] + nx, ends[1][1] + ny },
            .{ ends[0][0] - nx, ends[0][1] - ny }, .{ ends[1][0] - nx, ends[1][1] - ny }, .{ ends[1][0] + nx, ends[1][1] + ny },
        };
        a.r.streamMesh(&q, 0, 0, 1, col, .solid);
    }

    /// "12 Dec 14:55:03" for a wall time in ms (local time).
    fn timeLabel(buf: []u8, ms: i64) []const u8 {
        var t: c.time_t = @intCast(@divTrunc(ms, 1000));
        var tm: c.struct_tm = undefined;
        if (c.localtime_r(&t, &tm) == null) return "";
        const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
        return std.fmt.bufPrint(buf, "{d} {s} {d:0>2}:{d:0>2}:{d:0>2}", .{ @as(u32, @intCast(tm.tm_mday)), months[@intCast(@mod(tm.tm_mon, 12))], @as(u32, @intCast(tm.tm_hour)), @as(u32, @intCast(tm.tm_min)), @as(u32, @intCast(tm.tm_sec)) }) catch "";
    }

    /// During playback, the next stroke grows along its points as it was drawn.
    fn drawRewindStroke(a: *App, view: page_mod.Page.View) void {
        const rw = a.rewind.?;
        if (rw.speed <= 0) return;
        const k = rw.rp.countAt(rw.pos);
        const ev = rw.rp.events.items;
        if (k >= ev.len or ev[k].kind != .add_stroke) return;
        if (rw.live != k) {
            const got = rw.rp.strokeOf(ev[k]) catch return;
            rw.live_pts.clearRetainingCapacity();
            rw.live_pts.appendSlice(a.gpa, got.s.points) catch return;
            rw.live_s = got.s;
            rw.live_s.points = rw.live_pts.items;
            rw.live_ms = got.ms;
            rw.live = k;
        }
        const prev = if (k > 0) ev[k - 1].act else 0;
        const span: f32 = @floatFromInt(@max(1, @min(@as(i64, rw.live_ms), ev[k].act - prev)));
        const left: f32 = @floatFromInt(ev[k].act - rw.pos);
        if (left >= span) return;
        const frac = std.math.clamp(1 - left / span, 0, 1);
        const n: usize = @max(1, @as(usize, @intFromFloat(frac * @as(f32, @floatFromInt(rw.live_pts.items.len)))));
        const s = rw.live_s;
        ink.mesh(a.gpa, rw.live_pts.items[0..@min(n, rw.live_pts.items.len)], s.width, s.tool, &a.page.verts) catch return;
        const top = a.pg().blockTop(&a.d, s.block);
        a.r.clip(view.clip);
        a.r.streamMesh(a.page.verts.items, view.ox + s.x, view.oy + top + s.y, 1, page_mod.inkColor(&a.th, s.color, s.tool), page_mod.inkFill(s.tool));
        a.r.clip(null);
    }

    // ------------------------------------------------------------ pen hover and ring

    /// Where a hovering pen would touch down: a ring the size and colour of its mark (or of
    /// the eraser), since on a tablet without a screen the eye never sees the nib.
    fn drawNibPreview(a: *App) void {
        if (!a.cfg.hover or !a.pen_near or a.ring != null or a.pen_pan != null or a.drag != .none) return;
        if (!a.canvasRect().contains(a.mx, a.my) or a.paletteRect().contains(a.mx, a.my)) return;
        const r = a.r;
        const th = &a.th;
        const erasing = a.pen_btn1 or a.tool == .eraser;
        if (erasing) {
            const rad = a.u(7);
            r.border(.{ .x = a.mx - rad, .y = a.my - rad, .w = 2 * rad, .h = 2 * rad }, th.bg.alpha(0.25), th.fg.alpha(0.7), 1, rad);
            return;
        }
        if (a.tool != .pen and a.tool != .marker and a.tool != .text) return;
        const t = a.inkTool();
        const rad = @max(ink.nibRadius(t, a.widths[@backingInt(t)]), 1.5);
        const col = page_mod.inkColor(th, if (t == .marker) a.marker_color else a.color, t);
        r.rect(a.mx - rad, a.my - rad, 2 * rad, 2 * rad, col.alpha(0.55), rad);
        const o = rad + 2;
        r.border(.{ .x = a.mx - o, .y = a.my - o, .w = 2 * o, .h = 2 * o }, th.bg.alpha(0), th.fg.alpha(0.35), 1, o);
    }

    const RingItem = union(enum) { brush: doc.Tool, tool: Tool, color: theme.Ink };
    const ring_outer = [_]RingItem{
        .{ .brush = .pen },   .{ .brush = .ball },  .{ .brush = .brush }, .{ .brush = .pencil }, .{ .brush = .nib },
        .{ .tool = .marker }, .{ .tool = .eraser }, .{ .tool = .lasso },  .{ .tool = .text },
    };

    /// Item `i` of the ring: outer tools, then inner colours. Centre in screen pixels.
    fn ringSpot(a: *const App, i: usize) [2]f32 {
        const c0 = a.ring.?;
        const n_out = ring_outer.len;
        const outer = i < n_out;
        const k = if (outer) i else i - n_out;
        const n: f32 = @floatFromInt(if (outer) n_out else pal_colors.len);
        const ang = -std.math.pi / 2.0 + @as(f32, @floatFromInt(k)) / n * std.math.tau;
        const rad = if (outer) a.u(78) else a.u(40);
        return .{ c0[0] + @cos(ang) * rad, c0[1] + @sin(ang) * rad };
    }

    fn ringItem(i: usize) RingItem {
        return if (i < ring_outer.len) ring_outer[i] else .{ .color = pal_colors[i - ring_outer.len] };
    }

    fn ringAt(a: *const App, x: f32, y: f32) ?usize {
        var best: ?usize = null;
        var bd: f32 = a.u(17) * a.u(17);
        for (0..ring_outer.len + pal_colors.len) |i| {
            const p = a.ringSpot(i);
            const d = (p[0] - x) * (p[0] - x) + (p[1] - y) * (p[1] - y);
            if (d < bd) {
                bd = d;
                best = i;
            }
        }
        return best;
    }

    fn ringPress(a: *App, x: f32, y: f32) void {
        const hit = a.ringAt(x, y);
        a.ring = null;
        a.needs_frame = true;
        const i = hit orelse return;
        switch (ringItem(i)) {
            .brush => |t| a.chooseBrush(t),
            .tool => |t| a.setTool(t),
            .color => |ic| {
                if (a.tool == .lasso and a.ink_sel.items.len > 0) return a.recolorInk(ic);
                if (a.tool == .marker) a.marker_color = ic else {
                    a.color = ic;
                    if (a.tool != .pen) a.setTool(.pen);
                }
            },
        }
    }

    fn drawRing(a: *App) void {
        const r = a.r;
        const th = &a.th;
        const c0 = a.ring.?;
        const big = a.u(104);
        r.shadow(.{ .x = c0[0] - big, .y = c0[1] - big + a.u(3), .w = 2 * big, .h = 2 * big }, th.crust.alpha(if (th.paper) 0.2 else 0.55), big, a.u(14));
        r.border(.{ .x = c0[0] - big, .y = c0[1] - big, .w = 2 * big, .h = 2 * big }, th.surface.alpha(0.97), th.surface1.alpha(0.9), 1, big);
        const hot = a.ringAt(a.mx, a.my);
        var pts: [24]doc.Point = undefined;
        sampleStroke(&pts, a.scale * 0.42);
        const bs = a.u(26);
        for (0..ring_outer.len + pal_colors.len) |i| {
            const p = a.ringSpot(i);
            const item = ringItem(i);
            const on = switch (item) {
                .brush => |t| a.tool == .pen and a.brush == t,
                .tool => |t| a.tool == t,
                .color => |ic| ic == (if (a.tool == .marker) a.marker_color else a.color),
            };
            const disc = a.u(15);
            if (on or hot == i) r.rect(p[0] - disc, p[1] - disc, 2 * disc, 2 * disc, if (on) th.surface2 else th.surface1, disc);
            switch (item) {
                .brush => |t| {
                    ink.mesh(a.gpa, &pts, a.widths[@backingInt(t)], t, &a.page.verts) catch {};
                    r.streamMesh(a.page.verts.items, p[0], p[1], 1, page_mod.inkColor(th, a.color, t), page_mod.inkFill(t));
                },
                .tool => |t| {
                    const ic: ?icons.Icon = switch (t) {
                        .marker => .marker,
                        .eraser => if (a.erase_whole) .eraser else .eraser_part,
                        .lasso => .lasso,
                        else => null,
                    };
                    const col = if (t == .marker) th.ink(a.marker_color) else th.fg;
                    if (ic) |icn| a.icon(icn, p[0] - bs / 2, p[1] - bs / 2, bs, col, false) else a.textIcon(p[0] - bs / 2, p[1] - bs / 2, bs, col);
                },
                .color => |ic| {
                    const d = a.u(13);
                    r.rect(p[0] - d / 2, p[1] - d / 2, d, d, th.ink(ic), d / 2);
                },
            }
        }
        // the name of what the pen points at, in the middle
        if (hot) |i| {
            const name: []const u8 = switch (ringItem(i)) {
                .brush => |t| for (card_brushes) |cb| {
                    if (cb.tool == t) break cb.name;
                } else "",
                .tool => |t| switch (t) {
                    .marker => "Highlighter",
                    .eraser => if (a.erase_whole) "Eraser" else "Cutting eraser",
                    .lasso => "Lasso",
                    else => "Text",
                },
                .color => |ic| @tagName(ic),
            };
            const f_med = a.fonts.fileForWeight(.sans, .medium);
            const sz = a.u(10.5);
            const tw = a.textW(name, f_med, sz);
            _ = a.text(name, c0[0] - tw / 2, c0[1] + sz * 0.36, f_med, sz, th.subtext, null);
        }
    }

    // ------------------------------------------------------------ input: pointer

    pub fn cursor(a: *const App) Cursor {
        if (a.quick != null) return if (a.quickRect().contains(a.mx, a.my)) .pointer else .default;
        if (a.paletteRect().contains(a.mx, a.my) or (a.brush_card and a.brushCardRect().contains(a.mx, a.my))) return .pointer;
        if (a.mx < a.sidebarW()) return if (a.searchRect().contains(a.mx, a.my)) .text else .default;
        if (a.my < a.headerH()) return .default;
        if (a.drag == .space or a.space_armed or @constCast(a).inGutter(a.mx, a.my)) return .row_resize;
        return switch (a.tool) {
            .text => .text,
            .pen, .marker, .eraser => .crosshair,
            .lasso => if (a.drag == .xform_ink or (a.drag == .none and @constCast(a).knobAt(a.toPage(a.mx, a.my)[0], a.toPage(a.mx, a.my)[1]) != null)) .pointer else if (a.drag == .move_ink or @constCast(a).overInkSel(a.mx, a.my)) .move else .crosshair,
        };
    }

    pub fn pointerMove(a: *App, x: f32, y: f32) void {
        a.mx = x;
        a.my = y;
        a.needs_frame = true;
        if (a.ctx != null) {
            a.ctx.?.sel = a.ctxRowAt(x, y);
            return;
        }
        if (a.rewind) |rw| {
            if (rw.drag) a.rewindTrackTo(x);
            return;
        }
        if (a.menu) |*mn| if (a.menuRowAt(x, y)) |row| {
            mn.sel = row;
        };
        if (a.quick) |*q| {
            if (a.quickRowAt(x, y)) |row| q.sel = row;
            return;
        }
        if (a.graph_on) {
            a.graphMove(x, y);
            if (a.drag == .graph_node or a.drag == .graph_pan) return;
        }
        switch (a.drag) {
            .select => {
                const p = a.toPage(x, y);
                const pos = a.pg().hit(&a.d, p[0], p[1]);
                a.sel.head = pos;
                if (a.clicked.count == 2) a.extendWords();
                if (y > a.height - a.u(20)) a.scroll_target += a.u(14);
                if (y < a.headerH() + a.u(10)) a.scroll_target -= a.u(14);
            },
            .ink => {
                const p = a.toPage(x, y);
                a.inkMove(p[0], p[1], null);
            },
            .erase => a.eraseAt(x, y),
            .scrub => a.scrubMove(x),
            .dg_node => a.diagramMove(x, y),
            .thumb => if (a.thumbRect()) |rc| a.thumbMove(y, a.canvasRect().h - a.headerH() - a.u(8), rc.h),
            .lasso, .move_ink, .xform_ink => {
                const p = a.toPage(x, y);
                a.lassoMove(p[0], p[1]);
            },
            .space => {
                const p = a.toPage(x, y);
                a.space_dy = p[1] - a.space_y0;
            },
            .shape_vertex => {
                const p = a.toPage(x, y);
                a.shapeVertexMove(p[0], p[1]);
            },
            .laser => {
                const p = a.toPage(x, y);
                const l = a.laser_pts.items[a.laser_pts.items.len - 1];
                if (@abs(p[0] - l.x) + @abs(p[1] - l.y) >= 1.5) a.laser_pts.append(a.gpa, .{ .x = p[0], .y = p[1], .p = 1 }) catch {};
                a.laser_last = sys.nowMs();
            },
            .none => if (a.note_press) |np| {
                if (@abs(x - np.x) + @abs(y - np.y) > a.u(8)) a.drag = .note;
            },
            else => {},
        }
    }

    fn folderRowAt(a: *App, x: f32, y: f32) ?usize {
        if (x > a.sidebarW()) return null;
        const ft = a.foldersTop();
        if (y < ft or y >= a.tagsTop()) return null;
        const row: usize = @intFromFloat((y - ft) / a.folderRowH());
        if (row > a.st.folders.items.len) return null;
        return row;
    }

    fn dropNote(a: *App) void {
        const np = a.note_press orelse return;
        a.note_press = null;
        const row = a.folderRowAt(a.mx, a.my) orelse return;
        const folder: []const u8 = if (row == 0) "" else a.st.folders.items[row - 1];
        a.moveNote(np.ni, folder);
    }

    pub fn moveNote(a: *App, ni: usize, folder: []const u8) void {
        if (ni >= a.st.notes.items.len) return;
        const is_open = a.note != null and a.note.? == ni;
        if (is_open) a.saveNow();
        const old_dir = a.gpa.dupe(u8, a.st.notes.items[ni].dir) catch return;
        defer a.gpa.free(old_dir);
        a.st.moveToFolder(ni, folder) catch |e| {
            if (e != error.Same) a.say("Could not move the note");
            return;
        };
        const new_dir = a.st.notes.items[ni].dir;
        for (a.hist.items) |*h| if (std.mem.eql(u8, h.*, old_dir)) {
            const nd = a.gpa.dupe(u8, new_dir) catch continue;
            a.gpa.free(h.*);
            h.* = nd;
        };
        if (is_open) a.tw.flush(new_dir, a.st.saved_hash);
        a.refreshLinks();
        a.refilter();
        var mb: [200]u8 = undefined;
        a.say(if (folder.len == 0) "Moved out of its folder" else std.fmt.bufPrint(&mb, "Moved to {s}", .{folder}) catch "Moved");
    }

    fn drawNoteDrag(a: *App) void {
        if (a.drag != .note) return;
        const np = a.note_press orelse return;
        if (np.ni >= a.st.notes.items.len) return;
        const r = a.r;
        const th = &a.th;
        const m = &a.st.notes.items[np.ni];
        const t = if (a.note != null and a.note.? == np.ni) a.d.title() else m.title;
        const label = if (t.len == 0) "New Note" else t;
        const f = a.fonts.fileForWeight(.sans, .semibold);
        const sz = a.u(11.5);
        const w = @min(a.textW(label, f, sz) + a.u(24), a.u(240));
        if (a.folderRowAt(a.mx, a.my)) |row| {
            const ry = a.foldersTop() + @as(f32, @floatFromInt(row)) * a.folderRowH();
            r.border(.{ .x = a.u(6), .y = ry, .w = a.sidebarW() - a.u(12), .h = a.folderRowH() }, th.ink(.accent).alpha(0.12), th.ink(.accent).alpha(0.8), 1.5, a.u(6));
        }
        const rc: Rect = .{ .x = a.mx + a.u(10), .y = a.my - a.u(14), .w = w, .h = a.u(28) };
        r.shadow(rc, th.crust.alpha(0.4), a.u(8), a.u(10));
        r.border(rc, th.surface.alpha(0.97), th.surface1, 1, a.u(8));
        _ = a.text(label, rc.x + a.u(12), rc.y + rc.h / 2 + sz * 0.36, f, sz, th.fg, w - a.u(24));
    }

    fn inGutter(a: *App, x: f32, y: f32) bool {
        if (a.tool == .text or a.graph_on or a.rewind != null or a.drag != .none) return false;
        const cv = a.canvasRect();
        if (y < cv.y + a.headerH() or y > cv.y + cv.h or a.paletteRect().contains(x, y)) return false;
        const o = a.pageOrigin();
        return x >= cv.x + a.u(2) and x < @min(cv.x + a.u(26), o[0] - a.u(24));
    }

    fn insertSpace(a: *App, y0: f32, dy: f32) void {
        if (@abs(dy) < 4) return;
        const pv = a.pg();
        const n = a.d.blocks.items.len;
        const tops = pv.tops.items;
        var bi: usize = n;
        if (y0 < tops[n]) {
            bi = 1;
            var best: f32 = std.math.inf(f32);
            for (1..n + 1) |i| {
                const dd = @abs(tops[i] - y0);
                if (dd < best) {
                    best = dd;
                    bi = i;
                }
            }
        }
        var moved: std.ArrayList(usize) = .empty;
        defer moved.deinit(a.gpa);
        for (a.d.strokes.items, 0..) |*s, i| {
            const o = pv.strokeOrigin(&a.d, s);
            if (o[1] + s.bounds.y < y0 - 1) continue;
            const sb = pv.index.get(s.block) orelse continue;
            if (sb < bi) moved.append(a.gpa, i) catch return;
        }
        var shift: f32 = dy;
        if (dy < 0 and bi < n) {
            var k = bi;
            while (k > 1) {
                const b = &a.d.blocks.items[k - 1];
                if (b.len() != 0 or b.attrs.kind != .p or tops[k - 1] < y0 + dy - 2) break;
                k -= 1;
            }
            if (k == bi) return a.say("Only empty lines can be taken away here");
        }
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        if (dy > 0 and bi < n) {
            const ty = layout.typo(.p, a.pageScale());
            const blank_h = ty.size * ty.line + ty.after;
            const cnt: usize = @intFromFloat(@max(1, @round(dy / @max(blank_h, 1))));
            const old_top = tops[bi];
            for (0..cnt) |_| _ = a.d.insertBlock(@intCast(bi), .{}, "") catch break;
            shift = a.pg().tops.items[bi + cnt] - old_top;
            if (a.sel.head.block >= bi) a.sel.head.block += @intCast(cnt);
            if (a.sel.anchor.block >= bi) a.sel.anchor.block += @intCast(cnt);
        } else if (dy < 0 and bi < n) {
            var k = bi;
            while (k > 1) {
                const b = &a.d.blocks.items[k - 1];
                if (b.len() != 0 or b.attrs.kind != .p or tops[k - 1] < y0 + dy - 2) break;
                k -= 1;
            }
            const cnt = bi - k;
            shift = -(tops[bi] - tops[k]);
            for (0..cnt) |_| {
                const t2 = a.pg().tops.items;
                a.d.removeBlock(@intCast(k), a.d.blocks.items[k - 1].id, t2[k] - t2[k - 1]) catch break;
            }
            a.sel = doc.Sel.caret(.{ .block = @intCast(k - 1), .off = a.d.blocks.items[k - 1].len() });
        }
        for (moved.items) |i| {
            const s = a.d.strokes.items[i];
            a.d.pinStroke(i, s.block, s.x, s.y + shift);
        }
        a.changed();
    }

    fn drawLaser(a: *App, o: [2]f32) void {
        if (a.laser_pts.items.len == 0) return;
        const age: f32 = if (a.drag == .laser) 0 else @floatFromInt(sys.nowMs() - a.laser_last);
        const fade = std.math.clamp(1 - (age - 900) / 500, 0, 1);
        if (fade <= 0) {
            a.laser_pts.clearRetainingCapacity();
            a.laser_cuts.clearRetainingCapacity();
            return;
        }
        a.needs_frame = true;
        const red = a.th.ink(.red);
        for (a.laser_cuts.items, 0..) |st, i| {
            const en = if (i + 1 < a.laser_cuts.items.len) a.laser_cuts.items[i + 1] else a.laser_pts.items.len;
            const seg = a.laser_pts.items[st..en];
            ink.mesh(a.gpa, seg, a.u(7), .pen, &a.page.verts) catch continue;
            a.r.streamMesh(a.page.verts.items, o[0], o[1], 1, red.alpha(0.25 * fade), .solid);
            ink.mesh(a.gpa, seg, a.u(2.6), .pen, &a.page.verts) catch continue;
            a.r.streamMesh(a.page.verts.items, o[0], o[1], 1, red.mix(theme.Color{ .r = 1, .g = 1, .b = 1 }, 0.35).alpha(fade), .solid);
        }
    }

    fn drawSpace(a: *App, o: [2]f32) void {
        if (a.drag != .space) return;
        const r = a.r;
        const th = &a.th;
        const cv = a.canvasRect();
        const y = o[1] + a.space_y0;
        const dy = a.space_dy;
        const band: Rect = .{ .x = cv.x, .y = if (dy >= 0) y else y + dy, .w = cv.w, .h = @abs(dy) };
        r.rectR(band, (if (dy >= 0) th.ink(.accent) else th.ink(.red)).alpha(0.08), 0);
        r.rect(cv.x, @round(y) - 1, cv.w, 2, th.ink(.accent).alpha(0.8), 0);
        r.rect(cv.x, @round(y + dy) - 1, cv.w, 2, th.ink(.accent).alpha(0.35), 0);
        var mb: [40]u8 = undefined;
        const label = if (dy >= 0) "Make room" else "Take room away";
        const msg = std.fmt.bufPrint(&mb, "{s}", .{label}) catch "";
        const f = a.fonts.fileForWeight(.sans, .semibold);
        _ = a.text(msg, cv.x + a.u(12), @round(y + dy) + (if (dy >= 0) -a.u(6) else a.u(16)), f, a.u(11), th.ink(.accent), null);
    }

    pub fn button(a: *App, b: Button, down: bool, mods: Mods) void {
        a.needs_frame = true;
        a.syncInk();
        if (!down) if (a.rewind) |rw| {
            rw.drag = false;
            return;
        };
        if (!down) {
            if (a.drag == .graph_node or a.drag == .graph_pan) return a.graphRelease(mods);
            a.endDrag();
            return;
        }
        if (b == .right) {
            if (a.ctx != null) {
                a.ctx = null;
                return;
            }
            return a.openContext(a.mx, a.my);
        }
        if (b != .left) return;
        const x = a.mx;
        const y = a.my;
        if (a.ctx != null) {
            if (a.ctxRowAt(x, y)) |row| return a.ctxRun(row);
            a.ctx = null;
            if (!a.ctxRect().contains(x, y)) return;
            return;
        }
        if (a.panel != .none) return a.panelPress(x, y);
        if (a.ring != null) return a.ringPress(x, y);
        if (a.rewind != null) return a.rewindPress(x, y);
        if (a.menu != null and a.menuPress(x, y)) return;
        if (a.quick != null) {
            if (a.quickRowAt(x, y)) |row| {
                a.quick.?.sel = row;
                a.runQuick(false);
            } else if (!a.quickRect().contains(x, y)) a.closeQuick();
            return;
        }
        const now = sys.nowMs();
        if (now - a.clicked.time < 400 and @abs(x - a.clicked.x) < 5 and @abs(y - a.clicked.y) < 5) a.clicked.count += 1 else a.clicked.count = 1;
        a.clicked.time = now;
        a.clicked.x = x;
        a.clicked.y = y;

        if (a.fmtPress(x, y)) return;
        if (a.findClick(x, y)) return;
        if (a.find) |*f| f.focus = false;
        // the brush card, then the palette
        if (a.brush_card and !a.graph_on) {
            if (a.brushCardRect().contains(x, y)) return a.brushCardClick(x, y);
            if (!a.paletteRect().contains(x, y)) a.brush_card = false;
        }
        if (a.tablet and a.tabletExitRect().contains(x, y)) return a.toggleTablet();
        const pr = a.paletteRect();
        if (pr.contains(x, y) and !a.graph_on and !a.tablet) {
            a.paletteClick(x);
            return;
        }
        if (a.side != null and x >= a.sideRect().x) return a.sidePress(x, y);
        // sidebar
        if (x < a.sidebarW()) {
            a.sidebarClick(x, y);
            return;
        }
        a.search_focus = false;
        if (!a.tablet and !a.capture) {
            if (a.toggleRect().contains(x, y)) {
                a.sidebar = !a.sidebar;
                return;
            }
            if (a.newRect().contains(x, y)) {
                if (a.graph_on) a.closeGraph();
                a.newNote();
                return;
            }
            for (head_btns, 0..) |hb, i| if (a.headBtnRect(i).contains(x, y)) return a.headPress(hb.cmd);
        }
        if (a.graph_on) return a.graphPress(x, y);
        for (a.back_rows.items) |br| if (br.rc.contains(x, y) and y > a.headerH()) {
            const ni = br.note;
            a.open(ni);
            a.ensureVisible(ni);
            return;
        };
        if (y < a.headerH()) return;
        if (a.thumbPress(x, y)) return;
        const p = a.toPage(x, y);
        if (a.laser and a.tool != .text) {
            if (sys.nowMs() - a.laser_last > 1400) {
                a.laser_pts.clearRetainingCapacity();
                a.laser_cuts.clearRetainingCapacity();
            }
            a.laser_cuts.append(a.gpa, a.laser_pts.items.len) catch {};
            a.laser_pts.append(a.gpa, .{ .x = p[0], .y = p[1], .p = 1 }) catch {};
            a.laser_last = sys.nowMs();
            a.drag = .laser;
            return;
        }
        if (a.chipRect()) |cr| if (cr.contains(x, y)) return a.convertRecent();
        if (a.space_armed or a.inGutter(x, y)) {
            a.space_armed = false;
            a.drag = .space;
            a.space_y0 = p[1];
            a.space_dy = 0;
            return;
        }
        if (a.tool == .text and (mods.alt or a.held.alt) and a.startScrub(p[0], p[1])) return;
        if (a.tool == .text) if (a.pg().chartAt(&a.d, p[0], p[1])) |bi| {
            if (a.pg().chartChip(&a.d, bi, p[0], p[1])) return a.cycleChart(bi, mods.shift);
            if (a.diagramPress(bi, p, mods)) return;
            // a click on the chart itself puts the caret at the end of its data
            a.sel = doc.Sel.caret(.{ .block = bi, .off = a.blk(bi).len() });
            a.pending_style = null;
            a.goal_x = null;
            a.blink_epoch = sys.nowMs();
            return;
        };
        switch (a.tool) {
            .text => a.textClick(p[0], p[1], mods),
            .pen, .marker => if (a.shapeHandleAt(p[0], p[1])) |vi| {
                a.startShapeEdit(vi);
            } else if ((mods.ctrl or a.held.ctrl) and a.strokeAtPage(p[0], p[1]) != null) {
                a.pickInk(a.strokeAtPage(p[0], p[1]).?);
            } else if (mods.alt or a.held.alt) {
                a.d.begin(a.sel, .other);
                a.drag = .erase;
                a.eraseAt(x, y);
            } else a.startInk(p[0], p[1], null, a.inkTool()),
            .eraser => {
                a.d.begin(a.sel, .other);
                a.drag = .erase;
                a.eraseAt(x, y);
            },
            .lasso => a.lassoPress(p[0], p[1]),
        }
    }

    fn paletteClick(a: *App, x: f32) void {
        if (x >= a.undoRect(0).x - a.u(2)) {
            if (x < a.undoRect(1).x - a.u(1)) return a.run(.undo);
            return a.run(.redo);
        }
        const pr = a.paletteRect();
        var bx = pr.x + a.u(8);
        for (pal_tools) |t| {
            if (x >= bx and x < bx + a.u(30)) {
                // the pen again: its brushes
                if (t.tool == .pen and a.tool == .pen) {
                    a.brush_card = !a.brush_card;
                    a.needs_frame = true;
                    return;
                }
                if (t.tool == .eraser and a.tool == .eraser) return a.toggleEraser();
                a.setTool(t.tool);
                return;
            }
            bx += a.u(30);
        }
        bx += a.u(13);
        if (a.paletteText()) {
            for (pal_blocks) |pb| {
                if (x >= bx and x < bx + a.u(pal_block_w)) return a.run(pb.cmd);
                bx += a.u(pal_block_w);
            }
            return;
        }
        bx += a.colorsInset();
        for (pal_colors) |ic| {
            if (x >= bx and x < bx + a.u(22)) {
                if (a.tool == .lasso and a.ink_sel.items.len > 0) return a.recolorInk(ic);
                if (a.tool == .marker) a.marker_color = ic else {
                    a.color = ic;
                    if (a.tool != .pen) a.setTool(.pen);
                }
                return;
            }
            bx += a.u(22);
        }
    }

    pub fn setTool(a: *App, t: Tool) void {
        if (t != .lasso) a.ink_sel.clearRetainingCapacity();
        if (t != .pen) a.brush_card = false;
        a.tool = t;
        a.needs_frame = true;
        a.blink_epoch = sys.nowMs();
    }

    fn sidebarClick(a: *App, x: f32, y: f32) void {
        _ = x;
        if (a.searchRect().contains(a.mx, y)) {
            a.search_focus = true;
            a.search.caret = a.search.text.items.len;
            return;
        }
        a.search_focus = false;
        const rh = a.folderRowH();
        const ft = a.foldersTop();
        const nt = a.notesTop();
        const tt = a.tagsTop() + a.u(22);
        if (a.tagsShown() > 0 and y >= tt and y < tt + @as(f32, @floatFromInt(a.tagsShown())) * rh) {
            const row: usize = @intFromFloat((y - tt) / rh);
            const tg = a.tag_list.items[row].name;
            if (std.ascii.eqlIgnoreCase(a.search.text.items, tg)) a.search.clear() else {
                a.search.clear();
                a.search.insert(a.gpa, tg);
            }
            a.list_scroll = 0;
            a.refilter();
            return;
        }
        if (y >= ft and y < a.tagsTop()) {
            const row: usize = @intFromFloat((y - ft) / rh);
            if (a.folder_edit) |fe| if (row == 0 or fe.fi != row - 1) a.commitFolderEdit();
            if (row > 0 and row - 1 < a.st.folders.items.len and a.clicked.count >= 2) return a.startFolderEdit(row - 1);
            if (row == 0) a.folder = null else if (row - 1 < a.st.folders.items.len) a.folder = row - 1 else {
                a.makeFolder();
                if (a.folder) |fi| a.startFolderEdit(fi);
            }
            a.list_scroll = 0;
            a.refilter();
            if (a.visible.items.len > 0) a.open(a.visible.items[0]) else a.newNote();
            return;
        }
        if (y >= nt) {
            const row: usize = @intFromFloat((y - nt + a.list_scroll) / a.noteRowH());
            if (row < a.visible.items.len) {
                const ry = nt - a.list_scroll + @as(f32, @floatFromInt(row)) * a.noteRowH();
                const rrow: Rect = .{ .x = a.u(6), .y = ry + 1, .w = a.sidebarW() - a.u(12), .h = a.noteRowH() - 2 };
                if (a.pinRect(rrow).contains(a.mx, y)) return a.pinAt(a.visible.items[row]);
                a.note_press = .{ .ni = a.visible.items[row], .x = a.mx, .y = y };
                a.open(a.visible.items[row]);
                if (a.note) |cur| a.note_press.?.ni = cur;
            }
        }
    }

    fn pinRect(a: *const App, row: Rect) Rect {
        return .{ .x = row.x + row.w - a.u(26), .y = row.y + a.u(5), .w = a.u(18), .h = a.u(18) };
    }

    fn startFolderEdit(a: *App, fi: usize) void {
        if (fi >= a.st.folders.items.len) return;
        var f: Field = .{};
        f.insert(a.gpa, a.st.folders.items[fi]);
        a.folder_edit = .{ .fi = fi, .field = f };
        a.search_focus = false;
        a.needs_frame = true;
    }

    fn cancelFolderEdit(a: *App) void {
        if (a.folder_edit) |*fe| fe.field.text.deinit(a.gpa);
        a.folder_edit = null;
        a.needs_frame = true;
    }

    fn commitFolderEdit(a: *App) void {
        const fe = a.folder_edit orelse return;
        defer a.cancelFolderEdit();
        const name = std.mem.trim(u8, fe.field.text.items, " \t");
        if (fe.fi >= a.st.folders.items.len) return;
        if (std.mem.eql(u8, name, a.st.folders.items[fe.fi])) return;
        if (a.note != null) a.saveNow();
        const open_dir: ?[]u8 = if (a.note) |i| a.gpa.dupe(u8, a.st.notes.items[i].dir) catch null else null;
        defer if (open_dir) |od| a.gpa.free(od);
        const was = a.gpa.dupe(u8, a.st.folders.items[fe.fi]) catch return;
        defer a.gpa.free(was);
        a.st.renameFolder(fe.fi, name) catch |e| {
            a.say(switch (e) {
                error.Taken => "There is a folder with that name already",
                error.BadName => "A folder name can't be empty, start with a dot or hold a slash",
                else => "Could not rename the folder",
            });
            return;
        };
        for (a.st.folders.items, 0..) |f, k| if (std.mem.eql(u8, f, name)) {
            if (a.folder != null) a.folder = k;
        };
        if (open_dir) |od| {
            var ob: [4096]u8 = undefined;
            const old_prefix = std.fmt.bufPrint(&ob, "{s}/{s}/", .{ a.st.root, was }) catch return;
            var nb: [4096]u8 = undefined;
            const new_dir = if (std.mem.startsWith(u8, od, old_prefix)) std.fmt.bufPrint(&nb, "{s}/{s}/{s}", .{ a.st.root, name, od[old_prefix.len..] }) catch return else od;
            for (a.st.notes.items, 0..) |m, k| if (std.mem.eql(u8, m.dir, new_dir)) {
                a.note = k;
            };
            for (a.hist.items) |*h| if (std.mem.startsWith(u8, h.*, old_prefix)) {
                const nd = std.fmt.allocPrint(a.gpa, "{s}/{s}/{s}", .{ a.st.root, name, h.*[old_prefix.len..] }) catch continue;
                a.gpa.free(h.*);
                h.* = nd;
            };
            if (a.note) |i| a.tw.flush(a.st.notes.items[i].dir, a.st.saved_hash);
        }
        a.refreshLinks();
        a.refilter();
    }

    fn folderEditKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        const fe = &a.folder_edit.?.field;
        const fresh = a.folder_edit.?.fresh;
        a.folder_edit.?.fresh = false;
        if (fresh and (sym == c.XKB_KEY_BackSpace or sym == c.XKB_KEY_Delete or (utf8.len > 0 and !m.ctrl and utf8[0] >= 0x20))) fe.clear();
        if (fresh and sym == c.XKB_KEY_BackSpace) {
            a.needs_frame = true;
            return;
        }
        switch (sym) {
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => return a.commitFolderEdit(),
            c.XKB_KEY_Escape => return a.cancelFolderEdit(),
            c.XKB_KEY_BackSpace => fe.backspace(),
            c.XKB_KEY_Left => if (fe.caret > 0) {
                fe.caret -= 1;
                while (fe.caret > 0 and (fe.text.items[fe.caret] & 0xC0) == 0x80) fe.caret -= 1;
            },
            c.XKB_KEY_Right => if (fe.caret < fe.text.items.len) {
                fe.caret += 1;
                while (fe.caret < fe.text.items.len and (fe.text.items[fe.caret] & 0xC0) == 0x80) fe.caret += 1;
            },
            c.XKB_KEY_Home => fe.caret = 0,
            c.XKB_KEY_End => fe.caret = fe.text.items.len,
            else => if (m.ctrl and (sym == c.XKB_KEY_a or sym == c.XKB_KEY_A)) {
                fe.caret = fe.text.items.len;
                a.folder_edit.?.fresh = true;
            } else if (utf8.len > 0 and !m.ctrl and utf8[0] >= 0x20 and fe.text.items.len < 80) fe.insert(a.gpa, utf8),
        }
        a.needs_frame = true;
    }

    fn makeFolder(a: *App) void {
        var n: u32 = 1;
        var buf: [64]u8 = undefined;
        while (n < 100) : (n += 1) {
            const name = if (n == 1) "New Folder" else std.fmt.bufPrint(&buf, "New Folder {d}", .{n}) catch return;
            var taken = false;
            for (a.st.folders.items) |f| if (std.mem.eql(u8, f, name)) {
                taken = true;
            };
            if (taken) continue;
            a.st.createFolder(name) catch return;
            for (a.st.folders.items, 0..) |f, i| if (std.mem.eql(u8, f, name)) {
                a.folder = i;
            };
            return;
        }
    }

    fn headingAt(a: *App, px: f32, py: f32) ?u32 {
        if (px > -a.u(2) or px < -a.u(30)) return null;
        const pv = a.pg();
        const bi = pv.blockAt(py);
        const k = a.d.blocks.items[bi].attrs.kind;
        if (k != .h1 and k != .h2 and k != .h3) return null;
        if (pv.isHidden(bi)) return null;
        return bi;
    }

    fn toggleFold(a: *App, bi: u32) void {
        a.d.begin(a.sel, .other);
        var at = a.d.blocks.items[bi].attrs;
        at.checked = !at.checked;
        a.d.setAttrs(bi, at);
        if (at.checked and a.sel.head.block > bi) {
            a.d.commit(a.sel);
            a.sel = doc.Sel.caret(.{ .block = bi, .off = a.blk(bi).len() });
        } else a.d.commit(a.sel);
        a.changed();
    }

    fn unfoldAround(a: *App, bi: u32) void {
        const pv = a.pg();
        if (!pv.isHidden(bi)) return;
        var k = bi;
        while (k > 0) {
            k -= 1;
            const b = a.d.blocks.items[k];
            if ((b.attrs.kind == .h1 or b.attrs.kind == .h2 or b.attrs.kind == .h3) and b.attrs.checked) {
                var at = b.attrs;
                at.checked = false;
                a.d.begin(a.sel, .other);
                a.d.setAttrs(k, at);
                a.d.commit(a.sel);
                if (!a.pg().isHidden(bi)) return;
            }
        }
    }

    fn drawFoldMarks(a: *App, o: [2]f32) void {
        if (a.tool != .text) return;
        const pv = &a.page;
        const r = a.r;
        for (a.d.blocks.items, 0..) |b, i| {
            const k = b.attrs.kind;
            if (k != .h1 and k != .h2 and k != .h3) continue;
            if (pv.isHidden(@intCast(i))) continue;
            const top = o[1] + pv.tops.items[i];
            const l = pv.lay(&a.d.blocks.items[i]);
            if (l.lines.items.len == 0) continue;
            const ln = l.lines.items[0];
            const cy = top + ln.baseline - l.typo.size * 0.33;
            if (cy < a.headerH() or cy > a.height) continue;
            const hot = a.my >= top and a.my < top + ln.y + ln.h + a.u(4) and a.mx > o[0] - a.u(34) and a.mx < o[0] + a.page.width;
            if (!b.attrs.checked and !hot) continue;
            const cx = o[0] - a.u(15);
            const s = a.u(4.5);
            const col = if (b.attrs.checked) a.th.ink(.accent) else a.th.dim;
            const tri: [3][2]f32 = if (b.attrs.checked) .{ .{ cx - s * 0.6, cy - s }, .{ cx + s * 0.8, cy }, .{ cx - s * 0.6, cy + s } } else .{ .{ cx - s, cy - s * 0.6 }, .{ cx + s, cy - s * 0.6 }, .{ cx, cy + s * 0.8 } };
            r.streamMesh(&tri, 0, 0, 1, col, .solid);
        }
    }

    fn textClick(a: *App, px: f32, py: f32, mods: Mods) void {
        if (a.clicked.count == 1) if (a.headingAt(px, py)) |hb| return a.toggleFold(hb);
        const pos = a.pg().hit(&a.d, px, py);
        // checkbox?
        const b = &a.d.blocks.items[pos.block];
        if (b.attrs.kind == .check and a.clicked.count == 1) {
            const l = a.pg().lay(b);
            const top = a.pg().tops.items[pos.block];
            const ind = @as(f32, @floatFromInt(b.attrs.indent)) * 22 * layout.pt_px * a.pageScale();
            if (px >= ind - a.u(4) and px < l.text_x and py >= top and py < top + l.lines.items[0].y + l.lines.items[0].h) {
                a.d.begin(a.sel, .other);
                var at = b.attrs;
                at.checked = !at.checked;
                a.d.setAttrs(pos.block, at);
                a.d.commit(a.sel);
                a.changed();
                return;
            }
        }
        if (a.clicked.count == 1 and !mods.shift) {
            if (a.linkAt(pos)) |t| {
                const target = a.gpa.dupe(u8, t) catch return;
                defer a.gpa.free(target);
                if (mods.ctrl) a.openSide(target) else a.followLink(target);
                return;
            }
        }
        a.pending_style = null;
        a.goal_x = null;
        a.d.breakTyping();
        a.blink_epoch = sys.nowMs();
        switch (a.clicked.count) {
            1 => {
                if (mods.shift) a.sel.head = pos else a.sel = doc.Sel.caret(pos);
                a.drag = .select;
            },
            2 => {
                const w = layout.wordAt(a.gpa, b.text.items, pos.off);
                a.sel = .{ .anchor = .{ .block = pos.block, .off = w[0] }, .head = .{ .block = pos.block, .off = w[1] } };
                a.drag = .select;
            },
            else => {
                a.sel = .{ .anchor = .{ .block = pos.block, .off = 0 }, .head = .{ .block = pos.block, .off = b.len() } };
                a.drag = .none;
            },
        }
    }

    fn extendWords(a: *App) void {
        const h = a.sel.head;
        const b = &a.d.blocks.items[h.block];
        const w = layout.wordAt(a.gpa, b.text.items, h.off);
        if (a.sel.anchor.lt(h)) a.sel.head.off = w[1] else a.sel.head.off = w[0];
    }

    fn startInk(a: *App, px: f32, py: f32, pressure: ?f32, t: doc.Tool) void {
        a.ink_started = sys.nowMs();
        a.ink_started_wall = sys.wallMs();
        a.ink_ruled = false;
        // each brush has its own feel: (smoothing cutoff, speed factor, pressure exponent)
        const k: [3]f32 = switch (t) {
            .pen => .{ 1, 1, 1 }, // fountain: full pressure, normal smoothing
            .ball => .{ 1.3, 1, 1.9 }, // ballpoint: an even line, pressure barely matters
            .brush => .{ 0.8, 1.2, 0.75 }, // brush: widens early, smooth sweeps
            .pencil => .{ 1.8, 1.4, 1.2 }, // pencil: keeps the hand's texture
            .nib => .{ 0.9, 1, 1 },
            .marker => .{ 0.5, 0.8, 1.6 }, // highlighter: steady and flat
        };
        a.builder.min_hz = a.feel[0] * k[0];
        a.builder.beta = a.feel[1] * k[1];
        a.builder.gamma = a.feel[2] * k[2];
        a.builder.start(px, py, pressure, a.widths[@backingInt(t)] * a.zoom, t);
        a.drag = .ink;
        a.ink_moved_at = sys.nowMs();
        a.ink_last = .{ px, py };
        a.ink_shape = null;
    }

    /// Feeds the stroke being drawn; once it has become a shape, the pen only rests.
    fn inkMove(a: *App, px: f32, py: f32, pressure: ?f32) void {
        if (a.ink_shape != null) return;
        if (@abs(px - a.ink_last[0]) + @abs(py - a.ink_last[1]) > 2.5) {
            a.ink_last = .{ px, py };
            a.ink_moved_at = sys.nowMs();
        }
        a.builder.add(px, py, pressure);
        if (a.held.shift or a.ink_ruled) a.ruleInk(px, py);
    }

    /// Shift while drawing: the stroke becomes a straight line from where it began to the
    /// pen, held to 15 degree steps when close to one (a ruler you never have to place).
    fn ruleInk(a: *App, px: f32, py: f32) void {
        const b = &a.builder;
        const pts = b.points.items;
        if (pts.len == 0) return;
        a.ink_ruled = true;
        const pr = pts[pts.len - 1].p;
        var dx = px - b.origin[0];
        var dy = py - b.origin[1];
        const len = @sqrt(dx * dx + dy * dy);
        if (len > 0.5) {
            const step = std.math.pi / 12.0;
            const ang = std.math.atan2(dy, dx);
            const snapped = @round(ang / step) * step;
            if (@abs(ang - snapped) < 0.06) {
                dx = @cos(snapped) * len;
                dy = @sin(snapped) * len;
            }
        }
        const n: usize = @max(2, @as(usize, @intFromFloat(len / 3)) + 1);
        b.points.clearRetainingCapacity();
        for (0..n) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n - 1));
            b.points.append(a.gpa, .{ .x = dx * t, .y = dy * t, .p = pr }) catch return;
        }
    }

    /// The pen has rested at the end of a stroke: snap it to the shape it looks like.
    fn dwellSnap(a: *App) void {
        if (a.drag != .ink or !a.builder.active or a.ink_shape != null or a.ink_ruled or a.builder.tool != .pen) return;
        const sh = shapes.recognize(a.gpa, a.builder.points.items) orelse return;
        var pr: f32 = 0;
        for (a.builder.points.items) |p| pr += p.p;
        pr /= @floatFromInt(a.builder.points.items.len);
        shapes.trace(a.gpa, sh, pr, a.builder.width, &a.shape_pts) catch return;
        a.builder.points.clearRetainingCapacity();
        a.builder.points.appendSlice(a.gpa, a.shape_pts.items) catch return;
        a.ink_shape = sh;
        a.needs_frame = true;
    }

    /// Connectors: a line or arrow ending on another stroke snaps to that stroke's box.
    fn snapConnector(a: *App, sh: *shapes.Shape, o: [2]f32, skip_id: u64) void {
        if (sh.kind != .line and sh.kind != .arrow) return;
        const reach: f32 = 16;
        for (0..2) |end| {
            const p = [2]f32{ o[0] + sh.pts[end][0], o[1] + sh.pts[end][1] };
            const other = [2]f32{ o[0] + sh.pts[1 - end][0], o[1] + sh.pts[1 - end][1] };
            var best: ?[4]f32 = null;
            var best_area: f32 = std.math.inf(f32);
            for (a.d.strokes.items) |*s| {
                if (s.id == skip_id or s.tool != .pen) continue;
                const so = a.pg().strokeOrigin(&a.d, s);
                const bx = [4]f32{ so[0] + s.bounds.x, so[1] + s.bounds.y, s.bounds.w, s.bounds.h };
                if (bx[2] < 16 or bx[3] < 12) continue;
                if (p[0] < bx[0] - reach or p[0] > bx[0] + bx[2] + reach or p[1] < bx[1] - reach or p[1] > bx[1] + bx[3] + reach) continue;
                // the line must come from outside the box
                if (other[0] > bx[0] and other[0] < bx[0] + bx[2] and other[1] > bx[1] and other[1] < bx[1] + bx[3]) continue;
                if (bx[2] * bx[3] < best_area) {
                    best_area = bx[2] * bx[3];
                    best = bx;
                }
            }
            if (best) |bx| {
                const q = shapes.snapToBox(other, bx, 3);
                sh.pts[end] = .{ q[0] - o[0], q[1] - o[1] };
            }
        }
    }

    /// Scratching back and forth over ink erases it (no tool switch). True when it did.
    const TextSpan = struct { block: u32, from: u32, to: u32 };

    /// Whole words of typed text under a page rectangle: on each text line whose band the
    /// rectangle covers by at least `cover`, from the word at its left edge to the word at
    /// its right edge. In document order.
    fn textUnder(a: *App, x0: f32, y0: f32, x1: f32, y1: f32, cover: f32, out: *std.ArrayList(TextSpan)) void {
        const pv = a.pg();
        if (y0 > pv.text_h) return;
        var bi = pv.blockAt(y0);
        while (bi < a.d.blocks.items.len and pv.tops.items[bi] <= y1) : (bi += 1) {
            const b = &a.d.blocks.items[bi];
            switch (b.attrs.kind) {
                .image, .table, .chart, .code => continue,
                else => {},
            }
            if (b.len() == 0) continue;
            const l = pv.lay(b);
            const sz = l.typo.size;
            for (l.lines.items) |ln| {
                const top = pv.tops.items[bi] + ln.baseline - sz * 0.95;
                const bot = top + sz * 1.2;
                const ov = @min(bot, y1) - @max(top, y0);
                if (ov < (bot - top) * cover) continue;
                const mid = (top + bot) / 2 - pv.tops.items[bi];
                var from = l.hit(x0 - l.text_x, mid);
                var to = l.hit(x1 - l.text_x, mid);
                if (to <= from) continue;
                from = layout.wordAt(a.gpa, b.text.items, from)[0];
                to = layout.wordAt(a.gpa, b.text.items, to - 1)[1];
                // a word only grazed at an edge stays
                if (to <= from) continue;
                out.append(a.gpa, .{ .block = @intCast(bi), .from = from, .to = to }) catch return;
            }
        }
    }

    /// A straight stroke through the middle of typed words strikes them through (again: un-
    /// strikes). Underlines and lines elsewhere stay ink.
    fn strikeText(a: *App) bool {
        const pts = a.builder.points.items;
        if (pts.len < 4 or a.builder.tool.under()) return false;
        var x0: f32 = std.math.inf(f32);
        var y0: f32 = std.math.inf(f32);
        var x1: f32 = -std.math.inf(f32);
        var y1: f32 = -std.math.inf(f32);
        for (pts) |p| {
            x0 = @min(x0, p.x);
            y0 = @min(y0, p.y);
            x1 = @max(x1, p.x);
            y1 = @max(y1, p.y);
        }
        const w = x1 - x0;
        if (w < 24 or y1 - y0 > @max(a.u(5), w * 0.08)) return false;
        const o = a.builder.origin;
        const ym = o[1] + (y0 + y1) / 2;
        // only through the middle of a line: the band's central half
        const pv = a.pg();
        if (ym > pv.text_h) return false;
        const bi = pv.blockAt(ym);
        const b = &a.d.blocks.items[bi];
        const l = pv.lay(b);
        const sz = l.typo.size;
        var spans: std.ArrayList(TextSpan) = .empty;
        defer spans.deinit(a.gpa);
        for (l.lines.items) |ln| {
            const top = pv.tops.items[bi] + ln.baseline - sz * 0.95;
            const h = sz * 1.2;
            if (ym < top + h * 0.3 or ym > top + h * 0.72) continue;
            a.textUnder(o[0] + x0, top + h * 0.25, o[0] + x1, top + h * 0.75, 0.4, &spans);
            break;
        }
        if (spans.items.len == 0) return false;
        const mask = font.Style.bits(.{ .strike = true });
        a.d.begin(a.sel, .other);
        for (spans.items) |sp| {
            const bb = a.blk(sp.block);
            var all = true;
            for (bb.styles.items[sp.from..sp.to]) |st| if (st & mask == 0) {
                all = false;
            };
            a.d.restyle(sp.block, sp.from, sp.to, mask, !all) catch {};
        }
        a.d.commit(a.sel);
        a.changed();
        return true;
    }

    fn scribbleErase(a: *App) bool {
        const pts = a.builder.points.items;
        if (pts.len < 16 or a.builder.tool.under()) return false;
        var x0: f32 = std.math.inf(f32);
        var y0: f32 = std.math.inf(f32);
        var x1: f32 = -std.math.inf(f32);
        var y1: f32 = -std.math.inf(f32);
        var path: f32 = 0;
        for (pts, 0..) |p, i| {
            x0 = @min(x0, p.x);
            y0 = @min(y0, p.y);
            x1 = @max(x1, p.x);
            y1 = @max(y1, p.y);
            if (i > 0) path += @sqrt((p.x - pts[i - 1].x) * (p.x - pts[i - 1].x) + (p.y - pts[i - 1].y) * (p.y - pts[i - 1].y));
        }
        // reversals along the main axis
        const horiz = x1 - x0 >= y1 - y0;
        var turns: u32 = 0;
        var dir: f32 = 0;
        var anchor: f32 = if (horiz) pts[0].x else pts[0].y;
        for (pts[1..]) |p| {
            const v = if (horiz) p.x else p.y;
            const dv = v - anchor;
            if (@abs(dv) < 6) continue;
            const s: f32 = if (dv > 0) 1 else -1;
            if (dir != 0 and s != dir) turns += 1;
            dir = s;
            anchor = v;
        }
        const span = @max(x1 - x0, y1 - y0);
        if (turns < 5 or path < span * 3.5) return false;
        const o = a.builder.origin;
        var hit = false;
        var i: usize = a.d.strokes.items.len;
        a.d.begin(a.sel, .other);
        // typed words the scribble covers go too
        var spans: std.ArrayList(TextSpan) = .empty;
        defer spans.deinit(a.gpa);
        a.textUnder(o[0] + x0, o[1] + y0, o[0] + x1, o[1] + y1, 0.45, &spans);
        var k = spans.items.len;
        while (k > 0) {
            k -= 1;
            const sp = spans.items[k];
            a.d.replace(sp.block, sp.from, sp.to - sp.from, "", 0) catch continue;
            hit = true;
        }
        if (spans.items.len > 0) a.sel = a.clampSel(doc.Sel.caret(.{ .block = spans.items[0].block, .off = spans.items[0].from }));
        while (i > 0) {
            i -= 1;
            const s = &a.d.strokes.items[i];
            const so = a.pg().strokeOrigin(&a.d, s);
            const cx = so[0] + s.bounds.x + s.bounds.w / 2;
            const cy = so[1] + s.bounds.y + s.bounds.h / 2;
            if (cx >= o[0] + x0 - 4 and cx <= o[0] + x1 + 4 and cy >= o[1] + y0 - 4 and cy <= o[1] + y1 + 4) {
                a.d.deleteStroke(i) catch {};
                hit = true;
            }
        }
        a.d.commit(a.sel);
        if (hit) a.changed();
        return hit;
    }

    /// The palette's "tidy": the newest pen stroke becomes its shape (one undo step).
    fn tidyLastStroke(a: *App) void {
        var i: usize = a.d.strokes.items.len;
        while (i > 0) {
            i -= 1;
            const s = a.d.strokes.items[i];
            if (s.tool != .pen) continue;
            var sh = shapes.recognize(a.gpa, s.points) orelse return;
            const o = a.pg().strokeOrigin(&a.d, &a.d.strokes.items[i]);
            a.snapConnector(&sh, o, s.id);
            var pr: f32 = 0;
            for (s.points) |p| pr += p.p;
            pr /= @floatFromInt(s.points.len);
            shapes.trace(a.gpa, sh, pr, s.width, &a.shape_pts) catch return;
            a.d.begin(a.sel, .other);
            a.d.deleteStroke(i) catch return;
            a.d.addStroke(.{ .id = sys.newId(), .block = s.block, .x = s.x, .y = s.y, .tool = s.tool, .color = s.color, .width = s.width, .points = a.shape_pts.items }) catch {};
            a.d.commit(a.sel);
            a.changed();
            return;
        }
    }

    fn finishInk(a: *App) void {
        const n_before = a.builder.points.items.len;
        a.builder.finish();
        // a ruled line ends where the ruler put it, not at the raw last point
        if (a.ink_ruled and a.builder.points.items.len > n_before) a.builder.points.items.len = n_before;
        a.tw.stroke_ms = @intCast(std.math.clamp(sys.nowMs() - a.ink_started, 0, 600_000));
        var snapped: ?shapes.Shape = null;
        if (a.ink_shape) |*sh| {
            // a snapped connector meets the shapes it touches
            if (sh.kind == .line or sh.kind == .arrow) {
                a.snapConnector(sh, a.builder.origin, 0);
                shapes.trace(a.gpa, sh.*, a.builder.points.items[0].p, a.builder.width, &a.shape_pts) catch {};
                a.builder.points.clearRetainingCapacity();
                a.builder.points.appendSlice(a.gpa, a.shape_pts.items) catch {};
            }
            snapped = sh.*;
            a.ink_shape = null;
        } else if (a.cfg.gestures and !a.ink_ruled and (a.scribbleErase() or a.strikeText())) {
            a.builder.points.clearRetainingCapacity();
            return;
        }
        const pts = a.builder.points.items;
        if (pts.len == 0) return;
        // pin the stroke to the block at its top edge
        var miny: f32 = std.math.inf(f32);
        for (pts) |p| miny = @min(miny, p.y);
        const o = a.builder.origin;
        const bi = a.pg().blockAt(o[1] + miny);
        const b = &a.d.blocks.items[bi];
        const top = a.pg().tops.items[bi];
        a.d.begin(a.sel, .other);
        const new_id = sys.newId();
        a.shape_edit = if (snapped) |sh| .{ .id = new_id, .shape = sh, .pressure = if (pts.len > 0) pts[0].p else 0.5, .width = a.builder.width, .until = sys.nowMs() + 8000 } else null;
        a.d.addStroke(.{
            .id = new_id,
            .block = b.id,
            .x = o[0],
            .y = o[1] - top,
            .tool = a.builder.tool,
            .color = if (a.builder.tool == .marker) a.marker_color else a.color,
            .width = a.builder.width,
            .points = pts,
            .t0 = a.ink_started_wall,
            .ms = a.tw.stroke_ms,
            .dash = if (a.builder.tool == .marker) 0 else a.dash,
        }) catch {};
        a.d.commit(a.sel);
        if (snapped == null and a.builder.tool != .marker) a.noteRecentInk(new_id) else a.recent_ink.clearRetainingCapacity();
        if (a.shape_edit) |*se| se.ver = a.d.version;
        a.changed();
    }

    pub fn addRawStrokePub(a: *App, screen: []const f32) void {
        if (screen.len < 2) return;
        const o = a.toPage(screen[0], screen[1]);
        const n = screen.len / 2;
        const pts = a.gpa.alloc(doc.Point, n) catch return;
        defer a.gpa.free(pts);
        var miny: f32 = std.math.inf(f32);
        for (0..n) |k| {
            const p = a.toPage(screen[2 * k], screen[2 * k + 1]);
            pts[k] = .{ .x = p[0] - o[0], .y = p[1] - o[1], .p = 0.6 };
            miny = @min(miny, pts[k].y);
        }
        const bi = a.pg().blockAt(o[1] + miny);
        const top = a.pg().tops.items[bi];
        a.d.begin(a.sel, .other);
        const rid = sys.newId();
        a.d.addStroke(.{ .id = rid, .block = a.d.blocks.items[bi].id, .x = o[0], .y = o[1] - top, .tool = .pen, .color = .ink, .width = 2.2, .points = pts }) catch {};
        a.noteRecentInk(rid);
        a.d.commit(a.sel);
        a.changed();
    }

    /// Benchmarks: the eraser's search at a page point, erasing nothing.
    pub fn benchErase(a: *App, px: f32, py: f32) void {
        std.mem.doNotOptimizeAway(a.strokeAtPage(px, py));
    }

    fn eraseAt(a: *App, x: f32, y: f32) void {
        const p = a.toPage(x, y);
        const rad = a.u(7);
        // highest index first: a deletion leaves the lower indices valid
        const near = a.inkGrid().near(p[0], p[1]);
        var k: usize = near.len;
        while (k > 0) {
            k -= 1;
            const i = near[k];
            if (i >= a.d.strokes.items.len) continue;
            const s = &a.d.strokes.items[i];
            const o = a.pg().strokeOrigin(&a.d, s);
            const lx = p[0] - o[0];
            const ly = p[1] - o[1];
            if (lx < s.bounds.x - rad or ly < s.bounds.y - rad or lx > s.bounds.x + s.bounds.w + rad or ly > s.bounds.y + s.bounds.h + rad) continue;
            const reach = ink.reach(s.tool, s.width);
            if (!ink.hits(s.points, reach, lx, ly, rad)) continue;
            if (a.erase_whole) {
                a.d.deleteStroke(i) catch {};
                a.erased = true;
                continue;
            }
            a.cutStroke(i, lx, ly, rad + ink.nibRadius(s.tool, s.width) * 0.5);
        }
        a.needs_frame = true;
    }

    /// Replaces stroke `i` with the pieces left after erasing a disc (stroke-relative).
    fn cutStroke(a: *App, i: usize, lx: f32, ly: f32, r: f32) void {
        var dense: std.ArrayList(doc.Point) = .empty;
        defer dense.deinit(a.gpa);
        var runs: std.ArrayList([2]usize) = .empty;
        defer runs.deinit(a.gpa);
        const s = a.d.strokes.items[i];
        if (!(ink.cut(a.gpa, s.points, lx, ly, r, &dense, &runs) catch false)) return;
        const keep: doc.SavedStroke = .{ .id = 0, .block = s.block, .x = s.x, .y = s.y, .tool = s.tool, .color = s.color, .width = s.width, .points = &.{} };
        a.d.deleteStroke(i) catch return;
        a.erased = true;
        for (runs.items) |piece_run| {
            // crumbs shorter than a few pixels go with the cut
            if (piece_run[1] - piece_run[0] < 3) continue;
            var piece = keep;
            piece.id = sys.newId();
            piece.points = dense.items[piece_run[0]..piece_run[1]];
            a.d.addStroke(piece) catch {};
        }
        a.needs_frame = true;
    }

    /// Alt+press on a number in the text starts scrubbing it (one undo step for the drag).
    fn startScrub(a: *App, px: f32, py: f32) bool {
        const pos = a.pg().hit(&a.d, px, py);
        const b = a.blk(pos.block);
        if (b.attrs.kind == .image or b.attrs.kind == .table) return false;
        const n = calc.numberAt(b.text.items, pos.off) orelse return false;
        a.scrub = .{ .block = pos.block, .start = @intCast(n.start), .end = @intCast(n.end), .decimals = n.decimals, .value = n.value, .x0 = a.mx };
        a.d.begin(a.sel, .other);
        a.drag = .scrub;
        a.sel = doc.Sel.caret(.{ .block = pos.block, .off = @intCast(n.end) });
        return true;
    }

    /// Sideways: one step per 6 points (the number's last decimal; whole numbers by 1),
    /// a tenth of that with Shift held.
    fn scrubMove(a: *App, x: f32) void {
        const sc = &a.scrub;
        if (sc.block >= a.d.blocks.items.len) return;
        var step = std.math.pow(f64, 10, -@as(f64, @floatFromInt(sc.decimals)));
        var dec = sc.decimals;
        if (a.held.shift and dec < 6) {
            step /= 10;
            dec += 1;
        }
        const steps = @round((x - sc.x0) / a.u(6));
        const v = sc.value + steps * step;
        var buf: [48]u8 = undefined;
        const txt = switch (dec) {
            0 => std.fmt.bufPrint(&buf, "{d:.0}", .{v}),
            1 => std.fmt.bufPrint(&buf, "{d:.1}", .{v}),
            2 => std.fmt.bufPrint(&buf, "{d:.2}", .{v}),
            3 => std.fmt.bufPrint(&buf, "{d:.3}", .{v}),
            4 => std.fmt.bufPrint(&buf, "{d:.4}", .{v}),
            5 => std.fmt.bufPrint(&buf, "{d:.5}", .{v}),
            else => std.fmt.bufPrint(&buf, "{d:.6}", .{v}),
        } catch return;
        const old = a.blk(sc.block).text.items[sc.start..sc.end];
        if (std.mem.eql(u8, old, txt)) return;
        a.d.replace(sc.block, sc.start, sc.end - sc.start, txt, 0) catch return;
        sc.end = sc.start + @as(u32, @intCast(txt.len));
        a.sel = doc.Sel.caret(.{ .block = sc.block, .off = sc.end });
        a.needs_frame = true;
    }

    fn endDrag(a: *App) void {
        if (a.drag != .note) a.note_press = null;
        switch (a.drag) {
            .scrub => {
                a.d.commit(a.sel);
                a.changed();
            },
            .ink => a.finishInk(),
            .erase => {
                a.d.commit(a.sel);
                if (a.erased) a.changed();
                a.erased = false;
            },
            .lasso => a.finishLasso(),
            .move_ink => a.finishMoveInk(),
            .xform_ink => a.xformEnd(),
            .space => {
                a.drag = .none;
                return a.insertSpace(a.space_y0, a.space_dy);
            },
            .note => {
                a.drag = .none;
                return a.dropNote();
            },
            .laser => a.laser_last = sys.nowMs(),
            .shape_vertex => a.endShapeEdit(),
            .dg_node => {
                a.drag = .none;
                return a.diagramRelease();
            },
            else => {},
        }
        a.drag = .none;
    }

    pub fn scrollBy(a: *App, dx: f32, dy: f32, smooth: bool) void {
        _ = dx;
        a.needs_frame = true;
        if (a.panel != .none) {
            a.panel_scroll = std.math.clamp(a.panel_scroll + dy, 0, a.panel_max);
            return;
        }
        if (a.mx < a.sidebarW()) {
            a.list_scroll += dy;
            return;
        }
        if (a.side) |s| if (a.mx >= a.sideRect().x) {
            s.scroll = std.math.clamp(s.scroll + dy, 0, a.sideMax(s));
            return;
        };
        if (a.graph_on) return a.graphZoom(a.mx, a.my, @exp(-dy * 0.0025));
        if (a.held.ctrl) return a.setZoom(a.zoom * @exp(-dy * 0.004), a.mx, a.my);
        a.scroll_target = std.math.clamp(a.scroll_target + dy, 0, a.maxScroll());
        a.bar_until = sys.nowMs() + 900;
        if (!smooth) a.scroll = a.scroll_target;
    }

    /// Pen and eraser from a tablet. A pen always writes, whatever tool is chosen; the eraser
    /// end always erases (Apple Pencil behaviour).
    pub fn penDown(a: *App, kind: PenKind, x: f32, y: f32, pressure: f32) void {
        a.mx = x;
        a.my = y;
        if (a.rewind != null) return a.button(.left, true, .{});
        if (x < a.sidebarW() or (a.side != null and x >= a.sideRect().x) or a.paletteRect().contains(x, y) or y < a.headerH()) {
            a.button(.left, true, .{});
            return;
        }
        if (a.ring != null) return a.ringPress(x, y);
        if (a.laser and kind == .pen and !a.pen_btn1) return a.button(.left, true, .{});
        if (kind == .pen and (a.tool == .pen or a.tool == .marker)) {
            const hp = a.toPage(x, y);
            if (a.shapeHandleAt(hp[0], hp[1])) |vi| return a.startShapeEdit(vi);
        }
        const p = a.toPage(x, y);
        switch (if (a.pen_btn1 or (a.held.alt and a.tool != .lasso)) .eraser else kind) {
            .eraser => {
                a.d.begin(a.sel, .other);
                a.drag = .erase;
                a.eraseAt(x, y);
            },
            .pen => if (a.tool == .lasso) a.lassoPress(p[0], p[1]) else a.startInk(p[0], p[1], pressure, a.inkTool()),
        }
        a.needs_frame = true;
    }

    pub fn penMove(a: *App, x: f32, y: f32, pressure: f32) void {
        if (a.rewind != null) return a.pointerMove(x, y);
        a.mx = x;
        a.my = y;
        a.needs_frame = true;
        switch (a.drag) {
            .ink => {
                const p = a.toPage(x, y);
                a.inkMove(p[0], p[1], pressure);
            },
            .erase => a.eraseAt(x, y),
            .select, .lasso, .move_ink, .space, .note, .xform_ink, .laser, .shape_vertex => a.pointerMove(x, y),
            else => {},
        }
    }

    pub fn penUp(a: *App) void {
        if (a.rewind != null) return a.button(.left, false, .{});
        a.endDrag();
        a.needs_frame = true;
    }

    /// The pen moves above the tablet without touching it.
    pub fn penHover(a: *App, x: f32, y: f32) void {
        a.pen_near = true;
        if (a.pen_pan) |*pp| {
            // the upper button held: the page follows the pen, like paper slid under it
            const dy = y - pp.last_y;
            pp.last_y = y;
            pp.travel += @abs(dy);
            a.scrollBy(0, -dy, false);
            a.mx = x;
            a.my = y;
            a.needs_frame = true;
            return;
        }
        a.pointerMove(x, y);
        a.needs_frame = true;
    }

    pub fn penLeave(a: *App) void {
        a.pen_near = false;
        a.pen_btn1 = false;
        a.pen_pan = null;
        a.needs_frame = true;
    }

    /// A barrel button: 1 is the lower (erase while held), 2 the upper (drag to move the
    /// page, press and release in place for the tool ring).
    pub fn penButton(a: *App, which_in: u8, down: bool) void {
        a.needs_frame = true;
        const which: u8 = if (a.cfg.swap_buttons) (if (which_in == 1) 2 else 1) else which_in;
        switch (which) {
            1 => a.pen_btn1 = down,
            else => if (down) {
                a.pen_pan = .{ .last_y = a.my, .travel = 0 };
            } else if (a.pen_pan) |pp| {
                a.pen_pan = null;
                if (pp.travel < 6) a.ring = if (a.ring == null) .{ a.mx, a.my } else null;
            },
        }
    }

    fn toggleEraser(a: *App) void {
        a.erase_whole = !a.erase_whole;
        a.cfg.erase_whole = a.erase_whole;
        a.cfg.save();
        a.needs_frame = true;
    }

    // ------------------------------------------------------------ input: keyboard

    pub fn key(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        a.needs_frame = true;
        a.blink_epoch = sys.nowMs();
        if (a.rewind != null) return a.rewindKey(sym, m);
        if (a.ctx != null and a.ctxKey(sym)) return;
        if (a.panel != .none) return a.panelKey(sym, utf8, m);
        if (a.quick != null) return a.quickKey(sym, utf8, m);
        if (a.folder_edit != null) return a.folderEditKey(sym, utf8, m);
        if (a.matchBind(sym, m)) |cmd| return a.run(cmd);
        if (a.capture and m.ctrl and (sym == c.XKB_KEY_Return or sym == c.XKB_KEY_KP_Enter)) return a.requestQuit();
        if (a.capture and sym == c.XKB_KEY_Escape and a.menu == null and a.quick == null and a.panel == .none and a.find == null and a.side == null and a.sel.empty()) return a.requestQuit();
        if (a.presenting and a.presentKey(sym)) return;
        if (sym == c.XKB_KEY_F5) return a.togglePresent();
        if (sym == c.XKB_KEY_F11) return a.toggleTablet();
        if (m.ctrl and !m.alt and (sym == c.XKB_KEY_equal or sym == c.XKB_KEY_plus or sym == c.XKB_KEY_KP_Add)) return a.setZoom(a.zoom * 1.1, a.width / 2, a.height / 2);
        if (m.ctrl and !m.alt and (sym == c.XKB_KEY_minus or sym == c.XKB_KEY_KP_Subtract)) return a.setZoom(a.zoom / 1.1, a.width / 2, a.height / 2);
        if (m.ctrl and !m.alt and (sym == c.XKB_KEY_0 or sym == c.XKB_KEY_KP_0)) return a.setZoom(1, a.width / 2, a.height / 2);
        if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_T or sym == c.XKB_KEY_t)) return a.inkToText();
        if (m.ctrl and m.shift and !m.alt and a.tool == .lasso and (sym == c.XKB_KEY_D or sym == c.XKB_KEY_d)) return a.diagramFromInk();
        if (sym == c.XKB_KEY_F1 or (m.ctrl and !m.alt and (sym == c.XKB_KEY_slash or sym == c.XKB_KEY_question))) return a.openPanel(.help);
        if (m.ctrl and !m.alt and sym == c.XKB_KEY_comma) return a.openPanel(.settings);
        if (a.menu != null and a.menuKey(sym, utf8)) return;
        if (m.ctrl and !m.alt and !m.shift) {
            switch (sym) {
                c.XKB_KEY_p => return a.openQuick(.commands),
                c.XKB_KEY_o, c.XKB_KEY_k => return a.openQuick(.notes),
                c.XKB_KEY_g => return a.run(.graph),
                else => {},
            }
        }
        if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_G or sym == c.XKB_KEY_g)) return a.run(.local_graph);
        if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_F or sym == c.XKB_KEY_f)) return a.run(.find);
        if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_D or sym == c.XKB_KEY_d)) return a.run(.daily);
        if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_R or sym == c.XKB_KEY_r)) return a.run(.replay);
        if (m.ctrl and m.alt and !m.shift and a.find == null) switch (sym) {
            c.XKB_KEY_t => return a.run(.table),
            c.XKB_KEY_Down => return a.run(.table_row),
            c.XKB_KEY_Right => return a.run(.table_col),
            else => {},
        };
        if (m.ctrl and m.shift and !m.alt and (sym == c.XKB_KEY_N or sym == c.XKB_KEY_n)) return a.run(.from_template);
        if (a.find != null and a.find.?.focus) return a.findKey(sym, utf8, m);
        if (a.search_focus) return a.searchKey(sym, utf8, m);
        if (a.graph_on) return a.graphKey(sym, m);

        if (m.ctrl and !m.alt) {
            switch (sym) {
                c.XKB_KEY_n => return a.newNote(),
                c.XKB_KEY_f => return a.openFind(false),
                c.XKB_KEY_h => return a.openFind(true),
                c.XKB_KEY_backslash => {
                    a.sidebar = !a.sidebar;
                    return;
                },
                c.XKB_KEY_s => return a.saveNow(),
                else => {},
            }
            if (m.shift and (sym == c.XKB_KEY_BackSpace or sym == c.XKB_KEY_Delete)) return a.deleteNote();
        }
        if (m.alt and !m.ctrl) {
            switch (sym) {
                c.XKB_KEY_Left => return a.goHistory(-1),
                c.XKB_KEY_Right => return a.goHistory(1),
                c.XKB_KEY_t => return a.setTool(.text),
                c.XKB_KEY_p => return if (a.tool == .pen) a.chooseBrush(nextBrush(a.brush)) else a.setTool(.pen),
                c.XKB_KEY_h => return a.setTool(.marker),
                c.XKB_KEY_e => return if (a.tool == .eraser) a.toggleEraser() else a.setTool(.eraser),
                c.XKB_KEY_l => return a.setTool(.lasso),
                c.XKB_KEY_bracketleft => return a.stepDaily(-1),
                c.XKB_KEY_bracketright => return a.stepDaily(1),
                else => {},
            }
        }
        if (a.tool == .lasso and !(a.find != null and a.find.?.focus) and a.lassoKey(sym, m)) return;
        if (sym == c.XKB_KEY_Escape and a.ring != null) {
            a.ring = null;
            return;
        }
        if (sym == c.XKB_KEY_Escape and a.brush_card) {
            a.brush_card = false;
            return;
        }
        if (sym == c.XKB_KEY_Escape and a.find != null) return a.closeFind();
        if (sym == c.XKB_KEY_Escape) {
            if (a.tool != .text) a.setTool(.text) else if (!a.sel.empty()) {
                a.sel = doc.Sel.caret(a.sel.head);
            }
            return;
        }
        if (m.ctrl and (sym == c.XKB_KEY_z or sym == c.XKB_KEY_Z)) {
            const s = if (m.shift) a.d.redoOnce() else a.d.undoOnce();
            if (s) |v| a.sel = a.clampSel(v);
            a.changed();
            return;
        }
        if (m.ctrl and sym == c.XKB_KEY_y) {
            if (a.d.redoOnce()) |v| a.sel = a.clampSel(v);
            a.changed();
            return;
        }
        if (a.tool != .text) {
            const wi = @backingInt(a.inkTool());
            if (sym == c.XKB_KEY_bracketleft) a.widths[wi] = @max(0.6, a.widths[wi] / 1.25);
            if (sym == c.XKB_KEY_bracketright) a.widths[wi] = @min(16, a.widths[wi] * 1.25);
            // typing returns to text
            if (utf8.len == 0 or m.ctrl) return;
            a.setTool(.text);
        }
        a.editKey(sym, utf8, m);
    }

    fn clampSel(a: *App, s: doc.Sel) doc.Sel {
        return .{ .anchor = a.clampPos(s.anchor), .head = a.clampPos(s.head) };
    }

    fn clampPos(a: *App, p: doc.Pos) doc.Pos {
        const bi = @min(p.block, @as(u32, @intCast(a.d.blocks.items.len - 1)));
        return .{ .block = bi, .off = @min(p.off, a.d.blocks.items[bi].len()) };
    }

    fn searchKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        switch (sym) {
            c.XKB_KEY_Escape => {
                if (a.search.text.items.len > 0) a.search.clear() else a.search_focus = false;
            },
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter, c.XKB_KEY_Down => {
                a.search_focus = false;
                if (a.visible.items.len > 0) a.open(a.visible.items[0]);
                return;
            },
            c.XKB_KEY_BackSpace => a.search.backspace(),
            c.XKB_KEY_Left => if (a.search.caret > 0) {
                a.search.caret -= 1;
                while (a.search.caret > 0 and (a.search.text.items[a.search.caret] & 0xC0) == 0x80) a.search.caret -= 1;
            },
            c.XKB_KEY_Right => if (a.search.caret < a.search.text.items.len) {
                a.search.caret += 1;
                while (a.search.caret < a.search.text.items.len and (a.search.text.items[a.search.caret] & 0xC0) == 0x80) a.search.caret += 1;
            },
            else => if (utf8.len > 0 and !m.ctrl and utf8[0] >= 0x20) a.search.insert(a.gpa, utf8),
        }
        a.saveNow();
        a.refilter();
    }

    // ------------------------------------------------------------ lasso

    fn strokeBox(a: *App, i: usize) Rect {
        const s = &a.d.strokes.items[i];
        const o = a.pg().strokeOrigin(&a.d, s);
        return .{ .x = o[0] + s.bounds.x, .y = o[1] + s.bounds.y, .w = s.bounds.w, .h = s.bounds.h };
    }

    /// The box around the chosen strokes (page coordinates); drops ids that are gone.
    pub fn inkSelBoxPub(a: *App) ?Rect {
        return a.inkSelBox();
    }

    fn inkSelBox(a: *App) ?Rect {
        var x0: f32 = std.math.inf(f32);
        var y0: f32 = std.math.inf(f32);
        var x1: f32 = -std.math.inf(f32);
        var y1: f32 = -std.math.inf(f32);
        var k: usize = 0;
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            a.ink_sel.items[k] = id;
            k += 1;
            const b = a.strokeBox(i);
            x0 = @min(x0, b.x);
            y0 = @min(y0, b.y);
            x1 = @max(x1, b.x + b.w);
            y1 = @max(y1, b.y + b.h);
        }
        a.ink_sel.shrinkRetainingCapacity(k);
        if (k == 0) return null;
        const pad = a.u(6);
        return .{ .x = x0 - pad, .y = y0 - pad, .w = x1 - x0 + 2 * pad, .h = y1 - y0 + 2 * pad };
    }

    fn overInkSel(a: *App, x: f32, y: f32) bool {
        if (a.tool != .lasso or a.ink_sel.items.len == 0 or y < a.headerH() or x < a.sidebarW()) return false;
        const b = a.inkSelBox() orelse return false;
        const p = a.toPage(x, y);
        return b.contains(p[0], p[1]);
    }

    /// The grid of strokes, current with the ink and the text.
    fn inkGrid(a: *App) *InkGrid {
        if (a.ink_grid == null) a.ink_grid = .{ .arena = .init(a.gpa) };
        const g = &a.ink_grid.?;
        if (g.ink_v == a.d.ink_version and g.v == a.d.version and g.width == a.pg().width) return g;
        g.ink_v = a.d.ink_version;
        g.v = a.d.version;
        g.width = a.pg().width;
        g.cells.clearRetainingCapacity();
        g.big = .empty;
        g.out = .empty;
        _ = g.arena.reset(.retain_capacity);
        const ar = g.arena.allocator();
        // wide enough for the eraser's reach around a marker stroke
        const pad = a.u(8) + 12;
        for (a.d.strokes.items, 0..) |*s, i| {
            const o = a.pg().strokeOrigin(&a.d, s);
            const extra = pad + ink.reach(s.tool, s.width);
            const cx0 = InkGrid.cellOf(o[0] + s.bounds.x - extra);
            const cx1 = InkGrid.cellOf(o[0] + s.bounds.x + s.bounds.w + extra);
            const cy0 = InkGrid.cellOf(o[1] + s.bounds.y - extra);
            const cy1 = InkGrid.cellOf(o[1] + s.bounds.y + s.bounds.h + extra);
            // a giant stroke (a page-long line) goes on the list checked everywhere
            if (@as(i64, cx1 - cx0 + 1) * @as(i64, cy1 - cy0 + 1) > 256) {
                g.big.append(ar, @intCast(i)) catch {};
                continue;
            }
            var cy = cy0;
            while (cy <= cy1) : (cy += 1) {
                var cx = cx0;
                while (cx <= cx1) : (cx += 1) {
                    const gop = g.cells.getOrPut(a.gpa, InkGrid.key(cx, cy)) catch continue;
                    if (!gop.found_existing) gop.value_ptr.* = .empty;
                    gop.value_ptr.append(ar, @intCast(i)) catch {};
                }
            }
        }
        return g;
    }

    /// The topmost stroke under a page point.
    fn strokeAtPage(a: *App, px: f32, py: f32) ?usize {
        const rad = a.u(5);
        const near = a.inkGrid().near(px, py);
        var k: usize = near.len;
        while (k > 0) {
            k -= 1;
            const i = near[k];
            const s = &a.d.strokes.items[i];
            const o = a.pg().strokeOrigin(&a.d, s);
            const lx = px - o[0];
            const ly = py - o[1];
            if (lx < s.bounds.x - rad or ly < s.bounds.y - rad or lx > s.bounds.x + s.bounds.w + rad or ly > s.bounds.y + s.bounds.h + rad) continue;
            const reach = ink.reach(s.tool, s.width);
            if (ink.hits(s.points, reach, lx, ly, rad)) return i;
        }
        return null;
    }

    /// Press with the lasso: grab the chosen ink, grab a stroke, or start a loop.
    fn knobAt(a: *App, px: f32, py: f32) ?struct { rotate: bool, anchor: [2]f32 } {
        const b = a.inkSelBox() orelse return null;
        const r = a.u(9);
        const rot: [2]f32 = .{ b.x + b.w / 2, b.y - a.u(22) };
        if (@abs(px - rot[0]) < r and @abs(py - rot[1]) < r) return .{ .rotate = true, .anchor = .{ b.x + b.w / 2, b.y + b.h / 2 } };
        const cs = [_][2]f32{ .{ b.x, b.y }, .{ b.x + b.w, b.y }, .{ b.x, b.y + b.h }, .{ b.x + b.w, b.y + b.h } };
        for (cs, 0..) |cp, i| if (@abs(px - cp[0]) < r and @abs(py - cp[1]) < r) return .{ .rotate = false, .anchor = cs[3 - i] };
        return null;
    }

    fn xformPoint(xf: *const Xform, p: [2]f32) [2]f32 {
        const dx = p[0] - xf.anchor[0];
        const dy = p[1] - xf.anchor[1];
        if (!xf.rotate) return .{ xf.anchor[0] + dx * xf.k, xf.anchor[1] + dy * xf.k };
        const cs = @cos(xf.ang);
        const sn = @sin(xf.ang);
        return .{ xf.anchor[0] + dx * cs - dy * sn, xf.anchor[1] + dx * sn + dy * cs };
    }

    fn xformApply(a: *App, into_doc: bool) void {
        const xf = &a.xf.?;
        for (xf.orig.items) |o| {
            const i = a.d.strokeIndex(o.id) orelse continue;
            const s = &a.d.strokes.items[i];
            const org = a.pg().strokeOrigin(&a.d, s);
            for (o.points, 0..) |p, k| {
                const q = xformPoint(xf, .{ org[0] + p.x, org[1] + p.y });
                s.points[k] = .{ .x = q[0] - org[0], .y = q[1] - org[1], .p = p.p };
            }
            s.width = if (xf.rotate) o.width else std.math.clamp(o.width * xf.k, 0.3, 60);
            s.computeBounds();
            s.mesh_dirty = true;
        }
        a.d.ink_version += 1;
        if (!into_doc) return;
        var moved: std.ArrayList(doc.SavedStroke) = .empty;
        defer {
            for (moved.items) |m| a.gpa.free(m.points);
            moved.deinit(a.gpa);
        }
        for (xf.orig.items) |o| {
            const i = a.d.strokeIndex(o.id) orelse continue;
            var sv = a.d.savedOf(i);
            sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
            moved.append(a.gpa, sv) catch a.gpa.free(sv.points);
            const s = &a.d.strokes.items[i];
            @memcpy(s.points, o.points);
            s.width = o.width;
            s.computeBounds();
            s.mesh_dirty = true;
        }
        a.d.begin(a.sel, .other);
        for (moved.items) |m| {
            const i = a.d.strokeIndex(m.id) orelse continue;
            a.d.deleteStroke(i) catch continue;
            a.d.addStroke(m) catch {};
        }
        a.d.commit(a.sel);
        a.changed();
    }

    fn xformEnd(a: *App) void {
        if (a.xf) |*xf| {
            const changed_any = if (xf.rotate) @abs(xf.ang) > 0.001 else @abs(xf.k - 1) > 0.001;
            if (changed_any) a.xformApply(true);
            for (xf.orig.items) |o| a.gpa.free(o.points);
            xf.orig.deinit(a.gpa);
        }
        a.xf = null;
    }

    fn lassoPress(a: *App, px: f32, py: f32) void {
        a.lasso_last = .{ px, py };
        a.ink_move = .{ 0, 0 };
        if (a.knobAt(px, py)) |kn| {
            var xf: Xform = .{ .rotate = kn.rotate, .anchor = kn.anchor, .start = .{ px, py } };
            for (a.ink_sel.items) |id| {
                const i = a.d.strokeIndex(id) orelse continue;
                var sv = a.d.savedOf(i);
                sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
                xf.orig.append(a.gpa, sv) catch a.gpa.free(sv.points);
            }
            a.xf = xf;
            a.drag = .xform_ink;
            return;
        }
        if (a.inkSelBox()) |b| if (b.contains(px, py)) {
            a.drag = .move_ink;
            return;
        };
        if (a.strokeAtPage(px, py)) |i| {
            a.ink_sel.clearRetainingCapacity();
            a.ink_sel.append(a.gpa, a.d.strokes.items[i].id) catch return;
            a.drag = .move_ink;
            return;
        }
        a.ink_sel.clearRetainingCapacity();
        a.lasso_pts.clearRetainingCapacity();
        a.lasso_pts.append(a.gpa, .{ px, py }) catch return;
        a.drag = .lasso;
    }

    fn lassoMove(a: *App, px: f32, py: f32) void {
        switch (a.drag) {
            .xform_ink => if (a.xf) |*xf| {
                if (xf.rotate) {
                    const a0 = std.math.atan2(xf.start[1] - xf.anchor[1], xf.start[0] - xf.anchor[0]);
                    const a1 = std.math.atan2(py - xf.anchor[1], px - xf.anchor[0]);
                    var ang = a1 - a0;
                    if (a.held.shift) ang = @round(ang / (std.math.pi / 12.0)) * (std.math.pi / 12.0);
                    xf.ang = ang;
                } else {
                    const d0 = @max(std.math.hypot(xf.start[0] - xf.anchor[0], xf.start[1] - xf.anchor[1]), 1);
                    xf.k = std.math.clamp(std.math.hypot(px - xf.anchor[0], py - xf.anchor[1]) / d0, 0.1, 10);
                }
                a.xformApply(false);
            },
            .lasso => {
                const l = a.lasso_pts.items[a.lasso_pts.items.len - 1];
                if (@abs(px - l[0]) + @abs(py - l[1]) >= 2) a.lasso_pts.append(a.gpa, .{ px, py }) catch {};
            },
            .move_ink => {
                // live: the strokes slide in place; finishMoveInk records the move
                const dx = px - a.lasso_last[0];
                const dy = py - a.lasso_last[1];
                a.lasso_last = .{ px, py };
                a.ink_move[0] += dx;
                a.ink_move[1] += dy;
                for (a.ink_sel.items) |id| {
                    const i = a.d.strokeIndex(id) orelse continue;
                    a.d.strokes.items[i].x += dx;
                    a.d.strokes.items[i].y += dy;
                }
                a.d.ink_version += 1;
            },
            else => {},
        }
        a.needs_frame = true;
    }

    fn inside(poly: []const [2]f32, x: f32, y: f32) bool {
        var in = false;
        var j = poly.len - 1;
        for (poly, 0..) |p, i| {
            const q = poly[j];
            if ((p[1] > y) != (q[1] > y) and x < (q[0] - p[0]) * (y - p[1]) / (q[1] - p[1]) + p[0]) in = !in;
            j = i;
        }
        return in;
    }

    /// Chooses the strokes the loop holds: most of their points inside.
    fn finishLasso(a: *App) void {
        defer a.lasso_pts.clearRetainingCapacity();
        const poly = a.lasso_pts.items;
        if (poly.len < 3) return;
        for (a.d.strokes.items, 0..) |*s, i| {
            const o = a.pg().strokeOrigin(&a.d, s);
            const step = @max(1, s.points.len / 64);
            var n: usize = 0;
            var in: usize = 0;
            var k: usize = 0;
            while (k < s.points.len) : (k += step) {
                n += 1;
                if (inside(poly, o[0] + s.points[k].x, o[1] + s.points[k].y)) in += 1;
            }
            if (n > 0 and in * 2 > n) a.ink_sel.append(a.gpa, a.d.strokes.items[i].id) catch return;
        }
    }

    /// Moves the chosen strokes by (dx, dy), each re-pinned to the block under its new top.
    fn moveInkBy(a: *App, dx: f32, dy: f32) void {
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            const s = &a.d.strokes.items[i];
            const o = a.pg().strokeOrigin(&a.d, s);
            const nx = o[0] + dx;
            const ny = o[1] + dy;
            const bi = a.pg().blockAt(@max(0, ny + s.bounds.y));
            a.d.pinStroke(i, a.d.blocks.items[bi].id, nx, ny - a.pg().tops.items[bi]);
        }
    }

    fn finishMoveInk(a: *App) void {
        const m = a.ink_move;
        if (@abs(m[0]) + @abs(m[1]) < 0.5) return;
        // undo the live slide, then record it as one step
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            a.d.strokes.items[i].x -= m[0];
            a.d.strokes.items[i].y -= m[1];
        }
        a.d.begin(a.sel, .other);
        a.moveInkBy(m[0], m[1]);
        a.d.commit(a.sel);
        a.ink_move = .{ 0, 0 };
        a.changed();
    }

    fn noteRecentInk(a: *App, id: u64) void {
        const now = sys.nowMs();
        if (now - a.recent_end > 4000) a.recent_ink.clearRetainingCapacity();
        a.recent_ink.append(a.gpa, id) catch {};
        a.recent_end = now;
        a.chip_n = 0;
        a.chip_text.clearRetainingCapacity();
    }

    fn readRecent(a: *App) void {
        a.chip_n = a.recent_ink.items.len;
        a.chip_text.clearRetainingCapacity();
        var k: usize = 0;
        for (a.recent_ink.items) |id| if (a.d.strokeIndex(id) != null) {
            a.recent_ink.items[k] = id;
            k += 1;
        };
        a.recent_ink.shrinkRetainingCapacity(k);
        a.chip_n = k;
        if (k == 0) return;
        var pb: [1024]u8 = undefined;
        if (!sys.exists(htrPath(&pb))) return;
        var texts: std.ArrayList([]u8) = .empty;
        defer {
            for (texts.items) |t| a.gpa.free(t);
            texts.deinit(a.gpa);
        }
        var my: f32 = 0;
        if (!a.readInk(a.recent_ink.items, &texts, &my)) return;
        for (texts.items, 0..) |t, i| {
            if (i > 0) a.chip_text.append(a.gpa, ' ') catch {};
            a.chip_text.appendSlice(a.gpa, t) catch {};
        }
        a.needs_frame = true;
    }

    fn chipRect(a: *App) ?Rect {
        if (a.chip_text.items.len == 0 or a.recent_ink.items.len == 0 or a.chip_n != a.recent_ink.items.len) return null;
        if (a.tool != .pen or a.drag != .none) return null;
        const pv = a.pg();
        var x0: f32 = std.math.inf(f32);
        var y0: f32 = std.math.inf(f32);
        for (a.recent_ink.items) |id| {
            const i = a.d.strokeIndex(id) orelse return null;
            const s = &a.d.strokes.items[i];
            const o = pv.strokeOrigin(&a.d, s);
            x0 = @min(x0, o[0] + s.bounds.x);
            y0 = @min(y0, o[1] + s.bounds.y);
        }
        const po = a.pageOrigin();
        const f = a.fonts.fileForWeight(.sans, .medium);
        const w = @min(a.textW(a.chip_text.items, f, a.u(11.5)), a.u(320)) + a.u(56);
        return .{ .x = po[0] + x0, .y = po[1] + y0 - a.u(34), .w = w, .h = a.u(26) };
    }

    fn drawChip(a: *App) void {
        const rc = a.chipRect() orelse return;
        const th = &a.th;
        const hot = a.hover(rc);
        a.r.shadow(rc, th.crust.alpha(0.35), rc.h / 2, a.u(8));
        a.r.border(rc, if (hot) th.surface1 else th.surface, th.ink(.accent).alpha(0.6), 1, rc.h / 2);
        const f = a.fonts.fileForWeight(.sans, .medium);
        _ = a.text("Aa", rc.x + a.u(10), rc.y + rc.h / 2 + a.u(10.5) * 0.36, a.fonts.fileForWeight(.sans, .semibold), a.u(10.5), th.ink(.accent), null);
        _ = a.text(a.chip_text.items, rc.x + a.u(34), rc.y + rc.h / 2 + a.u(11.5) * 0.36, f, a.u(11.5), th.fg, rc.w - a.u(44));
    }

    fn convertRecent(a: *App) void {
        if (a.chip_text.items.len == 0) return;
        const pv = a.pg();
        var maxy: f32 = 0;
        for (a.recent_ink.items) |id| if (a.d.strokeIndex(id)) |i| {
            const s = &a.d.strokes.items[i];
            const o = pv.strokeOrigin(&a.d, s);
            maxy = @max(maxy, o[1] + s.bounds.y);
        };
        const bi = @min(pv.blockAt(maxy), @as(u32, @intCast(a.d.blocks.items.len - 1)));
        var texts: std.ArrayList([]u8) = .empty;
        defer {
            for (texts.items) |t| a.gpa.free(t);
            texts.deinit(a.gpa);
        }
        var my: f32 = 0;
        if (!a.readInk(a.recent_ink.items, &texts, &my) or texts.items.len == 0) return;
        a.d.begin(a.sel, .other);
        for (a.recent_ink.items) |id| if (a.d.strokeIndex(id)) |i| a.d.deleteStroke(i) catch {};
        const b = a.d.blocks.items[bi];
        var at: u32 = bi;
        for (texts.items, 0..) |txt, ti| {
            if (ti == 0 and b.len() == 0 and bi > 0) {
                a.d.replace(bi, 0, 0, txt, 0) catch {};
            } else {
                at += 1;
                _ = a.d.insertBlock(at, .{}, txt) catch {};
            }
        }
        a.sel = doc.Sel.caret(.{ .block = at, .off = a.blk(at).len() });
        a.d.commit(a.sel);
        a.recent_ink.clearRetainingCapacity();
        a.chip_text.clearRetainingCapacity();
        a.changed();
    }

    pub fn chipTextPub(a: *App) []const u8 {
        return a.chip_text.items;
    }

    fn diagramFromInk(a: *App) void {
        if (a.ink_sel.items.len == 0) return a.say("Circle the drawing with the lasso first (Alt L)");
        const Node = struct { x0: f32, y0: f32, x1: f32, y1: f32, kind: shapes.Kind, words: std.ArrayList(u64) = .empty, label: []u8 = &.{} };
        const Edge = struct { a: [2]f32, b: [2]f32, arrow: bool };
        var nodes: std.ArrayList(Node) = .empty;
        var edges: std.ArrayList(Edge) = .empty;
        var loose: std.ArrayList(u64) = .empty;
        defer {
            for (nodes.items) |*n| {
                n.words.deinit(a.gpa);
                a.gpa.free(n.label);
            }
            nodes.deinit(a.gpa);
            edges.deinit(a.gpa);
            loose.deinit(a.gpa);
        }
        const pv = a.pg();
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            const s = &a.d.strokes.items[i];
            const o = pv.strokeOrigin(&a.d, s);
            const sh = shapes.recognize(a.gpa, s.points) orelse {
                loose.append(a.gpa, id) catch {};
                continue;
            };
            switch (sh.kind) {
                .line, .arrow => edges.append(a.gpa, .{ .a = .{ o[0] + sh.pts[0][0], o[1] + sh.pts[0][1] }, .b = .{ o[0] + sh.pts[1][0], o[1] + sh.pts[1][1] }, .arrow = sh.kind == .arrow }) catch {},
                else => {
                    var x0: f32 = std.math.inf(f32);
                    var y0: f32 = std.math.inf(f32);
                    var x1: f32 = -std.math.inf(f32);
                    var y1: f32 = -std.math.inf(f32);
                    for (s.points) |p| {
                        x0 = @min(x0, o[0] + p.x);
                        y0 = @min(y0, o[1] + p.y);
                        x1 = @max(x1, o[0] + p.x);
                        y1 = @max(y1, o[1] + p.y);
                    }
                    if (x1 - x0 < a.u(14) or y1 - y0 < a.u(10)) {
                        loose.append(a.gpa, id) catch {};
                        continue;
                    }
                    nodes.append(a.gpa, .{ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1, .kind = sh.kind }) catch {};
                },
            }
        }
        if (nodes.items.len == 0) return a.say("No boxes or circles found in the drawing");
        for (loose.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            const s = &a.d.strokes.items[i];
            const b = s.bounds;
            const o = pv.strokeOrigin(&a.d, s);
            const cx = o[0] + b.x + b.w / 2;
            const cy = o[1] + b.y + b.h / 2;
            var best: ?usize = null;
            var area: f32 = std.math.inf(f32);
            for (nodes.items, 0..) |n, k| if (cx > n.x0 and cx < n.x1 and cy > n.y0 and cy < n.y1) {
                const ar = (n.x1 - n.x0) * (n.y1 - n.y0);
                if (ar < area) {
                    area = ar;
                    best = k;
                }
            };
            if (best) |k| nodes.items[k].words.append(a.gpa, id) catch {};
        }
        std.mem.sort(Node, nodes.items, {}, struct {
            fn lt(_: void, x: Node, y: Node) bool {
                if (@abs(x.y0 - y.y0) > 20) return x.y0 < y.y0;
                return x.x0 < y.x0;
            }
        }.lt);
        for (nodes.items, 0..) |*n, k| {
            var texts: std.ArrayList([]u8) = .empty;
            defer {
                for (texts.items) |t| a.gpa.free(t);
                texts.deinit(a.gpa);
            }
            var my: f32 = 0;
            if (n.words.items.len > 0) _ = a.readInk(n.words.items, &texts, &my);
            var lb: std.ArrayList(u8) = .empty;
            for (texts.items, 0..) |t, ti| {
                if (ti > 0) lb.append(a.gpa, ' ') catch {};
                for (t) |ch| lb.append(a.gpa, if (ch == '[' or ch == ']' or ch == '(' or ch == ')' or ch == '{' or ch == '}' or ch == '"') ' ' else ch) catch {};
            }
            if (lb.items.len == 0) lb.print(a.gpa, "Box {d}", .{k + 1}) catch {};
            n.label = lb.toOwnedSlice(a.gpa) catch &.{};
        }
        const Near = struct {
            fn of(ns: []const Node, p: [2]f32, reach: f32) ?usize {
                var best: ?usize = null;
                var bd: f32 = reach;
                for (ns, 0..) |n, k| {
                    const dx = @max(n.x0 - p[0], 0, p[0] - n.x1);
                    const dy = @max(n.y0 - p[1], 0, p[1] - n.y1);
                    const d = @sqrt(dx * dx + dy * dy);
                    if (d < bd) {
                        bd = d;
                        best = k;
                    }
                }
                return best;
            }
        };
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(a.gpa);
        out.appendSlice(a.gpa, "flow") catch return;
        const reach = a.u(48);
        var linked = a.gpa.alloc(bool, nodes.items.len) catch return;
        defer a.gpa.free(linked);
        @memset(linked, false);
        const Fmt = struct {
            fn node(o: *std.ArrayList(u8), g: std.mem.Allocator, k: usize, n: Node) void {
                const shape: [2][]const u8 = switch (n.kind) {
                    .ellipse => .{ "((", "))" },
                    .diamond => .{ "{", "}" },
                    else => .{ "[", "]" },
                };
                o.print(g, "n{d}{s}{s}{s}", .{ k + 1, shape[0], n.label, shape[1] }) catch {};
            }
        };
        var ne: usize = 0;
        for (edges.items) |e| {
            const ka = Near.of(nodes.items, e.a, reach) orelse continue;
            const kb = Near.of(nodes.items, e.b, reach) orelse continue;
            if (ka == kb) continue;
            out.append(a.gpa, '\n') catch return;
            Fmt.node(&out, a.gpa, ka, nodes.items[ka]);
            out.appendSlice(a.gpa, if (e.arrow) " -> " else " --- ") catch return;
            Fmt.node(&out, a.gpa, kb, nodes.items[kb]);
            linked[ka] = true;
            linked[kb] = true;
            ne += 1;
        }
        for (nodes.items, 0..) |n, k| if (!linked[k]) {
            out.append(a.gpa, '\n') catch return;
            Fmt.node(&out, a.gpa, k, n);
        };
        var top: f32 = std.math.inf(f32);
        for (nodes.items) |n| top = @min(top, n.y0);
        const bi = pv.blockAt(top);
        a.d.begin(a.sel, .other);
        for (a.ink_sel.items) |id| if (a.d.strokeIndex(id)) |i| a.d.deleteStroke(i) catch {};
        const reuse = bi > 0 and a.d.blocks.items[bi].len() == 0 and a.d.blocks.items[bi].attrs.kind == .p;
        const at_b: u32 = @intCast(if (reuse) bi else bi + 1);
        if (reuse) {
            a.d.replace(at_b, 0, 0, out.items, 0) catch {};
            a.d.setAttrs(at_b, .{ .kind = .chart });
        } else _ = a.d.insertBlock(at_b, .{ .kind = .chart }, out.items) catch {};
        a.sel = doc.Sel.caret(.{ .block = at_b, .off = 0 });
        a.d.commit(a.sel);
        a.ink_sel.clearRetainingCapacity();
        a.setTool(.text);
        a.changed();
        var mb: [96]u8 = undefined;
        a.say(std.fmt.bufPrint(&mb, "Diagram with {d} boxes and {d} links. Ctrl Z brings the ink back", .{ nodes.items.len, ne }) catch "Diagram made");
    }

    fn setDash(a: *App, d: u8) void {
        if (a.tool == .lasso and a.ink_sel.items.len > 0) {
            a.d.begin(a.sel, .other);
            for (a.ink_sel.items) |id| {
                const i = a.d.strokeIndex(id) orelse continue;
                var sv = a.d.savedOf(i);
                sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
                defer a.gpa.free(sv.points);
                sv.dash = d;
                a.d.deleteStroke(i) catch continue;
                a.d.addStroke(sv) catch {};
            }
            a.d.commit(a.sel);
            a.changed();
        } else {
            a.dash = d;
            if (a.tool == .text or a.tool == .marker) a.setTool(.pen);
        }
        a.say(switch (d) {
            0 => "Solid lines",
            1 => "Dashed lines",
            else => "Dotted lines",
        });
    }

    fn restackInk(a: *App, front: bool) void {
        if (a.ink_sel.items.len == 0) return;
        var moving: std.ArrayList(doc.SavedStroke) = .empty;
        defer {
            for (moving.items) |m| a.gpa.free(m.points);
            moving.deinit(a.gpa);
        }
        for (a.d.strokes.items) |s| {
            const chosen = std.mem.indexOfScalar(u64, a.ink_sel.items, s.id) != null;
            if (chosen != front) continue;
            var sv = a.d.savedOf(a.d.strokeIndex(s.id).?);
            sv.points = a.gpa.dupe(doc.Point, sv.points) catch return;
            moving.append(a.gpa, sv) catch {
                a.gpa.free(sv.points);
                return;
            };
        }
        a.d.begin(a.sel, .other);
        for (moving.items) |m| if (a.d.strokeIndex(m.id)) |i| a.d.deleteStroke(i) catch {};
        for (moving.items) |m| a.d.addStroke(m) catch {};
        a.d.commit(a.sel);
        a.changed();
        a.say(if (front) "Brought to the front" else "Sent to the back");
    }

    fn deleteInkSel(a: *App) void {
        a.d.begin(a.sel, .other);
        for (a.ink_sel.items) |id| if (a.d.strokeIndex(id)) |i| a.d.deleteStroke(i) catch {};
        a.d.commit(a.sel);
        a.ink_sel.clearRetainingCapacity();
        a.changed();
    }

    /// The lasso's strokes drawn again with another brush and/or a width factor; one undo step.
    fn restyleInk(a: *App, tool: ?doc.Tool, width_k: f32) void {
        if (a.ink_sel.items.len == 0) return;
        a.d.begin(a.sel, .other);
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            var sv = a.d.savedOf(i);
            if (tool) |t| {
                // the highlighter stays a highlighter: it sits under the text
                if (sv.tool.under() != t.under()) continue;
                sv.tool = t;
            }
            sv.width = std.math.clamp(sv.width * width_k, 0.6, 16);
            sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
            defer a.gpa.free(sv.points);
            a.d.deleteStroke(i) catch continue;
            a.d.addStroke(sv) catch {};
        }
        a.d.commit(a.sel);
        a.changed();
    }

    fn recolorInk(a: *App, ic: theme.Ink) void {
        a.d.begin(a.sel, .other);
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            if (a.d.strokes.items[i].color == ic) continue;
            var sv = a.d.savedOf(i);
            sv.color = ic;
            sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
            defer a.gpa.free(sv.points);
            a.d.deleteStroke(i) catch continue;
            a.d.addStroke(sv) catch {};
        }
        a.d.commit(a.sel);
        if (a.ink_sel.items.len > 0) a.color = ic;
        a.changed();
    }

    fn clearInkClip(a: *App) void {
        for (a.ink_clip.items) |s| a.gpa.free(s.points);
        a.ink_clip.clearRetainingCapacity();
    }

    /// Copies the chosen strokes, kept as page offsets from the selection's corner.
    fn copyInk(a: *App) void {
        const b = a.inkSelBox() orelse return;
        a.clearInkClip();
        a.ink_pastes = 0;
        for (a.ink_sel.items) |id| {
            const i = a.d.strokeIndex(id) orelse continue;
            var sv = a.d.savedOf(i);
            const o = a.pg().strokeOrigin(&a.d, &a.d.strokes.items[i]);
            sv.x = o[0] - b.x;
            sv.y = o[1] - b.y;
            sv.points = a.gpa.dupe(doc.Point, sv.points) catch continue;
            a.ink_clip.append(a.gpa, sv) catch a.gpa.free(sv.points);
        }
    }

    /// Pastes copied ink (each paste a little further down and right); the copy becomes the
    /// chosen ink. False when there is no ink to paste or the lasso is not out.
    pub fn pasteInk(a: *App) bool {
        if (a.rewind != null) return true;
        if (a.tool != .lasso or a.ink_clip.items.len == 0 or a.graph_on) return false;
        a.ink_pastes += 1;
        const off = a.u(18) * @as(f32, @floatFromInt(a.ink_pastes));
        var base: [2]f32 = .{ off, off };
        if (a.ink_clip_box) |b| base = .{ b[0] + off, b[1] + off };
        a.d.begin(a.sel, .other);
        a.ink_sel.clearRetainingCapacity();
        for (a.ink_clip.items) |sv| {
            const ox = base[0] + sv.x;
            const oy = base[1] + sv.y;
            var miny: f32 = std.math.inf(f32);
            for (sv.points) |p| miny = @min(miny, p.y);
            const bi = a.pg().blockAt(@max(0, oy + miny));
            var n = sv;
            n.id = sys.newId();
            n.block = a.d.blocks.items[bi].id;
            n.x = ox;
            n.y = oy - a.pg().tops.items[bi];
            a.d.addStroke(n) catch continue;
            a.ink_sel.append(a.gpa, n.id) catch {};
        }
        a.d.commit(a.sel);
        a.changed();
        return true;
    }

    /// Keys while the lasso is out. True when the key was taken.
    fn lassoKey(a: *App, sym: u32, m: Mods) bool {
        if (m.ctrl and !m.shift and (sym == c.XKB_KEY_a or sym == c.XKB_KEY_A)) {
            a.ink_sel.clearRetainingCapacity();
            for (a.d.strokes.items) |s| a.ink_sel.append(a.gpa, s.id) catch {};
            return true;
        }
        if (m.ctrl and (sym == c.XKB_KEY_v or sym == c.XKB_KEY_V)) return a.pasteInk();
        if (a.inkSelBox() == null) return false;
        const big: f32 = if (m.shift) 10 else 1;
        switch (sym) {
            c.XKB_KEY_Escape => a.ink_sel.clearRetainingCapacity(),
            // thinner, thicker: the chosen strokes
            c.XKB_KEY_bracketleft => if (m.ctrl) a.restackInk(false) else a.restyleInk(null, 0.8),
            c.XKB_KEY_bracketright => if (m.ctrl) a.restackInk(true) else a.restyleInk(null, 1.25),
            c.XKB_KEY_BackSpace, c.XKB_KEY_Delete => a.deleteInkSel(),
            c.XKB_KEY_Left, c.XKB_KEY_Right, c.XKB_KEY_Up, c.XKB_KEY_Down => {
                if (m.ctrl or m.alt) return false;
                const st = a.u(big);
                const d: [2]f32 = switch (sym) {
                    c.XKB_KEY_Left => .{ -st, 0 },
                    c.XKB_KEY_Right => .{ st, 0 },
                    c.XKB_KEY_Up => .{ 0, -st },
                    else => .{ 0, st },
                };
                a.d.begin(a.sel, .other);
                a.moveInkBy(d[0], d[1]);
                a.d.commit(a.sel);
                a.changed();
            },
            else => {
                if (!m.ctrl or m.alt) return false;
                switch (sym) {
                    c.XKB_KEY_c, c.XKB_KEY_C => {
                        a.copyInk();
                        a.ink_clip_box = if (a.inkSelBox()) |b| .{ b.x, b.y } else null;
                    },
                    c.XKB_KEY_x, c.XKB_KEY_X => {
                        a.copyInk();
                        a.ink_clip_box = if (a.inkSelBox()) |b| .{ b.x, b.y } else null;
                        // the first paste puts it back where it was
                        a.ink_pastes = -1;
                        a.deleteInkSel();
                    },
                    c.XKB_KEY_bracketright => a.restackInk(true),
                    c.XKB_KEY_bracketleft => a.restackInk(false),
                    c.XKB_KEY_d, c.XKB_KEY_D => {
                        // duplicate: copy and paste in one go
                        a.copyInk();
                        a.ink_clip_box = if (a.inkSelBox()) |b| .{ b.x, b.y } else null;
                        _ = a.pasteInk();
                    },
                    else => return false,
                }
            },
        }
        a.needs_frame = true;
        return true;
    }

    fn drawLasso(a: *App, o: [2]f32) void {
        if (a.tool != .lasso) return;
        const r = a.r;
        const th = &a.th;
        const acc = th.ink(.accent);
        const cv = a.canvasRect();
        r.clip(.{ .x = cv.x, .y = cv.y + a.headerH(), .w = cv.w, .h = cv.h - a.headerH() });
        defer r.clip(null);
        const dot = a.u(1.6);
        if (a.drag == .lasso and a.lasso_pts.items.len > 1) {
            // a dotted loop, closing back to its start
            const pts = a.lasso_pts.items;
            const gap = a.u(5);
            var carry: f32 = 0;
            var i: usize = 0;
            while (i < pts.len) : (i += 1) {
                const p = pts[i];
                const q = if (i + 1 < pts.len) pts[i + 1] else pts[0];
                const len = @sqrt((q[0] - p[0]) * (q[0] - p[0]) + (q[1] - p[1]) * (q[1] - p[1]));
                var t = carry;
                while (t < len) : (t += gap) {
                    const f = t / len;
                    r.rect(o[0] + p[0] + (q[0] - p[0]) * f - dot / 2, o[1] + p[1] + (q[1] - p[1]) * f - dot / 2, dot, dot, if (i + 1 < pts.len) acc else acc.alpha(0.4), dot / 2);
                }
                carry = t - len;
            }
        }
        if (a.inkSelBox()) |b| {
            const sb: Rect = .{ .x = o[0] + b.x, .y = o[1] + b.y, .w = b.w, .h = b.h };
            r.border(sb, acc.alpha(0.06), acc.alpha(0.75), 1.2, a.u(6));
            // corner knobs
            const k = a.u(6);
            for ([_][2]f32{ .{ sb.x, sb.y }, .{ sb.x + sb.w, sb.y }, .{ sb.x, sb.y + sb.h }, .{ sb.x + sb.w, sb.y + sb.h } }) |cp| {
                r.border(.{ .x = cp[0] - k / 2, .y = cp[1] - k / 2, .w = k, .h = k }, th.bg, acc, 1.2, k / 2);
            }
            const rx = sb.x + sb.w / 2;
            const ry = sb.y - a.u(22);
            r.rect(rx - 0.6, ry + k / 2, 1.2, sb.y - ry - k / 2, acc.alpha(0.6), 0);
            r.border(.{ .x = rx - k * 0.7, .y = ry - k * 0.7, .w = k * 1.4, .h = k * 1.4 }, acc, acc, 1.2, k * 0.7);
        }
    }

    // ------------------------------------------------------------ pictures

    /// A PNG from the clipboard or a drop: saved next to the note, shown at the caret.
    pub fn pasteImage(a: *App, data: []const u8) void {
        if (a.rewind != null) return;
        if (data.len < 8 or !std.mem.eql(u8, data[0..8], images_mod.png_magic)) return;
        if (a.graph_on) a.closeGraph();
        if (a.note == null) a.newNote();
        // a picture cannot be the title: start the note's body first
        if (a.sel.head.block == 0) {
            a.d.begin(a.sel, .other);
            if (a.d.blocks.items.len == 1) _ = a.d.insertBlock(1, .{}, "") catch return;
            a.d.commit(a.sel);
            a.sel = doc.Sel.caret(.{ .block = 1, .off = 0 });
        }
        a.saveNow();
        const i = a.note orelse return;
        const id = sys.newId();
        var pb: [4096]u8 = undefined;
        const path = images_mod.fileName(&pb, a.st.notes.items[i].dir, id) catch return;
        sys.writeAtomic(path, data) catch |e| {
            std.log.err("cannot save the picture: {s}", .{@errorName(e)});
            return;
        };
        a.setTool(.text);
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        const b = a.blk(pos.block);
        const at: u32 = if (b.len() == 0 and b.attrs.kind == .p) pos.block else pos.block + 1;
        if (at == pos.block) {
            a.d.setAttrs(at, .{ .kind = .image, .media = id });
        } else {
            _ = a.d.insertBlock(at, .{ .kind = .image, .media = id }, "") catch return;
        }
        // keep writing below the picture
        if (at + 1 >= a.d.blocks.items.len or a.blk(at + 1).len() > 0 or a.blk(at + 1).attrs.kind != .p) {
            _ = a.d.insertBlock(at + 1, .{}, "") catch return;
        }
        a.sel = doc.Sel.caret(.{ .block = at + 1, .off = 0 });
        a.changed();
        a.revealCaret();
    }

    /// Files dropped on the window (a text/uri-list): pictures go in, other files as their path.
    pub fn dropFiles(a: *App, uris: []const u8, x: f32, y: f32) void {
        if (a.rewind != null) return;
        if (x > a.sidebarW() and y > a.headerH() and !a.graph_on) {
            const p = a.toPage(x, y);
            a.sel = doc.Sel.caret(a.pg().hit(&a.d, p[0], p[1]));
        }
        var it = std.mem.tokenizeAny(u8, uris, "\r\n");
        while (it.next()) |line| {
            if (line.len == 0 or line[0] == '#') continue;
            if (!std.mem.startsWith(u8, line, "file://")) continue;
            var path_buf: [4096]u8 = undefined;
            var n: usize = 0;
            var k: usize = 7;
            // skip a host part ("file://host/path")
            if (k < line.len and line[k] != '/') k = std.mem.indexOfScalarPos(u8, line, k, '/') orelse continue;
            while (k < line.len and n < path_buf.len) : (k += 1) {
                if (line[k] == '%' and k + 2 < line.len) {
                    path_buf[n] = std.fmt.parseInt(u8, line[k + 1 .. k + 3], 16) catch '%';
                    k += 2;
                } else path_buf[n] = line[k];
                n += 1;
            }
            const path = path_buf[0..n];
            if (std.ascii.endsWithIgnoreCase(path, ".pdf")) {
                a.importFile(path);
                continue;
            }
            const data = sys.readFile(a.gpa, path, 128 << 20) catch continue;
            defer a.gpa.free(data);
            if (data.len >= 8 and std.mem.eql(u8, data[0..8], images_mod.png_magic)) {
                a.pasteImage(data);
            } else {
                a.paste(path, true);
                a.paste(" ", true);
            }
        }
        a.needs_frame = true;
    }

    // ------------------------------------------------------------ find and replace

    fn openFind(a: *App, replace: bool) void {
        if (a.graph_on) a.closeGraph();
        a.closeQuick();
        a.search_focus = false;
        if (a.find == null) a.find = .{};
        const f = &a.find.?;
        f.focus = true;
        if (replace) f.replace = true;
        f.in_repl = replace and f.query.text.items.len > 0 and a.sel.empty();
        // a selection on one line becomes the query
        if (!a.sel.empty() and a.sel.start().block == a.sel.end().block) {
            const s0 = a.sel.start();
            const t = a.blk(s0.block).text.items[s0.off..a.sel.end().off];
            if (t.len <= 200 and std.mem.indexOfScalar(u8, t, '\n') == null) {
                f.query.clear();
                f.query.insert(a.gpa, t);
                f.in_repl = replace;
            }
        }
        a.findRefresh(true);
        a.needs_frame = true;
    }

    fn closeFind(a: *App) void {
        if (a.find) |*f| f.deinit(a.gpa);
        a.find = null;
        a.needs_frame = true;
    }

    /// Smart case: lower-case queries ignore case.
    fn findAll(a: *App, f: *Find) void {
        f.hits.clearRetainingCapacity();
        f.version = a.d.version;
        const q = f.query.text.items;
        f.qlen = q.len;
        if (q.len == 0) return;
        var exact = false;
        for (q) |ch| if (std.ascii.isUpper(ch)) {
            exact = true;
        };
        for (a.d.blocks.items, 0..) |*b, bi| {
            const t = b.text.items;
            if (t.len < q.len) continue;
            var i: usize = 0;
            while (i + q.len <= t.len) {
                const hit = if (exact) std.mem.eql(u8, t[i .. i + q.len], q) else std.ascii.eqlIgnoreCase(t[i .. i + q.len], q);
                if (hit) {
                    f.hits.append(a.gpa, .{ @intCast(bi), @intCast(i) }) catch return;
                    if (f.hits.items.len >= 50_000) return;
                    i += q.len;
                } else i += 1;
            }
        }
    }

    /// Re-finds; `jump` moves to the first hit at or after the caret.
    fn findRefresh(a: *App, jump: bool) void {
        const f = &(a.find orelse return);
        a.findAll(f);
        if (f.hits.items.len == 0) return;
        if (jump) {
            const at = a.sel.start();
            f.cur = 0;
            for (f.hits.items, 0..) |h, i| if (h[0] > at.block or (h[0] == at.block and h[1] >= at.off)) {
                f.cur = i;
                break;
            };
            a.findSelect();
        }
        f.cur = @min(f.cur, f.hits.items.len - 1);
    }

    fn findSelect(a: *App) void {
        const f = &(a.find orelse return);
        if (f.hits.items.len == 0) return;
        const h = f.hits.items[f.cur];
        a.sel = .{ .anchor = .{ .block = h[0], .off = h[1] }, .head = .{ .block = h[0], .off = h[1] + @as(u32, @intCast(f.qlen)) } };
        a.goal_x = null;
        a.pending_style = null;
        a.revealCaret();
    }

    fn findStep(a: *App, dir: i32) void {
        const f = &(a.find orelse return);
        if (f.version != a.d.version or f.qlen != f.query.text.items.len) a.findAll(f);
        const n = f.hits.items.len;
        if (n == 0) return;
        f.cur = @intCast(@mod(@as(i64, @intCast(@min(f.cur, n - 1))) + dir, @as(i64, @intCast(n))));
        a.findSelect();
    }

    /// Replaces the current hit and moves to the next one.
    fn replaceOne(a: *App) void {
        const f = &(a.find orelse return);
        if (f.version != a.d.version) a.findAll(f);
        if (f.hits.items.len == 0) return;
        const h = f.hits.items[@min(f.cur, f.hits.items.len - 1)];
        const pos: doc.Pos = .{ .block = h[0], .off = h[1] };
        a.d.begin(a.sel, .other);
        const st = a.styleAt(.{ .block = h[0], .off = h[1] + 1 });
        a.d.replace(h[0], h[1], @intCast(f.qlen), f.repl.text.items, st) catch {};
        a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off + @as(u32, @intCast(f.repl.text.items.len)) });
        a.d.commit(a.sel);
        a.changed();
        a.findRefresh(true);
    }

    /// Every hit at once, as one undo step.
    fn replaceAll(a: *App) void {
        const f = &(a.find orelse return);
        a.findAll(f);
        if (f.hits.items.len == 0) return;
        a.d.begin(a.sel, .other);
        var i = f.hits.items.len;
        while (i > 0) {
            i -= 1;
            const h = f.hits.items[i];
            const st = a.styleAt(.{ .block = h[0], .off = h[1] + 1 });
            a.d.replace(h[0], h[1], @intCast(f.qlen), f.repl.text.items, st) catch {};
        }
        a.sel = doc.Sel.caret(.{ .block = a.sel.head.block, .off = @min(a.sel.head.off, a.blk(a.sel.head.block).len()) });
        a.d.commit(a.sel);
        a.changed();
        a.findAll(f);
    }

    fn findKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        const f = &a.find.?;
        const fld = if (f.in_repl) &f.repl else &f.query;
        switch (sym) {
            c.XKB_KEY_Escape => {
                a.closeFind();
                return;
            },
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => {
                if (f.in_repl) {
                    if (m.ctrl or m.alt) a.replaceAll() else a.replaceOne();
                } else a.findStep(if (m.shift) -1 else 1);
                return;
            },
            c.XKB_KEY_Up => return a.findStep(-1),
            c.XKB_KEY_Down => return a.findStep(1),
            c.XKB_KEY_Tab, c.XKB_KEY_ISO_Left_Tab => {
                if (f.replace) f.in_repl = !f.in_repl;
                return;
            },
            c.XKB_KEY_BackSpace => {
                if (m.ctrl) fld.clear() else fld.backspace();
            },
            c.XKB_KEY_Left => if (fld.caret > 0) {
                fld.caret -= 1;
                while (fld.caret > 0 and (fld.text.items[fld.caret] & 0xC0) == 0x80) fld.caret -= 1;
                return;
            },
            c.XKB_KEY_Right => if (fld.caret < fld.text.items.len) {
                fld.caret += 1;
                while (fld.caret < fld.text.items.len and (fld.text.items[fld.caret] & 0xC0) == 0x80) fld.caret += 1;
                return;
            },
            else => {
                if (m.ctrl and (sym == c.XKB_KEY_h or sym == c.XKB_KEY_H)) {
                    f.replace = !f.replace;
                    f.in_repl = f.replace;
                    return;
                }
                if (m.ctrl and (sym == c.XKB_KEY_f or sym == c.XKB_KEY_F)) {
                    f.in_repl = false;
                    return;
                }
                if (m.ctrl and (sym == c.XKB_KEY_g or sym == c.XKB_KEY_G)) return a.findStep(if (m.shift) -1 else 1);
                if (m.ctrl) {
                    // other shortcuts (save, undo...) still reach the note
                    f.focus = false;
                    a.key(sym, utf8, m);
                    if (a.find) |*f2| f2.focus = true;
                    return;
                }
                if (utf8.len == 0 or utf8[0] < 0x20) return;
                fld.insert(a.gpa, utf8);
            },
        }
        if (!f.in_repl) a.findRefresh(true);
    }

    fn findBarRect(a: *App) Rect {
        const cv = a.canvasRect();
        const w = @min(a.u(330), cv.w - a.u(24));
        const rows: f32 = if (a.find.?.replace) 2 else 1;
        return .{ .x = cv.x + cv.w - w - a.u(14), .y = cv.y + a.headerH() + a.u(6), .w = w, .h = a.u(10) + rows * a.u(28) };
    }

    /// Buttons: [prev, next, close, replace, all]
    fn findButtons(a: *App) [5]Rect {
        const br = a.findBarRect();
        const b = a.u(24);
        const y0 = br.y + a.u(5) + (a.u(28) - b) / 2;
        const y1 = y0 + a.u(28);
        const xr = br.x + br.w - a.u(6);
        return .{
            .{ .x = xr - 3 * b, .y = y0, .w = b, .h = b },
            .{ .x = xr - 2 * b, .y = y0, .w = b, .h = b },
            .{ .x = xr - b, .y = y0, .w = b, .h = b },
            .{ .x = xr - a.u(104), .y = y1, .w = a.u(62), .h = b },
            .{ .x = xr - a.u(40), .y = y1, .w = a.u(40), .h = b },
        };
    }

    fn findClick(a: *App, x: f32, y: f32) bool {
        const f = &(a.find orelse return false);
        const br = a.findBarRect();
        if (!br.contains(x, y)) return false;
        const bs = a.findButtons();
        f.focus = true;
        if (bs[0].contains(x, y)) a.findStep(-1) else if (bs[1].contains(x, y)) a.findStep(1) else if (bs[2].contains(x, y)) a.closeFind() else if (f.replace and bs[3].contains(x, y)) a.replaceOne() else if (f.replace and bs[4].contains(x, y)) a.replaceAll() else {
            f.in_repl = f.replace and y > br.y + a.u(5) + a.u(28);
        }
        a.needs_frame = true;
        return true;
    }

    fn drawFindHits(a: *App, v: page_mod.Page.View) void {
        const f = &(a.find orelse return);
        if (f.version != a.d.version or f.qlen != f.query.text.items.len) a.findAll(f);
        if (f.hits.items.len == 0) return;
        const r = a.r;
        r.clip(v.clip);
        defer r.clip(null);
        var rects: std.ArrayList(Rect) = .empty;
        defer rects.deinit(a.gpa);
        // only the hits in view
        for (f.hits.items, 0..) |h, i| {
            if (a.page.tops.items[h[0] + 1] < v.y0 or a.page.tops.items[h[0]] > v.y1) continue;
            rects.clearRetainingCapacity();
            a.pg().rangeRects(&a.d, h[0], h[1], h[1] + @as(u32, @intCast(f.qlen)), &rects, false);
            const col = if (i == f.cur) a.th.ink(.accent).alpha(0.45) else a.th.yellow.alpha(if (a.th.paper) 0.35 else 0.25);
            for (rects.items) |rc| r.rect(v.ox + rc.x - 1, v.oy + rc.y + 1, rc.w + 2, rc.h - 2, col, 3);
        }
    }

    fn drawFindBar(a: *App) void {
        const f = &a.find.?;
        const r = a.r;
        const th = &a.th;
        const br = a.findBarRect();
        r.shadow(br, th.crust.alpha(0.3), a.u(9), a.u(12));
        r.border(br, th.mantle, th.surface1.alpha(0.9), 1, a.u(9));
        const f_reg = a.fonts.fileForWeight(.sans, .regular);
        const f_med = a.fonts.fileForWeight(.sans, .medium);
        const sz = a.u(11.5);
        const bs = a.findButtons();
        const rows = [_]struct { fld: *Field, hint: []const u8, on: bool }{
            .{ .fld = &f.query, .hint = "Find in note", .on = !f.in_repl },
            .{ .fld = &f.repl, .hint = "Replace with", .on = f.in_repl },
        };
        const nrows: usize = if (f.replace) 2 else 1;
        for (rows[0..nrows], 0..) |row, i| {
            const y = br.y + a.u(5) + @as(f32, @floatFromInt(i)) * a.u(28);
            const field_w = if (i == 0) bs[0].x - br.x - a.u(84) else bs[3].x - br.x - a.u(14);
            const fr: Rect = .{ .x = br.x + a.u(6), .y = y + a.u(2), .w = field_w, .h = a.u(24) };
            r.border(fr, th.bg, if (row.on and f.focus) th.ink(.accent).alpha(0.7) else th.surface1.alpha(0.6), 1, a.u(6));
            const tx = fr.x + a.u(8);
            const base = fr.y + fr.h / 2 + sz * 0.36;
            if (row.fld.text.items.len == 0) {
                _ = a.text(row.hint, tx, base, f_reg, sz, th.dim, fr.w - a.u(12));
            } else _ = a.text(row.fld.text.items, tx, base, f_reg, sz, th.fg, fr.w - a.u(12));
            if (row.on and f.focus) {
                const cw = @min(a.textW(row.fld.text.items[0..row.fld.caret], f_reg, sz), fr.w - a.u(14));
                r.rect(tx + cw, fr.y + a.u(5), 1.5, fr.h - a.u(10), th.fg, 0);
            }
            if (i == 0) {
                var cb: [32]u8 = undefined;
                const n = f.hits.items.len;
                const label = if (f.query.text.items.len == 0) "" else if (n == 0) "No matches" else std.fmt.bufPrint(&cb, "{d} of {d}", .{ @min(f.cur + 1, n), n }) catch "";
                const lw = a.textW(label, f_reg, a.u(10.5));
                _ = a.text(label, bs[0].x - a.u(6) - lw, base, f_reg, a.u(10.5), if (n == 0) th.red else th.dim, null);
            }
        }
        // prev, next, close: chevrons and a cross, drawn as ink
        const glyphs = [_][]const u8{ "‹", "›", "×" };
        for (glyphs, 0..) |g, i| {
            const rc = bs[i];
            if (a.hover(rc)) r.rectR(rc, th.surface.alpha(0.9), a.u(6));
            const gw = a.textW(g, f_med, a.u(15));
            _ = a.text(g, rc.x + (rc.w - gw) / 2, rc.y + rc.h / 2 + a.u(5), f_med, a.u(15), th.subtext, null);
        }
        if (f.replace) {
            const names = [_][]const u8{ "Replace", "All" };
            for (names, 0..) |nm, k| {
                const rc = bs[3 + k];
                r.rectR(rc, if (a.hover(rc)) th.surface1 else th.surface.alpha(0.9), a.u(6));
                const w = a.textW(nm, f_med, a.u(10.5));
                _ = a.text(nm, rc.x + (rc.w - w) / 2, rc.y + rc.h / 2 + a.u(10.5) * 0.36, f_med, a.u(10.5), th.fg, null);
            }
        }
    }

    fn blk(a: *App, i: u32) *doc.Block {
        return &a.d.blocks.items[i];
    }

    /// Style for a byte typed at `pos`: the character before, without the marks that do not
    /// grow at their end (code, link) unless the caret is inside them.
    fn styleAt(a: *App, pos: doc.Pos) doc.St {
        if (a.pending_style) |s| return s;
        const b = a.blk(pos.block);
        if (b.len() == 0) return 0;
        if (pos.off == 0) return b.styles.items[0] & ~@as(doc.St, 0b0101_0000);
        var s = b.styles.items[pos.off - 1];
        const next: doc.St = if (pos.off < b.len()) b.styles.items[pos.off] else 0;
        const sticky_not: doc.St = 0b0101_0000;
        s = (s & ~sticky_not) | (s & next & sticky_not);
        return s;
    }

    /// Deletes the selection (any number of blocks). Returns the caret.
    fn deleteSel(a: *App) !doc.Pos {
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        if (s0.block == s1.block) {
            if (a.blk(s0.block).attrs.kind == .table) {
                // cells empty out; the table keeps its shape
                var k = s1.off;
                while (k > s0.off) {
                    var j = k;
                    while (j > s0.off and !isSep(a.blk(s0.block).text.items[j - 1])) j -= 1;
                    if (j < k) try a.d.replace(s0.block, j, k - j, "", 0);
                    k = if (j > s0.off) j - 1 else s0.off;
                }
                return s0;
            }
            try a.d.replace(s0.block, s0.off, s1.off - s0.off, "", 0);
            return s0;
        }
        // where each block sat before the edit: ink on removed blocks keeps its place
        const n = s1.block - s0.block;
        const dys = try a.gpa.alloc(f32, n + 1);
        defer a.gpa.free(dys);
        const p = a.pg();
        for (dys, 0..) |*dy, i| dy.* = p.tops.items[s0.block + i] - p.tops.items[s0.block];
        // tail of the first block, head of the last, the blocks between, then join
        const first_len = a.blk(s0.block).len();
        try a.d.replace(s0.block, s0.off, first_len - s0.off, "", 0);
        try a.d.replace(s1.block, 0, s1.off, "", 0);
        const keep = a.blk(s0.block).id;
        var k = s1.block - 1;
        while (k > s0.block) : (k -= 1) try a.d.removeBlock(k, keep, dys[k - s0.block]);
        const dy_last = dys[n];
        try a.d.join(s0.block, dy_last);
        return s0;
    }

    fn insertText(a: *App, s: []const u8) void {
        a.d.begin(a.sel, .typing);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        const st = a.styleAt(pos);
        a.d.replace(pos.block, pos.off, 0, s, st) catch return;
        pos.off += @intCast(s.len);
        a.sel = doc.Sel.caret(pos);
        a.goal_x = null;
        if (std.mem.eql(u8, s, " ")) a.markdownShortcut();
        // "[[" asks which note to link to
        if (std.mem.eql(u8, s, "[") and pos.off >= 2 and std.mem.eql(u8, a.blk(pos.block).text.items[pos.off - 2 .. pos.off], "[[") and a.blk(pos.block).attrs.kind != .code and a.blk(pos.block).attrs.kind != .chart) {
            a.d.replace(pos.block, pos.off - 2, 2, "", 0) catch {};
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off - 2 });
            a.openQuick(.link);
        }
        if (s.len == 1 and std.mem.indexOfScalar(u8, "*_`~=", s[0]) != null) a.inlineMarkdown();
        // "/" on an empty line: the Insert menu, filtered by what follows
        if (std.mem.eql(u8, s, "/") and pos.off == 1 and a.blk(pos.block).len() == 1) switch (a.blk(pos.block).attrs.kind) {
            .code, .chart, .table, .image => {},
            else => {
                a.changed();
                a.openMenu(.{ .block = pos.block, .off = 0 });
                return;
            },
        };
        a.changed();
    }

    /// "# " heading, "- " or "* " bullet, "1. " number, "[] " checklist, "> " quote, "``` "
    /// code. Ctrl+Z right after takes the shortcut back (it is its own undo step).
    fn markdownShortcut(a: *App) void {
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (b.attrs.kind == .code or b.attrs.kind == .chart or b.attrs.kind == .table or b.attrs.kind == .image) return;
        const t = b.text.items[0..pos.off];
        const Rule = struct { pre: []const u8, kind: doc.Kind, checked: bool = false };
        const rules = [_]Rule{
            .{ .pre = "# ", .kind = .h1 },             .{ .pre = "## ", .kind = .h2 },     .{ .pre = "### ", .kind = .h3 },
            .{ .pre = "- ", .kind = .bullet },         .{ .pre = "* ", .kind = .bullet },  .{ .pre = "1. ", .kind = .number },
            .{ .pre = "[] ", .kind = .check },         .{ .pre = "[ ] ", .kind = .check }, .{ .pre = "[x] ", .kind = .check, .checked = true },
            .{ .pre = "> ", .kind = .quote },          .{ .pre = "``` ", .kind = .code },  .{ .pre = "```chart ", .kind = .chart },
            .{ .pre = "```mermaid ", .kind = .chart },
        };
        if (std.mem.eql(u8, t, "$$ ") and b.attrs.kind != .chart and b.attrs.kind != .code) {
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            a.d.replace(pos.block, 0, 3, "math ", 0) catch return;
            var at = b.attrs;
            at.kind = .chart;
            at.checked = false;
            a.d.setAttrs(pos.block, at);
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = 5 });
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            return;
        }
        // "```gantt ", "```flow ", "```mind "…: a chart block that keeps its type word
        if (t.len > 4 and std.mem.startsWith(u8, t, "```") and t[t.len - 1] == ' ' and b.attrs.kind != .chart) {
            const w = t[3 .. t.len - 1];
            if (!std.mem.eql(u8, w, "chart") and chart_mod.typeOfWord(w) != null) {
                a.d.commit(a.sel);
                a.d.begin(a.sel, .other);
                a.d.replace(pos.block, 0, 3, "", 0) catch return;
                var at = b.attrs;
                at.kind = .chart;
                at.checked = false;
                a.d.setAttrs(pos.block, at);
                a.sel = doc.Sel.caret(.{ .block = pos.block, .off = @intCast(t.len - 3) });
                a.d.commit(a.sel);
                a.d.begin(a.sel, .other);
                return;
            }
        }
        for (rules) |rule| {
            if (!std.mem.eql(u8, t, rule.pre)) continue;
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            a.d.replace(pos.block, 0, @intCast(rule.pre.len), "", 0) catch return;
            var at = b.attrs;
            at.kind = rule.kind;
            at.checked = rule.checked;
            a.d.setAttrs(pos.block, at);
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = 0 });
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            return;
        }
    }

    /// Closing an inline mark formats it, as in Typora and Bear: **bold**, __bold__, *italic*,
    /// _italic_, `code`, ~~strike~~, ==highlight==. Ctrl+Z gives the characters back.
    fn inlineMarkdown(a: *App) void {
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (b.attrs.kind == .code or b.attrs.kind == .chart or b.attrs.kind == .table or b.attrs.kind == .image) return;
        const t = b.text.items[0..pos.off];
        const S = font.Style;
        const Rule = struct { d: []const u8, mask: doc.St };
        const rules = [_]Rule{
            .{ .d = "**", .mask = S.bits(.{ .bold = true }) },
            .{ .d = "__", .mask = S.bits(.{ .bold = true }) },
            .{ .d = "~~", .mask = S.bits(.{ .strike = true }) },
            .{ .d = "==", .mask = S.bits(.{ .highlight = true }) },
            .{ .d = "*", .mask = S.bits(.{ .italic = true }) },
            .{ .d = "_", .mask = S.bits(.{ .italic = true }) },
            .{ .d = "`", .mask = S.bits(.{ .code = true }) },
        };
        for (rules) |rule| {
            const d = rule.d;
            if (!std.mem.endsWith(u8, t, d)) continue;
            const close = t.len - d.len;
            // a single delimiter right after the same character is half of a double one
            if (d.len == 1 and close > 0 and t[close - 1] == d[0]) continue;
            // inside inline code nothing else formats
            if (close > 0 and b.styles.items[close - 1] & S.bits(.{ .code = true }) != 0) return;
            const start = std.mem.lastIndexOf(u8, t[0..close], d) orelse continue;
            if (d.len == 1 and start > 0 and t[start - 1] == d[0]) continue;
            const body = t[start + d.len .. close];
            if (body.len == 0 or body[0] == ' ' or body[body.len - 1] == ' ') continue;
            // snake_case and 2*3*4 stay as typed
            if ((d[0] == '_' or d[0] == '*') and start > 0 and std.ascii.isAlphanumeric(t[start - 1])) continue;
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            const o: u32 = @intCast(start);
            const cl: u32 = @intCast(close);
            const dl: u32 = @intCast(d.len);
            a.d.replace(pos.block, cl, dl, "", 0) catch return;
            a.d.replace(pos.block, o, dl, "", 0) catch return;
            const end = cl - dl;
            a.d.restyle(pos.block, o, end, rule.mask, true) catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = end });
            // typing on after the mark is plain again
            a.pending_style = b.styles.items[end - 1] & ~rule.mask;
            a.d.commit(a.sel);
            a.d.begin(a.sel, .other);
            return;
        }
    }

    fn enter(a: *App, soft: bool) void {
        if (a.blk(a.sel.head.block).attrs.kind == .table and !soft) return a.tableEnter();
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        const b = a.blk(pos.block);
        const literal = b.attrs.kind == .code or b.attrs.kind == .chart;
        if (soft or (literal and !(pos.off == b.len() and b.len() > 0 and b.text.items[b.len() - 1] == '\n'))) {
            a.d.replace(pos.block, pos.off, 0, "\n", a.styleAt(pos)) catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off + 1 });
            a.changed();
            return;
        }
        if (literal) {
            // Enter on an empty last line leaves the code block
            a.d.replace(pos.block, pos.off - 1, 1, "", 0) catch return;
            pos.off -= 1;
        }
        // Enter on an empty list item leaves the list (or steps out one level)
        if ((b.attrs.kind.isList() or b.attrs.kind == .quote) and b.len() == 0) {
            var at = b.attrs;
            if (at.indent > 0) at.indent -= 1 else at.kind = .p;
            at.checked = false;
            a.d.setAttrs(pos.block, at);
            a.changed();
            return;
        }
        var next = b.attrs;
        next.checked = false;
        if (next.kind == .h1 or next.kind == .h2 or next.kind == .h3 or next.kind == .image or literal) next = .{};
        // Enter at the very start of a non-empty block pushes it down instead
        if (pos.off == 0 and b.len() > 0) {
            _ = a.d.insertBlock(pos.block, if (b.attrs.kind.isList()) next else .{}, "") catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block + 1, .off = 0 });
        } else {
            a.d.split(pos.block, pos.off, next) catch return;
            a.sel = doc.Sel.caret(.{ .block = pos.block + 1, .off = 0 });
        }
        a.goal_x = null;
        a.changed();
    }

    fn backspace(a: *App, word: bool) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        if (!a.sel.empty()) {
            const p = a.deleteSel() catch return;
            a.sel = doc.Sel.caret(p);
            a.changed();
            return;
        }
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (pos.off == 0) {
            // after a picture: an empty line goes away, else the caret steps onto the picture
            if (b.attrs.kind == .p and b.attrs.indent == 0 and pos.block > 0 and a.blk(pos.block - 1).attrs.kind == .image) {
                const prev = pos.block - 1;
                if (b.len() == 0) a.d.removeBlock(pos.block, a.blk(prev).id, a.pg().tops.items[pos.block] - a.pg().tops.items[prev]) catch return;
                a.sel = doc.Sel.caret(.{ .block = prev, .off = a.blk(prev).len() });
                a.changed();
                return;
            }
            // after a table: an empty line goes away, else the caret steps into the table
            if (b.attrs.kind == .p and b.attrs.indent == 0 and pos.block > 0 and a.blk(pos.block - 1).attrs.kind == .table) {
                const prev = pos.block - 1;
                if (b.len() == 0) a.d.removeBlock(pos.block, a.blk(prev).id, a.pg().tops.items[pos.block] - a.pg().tops.items[prev]) catch return;
                a.sel = doc.Sel.caret(.{ .block = prev, .off = a.blk(prev).len() });
                a.changed();
                return;
            }
            // the picture goes; its caption stays as plain text (undo brings the picture back)
            if (b.attrs.kind == .image) {
                a.d.setAttrs(pos.block, .{});
                a.changed();
                return;
            }
            // at a block start: drop the block's type first, then join with the block above
            if (b.attrs.kind != .p or b.attrs.indent > 0) {
                var at = b.attrs;
                if (at.indent > 0 and at.kind.isList()) at.indent -= 1 else at = .{};
                a.d.setAttrs(pos.block, at);
            } else if (pos.block > 0) {
                const prev = pos.block - 1;
                const plen = a.blk(prev).len();
                const dy = a.pg().tops.items[pos.block] - a.pg().tops.items[prev];
                a.d.join(prev, dy) catch return;
                a.sel = doc.Sel.caret(.{ .block = prev, .off = plen });
            }
            a.changed();
            return;
        }
        const l = a.pg().lay(b);
        var from = if (word) layout.wordLeft(a.gpa, b.text.items, pos.off) else l.stepLeft(pos.off);
        if (b.attrs.kind == .table) {
            // at a cell's start the caret steps back into the cell before; a cell never merges
            if (isSep(b.text.items[pos.off - 1])) {
                a.sel = doc.Sel.caret(.{ .block = pos.block, .off = pos.off - 1 });
                return;
            }
            var k = pos.off;
            while (k > from and !isSep(b.text.items[k - 1])) k -= 1;
            from = k;
        }
        a.d.replace(pos.block, from, pos.off - from, "", 0) catch return;
        a.sel = doc.Sel.caret(.{ .block = pos.block, .off = from });
        a.changed();
    }

    fn deleteFwd(a: *App, word: bool) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        if (!a.sel.empty()) {
            const p = a.deleteSel() catch return;
            a.sel = doc.Sel.caret(p);
            a.changed();
            return;
        }
        const pos = a.sel.head;
        const b = a.blk(pos.block);
        if (pos.off >= b.len()) {
            if (b.attrs.kind == .table) return;
            if (pos.block + 1 < a.d.blocks.items.len) {
                const dy = a.pg().tops.items[pos.block + 1] - a.pg().tops.items[pos.block];
                a.d.join(pos.block, dy) catch return;
            }
            a.changed();
            return;
        }
        const l = a.pg().lay(b);
        var to = if (word) layout.wordRight(a.gpa, b.text.items, pos.off) else l.stepRight(pos.off);
        if (b.attrs.kind == .table) {
            if (isSep(b.text.items[pos.off])) return;
            var k = pos.off;
            while (k < to and !isSep(b.text.items[k])) k += 1;
            to = k;
        }
        a.d.replace(pos.block, pos.off, to - pos.off, "", 0) catch return;
        a.changed();
    }

    // ------------------------------------------------------------ tables

    fn isSep(ch: u8) bool {
        return ch == '\t' or ch == '\n';
    }

    fn tableGrid(a: *App, bi: u32) ?table.Grid {
        var g: table.Grid = .{};
        g.build(a.gpa, a.blk(bi).text.items) catch {
            g.deinit(a.gpa);
            return null;
        };
        return g;
    }

    /// Selects a cell's text (typing replaces it, as in a spreadsheet).
    fn selectCell(a: *App, bi: u32, cl: [2]u32) void {
        a.sel = .{ .anchor = .{ .block = bi, .off = cl[0] }, .head = .{ .block = bi, .off = cl[1] } };
        a.goal_x = null;
        a.revealCaret();
    }

    /// Tab: the next cell (a new row after the last); Shift+Tab: the cell before.
    fn tableTab(a: *App, back: bool) void {
        const bi = a.sel.head.block;
        var g = a.tableGrid(bi) orelse return;
        defer g.deinit(a.gpa);
        const rc = g.find(a.sel.head.off);
        var ci = g.rows.items[rc[0]] + rc[1];
        if (back) {
            if (ci == 0) return;
            ci -= 1;
            return a.selectCell(bi, g.cells.items[ci]);
        }
        if (ci + 1 < g.cells.items.len) return a.selectCell(bi, g.cells.items[ci + 1]);
        a.tableAddRow(true);
    }

    /// A new empty row below the caret's (or at the end); the caret goes to its first cell.
    fn tableAddRow(a: *App, at_end: bool) void {
        const bi = a.sel.head.block;
        var g = a.tableGrid(bi) orelse return;
        defer g.deinit(a.gpa);
        const row = if (at_end) g.rowCount() - 1 else g.find(a.sel.head.off)[0];
        const end = g.cells.items[g.rows.items[row + 1] - 1][1];
        var buf: [258]u8 = undefined;
        const n = @min(@max(g.cols, 1), 256);
        buf[0] = '\n';
        @memset(buf[1..n], '\t');
        a.d.begin(a.sel, .other);
        a.d.replace(bi, end, 0, buf[0..n], 0) catch {};
        a.sel = doc.Sel.caret(.{ .block = bi, .off = end + 1 });
        a.d.commit(a.sel);
        a.changed();
        a.revealCaret();
    }

    /// Return: a new row below. On an empty last row: that row goes and writing continues
    /// below the table.
    fn tableEnter(a: *App) void {
        const bi = a.sel.head.block;
        var g = a.tableGrid(bi) orelse return;
        defer g.deinit(a.gpa);
        const row = g.find(a.sel.head.off)[0];
        const b = a.blk(bi);
        const r0 = g.cells.items[g.rows.items[row]][0];
        const r1 = g.cells.items[g.rows.items[row + 1] - 1][1];
        var empty = true;
        for (b.text.items[r0..r1]) |ch| if (!isSep(ch) and ch != ' ') {
            empty = false;
        };
        if (!(empty and row + 1 == g.rowCount() and row > 0)) return a.tableAddRow(false);
        a.d.begin(a.sel, .other);
        a.d.replace(bi, r0 - 1, r1 - r0 + 1, "", 0) catch {};
        // an empty paragraph already below the table takes the caret
        const below_empty = bi + 1 < a.d.blocks.items.len and a.blk(bi + 1).len() == 0 and a.blk(bi + 1).attrs.kind == .p;
        if (!below_empty) _ = a.d.insertBlock(bi + 1, .{}, "") catch {};
        a.sel = doc.Sel.caret(.{ .block = bi + 1, .off = 0 });
        a.d.commit(a.sel);
        a.changed();
    }

    /// A column after the caret's cell, in every row.
    fn tableAddCol(a: *App) void {
        const bi = a.sel.head.block;
        var g = a.tableGrid(bi) orelse return;
        defer g.deinit(a.gpa);
        const col = g.find(a.sel.head.off)[1];
        a.d.begin(a.sel, .other);
        var r = g.rowCount();
        while (r > 0) {
            r -= 1;
            const ri: u32 = @intCast(r);
            // short rows get the cells they lack first
            const have = g.rows.items[r + 1] - g.rows.items[r];
            const last = g.cells.items[g.rows.items[r + 1] - 1][1];
            if (have <= col) {
                var buf: [257]u8 = undefined;
                const n = @min(col + 1 - have + 1, 256);
                @memset(buf[0..n], '\t');
                a.d.replace(bi, last, 0, buf[0..n], 0) catch {};
            } else a.d.replace(bi, g.at(ri, col).?[1], 0, "\t", 0) catch {};
        }
        var g2 = a.tableGrid(bi) orelse return;
        defer g2.deinit(a.gpa);
        const row = g.find(a.sel.head.off)[0];
        if (g2.at(row, col + 1)) |cl| a.sel = doc.Sel.caret(.{ .block = bi, .off = cl[0] });
        a.d.commit(a.sel);
        a.changed();
    }

    fn tableDelRow(a: *App) void {
        const bi = a.sel.head.block;
        var g = a.tableGrid(bi) orelse return;
        defer g.deinit(a.gpa);
        if (g.rowCount() <= 1) return;
        const row = g.find(a.sel.head.off)[0];
        const r0 = g.cells.items[g.rows.items[row]][0];
        const r1 = g.cells.items[g.rows.items[row + 1] - 1][1];
        a.d.begin(a.sel, .other);
        // the row and one newline (the one after it, or before the last row)
        if (row + 1 < g.rowCount()) a.d.replace(bi, r0, r1 - r0 + 1, "", 0) catch {} else a.d.replace(bi, r0 - 1, r1 - r0 + 1, "", 0) catch {};
        const off = @min(if (row + 1 < g.rowCount()) r0 else r0 - 1, a.blk(bi).len());
        a.sel = doc.Sel.caret(.{ .block = bi, .off = off });
        a.d.commit(a.sel);
        a.changed();
    }

    fn tableDelCol(a: *App) void {
        const bi = a.sel.head.block;
        var g = a.tableGrid(bi) orelse return;
        defer g.deinit(a.gpa);
        if (g.cols <= 1) return;
        const col = g.find(a.sel.head.off)[1];
        a.d.begin(a.sel, .other);
        var r = g.rowCount();
        while (r > 0) {
            r -= 1;
            const cl = g.at(@intCast(r), col) orelse continue;
            const have = g.rows.items[r + 1] - g.rows.items[r];
            // the cell and its tab (after it, or before the row's last cell)
            if (col + 1 < have) a.d.replace(bi, cl[0], cl[1] - cl[0] + 1, "", 0) catch {} else if (col > 0) a.d.replace(bi, cl[0] - 1, cl[1] - cl[0] + 1, "", 0) catch {};
        }
        a.sel = doc.Sel.caret(.{ .block = bi, .off = @min(a.sel.head.off, a.blk(bi).len()) });
        var g2 = a.tableGrid(bi) orelse return;
        defer g2.deinit(a.gpa);
        const row = @min(g.find(a.sel.head.off)[0], g2.rowCount() - 1);
        if (g2.at(row, @min(col, g2.cols - 1))) |cl| a.sel = doc.Sel.caret(.{ .block = bi, .off = cl[0] });
        a.d.commit(a.sel);
        a.changed();
    }

    /// A 3 by 3 table at the caret (or the caret's empty paragraph becomes one).
    fn makeTable(a: *App, text_in: ?[]const u8) void {
        a.setTool(.text);
        const t = text_in orelse "\t\t\n\t\t\n\t\t";
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        if (pos.block == 0) {
            if (a.d.blocks.items.len == 1) _ = a.d.insertBlock(1, .{}, "") catch return;
            pos = .{ .block = 1, .off = 0 };
        }
        const b = a.blk(pos.block);
        const at: u32 = if (b.len() == 0 and b.attrs.kind == .p) pos.block else pos.block + 1;
        if (at == pos.block) a.d.setAttrs(at, .{ .kind = .table }) else _ = a.d.insertBlock(at, .{ .kind = .table }, "") catch return;
        a.d.replace(at, 0, 0, t, 0) catch return;
        if (at + 1 >= a.d.blocks.items.len) _ = a.d.insertBlock(at + 1, .{}, "") catch {};
        a.sel = doc.Sel.caret(.{ .block = at, .off = 0 });
        a.changed();
        a.revealCaret();
    }

    /// Pasted text that is a table: tab-separated lines (from a spreadsheet) or a Markdown
    /// pipe table. Returns it as table text (tab-separated), owned by the caller.
    fn asTable(a: *App, t: []const u8) ?[]u8 {
        var lines = std.mem.splitScalar(u8, std.mem.trim(u8, t, "\r\n"), '\n');
        var out: std.ArrayList(u8) = .empty;
        var n_rows: usize = 0;
        var pipe = false;
        while (lines.next()) |raw| {
            const ln = std.mem.trimEnd(u8, raw, "\r");
            const tl = std.mem.trim(u8, ln, " ");
            if (n_rows == 0) pipe = tl.len > 1 and tl[0] == '|';
            if (pipe) {
                if (tl.len < 2 or tl[0] != '|') {
                    out.deinit(a.gpa);
                    return null;
                }
                // the |---|:--:| rule under the header is not a row
                var rule = true;
                for (tl) |ch| if (std.mem.indexOfScalar(u8, "|-: ", ch) == null) {
                    rule = false;
                };
                if (rule) continue;
                if (n_rows > 0) out.append(a.gpa, '\n') catch return null;
                const inner = std.mem.trim(u8, tl, "|");
                var cells = std.mem.splitScalar(u8, inner, '|');
                var k: usize = 0;
                while (cells.next()) |cl| : (k += 1) {
                    if (k > 0) out.append(a.gpa, '\t') catch return null;
                    out.appendSlice(a.gpa, std.mem.trim(u8, cl, " ")) catch return null;
                }
            } else {
                if (std.mem.indexOfScalar(u8, ln, '\t') == null) {
                    out.deinit(a.gpa);
                    return null;
                }
                if (n_rows > 0) out.append(a.gpa, '\n') catch return null;
                out.appendSlice(a.gpa, ln) catch return null;
            }
            n_rows += 1;
        }
        if (n_rows < 2) {
            out.deinit(a.gpa);
            return null;
        }
        return out.toOwnedSlice(a.gpa) catch null;
    }

    /// Makes the caret's block a chart. With a source ("calendar notes"), a new chart block
    /// reading the notebook goes below the caret. An empty block gets a small example to edit.
    fn makeChart(a: *App, source: ?[]const u8) void {
        a.setTool(.text);
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        const bi = a.sel.head.block;
        const b = a.blk(bi);
        if (source) |src| {
            const at_ = if (b.len() == 0 and bi > 0) bi else bi + 1;
            if (at_ == bi) {
                a.d.replace(bi, 0, 0, src, 0) catch return;
                a.d.setAttrs(bi, .{ .kind = .chart });
            } else {
                _ = a.d.insertBlock(at_, .{ .kind = .chart }, src) catch return;
            }
            a.sel = doc.Sel.caret(.{ .block = at_, .off = @intCast(src.len) });
        } else {
            if (bi == 0) return;
            var at = b.attrs;
            if (at.kind == .chart) {
                at.kind = .p;
                a.d.setAttrs(bi, at);
            } else {
                at.kind = .chart;
                at.checked = false;
                a.d.setAttrs(bi, at);
                if (b.len() == 0) {
                    const sample = "bar This week\nMon: 3\nTue: 5\nWed: 2\nThu: 6\nFri: 4";
                    a.d.replace(bi, 0, 0, sample, 0) catch return;
                    a.sel = doc.Sel.caret(.{ .block = bi, .off = @intCast(sample.len) });
                }
            }
        }
        a.changed();
    }

    /// The chart's type chip: the next type that suits the data, written into the first line.
    fn cycleChart(a: *App, bi: u32, back: bool) void {
        const b = a.blk(bi);
        const ch = a.page.chartOf(b) orelse return;
        var buf: [16]chart_mod.Type = undefined;
        const opts = ch.options(&buf);
        var k: usize = 0;
        for (opts, 0..) |t, i| if (t == ch.spec) {
            k = i;
        };
        const next = if (back) opts[(k + opts.len - 1) % opts.len] else opts[(k + 1) % opts.len];
        const spec_len = ch.spec_len;
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        const w = chart_mod.word(next);
        if (spec_len > 0) {
            if (next == .auto and ch.title.len == 0 and ch.source == .none) {
                // drop the whole spec line
                var e: u32 = spec_len;
                while (e < b.len() and b.text.items[e] != '\n') e += 1;
                if (e < b.len()) e += 1;
                a.d.replace(bi, 0, e, "", 0) catch return;
            } else a.d.replace(bi, 0, spec_len, w, 0) catch return;
        } else {
            var line_buf: [24]u8 = undefined;
            const line = std.fmt.bufPrint(&line_buf, "{s}\n", .{w}) catch return;
            a.d.replace(bi, 0, 0, line, 0) catch return;
        }
        // keep the caret where it was in the data
        if (a.sel.head.block == bi) a.sel = doc.Sel.caret(.{ .block = bi, .off = @min(a.sel.head.off, a.blk(bi).len()) });
        a.changed();
    }

    fn setKind(a: *App, kind: doc.Kind) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        const s0 = a.sel.start().block;
        const s1 = a.sel.end().block;
        // toggling: if every block already has the kind, go back to paragraphs
        var all = true;
        var i = s0;
        while (i <= s1) : (i += 1) if (a.blk(i).attrs.kind != kind) {
            all = false;
        };
        i = s0;
        while (i <= s1) : (i += 1) {
            var at = a.blk(i).attrs;
            at.kind = if (all) .p else kind;
            if (at.kind != .check) at.checked = false;
            a.d.setAttrs(i, at);
        }
        a.changed();
    }

    fn indent(a: *App, by: i32) void {
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var i = a.sel.start().block;
        while (i <= a.sel.end().block) : (i += 1) {
            var at = a.blk(i).attrs;
            const n = std.math.clamp(@as(i32, at.indent) + by, 0, 8);
            at.indent = @intCast(n);
            a.d.setAttrs(i, at);
        }
        a.changed();
    }

    fn selColor(a: *App) ?u3 {
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        var seen: ?u3 = null;
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            for (b.styles.items[from..to]) |st| {
                const cidx = font.Style.from(st).color;
                if (seen) |sv| {
                    if (sv != cidx) return null;
                } else seen = cidx;
            }
        }
        return seen;
    }

    pub fn setTextColor(a: *App, idx: u3) void {
        const bits: doc.St = @as(doc.St, idx) << 8;
        if (a.sel.empty()) {
            a.pending_style = (a.styleAt(a.sel.head) & ~font.Style.color_mask) | bits;
            return;
        }
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            a.d.restyle(bi, from, to, font.Style.color_mask, false) catch {};
            if (bits != 0) a.d.restyle(bi, from, to, bits, true) catch {};
        }
        a.changed();
    }

    fn toggleStyle(a: *App, mask: doc.St) void {
        if (a.sel.empty()) {
            const cur = a.styleAt(a.sel.head);
            a.pending_style = cur ^ mask;
            return;
        }
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        // on if any selected byte lacks it
        var on = false;
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            for (b.styles.items[from..to]) |s| if (s & mask == 0) {
                on = true;
            };
        }
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            a.d.restyle(bi, from, to, mask, on) catch {};
        }
        a.changed();
    }

    fn moveTo(a: *App, p: doc.Pos, extend: bool) void {
        if (extend) a.sel.head = p else a.sel = doc.Sel.caret(p);
        if (p.block < a.d.blocks.items.len) a.unfoldAround(p.block);
        a.pending_style = null;
        a.fmt_pal = false;
        a.d.breakTyping();
        a.revealCaret();
    }

    fn revealCaret(a: *App) void {
        const cb = a.pg().caretBox(&a.d, a.sel.head);
        const vh = a.viewH();
        if (cb.y - a.scroll_target < a.u(20)) a.scroll_target = cb.y - a.u(20);
        if (cb.y + cb.h - a.scroll_target > vh - a.u(70)) a.scroll_target = cb.y + cb.h - vh + a.u(70);
        a.scroll_target = std.math.clamp(a.scroll_target, 0, a.maxScroll());
    }

    fn vertical(a: *App, dir: i32, extend: bool) void {
        const h = a.sel.head;
        const b = a.blk(h.block);
        const l = a.pg().lay(b);
        const cr = l.caretAt(h.off);
        const gx = a.goal_x orelse (l.text_x + cr.x);
        a.goal_x = gx;
        var bi = h.block;
        var li: i32 = @as(i32, @intCast(cr.line)) + dir;
        if (li < 0) {
            if (bi == 0) return a.moveTo(.{ .block = 0, .off = 0 }, extend);
            bi -= 1;
            li = @as(i32, @intCast(a.pg().lay(a.blk(bi)).lines.items.len)) - 1;
        } else if (li >= l.lines.items.len) {
            if (bi + 1 >= a.d.blocks.items.len) return a.moveTo(.{ .block = bi, .off = b.len() }, extend);
            bi += 1;
            li = 0;
        }
        const tl = a.pg().lay(a.blk(bi));
        const ln = tl.lines.items[@intCast(li)];
        const off = tl.hit(gx - tl.text_x, ln.y + 1);
        const saved = a.goal_x;
        a.moveTo(.{ .block = bi, .off = off }, extend);
        a.goal_x = saved;
    }

    fn lineEdge(a: *App, end: bool, extend: bool) void {
        const h = a.sel.head;
        const b = a.blk(h.block);
        const l = a.pg().lay(b);
        const ln = l.lines.items[l.caretAt(h.off).line];
        const last = l.caretAt(h.off).line + 1 == l.lines.items.len;
        var off = if (end) (if (last) b.len() else ln.byte1) else ln.byte0;
        // the end of a wrapped line sits before its trailing space
        if (end and !last and off > ln.byte0 and b.text.items[off - 1] == ' ') off -= 1;
        a.moveTo(.{ .block = h.block, .off = off }, extend);
        a.goal_x = null;
    }

    fn horizontal(a: *App, dir: i32, word: bool, extend: bool) void {
        a.goal_x = null;
        if (!extend and !a.sel.empty()) {
            return a.moveTo(if (dir < 0) a.sel.start() else a.sel.end(), false);
        }
        const h = a.sel.head;
        const b = a.blk(h.block);
        const l = a.pg().lay(b);
        if (dir < 0) {
            if (h.off == 0) {
                if (h.block > 0) a.moveTo(.{ .block = h.block - 1, .off = a.blk(h.block - 1).len() }, extend);
                return;
            }
            a.moveTo(.{ .block = h.block, .off = if (word) layout.wordLeft(a.gpa, b.text.items, h.off) else l.stepLeft(h.off) }, extend);
        } else {
            if (h.off >= b.len()) {
                if (h.block + 1 < a.d.blocks.items.len) a.moveTo(.{ .block = h.block + 1, .off = 0 }, extend);
                return;
            }
            a.moveTo(.{ .block = h.block, .off = if (word) layout.wordRight(a.gpa, b.text.items, h.off) else l.stepRight(h.off) }, extend);
        }
    }

    fn editKey(a: *App, sym: u32, utf8: []const u8, m: Mods) void {
        const ext = m.shift;
        if (m.ctrl) {
            switch (sym) {
                c.XKB_KEY_a => {
                    const last: u32 = @intCast(a.d.blocks.items.len - 1);
                    a.sel = .{ .anchor = .{ .block = 0, .off = 0 }, .head = .{ .block = last, .off = a.blk(last).len() } };
                    return;
                },
                c.XKB_KEY_b => return a.toggleStyle(font.Style.bits(.{ .bold = true })),
                c.XKB_KEY_i => return a.toggleStyle(font.Style.bits(.{ .italic = true })),
                c.XKB_KEY_u => return a.toggleStyle(font.Style.bits(.{ .underline = true })),
                c.XKB_KEY_e => return a.toggleStyle(font.Style.bits(.{ .code = true })),
                c.XKB_KEY_X => return a.toggleStyle(font.Style.bits(.{ .strike = true })),
                c.XKB_KEY_H => return a.toggleStyle(font.Style.bits(.{ .highlight = true })),
                c.XKB_KEY_x => if (!ext) return a.cut(),
                c.XKB_KEY_c, c.XKB_KEY_C => return a.copy(),
                c.XKB_KEY_1 => return a.setKind(.h1),
                c.XKB_KEY_2 => return a.setKind(.h2),
                c.XKB_KEY_3 => return a.setKind(.h3),
                c.XKB_KEY_0 => return a.setKind(.p),
                c.XKB_KEY_L => return a.setKind(.check),
                c.XKB_KEY_ampersand, c.XKB_KEY_7 => if (ext) return a.setKind(.number),
                c.XKB_KEY_asterisk, c.XKB_KEY_8 => if (ext) return a.setKind(.bullet),
                c.XKB_KEY_greater, c.XKB_KEY_period => if (ext) return a.setKind(.quote),
                c.XKB_KEY_Return => {
                    // Ctrl+Enter ticks a checklist item
                    const b = a.blk(a.sel.head.block);
                    if (b.attrs.kind == .check) {
                        a.d.begin(a.sel, .other);
                        var at = b.attrs;
                        at.checked = !at.checked;
                        a.d.setAttrs(a.sel.head.block, at);
                        a.d.commit(a.sel);
                        a.changed();
                    }
                    return;
                },
                c.XKB_KEY_Up => if (ext) return a.moveBlocks(-1),
                c.XKB_KEY_Down => if (ext) return a.moveBlocks(1),
                c.XKB_KEY_Left => return a.horizontal(-1, true, ext),
                c.XKB_KEY_Right => return a.horizontal(1, true, ext),
                c.XKB_KEY_Home => return a.moveTo(.{ .block = 0, .off = 0 }, ext),
                c.XKB_KEY_End => {
                    const last: u32 = @intCast(a.d.blocks.items.len - 1);
                    return a.moveTo(.{ .block = last, .off = a.blk(last).len() }, ext);
                },
                c.XKB_KEY_BackSpace => return a.backspace(true),
                c.XKB_KEY_Delete => return a.deleteFwd(true),
                else => return,
            }
            return;
        }
        switch (sym) {
            c.XKB_KEY_Left => return a.horizontal(-1, false, ext),
            c.XKB_KEY_Right => return a.horizontal(1, false, ext),
            c.XKB_KEY_Up => return a.vertical(-1, ext),
            c.XKB_KEY_Down => return a.vertical(1, ext),
            c.XKB_KEY_Home => return a.lineEdge(false, ext),
            c.XKB_KEY_End => return a.lineEdge(true, ext),
            c.XKB_KEY_Page_Up, c.XKB_KEY_Page_Down => {
                const dir: f32 = if (sym == c.XKB_KEY_Page_Up) -1 else 1;
                const cb = a.pg().caretBox(&a.d, a.sel.head);
                const p = a.pg().hit(&a.d, cb.x, cb.y + dir * a.viewH() * 0.85);
                a.scroll_target += dir * a.viewH() * 0.85;
                return a.moveTo(p, ext);
            },
            c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => return a.enter(ext),
            c.XKB_KEY_BackSpace => return a.backspace(false),
            c.XKB_KEY_Delete => return a.deleteFwd(false),
            c.XKB_KEY_Tab, c.XKB_KEY_ISO_Left_Tab => {
                const b = a.blk(a.sel.head.block);
                if (b.attrs.kind == .table) return a.tableTab(ext);
                if (b.attrs.kind.isList() or !a.sel.empty() and a.sel.start().block != a.sel.end().block) return a.indent(if (ext) -1 else 1);
                if (!ext) a.insertText("\t");
                return;
            },
            else => {},
        }
        if (utf8.len > 0 and utf8[0] >= 0x20 and utf8[0] != 0x7f and !m.alt) {
            a.insertText(utf8);
            a.revealCaret();
        }
    }

    // ------------------------------------------------------------ clipboard

    fn selectedText(a: *App) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            if (bi > s0.block) try out.append(a.gpa, '\n');
            try out.appendSlice(a.gpa, b.text.items[from..to]);
        }
        return out.toOwnedSlice(a.gpa);
    }

    /// Copies the selection; with nothing selected, the whole paragraph (pasted back as a
    /// paragraph of its own, above the caret's, like line copy in code editors).
    fn copy(a: *App) void {
        a.clip_whole = a.sel.empty();
        const saved = a.sel;
        if (a.clip_whole) {
            const bi = a.sel.head.block;
            a.sel = .{ .anchor = .{ .block = bi, .off = 0 }, .head = .{ .block = bi, .off = a.blk(bi).len() } };
        }
        defer a.sel = saved;
        var t = a.selectedText() catch return;
        if (a.clip_whole) {
            t = a.gpa.realloc(t, t.len + 1) catch return;
            t[t.len - 1] = '\n';
        }
        if (a.clipboard_out) |old| a.gpa.free(old);
        a.clipboard_out = t;
        // a rich copy for pasting back into lekha with block types and styles
        if (a.clip_text) |old| a.gpa.free(old);
        a.clip_text = a.gpa.dupe(u8, t) catch null;
        if (a.clip_doc) |*cd| cd.deinit();
        a.clip_doc = a.sliceDoc() catch null;
        if (a.clip_dir) |old| a.gpa.free(old);
        a.clip_dir = if (a.note) |i| a.gpa.dupe(u8, a.st.notes.items[i].dir) catch null else null;
    }

    /// Pictures in the rich copy follow it into this note.
    fn bringPictures(a: *App) void {
        const from = a.clip_dir orelse return;
        const cd = a.clip_doc orelse return;
        const i = a.note orelse return;
        const to = a.st.notes.items[i].dir;
        if (std.mem.eql(u8, from, to)) return;
        for (cd.blocks.items) |b| if (b.attrs.kind == .image) {
            var pa: [4096]u8 = undefined;
            var pb: [4096]u8 = undefined;
            const src = images_mod.fileName(&pa, from, b.attrs.media) catch continue;
            const dst = images_mod.fileName(&pb, to, b.attrs.media) catch continue;
            if (sys.exists(dst)) continue;
            const data = sys.readFile(a.gpa, src, 256 << 20) catch continue;
            defer a.gpa.free(data);
            sys.writeAtomic(dst, data) catch {};
        };
    }

    /// Pictures no block shows any more (deleted, or undone and then the note closed) go to
    /// the trash, unless a copy still holds them.
    fn sweepPictures(a: *App) void {
        const i = a.note orelse return;
        const dir = a.st.notes.items[i].dir;
        const entries = sys.listDir(a.gpa, dir) catch return;
        defer sys.freeEntries(a.gpa, entries);
        for (entries) |e| {
            if (e.dir or e.name.len != 20 or !std.mem.endsWith(u8, e.name, ".png")) continue;
            const id = std.fmt.parseInt(u64, e.name[0..16], 16) catch continue;
            var used = false;
            for (a.d.blocks.items) |b| if (b.attrs.kind == .image and b.attrs.media == id) {
                used = true;
            };
            if (a.clip_doc) |cd| for (cd.blocks.items) |b| if (b.attrs.kind == .image and b.attrs.media == id) {
                used = true;
            };
            if (used) continue;
            var pa: [4096]u8 = undefined;
            var pb: [4096]u8 = undefined;
            const src = std.fmt.bufPrint(&pa, "{s}/{s}", .{ dir, e.name }) catch continue;
            const tdir = std.fmt.bufPrint(&pb, "{s}/.trash", .{a.st.root}) catch continue;
            sys.makePath(tdir) catch continue;
            var pc: [4096]u8 = undefined;
            const stem = std.fs.path.basename(dir);
            const dst = std.fmt.bufPrint(&pc, "{s}/{s}-{s}", .{ tdir, stem[0 .. stem.len - ".lekha".len], e.name }) catch continue;
            sys.rename(src, dst) catch {};
        }
    }

    fn cut(a: *App) void {
        a.copy();
        if (!a.clip_whole) return a.backspace(false);
        // the whole paragraph goes; its ink moves to the paragraph that takes its place
        const bi = a.sel.head.block;
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        if (a.d.blocks.items.len == 1) {
            a.d.replace(0, 0, a.blk(0).len(), "", 0) catch return;
            a.d.setAttrs(0, .{});
            a.sel = .{};
        } else {
            const p = a.pg();
            const other: u32 = if (bi + 1 < a.d.blocks.items.len) bi + 1 else bi - 1;
            const dy = p.tops.items[bi] - p.tops.items[other];
            a.d.removeBlock(bi, a.blk(other).id, dy) catch return;
            const nb = @min(bi, @as(u32, @intCast(a.d.blocks.items.len - 1)));
            a.sel = doc.Sel.caret(.{ .block = nb, .off = 0 });
        }
        a.changed();
    }

    /// Moves the selected blocks (with the items nested under them) past the neighbouring
    /// item, as in outliners. Ink pinned to them moves along.
    fn moveBlocks(a: *App, dir: i32) void {
        const n: u32 = @intCast(a.d.blocks.items.len);
        const s0 = a.sel.start().block;
        var e = a.sel.end().block; // last block of the unit
        const ind = a.blk(s0).attrs.indent;
        while (e + 1 < n and a.blk(e + 1).attrs.indent > ind and a.blk(e + 1).attrs.kind.isList()) e += 1;
        const count = e - s0 + 1;
        var to: u32 = undefined;
        if (dir < 0) {
            if (s0 == 0) return;
            var j = s0 - 1;
            while (j > 0 and a.blk(j).attrs.indent > ind) j -= 1;
            to = j;
        } else {
            if (e + 1 >= n) return;
            const f = e + 1;
            var last = f;
            const find = a.blk(f).attrs.indent;
            while (last + 1 < n and a.blk(last + 1).attrs.indent > find and a.blk(last + 1).attrs.kind.isList()) last += 1;
            to = s0 + (last - f + 1);
        }
        a.d.begin(a.sel, .other);
        a.d.moveBlocks(s0, count, to) catch {};
        const delta: i64 = @as(i64, to) - @as(i64, s0);
        a.sel.anchor.block = @intCast(@as(i64, a.sel.anchor.block) + delta);
        a.sel.head.block = @intCast(@as(i64, a.sel.head.block) + delta);
        a.d.commit(a.sel);
        a.changed();
        a.revealCaret();
    }

    fn sliceDoc(a: *App) !doc.Doc {
        var d = doc.Doc.init(a.gpa);
        errdefer d.deinit();
        const s0 = a.sel.start();
        const s1 = a.sel.end();
        var bi = s0.block;
        while (bi <= s1.block) : (bi += 1) {
            const b = a.blk(bi);
            const from = if (bi == s0.block) s0.off else 0;
            const to = if (bi == s1.block) s1.off else b.len();
            var nb: doc.Block = .{ .id = sys.newId(), .attrs = b.attrs };
            try nb.text.appendSlice(a.gpa, b.text.items[from..to]);
            try nb.styles.appendSlice(a.gpa, b.styles.items[from..to]);
            try d.blocks.append(a.gpa, nb);
        }
        return d;
    }

    /// Pastes text. Text that lekha copied itself comes back with its block types and styles;
    /// anything else arrives as plain text, one block per line (no foreign fonts, ever).
    /// Mermaid text (bare, or in a ```mermaid fence): pasted, it becomes a diagram block.
    fn mermaidOf(t: []const u8) ?[]const u8 {
        var body = std.mem.trim(u8, t, " \t\r\n");
        if (std.mem.startsWith(u8, body, "```mermaid")) {
            body = body["```mermaid".len..];
            if (std.mem.endsWith(u8, body, "```")) body = body[0 .. body.len - 3];
            body = std.mem.trim(u8, body, " \t\r\n");
        } else if (std.mem.indexOfScalar(u8, body, '\n') == null) return null;
        const first = std.mem.trim(u8, body[0 .. std.mem.indexOfScalar(u8, body, '\n') orelse body.len], " \t\r");
        const words = [_][]const u8{ "graph ", "flowchart ", "flowchart", "sequenceDiagram", "mindmap", "gantt", "timeline", "sankey-beta", "classDiagram", "erDiagram", "stateDiagram" };
        for (words) |w| if (std.mem.startsWith(u8, first, w)) {
            if (std.mem.indexOfScalar(u8, body, '\r') != null) return null;
            return body;
        };
        return null;
    }

    fn mathPaste(t: []const u8) ?[]const u8 {
        const body = std.mem.trim(u8, t, " \t\r\n");
        if (body.len < 5) return null;
        if (std.mem.startsWith(u8, body, "$$") and std.mem.endsWith(u8, body, "$$")) return std.mem.trim(u8, body[2 .. body.len - 2], " \t\r\n");
        if (std.mem.startsWith(u8, body, "\\[") and std.mem.endsWith(u8, body, "\\]")) return std.mem.trim(u8, body[2 .. body.len - 2], " \t\r\n");
        return null;
    }

    pub fn paste(a: *App, t: []const u8, plain: bool) void {
        if (a.rewind != null) return;
        if (a.find) |*f| if (f.focus) {
            for (t) |ch| if (ch == '\n') return;
            (if (f.in_repl) &f.repl else &f.query).insert(a.gpa, t);
            a.findRefresh(true);
            a.needs_frame = true;
            return;
        };
        if (a.quick) |*q| {
            for (t) |ch| if (ch == '\n') return;
            q.query.insert(a.gpa, t);
            a.refreshQuick();
            a.needs_frame = true;
            return;
        }
        if (a.search_focus) {
            for (t) |ch| if (ch == '\n') return;
            a.search.insert(a.gpa, t);
            a.refilter();
            a.needs_frame = true;
            return;
        }
        if (!std.unicode.utf8ValidateSlice(t)) return;
        if (a.tool != .text) a.setTool(.text);
        if (a.blk(a.sel.head.block).attrs.kind == .table or a.blk(a.sel.head.block).attrs.kind == .chart) {
            // into a table the text goes as it is: its tabs and lines become cells and rows;
            // into a chart or diagram it stays one block of data
            var clean: std.ArrayList(u8) = .empty;
            defer clean.deinit(a.gpa);
            for (std.mem.trimEnd(u8, t, "\r\n")) |ch| if (ch != '\r') clean.append(a.gpa, ch) catch return;
            a.insertText(clean.items);
            return;
        }
        if (mermaidOf(t)) |src| {
            const b = a.blk(a.sel.head.block);
            if (a.sel.empty() and b.attrs.kind != .code and b.attrs.kind != .chart) {
                a.makeChart(src);
                return;
            }
        }
        if (mathPaste(t)) |body| {
            const b = a.blk(a.sel.head.block);
            if (a.sel.empty() and b.attrs.kind != .code and b.attrs.kind != .chart) {
                var mb: std.ArrayList(u8) = .empty;
                defer mb.deinit(a.gpa);
                mb.appendSlice(a.gpa, "math ") catch return;
                mb.appendSlice(a.gpa, body) catch return;
                a.makeChart(mb.items);
                return;
            }
        }
        if (a.asTable(t)) |tt| {
            defer a.gpa.free(tt);
            const b = a.blk(a.sel.head.block);
            if (a.sel.empty() and b.len() == 0 and b.attrs.kind == .p) {
                a.makeTable(tt);
                // writing goes on below the pasted table
                const bi = a.sel.head.block;
                if (bi + 1 < a.d.blocks.items.len) a.sel = doc.Sel.caret(.{ .block = bi + 1, .off = 0 });
                return;
            }
        }
        const rich = !plain and if (a.clip_text) |ct| std.mem.eql(u8, ct, t) and a.clip_doc != null else false;
        a.d.begin(a.sel, .other);
        defer a.d.commit(a.sel);
        if (rich) a.bringPictures();
        if (rich and a.clip_whole and a.sel.empty()) {
            // whole paragraphs go in above the caret's paragraph; the caret stays with its text
            const at = a.sel.head.block;
            for (a.clip_doc.?.blocks.items, 0..) |*src, k| {
                const idx = at + @as(u32, @intCast(k));
                _ = a.d.insertBlock(idx, src.attrs, "") catch return;
                a.d.replaceStyled(idx, 0, 0, src.text.items, src.styles.items) catch return;
            }
            a.sel.head.block += @intCast(a.clip_doc.?.blocks.items.len);
            a.sel.anchor = a.sel.head;
            a.changed();
            return;
        }
        var pos = a.sel.head;
        if (!a.sel.empty()) pos = a.deleteSel() catch return;
        var lines: std.ArrayList([]const u8) = .empty;
        defer lines.deinit(a.gpa);
        var it = std.mem.splitScalar(u8, t, '\n');
        while (it.next()) |ln| lines.append(a.gpa, std.mem.trimEnd(u8, ln, "\r")) catch return;
        const base_style = a.styleAt(pos);
        for (lines.items, 0..) |ln, i| {
            if (i > 0) {
                a.d.split(pos.block, pos.off, if (rich) a.clip_doc.?.blocks.items[i].attrs else a.blk(pos.block).attrs) catch return;
                pos = .{ .block = pos.block + 1, .off = 0 };
            }
            if (rich and i < a.clip_doc.?.blocks.items.len) {
                const src = &a.clip_doc.?.blocks.items[i];
                a.d.replaceStyled(pos.block, pos.off, 0, src.text.items, src.styles.items) catch return;
                if (i == 0 and pos.off == 0 and a.blk(pos.block).len() == src.len()) a.d.setAttrs(pos.block, src.attrs);
            } else a.d.replace(pos.block, pos.off, 0, ln, base_style & ~@as(doc.St, 0b0100_0000)) catch return;
            pos.off += @intCast(ln.len);
        }
        a.sel = doc.Sel.caret(pos);
        a.changed();
        a.revealCaret();
    }

    pub fn takeClipboard(a: *App) ?[]u8 {
        const t = a.clipboard_out orelse return null;
        a.clipboard_out = null;
        return t;
    }

    pub fn reloadTheme(a: *App) void {
        if (a.cfg.theme != .desktop) return;
        a.th = theme.load(a.gpa);
        a.needs_frame = true;
    }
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
