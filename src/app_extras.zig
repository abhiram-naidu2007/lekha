const std = @import("std");
const app = @import("app.zig");
const App = app.App;
const c = app.c;
const sys = app.sys;
const doc = app.doc;
const theme = app.theme;
const pdf_mod = app.pdf_mod;
const stickers_mod = app.stickers_mod;
const Rect = app.Rect;

pub fn refreshBookmarks(a: *App) void {
    for (a.pdf_bms.items) |bm| a.gpa.free(bm.title);
    a.pdf_bms.clearRetainingCapacity();
    var seen_media: u64 = 0;
    const dir = if (a.note) |ni| a.st.notes.items[ni].dir else return;
    for (a.d.blocks.items) |b| {
        if (b.attrs.kind == .image and b.attrs.page > 0 and b.attrs.media != 0 and b.attrs.media != seen_media) {
            seen_media = b.attrs.media;
            var pb: [4096]u8 = undefined;
            const path = app.images_mod.pdfName(&pb, dir, b.attrs.media) catch continue;
            var tmp: std.ArrayList(pdf_mod.Bookmark) = .empty;
            defer tmp.deinit(a.gpa);
            pdf_mod.bookmarks(a.gpa, path, &tmp);
            for (tmp.items) |bm| {
                a.pdf_bms.append(a.gpa, .{ .media = b.attrs.media, .title = bm.title, .page = bm.page, .depth = bm.depth }) catch a.gpa.free(bm.title);
            }
            break;
        }
    }
}

pub fn jumpToPdfPage(a: *App, media: u64, page0: u32) void {
    for (a.d.blocks.items, 0..) |b, bi| {
        if (b.attrs.kind == .image and b.attrs.page == page0 + 1 and (media == 0 or b.attrs.media == media)) {
            a.sel = doc.Sel.caret(.{ .block = @intCast(bi), .off = 0 });
            a.scroll_target = std.math.clamp(a.viewY(a.pg().tops.items[bi]) - a.u(16), a.minScroll(), a.maxScroll());
            a.needs_frame = true;
            return;
        }
    }
}

pub fn jumpToSheet(a: *App, si: usize) void {
    if (si >= a.page.sheets.items.len) return;
    const sh = a.page.sheets.items[si];
    a.scroll_target = std.math.clamp(a.viewY(sh.y) - a.u(12), a.minScroll(), a.maxScroll());
    a.needs_frame = true;
}

pub fn sheetRange(a: *App, si: usize) ?[2]u32 {
    if (si >= a.page.sheets.items.len or a.d.blocks.items.len == 0) return null;
    const y0 = a.page.sheets.items[si].y - 1;
    const y1 = if (si + 1 < a.page.sheets.items.len) a.page.sheets.items[si + 1].y - 1 else std.math.inf(f32);
    var first: ?u32 = null;
    var last: u32 = 0;
    for (a.d.blocks.items, 0..) |_, bi| {
        const ty = a.pg().tops.items[bi];
        if (ty >= y0 and ty < y1) {
            if (first == null) first = @intCast(bi);
            last = @intCast(bi + 1);
        }
    }
    const f = first orelse return null;
    return .{ f, last };
}

pub fn duplicateSheet(a: *App, si: usize) void {
    const rng = a.sheetRange(si) orelse return;
    a.d.begin(a.sel, .other);
    var at = rng[1];
    _ = a.d.insertBlock(at, .{ .kind = .page_break }, "") catch {};
    at += 1;
    var bi = rng[0];
    while (bi < rng[1]) : (bi += 1) {
        const src = a.d.blocks.items[bi];
        if (src.attrs.kind == .page_break) continue;
        const nid = a.d.insertBlock(at, src.attrs, src.text.items) catch break;
        if (src.styles.items.len == src.text.items.len) {
            const ni = a.d.indexOf(nid) orelse continue;
            a.d.replaceStyled(ni, 0, a.d.blocks.items[ni].len(), src.text.items, src.styles.items) catch {};
        }
        at += 1;
    }
    a.d.commit(a.sel);
    a.changed();
    a.jumpToSheet(si + 1);
}

pub fn deleteSheet(a: *App, si: usize) void {
    const rng = a.sheetRange(si) orelse return;
    if (rng[0] == 0 and rng[1] >= a.d.blocks.items.len) return a.say("Cannot delete the only page");
    a.d.begin(a.sel, .other);
    const keep_bi: u32 = if (rng[1] < a.d.blocks.items.len) rng[1] else rng[0] - 1;
    const keep_id = a.d.blocks.items[keep_bi].id;
    var bi = rng[1];
    while (bi > rng[0]) {
        bi -= 1;
        a.d.removeBlock(bi, keep_id, 0) catch {};
    }
    if (rng[0] > 0 and rng[0] - 1 < a.d.blocks.items.len and a.d.blocks.items[rng[0] - 1].attrs.kind == .page_break) {
        const k2 = a.d.blocks.items[0].id;
        a.d.removeBlock(rng[0] - 1, k2, 0) catch {};
    }
    if (a.d.blocks.items.len == 0) _ = a.d.insertBlock(0, .{}, "") catch {};
    a.sel = doc.Sel.caret(.{ .block = @min(a.sel.head.block, @as(u32, @intCast(a.d.blocks.items.len - 1))), .off = 0 });
    a.d.commit(a.sel);
    a.changed();
}

pub fn moveSheet(a: *App, si: usize, dir: i32) void {
    if (dir < 0 and si == 0) return;
    if (dir > 0 and si + 1 >= a.page.sheets.items.len) return;
    const target: usize = if (dir < 0) si - 1 else si + 1;
    const r_src = a.sheetRange(si) orelse return;
    const r_dst = a.sheetRange(target) orelse return;
    if (r_src[0] == r_dst[0]) return;
    a.d.begin(a.sel, .other);
    if (dir < 0) {
        a.d.moveBlocks(r_src[0], r_src[1] - r_src[0], r_dst[0]) catch {};
    } else {
        a.d.moveBlocks(r_dst[0], r_dst[1] - r_dst[0], r_src[0]) catch {};
    }
    a.d.commit(a.sel);
    a.changed();
    a.jumpToSheet(target);
}

pub fn layerAdd(a: *App) void {
    if (a.isLocked()) return;
    _ = a.d.addLayer("") catch return;
    a.changed();
    var mb: [48]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Active: {s}", .{a.d.layerName(a.d.active_layer)}) catch "Layer added");
}

pub fn layerSelect(a: *App, idx: u8) void {
    a.d.ensureLayers() catch return;
    if (idx >= a.d.layers.items.len) return;
    a.d.active_layer = idx;
    a.d.layers.items[idx].visible = true;
    a.d.version += 1;
    a.changed();
}

pub fn layerToggleVisible(a: *App, idx: u8) void {
    a.d.ensureLayers() catch return;
    if (idx >= a.d.layers.items.len) return;
    a.d.layers.items[idx].visible = !a.d.layers.items[idx].visible;
    a.d.ink_version += 1;
    a.d.version += 1;
    a.changed();
}

pub fn layerMergeDown(a: *App) void {
    if (a.d.active_layer == 0 or a.d.layers.items.len <= 1) return a.say("Already on the bottom layer");
    a.d.begin(a.sel, .other);
    if (a.isLocked()) return;
    a.d.mergeLayerDown(a.d.active_layer) catch {};
    a.d.commit(a.sel);
    a.changed();
    a.say("Merged layer down");
}

pub fn layerDelete(a: *App, idx: u8) void {
    if (a.d.layers.items.len <= 1) return a.say("Cannot delete the only layer");
    a.d.begin(a.sel, .other);
    if (a.isLocked()) return;
    a.d.deleteLayer(idx) catch {};
    a.d.commit(a.sel);
    a.changed();
}

pub fn layerNext(a: *App) void {
    a.d.ensureLayers() catch return;
    a.d.active_layer = @intCast((@as(usize, a.d.active_layer) + 1) % a.d.layers.items.len);
    a.d.layers.items[a.d.active_layer].visible = true;
    a.changed();
    var mb: [48]u8 = undefined;
    a.say(std.fmt.bufPrint(&mb, "Layer: {s}", .{a.d.layerName(a.d.active_layer)}) catch "Layer switched");
}

pub fn addFloatBox(a: *App, px_in: ?f32, py_in: ?f32) void {
    const cv = a.canvasRect();
    const p_def = a.toPage(cv.x + cv.w * 0.5, cv.y + a.headerH() + cv.h * 0.35);
    const px = px_in orelse (p_def[0] - a.u(100));
    const py = py_in orelse p_def[1];
    const bi = a.pg().blockAt(@max(0, py));
    const top = a.pg().tops.items[bi];
    const id = sys.newId();
    a.d.begin(a.sel, .other);
    a.d.addBox(.{ .id = id, .block = a.d.blocks.items[bi].id, .x = px, .y = py - top, .w = a.u(210), .text = "" }) catch {};
    a.d.commit(a.sel);
    a.active_box = id;
    a.box_caret = 0;
    a.page.active_box = id;
    a.page.box_caret = 0;
    a.setTool(.text);
    a.changed();
}

pub fn boxAt(a: *App, px: f32, py: f32) ?struct { index: usize, rc: Rect } {
    const fonts = a.fonts;
    var i: usize = a.d.boxes.items.len;
    while (i > 0) {
        i -= 1;
        const rc = a.pg().boxRect(&a.d, fonts, &a.d.boxes.items[i]);
        if (rc.contains(px, py)) return .{ .index = i, .rc = rc };
    }
    return null;
}

fn replaceBoxData(a: *App, id: u64, next: doc.NoteBox) void {
    const idx = a.d.boxIndex(id) orelse return;
    a.d.begin(a.sel, .other);
    a.d.deleteBox(idx) catch {
        a.d.commit(a.sel);
        return;
    };
    a.d.addBox(next) catch {};
    a.d.commit(a.sel);
    a.changed();
}

pub fn boxPress(a: *App, px: f32, py: f32, mods: app.Mods) bool {
    const hit = a.boxAt(px, py) orelse {
        if (a.active_box != 0) {
            a.active_box = 0;
            a.page.active_box = 0;
            a.needs_frame = true;
        }
        return false;
    };
    const bx = a.d.boxes.items[hit.index];
    a.active_box = bx.id;
    a.box_caret = @intCast(bx.text.len);
    a.page.active_box = bx.id;
    a.page.box_caret = a.box_caret;
    const edge_r = @abs(px - (hit.rc.x + hit.rc.w)) <= a.u(9);
    const grab_top = (py - hit.rc.y) <= a.u(10) or mods.alt;
    if (edge_r or grab_top) {
        a.box_drag_id = bx.id;
        a.box_drag_off = .{ px - bx.x, py - hit.rc.y };
        a.box_drag_orig = .{
            .id = bx.id,
            .block = bx.block,
            .x = bx.x,
            .y = bx.y,
            .w = bx.w,
            .text = a.gpa.dupe(u8, bx.text) catch return true,
            .color = bx.color,
            .bg = bx.bg,
        };
        a.drag = if (edge_r) .resize_box else .move_box;
    }
    a.needs_frame = true;
    return true;
}

pub fn boxMove(a: *App, px: f32, py: f32) void {
    const idx = a.d.boxIndex(a.box_drag_id) orelse return;
    const bx = &a.d.boxes.items[idx];
    if (a.drag == .resize_box) {
        bx.w = std.math.clamp(px - bx.x, a.u(80), a.u(760));
    } else if (a.drag == .move_box) {
        const top = a.pg().blockTop(&a.d, bx.block);
        bx.x = px - a.box_drag_off[0];
        bx.y = (py - a.box_drag_off[1]) - top;
    }
    a.d.ink_version += 1;
    a.needs_frame = true;
}

pub fn boxEndDrag(a: *App) void {
    const orig = a.box_drag_orig orelse return;
    a.box_drag_orig = null;
    defer a.gpa.free(orig.text);
    const idx = a.d.boxIndex(orig.id) orelse return;
    var cur = a.d.boxes.items[idx];
    const top = a.pg().blockTop(&a.d, cur.block);
    const bi = a.pg().blockAt(@max(0, top + cur.y));
    const new_block = a.d.blocks.items[bi].id;
    const new_y = top + cur.y - a.pg().tops.items[bi];
    cur.block = new_block;
    cur.y = new_y;
    if (orig.x == cur.x and orig.y == cur.y and orig.w == cur.w and orig.block == cur.block) return;
    const txt = a.gpa.dupe(u8, cur.text) catch return;
    defer a.gpa.free(txt);
    cur.text = txt;
    a.d.boxes.items[idx].x = orig.x;
    a.d.boxes.items[idx].y = orig.y;
    a.d.boxes.items[idx].w = orig.w;
    a.d.boxes.items[idx].block = orig.block;
    replaceBoxData(a, orig.id, cur);
}

pub fn boxKey(a: *App, sym: u32, utf8: []const u8, m: app.Mods) bool {
    if (a.active_box == 0) return false;
    const idx = a.d.boxIndex(a.active_box) orelse {
        a.active_box = 0;
        a.page.active_box = 0;
        return false;
    };
    const bx = a.d.boxes.items[idx];
    if (sym == c.XKB_KEY_Escape) {
        a.active_box = 0;
        a.page.active_box = 0;
        a.needs_frame = true;
        return true;
    }
    if (m.ctrl or m.alt) return false;
    a.box_caret = @min(a.box_caret, @as(u32, @intCast(bx.text.len)));
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(a.gpa);
    buf.appendSlice(a.gpa, bx.text) catch return true;
    switch (sym) {
        c.XKB_KEY_Left => {
            if (a.box_caret > 0) {
                var k = a.box_caret - 1;
                while (k > 0 and (buf.items[k] & 0xC0) == 0x80) k -= 1;
                a.box_caret = k;
            }
            a.page.box_caret = a.box_caret;
            return true;
        },
        c.XKB_KEY_Right => {
            if (a.box_caret < buf.items.len) {
                const cl = std.unicode.utf8ByteSequenceLength(buf.items[a.box_caret]) catch 1;
                a.box_caret = @min(@as(u32, @intCast(buf.items.len)), a.box_caret + cl);
            }
            a.page.box_caret = a.box_caret;
            return true;
        },
        c.XKB_KEY_Home => {
            a.box_caret = 0;
            a.page.box_caret = 0;
            return true;
        },
        c.XKB_KEY_End => {
            a.box_caret = @intCast(buf.items.len);
            a.page.box_caret = a.box_caret;
            return true;
        },
        c.XKB_KEY_BackSpace => {
            if (a.box_caret == 0) return true;
            var k = a.box_caret - 1;
            while (k > 0 and (buf.items[k] & 0xC0) == 0x80) k -= 1;
            buf.replaceRange(a.gpa, k, a.box_caret - k, "") catch return true;
            a.box_caret = k;
        },
        c.XKB_KEY_Delete => {
            if (sym == c.XKB_KEY_Delete and m.shift) {
                deleteActiveBox(a);
                return true;
            }
            if (a.box_caret >= buf.items.len) return true;
            const cl = std.unicode.utf8ByteSequenceLength(buf.items[a.box_caret]) catch 1;
            const del_n = @min(cl, buf.items.len - a.box_caret);
            buf.replaceRange(a.gpa, a.box_caret, del_n, "") catch return true;
        },
        c.XKB_KEY_Return, c.XKB_KEY_KP_Enter => {
            buf.insert(a.gpa, a.box_caret, '\n') catch return true;
            a.box_caret += 1;
        },
        else => {
            if (utf8.len == 0 or utf8[0] < 0x20 or utf8[0] == 0x7f) return false;
            buf.insertSlice(a.gpa, a.box_caret, utf8) catch return true;
            a.box_caret += @intCast(utf8.len);
        },
    }
    var next = bx;
    next.text = buf.items;
    a.page.box_caret = a.box_caret;
    replaceBoxData(a, bx.id, next);
    return true;
}

pub fn cycleBoxBg(a: *App) void {
    const idx = a.d.boxIndex(a.active_box) orelse return;
    var next = a.d.boxes.items[idx];
    const txt = a.gpa.dupe(u8, next.text) catch return;
    defer a.gpa.free(txt);
    next.text = txt;
    next.bg = (next.bg + 1) % 6;
    replaceBoxData(a, next.id, next);
}

pub fn deleteActiveBox(a: *App) void {
    const idx = a.d.boxIndex(a.active_box) orelse return;
    a.d.begin(a.sel, .other);
    a.d.deleteBox(idx) catch {};
    a.d.commit(a.sel);
    a.active_box = 0;
    a.page.active_box = 0;
    a.changed();
}

pub fn reloadStickers(a: *App) void {
    stickers_mod.loadAll(a.gpa, &a.stickers);
}

pub fn saveSelectionSticker(a: *App) void {
    if (a.ink_sel.items.len == 0) return a.say("Choose ink with the lasso first");
    const box = a.inkSelBox() orelse return;
    a.reloadStickers();
    var sts: std.ArrayList(stickers_mod.StickerStroke) = .empty;
    for (a.ink_sel.items) |id| {
        const i = a.d.strokeIndex(id) orelse continue;
        const s = &a.d.strokes.items[i];
        const o = a.pg().strokeOrigin(&a.d, s);
        const pts = a.gpa.alloc([2]f32, s.points.len) catch continue;
        for (s.points, 0..) |q, qi| pts[qi] = .{ o[0] + q.x - box.x, o[1] + q.y - box.y };
        sts.append(a.gpa, .{ .tool = s.tool, .color = s.color, .width = s.width, .fill = s.fill, .pts = pts }) catch a.gpa.free(pts);
    }
    if (sts.items.len == 0) {
        sts.deinit(a.gpa);
        return;
    }
    var nbuf: [48]u8 = undefined;
    const label = std.fmt.bufPrint(&nbuf, "Sticker {d}", .{a.stickers.items.len + 1}) catch "Sticker";
    const nm = a.gpa.dupe(u8, label) catch {
        for (sts.items) |st| a.gpa.free(st.pts);
        sts.deinit(a.gpa);
        return;
    };
    const st_slice = sts.toOwnedSlice(a.gpa) catch {
        a.gpa.free(nm);
        for (sts.items) |st| a.gpa.free(st.pts);
        sts.deinit(a.gpa);
        return;
    };
    a.stickers.append(a.gpa, .{ .name = nm, .w = @max(24, box.w), .h = @max(24, box.h), .builtin = false, .strokes = st_slice }) catch {};
    stickers_mod.saveCustom(a.gpa, a.stickers.items);
    a.say("Saved sticker");
}

pub fn insertSticker(a: *App, si: usize) void {
    if (si >= a.stickers.items.len) return;
    const st = a.stickers.items[si];
    const cv = a.canvasRect();
    const center = a.toPage(cv.x + cv.w * 0.5, cv.y + a.headerH() + cv.h * 0.45);
    const ox = center[0] - st.w * 0.5;
    const oy = center[1] - st.h * 0.5;
    const bi = a.pg().blockAt(@max(0, oy));
    const top = a.pg().tops.items[bi];
    const bid = a.d.blocks.items[bi].id;
    a.d.begin(a.sel, .other);
    a.ink_sel.clearRetainingCapacity();
    var pts: std.ArrayList(doc.Point) = .empty;
    defer pts.deinit(a.gpa);
    for (st.strokes) |ss| {
        if (ss.pts.len == 0) continue;
        pts.clearRetainingCapacity();
        const x0 = ox + ss.pts[0][0];
        const y0 = oy + ss.pts[0][1];
        for (ss.pts) |q| pts.append(a.gpa, .{ .x = q[0] - ss.pts[0][0], .y = q[1] - ss.pts[0][1], .p = 0.6 }) catch break;
        const sid = sys.newId();
        a.d.addStroke(.{
            .id = sid,
            .block = bid,
            .x = x0,
            .y = y0 - top,
            .tool = ss.tool,
            .color = ss.color,
            .width = ss.width,
            .fill = ss.fill,
            .points = pts.items,
            .layer = a.d.active_layer,
        }) catch {};
        a.ink_sel.append(a.gpa, sid) catch {};
    }
    a.d.commit(a.sel);
    a.setTool(.lasso);
    a.changed();
}

pub fn deleteSticker(a: *App, si: usize) void {
    if (si >= a.stickers.items.len or a.stickers.items[si].builtin) return;
    const rem = a.stickers.orderedRemove(si);
    a.gpa.free(rem.name);
    for (rem.strokes) |ss| a.gpa.free(ss.pts);
    a.gpa.free(rem.strokes);
    stickers_mod.saveCustom(a.gpa, a.stickers.items);
    a.needs_frame = true;
}

pub fn tryPdfClick(a: *App, px: f32, py: f32) bool {
    const bi = a.pg().blockAt(py);
    if (bi >= a.d.blocks.items.len) return false;
    const b = a.blk(bi);
    if (b.attrs.kind != .image or b.attrs.page == 0) {
        if (pdf_mod.commitForm()) {
            a.pdf_form_focus = false;
            a.imgs.invalidatePdf();
        }
        return false;
    }
    const rc = a.pg().imageRect(&a.d, bi);
    if (!rc.contains(px, py)) {
        if (pdf_mod.commitForm()) {
            a.pdf_form_focus = false;
            a.imgs.invalidatePdf();
        }
        return false;
    }
    var pb: [4096]u8 = undefined;
    const path = a.pdfPathForBlock(&pb, bi) orelse return false;
    const nx = std.math.clamp((px - rc.x) / @max(rc.w, 1), 0, 1);
    const ny = std.math.clamp((py - rc.y) / @max(rc.h, 1), 0, 1);
    const fr = pdf_mod.formClick(path, b.attrs.page - 1, nx, ny);
    if (fr != .none) {
        a.pdf_form_focus = fr == .focused;
        a.imgs.invalidatePdf();
        a.needs_frame = true;
        return true;
    }
    a.pdf_form_focus = false;
    const lnk = pdf_mod.linkAt(path, b.attrs.page - 1, nx, ny);
    switch (lnk.kind) {
        .goto => {
            a.jumpToPdfPage(b.attrs.media, lnk.page);
            return true;
        },
        .uri => {
            openUrl(lnk.slice());
            return true;
        },
        .none => return false,
    }
}

pub fn pdfFormKey(a: *App, sym: u32, utf8: []const u8) bool {
    if (!a.pdf_form_focus) return false;
    if (sym == c.XKB_KEY_Escape or sym == c.XKB_KEY_Return or sym == c.XKB_KEY_KP_Enter) {
        _ = pdf_mod.commitForm();
        a.pdf_form_focus = false;
        a.imgs.invalidatePdf();
        a.needs_frame = true;
        return true;
    }
    const vk: c_int = switch (sym) {
        c.XKB_KEY_BackSpace => 0x08,
        c.XKB_KEY_Tab => 0x09,
        c.XKB_KEY_Left => 0x25,
        c.XKB_KEY_Right => 0x27,
        c.XKB_KEY_Delete => 0x2E,
        else => 0,
    };
    if (vk != 0) {
        _ = pdf_mod.formKey(vk);
        if (vk == 0x08 or vk == 0x2E) _ = pdf_mod.formChar(@intCast(vk));
        a.imgs.invalidatePdf();
        a.needs_frame = true;
        return true;
    }
    if (utf8.len > 0 and utf8[0] >= 0x20 and utf8[0] != 0x7f) {
        const cp = std.unicode.utf8Decode(utf8) catch return true;
        _ = pdf_mod.formChar(cp);
        a.imgs.invalidatePdf();
        a.needs_frame = true;
        return true;
    }
    return false;
}

pub fn renderTexBlock(a: *App, use_typst: bool) void {
    const bi = a.sel.head.block;
    if (bi >= a.d.blocks.items.len) return;
    const raw = std.mem.trim(u8, a.blk(bi).text.items, " \t\n\r");
    if (raw.len == 0) return a.say("Put some LaTeX or Typst in the current block first");
    const tmp_dir = "/tmp/lekha-tex";
    sys.makePath(tmp_dir) catch return;
    var ok = false;
    const out_pdf = if (use_typst) blk: {
        const src = "/tmp/lekha-tex/doc.typ";
        const dst = "/tmp/lekha-tex/doc.pdf";
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(a.gpa);
        buf.appendSlice(a.gpa, "#set page(width: auto, height: auto, margin: 12pt)\n") catch return;
        buf.appendSlice(a.gpa, raw) catch return;
        buf.append(a.gpa, '\n') catch return;
        sys.writeAtomic(src, buf.items) catch return;
        const rc = c.system("typst compile /tmp/lekha-tex/doc.typ /tmp/lekha-tex/doc.pdf >/dev/null 2>&1");
        if (rc != 0) return a.say("Typst failed or is not installed");
        ok = true;
        break :blk dst;
    } else blk: {
        const src = "/tmp/lekha-tex/doc.tex";
        const dst = "/tmp/lekha-tex/doc.pdf";
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(a.gpa);
        if (std.mem.indexOf(u8, raw, "\\documentclass") == null) {
            buf.appendSlice(a.gpa, "\\documentclass[border=8pt]{standalone}\n\\usepackage{amsmath,amssymb,tikz}\n\\begin{document}\n") catch return;
            if (std.mem.indexOfScalar(u8, raw, '$') == null and std.mem.indexOf(u8, raw, "\\begin{") == null) {
                buf.appendSlice(a.gpa, "$") catch return;
                buf.appendSlice(a.gpa, raw) catch return;
                buf.appendSlice(a.gpa, "$\n") catch return;
            } else {
                buf.appendSlice(a.gpa, raw) catch return;
                buf.append(a.gpa, '\n') catch return;
            }
            buf.appendSlice(a.gpa, "\\end{document}\n") catch return;
        } else {
            buf.appendSlice(a.gpa, raw) catch return;
        }
        sys.writeAtomic(src, buf.items) catch return;
        const rc = c.system("pdflatex -interaction=nonstopmode -halt-on-error -output-directory /tmp/lekha-tex /tmp/lekha-tex/doc.tex >/dev/null 2>&1");
        if (rc != 0) return a.say("pdflatex failed or is not installed (you can use Render via Typst or native $$ math)");
        ok = true;
        break :blk dst;
    };
    if (!ok) return;
    a.appendPdfInline(out_pdf, bi + 1);
}

pub fn appendPdfInline(a: *App, path: []const u8, at_in: u32) void {
    const inf = pdf_mod.info(path) catch return a.say("Cannot read the rendered PDF (PDFium needed)");
    defer std.heap.c_allocator.free(inf.aspects);
    const data = sys.readFile(a.gpa, path, 128 << 20) catch return;
    defer a.gpa.free(data);
    const ni = a.note orelse return;
    const id = sys.newId();
    var pb: [4096]u8 = undefined;
    const dst = app.images_mod.pdfName(&pb, a.st.notes.items[ni].dir, id) catch return;
    sys.writeAtomic(dst, data) catch return;
    var at = @min(at_in, @as(u32, @intCast(a.d.blocks.items.len)));
    a.d.begin(a.sel, .other);
    for (inf.aspects, 0..) |asp, k| {
        _ = a.d.insertBlock(at, .{ .kind = .image, .media = id, .page = @intCast(k + 1), .aspect = asp }, "") catch break;
        at += 1;
    }
    a.d.commit(a.sel);
    a.changed();
    a.say("Rendered into the note");
}

fn openUrl(url: []const u8) void {
    if (!std.mem.startsWith(u8, url, "http://") and !std.mem.startsWith(u8, url, "https://") and !std.mem.startsWith(u8, url, "mailto:")) return;
    if (sys.getenv("LEKHA_DIR") != null) return;
    var qb: [1200]u8 = undefined;
    var cb: [1300]u8 = undefined;
    const cmdline = std.fmt.bufPrintSentinel(&cb, "xdg-open {s} >/dev/null 2>&1 &", .{App.shellQuote(url, &qb)}, 0) catch return;
    _ = c.system(cmdline.ptr);
}
