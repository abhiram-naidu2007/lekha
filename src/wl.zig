//! The window: a native Wayland client (xdg-shell, no client decorations), EGL on top.
//! Input: pointer, keyboard (xkbcommon with compose and key repeat), tablet pens (tablet-v2,
//! with pressure and the eraser end), clipboard. Frames are paced by wl_surface.frame and
//! drawn only when something changed.
const std = @import("std");
const c = @import("c");
const sys = @import("sys.zig");
const gl = @import("gl.zig");
const font = @import("font.zig");
const theme = @import("theme.zig");
const app_mod = @import("app.zig");

const App = app_mod.App;
const log = std.log.scoped(.wl);

const BTN_LEFT = 0x110;
const BTN_RIGHT = 0x111;
const BTN_MIDDLE = 0x112;
const BTN_SIDE = 0x113;
const BTN_EXTRA = 0x114;

/// Fills every slot of a Wayland listener: the handler from `Impl` with the slot's name, or a
/// no-op. (libwayland calls every slot without checking, so none may stay null.)
fn listener(comptime L: type, comptime Impl: type) L {
    var l: L = undefined;
    const info = @typeInfo(L).@"struct";
    inline for (info.field_names) |name| {
        if (@hasDecl(Impl, name)) {
            @field(l, name) = &@field(Impl, name);
        } else {
            // the C ABI lets a callee ignore its arguments
            @field(l, name) = @ptrCast(&noop);
        }
    }
    return l;
}
fn noop() callconv(.c) void {}

fn win(data: ?*anyopaque) *Win {
    return @ptrCast(@alignCast(data.?));
}

const Tool = struct {
    w: *Win,
    proxy: *c.struct_zwp_tablet_tool_v2,
    eraser: bool = false,
    on_surface: bool = false,
    x: f32 = 0,
    y: f32 = 0,
    pressure: f32 = 0,
    tip: bool = false,
    was_tip: bool = false,
    moved: bool = false,
    serial: u32 = 0,
};

const Offer = struct {
    proxy: *c.struct_wl_data_offer,
    utf8: bool = false,
    plain: bool = false,
    png: bool = false,
    uris: bool = false,
};

pub const Win = struct {
    gpa: std.mem.Allocator,
    display: *c.struct_wl_display,
    registry: ?*c.struct_wl_registry = null,
    compositor: ?*c.struct_wl_compositor = null,
    wm_base: ?*c.struct_xdg_wm_base = null,
    seat: ?*c.struct_wl_seat = null,
    tablet_mgr: ?*c.struct_zwp_tablet_manager_v2 = null,
    cursor_mgr: ?*c.struct_wp_cursor_shape_manager_v1 = null,
    frac_mgr: ?*c.struct_wp_fractional_scale_manager_v1 = null,
    viewporter: ?*c.struct_wp_viewporter = null,
    deco_mgr: ?*c.struct_zxdg_decoration_manager_v1 = null,
    ddm: ?*c.struct_wl_data_device_manager = null,
    compositor_version: u32 = 0,

    surface: ?*c.struct_wl_surface = null,
    xdg_surface: ?*c.struct_xdg_surface = null,
    toplevel: ?*c.struct_xdg_toplevel = null,
    fullscreen: bool = false,
    viewport: ?*c.struct_wp_viewport = null,
    frac: ?*c.struct_wp_fractional_scale_v1 = null,

    pointer: ?*c.struct_wl_pointer = null,
    touch: ?*c.struct_wl_touch = null,
    keyboard: ?*c.struct_wl_keyboard = null,
    cursor_dev: ?*c.struct_wp_cursor_shape_device_v1 = null,
    gestures: ?*c.struct_zwp_pointer_gestures_v1 = null,
    pinch: ?*c.struct_zwp_pointer_gesture_pinch_v1 = null,
    tablet_seat: ?*c.struct_zwp_tablet_seat_v2 = null,
    data_device: ?*c.struct_wl_data_device = null,
    source: ?*c.struct_wl_data_source = null,
    source_text: ?[]u8 = null,
    selection: ?*Offer = null,
    dnd: ?*Offer = null,
    dnd_x: f32 = 0,
    dnd_y: f32 = 0,

    xkb: ?*c.struct_xkb_context = null,
    keymap: ?*c.struct_xkb_keymap = null,
    xkb_state: ?*c.struct_xkb_state = null,
    compose: ?*c.struct_xkb_compose_state = null,
    compose_table: ?*c.struct_xkb_compose_table = null,
    mods: app_mod.Mods = .{},
    repeat_rate: i32 = 25,
    repeat_delay: i32 = 600,
    repeat_key: u32 = 0,
    repeat_fd: i32 = -1,
    key_serial: u32 = 0,
    pointer_serial: u32 = 0,
    cursor_shape: u32 = 0,

    egl: gl.Egl = undefined,
    egl_ready: bool = false,
    r: gl.Renderer = undefined,
    a: *App = undefined,
    have_app: bool = false,

    // logical size and scale
    lw: i32 = 1100,
    lh: i32 = 720,
    pending_w: i32 = 0,
    pending_h: i32 = 0,
    scale: f32 = 1,
    int_scale: i32 = 1,
    configured: bool = false,
    frame_cb: ?*c.struct_wl_callback = null,
    caret_drawn: bool = false,
    running: bool = true,
    title: [256]u8 = undefined,
    title_len: usize = 0,

    // pointer scroll accumulation for one wl_pointer.frame
    scroll_dx: f32 = 0,
    scroll_dy: f32 = 0,
    scroll_wheel: bool = false,

    fn bufW(w: *const Win) i32 {
        return @intFromFloat(@round(@as(f32, @floatFromInt(w.lw)) * w.scale));
    }
    fn bufH(w: *const Win) i32 {
        return @intFromFloat(@round(@as(f32, @floatFromInt(w.lh)) * w.scale));
    }
};

// ---------------------------------------------------------------- registry

const Registry = struct {
    pub fn global(data: ?*anyopaque, reg: ?*c.struct_wl_registry, name: u32, iface_c: [*c]const u8, version: u32) callconv(.c) void {
        const w = win(data);
        const iface = std.mem.span(iface_c);
        const eq = std.mem.eql;
        if (eq(u8, iface, "wl_compositor")) {
            w.compositor_version = @min(version, 6);
            w.compositor = @ptrCast(c.wl_registry_bind(reg, name, &c.wl_compositor_interface, w.compositor_version));
        } else if (eq(u8, iface, "xdg_wm_base")) {
            w.wm_base = @ptrCast(c.wl_registry_bind(reg, name, &c.xdg_wm_base_interface, @min(version, 5)));
            _ = c.xdg_wm_base_add_listener(w.wm_base, &wm_base_listener, w);
        } else if (eq(u8, iface, "wl_seat") and w.seat == null) {
            w.seat = @ptrCast(c.wl_registry_bind(reg, name, &c.wl_seat_interface, @min(version, 8)));
            _ = c.wl_seat_add_listener(w.seat, &seat_listener, w);
        } else if (eq(u8, iface, "zwp_tablet_manager_v2")) {
            w.tablet_mgr = @ptrCast(c.wl_registry_bind(reg, name, &c.zwp_tablet_manager_v2_interface, 1));
        } else if (eq(u8, iface, "zwp_pointer_gestures_v1")) {
            w.gestures = @ptrCast(c.wl_registry_bind(reg, name, &c.zwp_pointer_gestures_v1_interface, 1));
            makePinch(w);
        } else if (eq(u8, iface, "wp_cursor_shape_manager_v1")) {
            w.cursor_mgr = @ptrCast(c.wl_registry_bind(reg, name, &c.wp_cursor_shape_manager_v1_interface, 1));
        } else if (eq(u8, iface, "wp_fractional_scale_manager_v1")) {
            w.frac_mgr = @ptrCast(c.wl_registry_bind(reg, name, &c.wp_fractional_scale_manager_v1_interface, 1));
        } else if (eq(u8, iface, "wp_viewporter")) {
            w.viewporter = @ptrCast(c.wl_registry_bind(reg, name, &c.wp_viewporter_interface, 1));
        } else if (eq(u8, iface, "zxdg_decoration_manager_v1")) {
            w.deco_mgr = @ptrCast(c.wl_registry_bind(reg, name, &c.zxdg_decoration_manager_v1_interface, 1));
        } else if (eq(u8, iface, "wl_data_device_manager")) {
            w.ddm = @ptrCast(c.wl_registry_bind(reg, name, &c.wl_data_device_manager_interface, @min(version, 3)));
        }
    }
};
const registry_listener = listener(c.struct_wl_registry_listener, Registry);

const WmBase = struct {
    pub fn ping(_: ?*anyopaque, base: ?*c.struct_xdg_wm_base, serial: u32) callconv(.c) void {
        c.xdg_wm_base_pong(base, serial);
    }
};
const wm_base_listener = listener(c.struct_xdg_wm_base_listener, WmBase);

// ---------------------------------------------------------------- window

const XdgSurface = struct {
    pub fn configure(data: ?*anyopaque, s: ?*c.struct_xdg_surface, serial: u32) callconv(.c) void {
        const w = win(data);
        c.xdg_surface_ack_configure(s, serial);
        if (w.pending_w > 0 and w.pending_h > 0) {
            w.lw = w.pending_w;
            w.lh = w.pending_h;
        }
        w.configured = true;
        applySize(w);
        if (w.have_app) w.a.needs_frame = true;
    }
};
const xdg_surface_listener = listener(c.struct_xdg_surface_listener, XdgSurface);

const Toplevel = struct {
    pub fn configure(data: ?*anyopaque, _: ?*c.struct_xdg_toplevel, width: i32, height: i32, _: [*c]c.struct_wl_array) callconv(.c) void {
        const w = win(data);
        w.pending_w = width;
        w.pending_h = height;
    }
    pub fn close(data: ?*anyopaque, _: ?*c.struct_xdg_toplevel) callconv(.c) void {
        win(data).running = false;
    }
};
const toplevel_listener = listener(c.struct_xdg_toplevel_listener, Toplevel);

const Surface = struct {
    pub fn preferred_buffer_scale(data: ?*anyopaque, _: ?*c.struct_wl_surface, factor: i32) callconv(.c) void {
        const w = win(data);
        if (w.frac != null) return;
        w.int_scale = @max(1, factor);
        w.scale = @floatFromInt(w.int_scale);
        applySize(w);
    }
};
const surface_listener = listener(c.struct_wl_surface_listener, Surface);

const Frac = struct {
    pub fn preferred_scale(data: ?*anyopaque, _: ?*c.struct_wp_fractional_scale_v1, scale: u32) callconv(.c) void {
        const w = win(data);
        w.scale = @as(f32, @floatFromInt(scale)) / 120;
        applySize(w);
    }
};
const frac_listener = listener(c.struct_wp_fractional_scale_v1_listener, Frac);

fn applySize(w: *Win) void {
    if (!w.egl_ready) return;
    if (w.viewport) |vp| {
        c.wp_viewport_set_destination(vp, w.lw, w.lh);
    } else if (w.compositor_version >= 3) {
        c.wl_surface_set_buffer_scale(w.surface, w.int_scale);
    }
    w.egl.resize(w.bufW(), w.bufH());
    if (w.have_app) w.a.needs_frame = true;
}

const FrameCb = struct {
    pub fn done(data: ?*anyopaque, cb: ?*c.struct_wl_callback, _: u32) callconv(.c) void {
        const w = win(data);
        c.wl_callback_destroy(cb);
        w.frame_cb = null;
    }
};
const frame_listener = listener(c.struct_wl_callback_listener, FrameCb);

fn draw(w: *Win) void {
    if (!w.configured or w.frame_cb != null) return;
    const a = w.a;
    a.frame(@floatFromInt(w.bufW()), @floatFromInt(w.bufH()), w.scale);
    w.caret_drawn = a.caretOn();
    w.frame_cb = c.wl_surface_frame(w.surface);
    _ = c.wl_callback_add_listener(w.frame_cb, &frame_listener, w);
    w.egl.swap();
    // keep the window title in step with the note's title
    const t = a.title();
    if (!std.mem.eql(u8, t, w.title[0..w.title_len])) {
        const n = @min(t.len, w.title.len - 1);
        @memcpy(w.title[0..n], t[0..n]);
        w.title[n] = 0;
        w.title_len = n;
        c.xdg_toplevel_set_title(w.toplevel, &w.title);
    }
    if (a.tablet != w.fullscreen) {
        w.fullscreen = a.tablet;
        if (a.tablet) c.xdg_toplevel_set_fullscreen(w.toplevel, null) else c.xdg_toplevel_unset_fullscreen(w.toplevel);
    }
    setCursor(w);
}

// ---------------------------------------------------------------- seat

const Seat = struct {
    pub fn capabilities(data: ?*anyopaque, seat: ?*c.struct_wl_seat, caps: u32) callconv(.c) void {
        const w = win(data);
        const has_ptr = caps & c.WL_SEAT_CAPABILITY_POINTER != 0;
        const has_kb = caps & c.WL_SEAT_CAPABILITY_KEYBOARD != 0;
        if (has_ptr and w.pointer == null) {
            w.pointer = c.wl_seat_get_pointer(seat);
            _ = c.wl_pointer_add_listener(w.pointer, &pointer_listener, w);
            if (w.cursor_mgr) |m| w.cursor_dev = c.wp_cursor_shape_manager_v1_get_pointer(m, w.pointer);
            makePinch(w);
        } else if (!has_ptr and w.pointer != null) {
            if (w.cursor_dev) |d| c.wp_cursor_shape_device_v1_destroy(d);
            w.cursor_dev = null;
            if (w.pinch) |p| c.zwp_pointer_gesture_pinch_v1_destroy(p);
            w.pinch = null;
            c.wl_pointer_release(w.pointer);
            w.pointer = null;
        }
        const has_touch = caps & c.WL_SEAT_CAPABILITY_TOUCH != 0;
        if (has_touch and w.touch == null) {
            w.touch = c.wl_seat_get_touch(seat);
            _ = c.wl_touch_add_listener(w.touch, &touch_listener, w);
        } else if (!has_touch and w.touch != null) {
            w.a.touchCancel();
            c.wl_touch_release(w.touch);
            w.touch = null;
        }
        if (has_kb and w.keyboard == null) {
            w.keyboard = c.wl_seat_get_keyboard(seat);
            _ = c.wl_keyboard_add_listener(w.keyboard, &keyboard_listener, w);
        } else if (!has_kb and w.keyboard != null) {
            c.wl_keyboard_release(w.keyboard);
            w.keyboard = null;
        }
    }
};
const seat_listener = listener(c.struct_wl_seat_listener, Seat);

fn setCursor(w: *Win) void {
    const dev = w.cursor_dev orelse return;
    if (!w.have_app) return;
    const shape: u32 = switch (w.a.cursor()) {
        .default => c.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT,
        .text => c.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_TEXT,
        .pointer => c.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_POINTER,
        .crosshair => c.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CROSSHAIR,
        .move => c.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_MOVE,
        .row_resize => c.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ROW_RESIZE,
    };
    if (shape == w.cursor_shape or w.pointer_serial == 0) return;
    w.cursor_shape = shape;
    c.wp_cursor_shape_device_v1_set_shape(dev, w.pointer_serial, shape);
}

fn fixed(v: c.wl_fixed_t) f32 {
    return @floatCast(c.wl_fixed_to_double(v));
}

const Pointer = struct {
    pub fn enter(data: ?*anyopaque, _: ?*c.struct_wl_pointer, serial: u32, _: ?*c.struct_wl_surface, x: c.wl_fixed_t, y: c.wl_fixed_t) callconv(.c) void {
        const w = win(data);
        w.pointer_serial = serial;
        w.cursor_shape = 0;
        w.a.pointerMove(fixed(x) * w.scale, fixed(y) * w.scale);
        setCursor(w);
    }
    pub fn leave(data: ?*anyopaque, _: ?*c.struct_wl_pointer, _: u32, _: ?*c.struct_wl_surface) callconv(.c) void {
        const w = win(data);
        w.a.pointerMove(-1000, -1000);
    }
    pub fn motion(data: ?*anyopaque, _: ?*c.struct_wl_pointer, _: u32, x: c.wl_fixed_t, y: c.wl_fixed_t) callconv(.c) void {
        const w = win(data);
        w.a.pointerMove(fixed(x) * w.scale, fixed(y) * w.scale);
        setCursor(w);
    }
    pub fn button(data: ?*anyopaque, _: ?*c.struct_wl_pointer, serial: u32, _: u32, b: u32, state: u32) callconv(.c) void {
        const w = win(data);
        w.pointer_serial = serial;
        if (state == c.WL_POINTER_BUTTON_STATE_PRESSED and (b == BTN_SIDE or b == BTN_EXTRA)) {
            w.a.goHistory(if (b == BTN_SIDE) -1 else 1);
            return;
        }
        const which: app_mod.Button = switch (b) {
            BTN_LEFT => .left,
            BTN_RIGHT => .right,
            BTN_MIDDLE => .middle,
            else => return,
        };
        w.a.button(which, state == c.WL_POINTER_BUTTON_STATE_PRESSED, w.mods);
        if (w.a.paste_wanted) {
            w.a.paste_wanted = false;
            if (!w.a.pasteInk()) paste(w, false);
        }
        if (w.a.takeClipboard()) |t| offerText(w, t);
    }
    pub fn axis(data: ?*anyopaque, _: ?*c.struct_wl_pointer, _: u32, ax: u32, value: c.wl_fixed_t) callconv(.c) void {
        const w = win(data);
        if (ax == c.WL_POINTER_AXIS_VERTICAL_SCROLL) w.scroll_dy += fixed(value);
        if (ax == c.WL_POINTER_AXIS_HORIZONTAL_SCROLL) w.scroll_dx += fixed(value);
    }
    pub fn axis_source(data: ?*anyopaque, _: ?*c.struct_wl_pointer, source: u32) callconv(.c) void {
        win(data).scroll_wheel = source == c.WL_POINTER_AXIS_SOURCE_WHEEL;
    }
    pub fn frame(data: ?*anyopaque, _: ?*c.struct_wl_pointer) callconv(.c) void {
        const w = win(data);
        if (w.scroll_dx != 0 or w.scroll_dy != 0) {
            // a wheel notch (15 logical px) scrolls about three lines; fingers move 1:1
            const k: f32 = if (w.scroll_wheel) 3.4 else 1;
            w.a.scrollBy(w.scroll_dx * k * w.scale, w.scroll_dy * k * w.scale, w.scroll_wheel);
        }
        w.scroll_dx = 0;
        w.scroll_dy = 0;
        w.scroll_wheel = false;
    }
};
const pointer_listener = listener(c.struct_wl_pointer_listener, Pointer);

const Touch = struct {
    pub fn down(data: ?*anyopaque, _: ?*c.struct_wl_touch, serial: u32, _: u32, _: ?*c.struct_wl_surface, id: i32, x: c.wl_fixed_t, y: c.wl_fixed_t) callconv(.c) void {
        const w = win(data);
        w.pointer_serial = serial;
        w.a.touchDown(id, fixed(x) * w.scale, fixed(y) * w.scale);
    }
    pub fn motion(data: ?*anyopaque, _: ?*c.struct_wl_touch, _: u32, id: i32, x: c.wl_fixed_t, y: c.wl_fixed_t) callconv(.c) void {
        const w = win(data);
        w.a.touchMove(id, fixed(x) * w.scale, fixed(y) * w.scale);
    }
    pub fn up(data: ?*anyopaque, _: ?*c.struct_wl_touch, _: u32, _: u32, id: i32) callconv(.c) void {
        const w = win(data);
        w.a.touchUp(id);
        if (w.a.takeClipboard()) |t| offerText(w, t);
    }
    pub fn cancel(data: ?*anyopaque, _: ?*c.struct_wl_touch) callconv(.c) void {
        win(data).a.touchCancel();
    }
};
const touch_listener = listener(c.struct_wl_touch_listener, Touch);

fn makePinch(w: *Win) void {
    if (w.pinch != null) return;
    const g = w.gestures orelse return;
    const p = w.pointer orelse return;
    w.pinch = c.zwp_pointer_gestures_v1_get_pinch_gesture(g, p);
    _ = c.zwp_pointer_gesture_pinch_v1_add_listener(w.pinch, &pinch_listener, w);
}

const Pinch = struct {
    pub fn begin(data: ?*anyopaque, _: ?*c.struct_zwp_pointer_gesture_pinch_v1, _: u32, _: u32, _: ?*c.struct_wl_surface, _: u32) callconv(.c) void {
        win(data).a.pinchBegin();
    }
    pub fn update(data: ?*anyopaque, _: ?*c.struct_zwp_pointer_gesture_pinch_v1, _: u32, _: c.wl_fixed_t, _: c.wl_fixed_t, scale: c.wl_fixed_t, _: c.wl_fixed_t) callconv(.c) void {
        win(data).a.pinchZoom(fixed(scale));
    }
};
const pinch_listener = listener(c.struct_zwp_pointer_gesture_pinch_v1_listener, Pinch);

// ---------------------------------------------------------------- keyboard

const Keyboard = struct {
    pub fn keymap(data: ?*anyopaque, _: ?*c.struct_wl_keyboard, format: u32, fd: i32, size: u32) callconv(.c) void {
        const w = win(data);
        defer _ = c.close(fd);
        if (format != c.WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1) return;
        const map = c.mmap(null, size, c.PROT_READ, c.MAP_PRIVATE, fd, 0);
        if (map == c.MAP_FAILED) return;
        defer _ = c.munmap(map, size);
        const km = c.xkb_keymap_new_from_buffer(w.xkb, @ptrCast(map), size - 1, c.XKB_KEYMAP_FORMAT_TEXT_V1, c.XKB_KEYMAP_COMPILE_NO_FLAGS) orelse return;
        const st = c.xkb_state_new(km) orelse {
            c.xkb_keymap_unref(km);
            return;
        };
        if (w.xkb_state) |s| c.xkb_state_unref(s);
        if (w.keymap) |k| c.xkb_keymap_unref(k);
        w.keymap = km;
        w.xkb_state = st;
    }
    pub fn enter(data: ?*anyopaque, _: ?*c.struct_wl_keyboard, serial: u32, _: ?*c.struct_wl_surface, _: [*c]c.struct_wl_array) callconv(.c) void {
        const w = win(data);
        w.key_serial = serial;
        w.a.focused = true;
        w.a.blink_epoch = sys.nowMs();
        w.a.needs_frame = true;
    }
    pub fn leave(data: ?*anyopaque, _: ?*c.struct_wl_keyboard, _: u32, _: ?*c.struct_wl_surface) callconv(.c) void {
        const w = win(data);
        w.a.focused = false;
        w.a.needs_frame = true;
        stopRepeat(w);
        w.a.saveNow();
    }
    pub fn key(data: ?*anyopaque, _: ?*c.struct_wl_keyboard, serial: u32, _: u32, k: u32, state: u32) callconv(.c) void {
        const w = win(data);
        w.key_serial = serial;
        const code = k + 8;
        if (state != c.WL_KEYBOARD_KEY_STATE_PRESSED) {
            if (code == w.repeat_key) stopRepeat(w);
            return;
        }
        press(w, code, true);
        if (w.keymap != null and c.xkb_keymap_key_repeats(w.keymap, code) != 0 and w.repeat_rate > 0) {
            w.repeat_key = code;
            const interval_ns: i64 = @divTrunc(1_000_000_000, w.repeat_rate);
            var its: c.struct_itimerspec = .{
                .it_value = .{ .tv_sec = @divTrunc(w.repeat_delay, 1000), .tv_nsec = @rem(w.repeat_delay, 1000) * 1_000_000 },
                .it_interval = .{ .tv_sec = @intCast(@divTrunc(interval_ns, 1_000_000_000)), .tv_nsec = @intCast(@rem(interval_ns, 1_000_000_000)) },
            };
            _ = c.timerfd_settime(w.repeat_fd, 0, &its, null);
        }
    }
    pub fn modifiers(data: ?*anyopaque, _: ?*c.struct_wl_keyboard, _: u32, dep: u32, lat: u32, lock: u32, group: u32) callconv(.c) void {
        const w = win(data);
        const st = w.xkb_state orelse return;
        _ = c.xkb_state_update_mask(st, dep, lat, lock, 0, 0, group);
        const on = struct {
            fn f(s: *c.struct_xkb_state, name: [*c]const u8) bool {
                return c.xkb_state_mod_name_is_active(s, name, c.XKB_STATE_MODS_EFFECTIVE) > 0;
            }
        }.f;
        w.mods = .{
            .shift = on(st, c.XKB_MOD_NAME_SHIFT),
            .ctrl = on(st, c.XKB_MOD_NAME_CTRL),
            .alt = on(st, c.XKB_MOD_NAME_ALT),
            .super = on(st, c.XKB_MOD_NAME_LOGO),
        };
        w.a.held = w.mods;
    }
    pub fn repeat_info(data: ?*anyopaque, _: ?*c.struct_wl_keyboard, rate: i32, delay: i32) callconv(.c) void {
        const w = win(data);
        w.repeat_rate = rate;
        w.repeat_delay = delay;
    }
};
const keyboard_listener = listener(c.struct_wl_keyboard_listener, Keyboard);

fn stopRepeat(w: *Win) void {
    w.repeat_key = 0;
    var its = std.mem.zeroes(c.struct_itimerspec);
    _ = c.timerfd_settime(w.repeat_fd, 0, &its, null);
}

/// One key press (or repeat) into the app, through compose (dead keys) and the clipboard.
fn press(w: *Win, code: u32, fresh: bool) void {
    const st = w.xkb_state orelse return;
    var sym = c.xkb_state_key_get_one_sym(st, code);
    var buf: [64]u8 = undefined;
    var n: usize = @intCast(@max(0, c.xkb_state_key_get_utf8(st, code, &buf, buf.len)));
    if (w.compose) |cs| if (fresh and !w.mods.ctrl) {
        _ = c.xkb_compose_state_feed(cs, sym);
        switch (c.xkb_compose_state_get_status(cs)) {
            c.XKB_COMPOSE_COMPOSING => return,
            c.XKB_COMPOSE_CANCELLED => {
                c.xkb_compose_state_reset(cs);
                return;
            },
            c.XKB_COMPOSE_COMPOSED => {
                n = @intCast(@max(0, c.xkb_compose_state_get_utf8(cs, &buf, buf.len)));
                sym = c.xkb_compose_state_get_one_sym(cs);
                c.xkb_compose_state_reset(cs);
            },
            else => {},
        }
    };
    n = @min(n, buf.len - 1);
    const m = w.mods;
    // clipboard keys belong to the window system
    if ((m.ctrl and (sym == c.XKB_KEY_v or sym == c.XKB_KEY_V)) or (m.shift and sym == c.XKB_KEY_Insert)) {
        // copied ink pastes as ink while the lasso is out
        if (w.a.pasteInk()) return;
        // Ctrl+Shift+V: plain text, whatever was copied
        paste(w, m.ctrl and m.shift);
        return;
    }
    // Ctrl+W closes the tab; the last one closes the window
    if (m.ctrl and (sym == c.XKB_KEY_q or (sym == c.XKB_KEY_w and w.a.tabs.items.len < 2))) {
        w.running = false;
        return;
    }
    w.a.key(sym, buf[0..n], m);
    if (w.a.takeClipboard()) |t| offerText(w, t);
}

// ---------------------------------------------------------------- tablet pens

const TabletSeat = struct {
    pub fn tool_added(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_seat_v2, id: ?*c.struct_zwp_tablet_tool_v2) callconv(.c) void {
        const w = win(data);
        const t = w.gpa.create(Tool) catch return;
        t.* = .{ .w = w, .proxy = id.? };
        _ = c.zwp_tablet_tool_v2_add_listener(id, &tool_listener, t);
    }
};
const tablet_seat_listener = listener(c.struct_zwp_tablet_seat_v2_listener, TabletSeat);

fn tool(data: ?*anyopaque) *Tool {
    return @ptrCast(@alignCast(data.?));
}

const TabletTool = struct {
    pub fn @"type"(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2, kind: u32) callconv(.c) void {
        tool(data).eraser = kind == c.ZWP_TABLET_TOOL_V2_TYPE_ERASER;
    }
    pub fn removed(data: ?*anyopaque, p: ?*c.struct_zwp_tablet_tool_v2) callconv(.c) void {
        const t = tool(data);
        c.zwp_tablet_tool_v2_destroy(p);
        t.w.gpa.destroy(t);
    }
    pub fn proximity_in(data: ?*anyopaque, p: ?*c.struct_zwp_tablet_tool_v2, serial: u32, _: ?*c.struct_zwp_tablet_v2, _: ?*c.struct_wl_surface) callconv(.c) void {
        const t = tool(data);
        t.on_surface = true;
        t.serial = serial;
        if (t.w.cursor_mgr) |m| {
            const dev = c.wp_cursor_shape_manager_v1_get_tablet_tool_v2(m, p);
            c.wp_cursor_shape_device_v1_set_shape(dev, serial, c.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CROSSHAIR);
            c.wp_cursor_shape_device_v1_destroy(dev);
        }
    }
    pub fn proximity_out(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2) callconv(.c) void {
        const t = tool(data);
        t.on_surface = false;
        t.tip = false;
        t.w.a.penLeave();
    }
    pub fn button(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2, _: u32, btn: u32, state: u32) callconv(.c) void {
        const t = tool(data);
        const pressed = state == c.ZWP_TABLET_TOOL_V2_BUTTON_STATE_PRESSED;
        // BTN_STYLUS (lower) erases while held; BTN_STYLUS2 / BTN_STYLUS3 drag the page or open the ring
        switch (btn) {
            0x14b => t.w.a.penButton(1, pressed),
            0x14c, 0x149 => t.w.a.penButton(2, pressed),
            else => {},
        }
    }
    pub fn down(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2, serial: u32) callconv(.c) void {
        const t = tool(data);
        t.tip = true;
        t.serial = serial;
    }
    pub fn up(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2) callconv(.c) void {
        tool(data).tip = false;
    }
    pub fn motion(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2, x: c.wl_fixed_t, y: c.wl_fixed_t) callconv(.c) void {
        const t = tool(data);
        t.x = fixed(x) * t.w.scale;
        t.y = fixed(y) * t.w.scale;
        t.moved = true;
    }
    pub fn pressure(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2, p: u32) callconv(.c) void {
        tool(data).pressure = @as(f32, @floatFromInt(p)) / 65535;
    }
    pub fn frame(data: ?*anyopaque, _: ?*c.struct_zwp_tablet_tool_v2, _: u32) callconv(.c) void {
        const t = tool(data);
        const a = t.w.a;
        if (t.tip and !t.was_tip) {
            a.penDown(if (t.eraser) .eraser else .pen, t.x, t.y, t.pressure);
        } else if (!t.tip and t.was_tip) {
            if (t.moved) a.penMove(t.x, t.y, t.pressure);
            a.penUp();
        } else if (t.moved) {
            if (t.tip) a.penMove(t.x, t.y, t.pressure) else a.penHover(t.x, t.y);
        }
        t.was_tip = t.tip;
        t.moved = false;
    }
};
const tool_listener = listener(c.struct_zwp_tablet_tool_v2_listener, TabletTool);

// ---------------------------------------------------------------- clipboard

const DataOffer = struct {
    pub fn offer(data: ?*anyopaque, _: ?*c.struct_wl_data_offer, mime_c: [*c]const u8) callconv(.c) void {
        const o: *Offer = @ptrCast(@alignCast(data.?));
        const mime = std.mem.span(mime_c);
        if (std.mem.eql(u8, mime, "text/plain;charset=utf-8")) o.utf8 = true;
        if (std.mem.eql(u8, mime, "text/plain") or std.mem.eql(u8, mime, "UTF8_STRING")) o.plain = true;
        if (std.mem.eql(u8, mime, "image/png")) o.png = true;
        if (std.mem.eql(u8, mime, "text/uri-list")) o.uris = true;
    }
};
const offer_listener = listener(c.struct_wl_data_offer_listener, DataOffer);

fn dropOffer(w: *Win, o: ?*Offer) void {
    const off = o orelse return;
    c.wl_data_offer_destroy(off.proxy);
    w.gpa.destroy(off);
}

const DataDevice = struct {
    pub fn data_offer(data: ?*anyopaque, _: ?*c.struct_wl_data_device, id: ?*c.struct_wl_data_offer) callconv(.c) void {
        const w = win(data);
        const o = w.gpa.create(Offer) catch {
            c.wl_data_offer_destroy(id);
            return;
        };
        o.* = .{ .proxy = id.? };
        _ = c.wl_data_offer_add_listener(id, &offer_listener, o);
    }
    pub fn enter(data: ?*anyopaque, _: ?*c.struct_wl_data_device, serial: u32, _: ?*c.struct_wl_surface, x: c.wl_fixed_t, y: c.wl_fixed_t, id: ?*c.struct_wl_data_offer) callconv(.c) void {
        const w = win(data);
        // files (and pictures) may be dropped in; anything else is refused
        dropOffer(w, w.dnd);
        w.dnd = if (id) |p| @ptrCast(@alignCast(c.wl_data_offer_get_user_data(p))) else null;
        w.dnd_x = fixed(x) * w.scale;
        w.dnd_y = fixed(y) * w.scale;
        const p = id orelse return;
        const o = w.dnd.?;
        const mime: [*c]const u8 = if (o.uris) "text/uri-list" else if (o.png) "image/png" else null;
        c.wl_data_offer_accept(p, serial, mime);
        if (mime != null and c.wl_data_offer_get_version(p) >= 3) c.wl_data_offer_set_actions(p, c.WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY, c.WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY);
    }
    pub fn motion(data: ?*anyopaque, _: ?*c.struct_wl_data_device, _: u32, x: c.wl_fixed_t, y: c.wl_fixed_t) callconv(.c) void {
        const w = win(data);
        w.dnd_x = fixed(x) * w.scale;
        w.dnd_y = fixed(y) * w.scale;
    }
    pub fn drop(data: ?*anyopaque, _: ?*c.struct_wl_data_device) callconv(.c) void {
        const w = win(data);
        const o = w.dnd orelse return;
        if (o.uris) {
            if (receive(w, o, "text/uri-list", 1 << 20, 1500)) |list| {
                defer w.gpa.free(list);
                w.a.dropFiles(list, w.dnd_x, w.dnd_y);
            }
        } else if (o.png) {
            if (receive(w, o, "image/png", 128 << 20, 4000)) |png| {
                defer w.gpa.free(png);
                w.a.pasteImage(png);
            }
        }
        if (c.wl_data_offer_get_version(o.proxy) >= 3) c.wl_data_offer_finish(o.proxy);
        dropOffer(w, w.dnd);
        w.dnd = null;
        w.a.needs_frame = true;
    }
    pub fn leave(data: ?*anyopaque, _: ?*c.struct_wl_data_device) callconv(.c) void {
        const w = win(data);
        dropOffer(w, w.dnd);
        w.dnd = null;
    }
    pub fn selection(data: ?*anyopaque, _: ?*c.struct_wl_data_device, id: ?*c.struct_wl_data_offer) callconv(.c) void {
        const w = win(data);
        dropOffer(w, w.selection);
        w.selection = if (id) |p| @ptrCast(@alignCast(c.wl_data_offer_get_user_data(p))) else null;
    }
};
const data_device_listener = listener(c.struct_wl_data_device_listener, DataDevice);

const DataSource = struct {
    pub fn send(data: ?*anyopaque, _: ?*c.struct_wl_data_source, _: [*c]const u8, fd: i32) callconv(.c) void {
        const w = win(data);
        defer _ = c.close(fd);
        const t = w.source_text orelse return;
        var off: usize = 0;
        while (off < t.len) {
            const n = c.write(fd, t.ptr + off, t.len - off);
            if (n <= 0) break;
            off += @intCast(n);
        }
    }
    pub fn cancelled(data: ?*anyopaque, s: ?*c.struct_wl_data_source) callconv(.c) void {
        const w = win(data);
        c.wl_data_source_destroy(s);
        if (w.source == s) {
            w.source = null;
            if (w.source_text) |t| w.gpa.free(t);
            w.source_text = null;
        }
    }
};
const data_source_listener = listener(c.struct_wl_data_source_listener, DataSource);

/// Puts text on the clipboard (takes ownership of `t`).
fn offerText(w: *Win, t: []u8) void {
    const ddm = w.ddm orelse return w.gpa.free(t);
    const dd = w.data_device orelse return w.gpa.free(t);
    if (w.source) |s| c.wl_data_source_destroy(s);
    if (w.source_text) |old| w.gpa.free(old);
    w.source_text = t;
    const s = c.wl_data_device_manager_create_data_source(ddm);
    _ = c.wl_data_source_add_listener(s, &data_source_listener, w);
    c.wl_data_source_offer(s, "text/plain;charset=utf-8");
    c.wl_data_source_offer(s, "text/plain");
    c.wl_data_source_offer(s, "UTF8_STRING");
    c.wl_data_device_set_selection(dd, s, w.key_serial);
    w.source = s;
}

fn paste(w: *Win, plain: bool) void {
    // our own copy: no round trip through a pipe (that would wait on ourselves)
    if (w.source != null) {
        if (w.source_text) |t| w.a.paste(t, plain);
        return;
    }
    const o = w.selection orelse return;
    // a picture alone (a screenshot) goes in as a picture; text wins when both are offered
    if (o.png and !(o.utf8 or o.plain)) {
        const png = receive(w, o, "image/png", 128 << 20, 4000) orelse return;
        defer w.gpa.free(png);
        w.a.pasteImage(png);
        return;
    }
    const mime: [*c]const u8 = if (o.utf8) "text/plain;charset=utf-8" else if (o.plain) "text/plain" else return;
    const t = receive(w, o, mime, 16 << 20, 1500) orelse return;
    defer w.gpa.free(t);
    w.a.paste(t, plain);
}

/// Reads an offer's data in one MIME type (owned by the caller).
fn receive(w: *Win, o: *Offer, mime: [*c]const u8, max: usize, wait_ms: i64) ?[]u8 {
    var fds: [2]i32 = undefined;
    if (c.pipe2(&fds, c.O_CLOEXEC) != 0) return null;
    c.wl_data_offer_receive(o.proxy, mime, fds[1]);
    _ = c.close(fds[1]);
    _ = c.wl_display_flush(w.display);
    defer _ = c.close(fds[0]);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(w.gpa);
    var buf: [65536]u8 = undefined;
    const deadline = sys.nowMs() + wait_ms;
    while (out.items.len < max) {
        var pfd = [_]c.struct_pollfd{.{ .fd = fds[0], .events = c.POLLIN, .revents = 0 }};
        const left = deadline - sys.nowMs();
        if (left <= 0 or c.poll(&pfd, 1, @intCast(left)) <= 0) break;
        const n = c.read(fds[0], &buf, buf.len);
        if (n <= 0) break;
        out.appendSlice(w.gpa, buf[0..@intCast(n)]) catch break;
    }
    return out.toOwnedSlice(w.gpa) catch null;
}

// ---------------------------------------------------------------- main loop

pub fn run(gpa: std.mem.Allocator) !void {
    const display = c.wl_display_connect(null) orelse {
        log.err("cannot connect to a Wayland display (is WAYLAND_DISPLAY set?)", .{});
        return error.NoDisplay;
    };
    defer c.wl_display_disconnect(display);

    const w = try gpa.create(Win);
    defer gpa.destroy(w);
    w.* = .{ .gpa = gpa, .display = display };
    w.xkb = c.xkb_context_new(c.XKB_CONTEXT_NO_FLAGS);
    defer if (w.xkb) |x| c.xkb_context_unref(x);
    {
        const loc = c.setlocale(c.LC_CTYPE, null);
        w.compose_table = c.xkb_compose_table_new_from_locale(w.xkb, if (loc != null) loc else "C", c.XKB_COMPOSE_COMPILE_NO_FLAGS);
        if (w.compose_table) |t| w.compose = c.xkb_compose_state_new(t, c.XKB_COMPOSE_STATE_NO_FLAGS);
    }
    w.repeat_fd = c.timerfd_create(c.CLOCK_MONOTONIC, c.TFD_CLOEXEC | c.TFD_NONBLOCK);
    defer _ = c.close(w.repeat_fd);

    w.registry = c.wl_display_get_registry(display);
    _ = c.wl_registry_add_listener(w.registry, &registry_listener, w);
    _ = c.wl_display_roundtrip(display);
    if (w.compositor == null or w.wm_base == null) {
        log.err("the compositor lacks wl_compositor or xdg_wm_base", .{});
        return error.Unsupported;
    }
    if (w.tablet_mgr) |m| if (w.seat) |s| {
        w.tablet_seat = c.zwp_tablet_manager_v2_get_tablet_seat(m, s);
        _ = c.zwp_tablet_seat_v2_add_listener(w.tablet_seat, &tablet_seat_listener, w);
    };
    if (w.ddm) |m| if (w.seat) |s| {
        w.data_device = c.wl_data_device_manager_get_data_device(m, s);
        _ = c.wl_data_device_add_listener(w.data_device, &data_device_listener, w);
    };

    // the surface and its role
    w.surface = c.wl_compositor_create_surface(w.compositor);
    _ = c.wl_surface_add_listener(w.surface, &surface_listener, w);
    if (w.frac_mgr != null and w.viewporter != null) {
        w.frac = c.wp_fractional_scale_manager_v1_get_fractional_scale(w.frac_mgr, w.surface);
        _ = c.wp_fractional_scale_v1_add_listener(w.frac, &frac_listener, w);
        w.viewport = c.wp_viewporter_get_viewport(w.viewporter, w.surface);
    }
    w.xdg_surface = c.xdg_wm_base_get_xdg_surface(w.wm_base, w.surface);
    _ = c.xdg_surface_add_listener(w.xdg_surface, &xdg_surface_listener, w);
    w.toplevel = c.xdg_surface_get_toplevel(w.xdg_surface);
    _ = c.xdg_toplevel_add_listener(w.toplevel, &toplevel_listener, w);
    c.xdg_toplevel_set_app_id(w.toplevel, if (app_mod.capture_mode) "lekha-capture" else "lekha");
    c.xdg_toplevel_set_title(w.toplevel, if (app_mod.capture_mode) "Quick note" else "Notes");
    if (app_mod.capture_mode) {
        w.lw = 560;
        w.lh = 380;
    }
    c.xdg_toplevel_set_min_size(w.toplevel, 420, 320);
    if (w.deco_mgr) |m| {
        const deco = c.zxdg_decoration_manager_v1_get_toplevel_decoration(m, w.toplevel);
        c.zxdg_toplevel_decoration_v1_set_mode(deco, c.ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
    }
    c.wl_surface_commit(w.surface);

    // GL
    w.egl = try gl.Egl.init(display);
    defer w.egl.deinit();
    try w.egl.attach(w.surface.?, w.bufW(), w.bufH());
    w.egl_ready = true;
    w.r = try gl.Renderer.init(gpa);
    defer w.r.deinit();
    const fonts = try font.Fonts.init(gpa);
    defer fonts.deinit();
    var sv: @import("saver.zig").Saver = undefined;
    try sv.start();
    // runs after the app's last save
    defer sv.stop();
    w.a = try App.init(gpa, fonts, &w.r, null);
    w.a.st.saver = &sv;
    w.have_app = true;
    defer w.a.deinit();

    // theme changes: watch the directory (apply.py replaces the file)
    const ino = c.inotify_init1(c.IN_CLOEXEC | c.IN_NONBLOCK);
    defer _ = c.close(ino);
    {
        var pb: [1024]u8 = undefined;
        const dir = theme.dirPath(&pb);
        var zb: [1024]u8 = undefined;
        const z = std.fmt.bufPrintSentinel(&zb, "{s}", .{dir}, 0) catch "";
        _ = c.inotify_add_watch(ino, z.ptr, c.IN_CLOSE_WRITE | c.IN_MOVED_TO | c.IN_CREATE);
    }
    var inbox_wd: i32 = -1;
    if (!app_mod.capture_mode) {
        var ib: [1100]u8 = undefined;
        const dir = std.fmt.bufPrintSentinel(&ib, "{s}/.inbox", .{w.a.st.root}, 0) catch "";
        sys.makePath(dir) catch {};
        if (dir.len > 0) inbox_wd = c.inotify_add_watch(ino, dir.ptr, c.IN_MOVED_TO | c.IN_CREATE);
        // what came in between the first look and the watch
        w.a.importInbox();
    }

    _ = c.wl_display_roundtrip(display);
    while (!w.configured) {
        if (c.wl_display_dispatch(display) < 0) return error.Disconnected;
    }
    applySize(w);

    const dfd = c.wl_display_get_fd(display);
    while (w.running and !w.a.quit) {
        if (w.a.needs_frame or w.a.anim) draw(w);
        while (c.wl_display_prepare_read(display) != 0) _ = c.wl_display_dispatch_pending(display);
        _ = c.wl_display_flush(display);

        var timeout: i32 = -1;
        if (w.a.tick(sys.nowMs())) |at| timeout = @intCast(std.math.clamp(at - sys.nowMs(), 0, 60_000));
        // an animation wants the next frame callback, which arrives on the display fd
        var fds = [_]c.struct_pollfd{
            .{ .fd = dfd, .events = c.POLLIN, .revents = 0 },
            .{ .fd = w.repeat_fd, .events = c.POLLIN, .revents = 0 },
            .{ .fd = ino, .events = c.POLLIN, .revents = 0 },
        };
        const n = c.poll(&fds, fds.len, timeout);
        if (n < 0 and std.c._errno().* != @backingInt(std.posix.E.INTR)) {
            c.wl_display_cancel_read(display);
            break;
        }
        if (fds[0].revents & c.POLLIN != 0) {
            if (c.wl_display_read_events(display) < 0) break;
        } else c.wl_display_cancel_read(display);
        if (c.wl_display_dispatch_pending(display) < 0) break;
        if (fds[0].revents & (c.POLLERR | c.POLLHUP) != 0) break;

        if (fds[1].revents & c.POLLIN != 0) {
            var count: u64 = 0;
            if (c.read(w.repeat_fd, &count, 8) == 8 and w.repeat_key != 0) {
                var k: u64 = 0;
                while (k < @min(count, 8)) : (k += 1) press(w, w.repeat_key, false);
            }
        }
        if (fds[2].revents & c.POLLIN != 0) {
            var buf: [4096]u8 align(@alignOf(c.struct_inotify_event)) = undefined;
            var changed = false;
            var inbox = false;
            while (true) {
                const r = c.read(ino, &buf, buf.len);
                if (r <= 0) break;
                var off: usize = 0;
                while (off < @as(usize, @intCast(r))) {
                    const ev: *const c.struct_inotify_event = @ptrCast(@alignCast(&buf[off]));
                    const name_ptr: [*]const u8 = @ptrCast(&buf[off + @sizeOf(c.struct_inotify_event)]);
                    const name = std.mem.sliceTo(name_ptr[0..ev.len], 0);
                    if (ev.wd == inbox_wd and inbox_wd >= 0) inbox = true else if (std.mem.eql(u8, name, "palette.json")) changed = true;
                    off += @sizeOf(c.struct_inotify_event) + ev.len;
                }
            }
            if (changed) w.a.reloadTheme();
            if (inbox) w.a.importInbox();
        }
        _ = w.a.tick(sys.nowMs());
        if (w.a.caretOn() != w.caret_drawn) w.a.needs_frame = true;
    }
    if (w.source) |s| c.wl_data_source_destroy(s);
    if (w.source_text) |t| gpa.free(t);
    dropOffer(w, w.selection);
    dropOffer(w, w.dnd);
}
