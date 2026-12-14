//! GPU renderer: OpenGL ES 3 through EGL.
//! Two pipelines, drawn in submission order:
//!   quads  one instanced draw per run: rounded rects (signed distance, with border and soft
//!          shadow), glyph masks from the atlas, colour glyphs and images
//!   meshes ink strokes as triangle meshes kept on the GPU; panning moves them with a uniform,
//!          so ink is never re-rasterized and stays sharp at every zoom
//! The window framebuffer has 4x MSAA for ink edges. Colours are premultiplied.
const std = @import("std");
const vecout = @import("vecout.zig");
const c = @import("c");
const theme = @import("theme.zig");
const Color = theme.Color;

pub const Error = error{ Egl, Shader, OutOfMemory };

// ---------------------------------------------------------------- EGL

const EGL_PLATFORM_WAYLAND_KHR: c.EGLenum = 0x31D8;
const EGL_PLATFORM_SURFACELESS_MESA: c.EGLenum = 0x31DD;
const EGL_PLATFORM_DEVICE_EXT: c.EGLenum = 0x313F;
const EGL_DRM_RENDER_NODE_FILE_EXT: c.EGLint = 0x3377;

pub const Egl = struct {
    display: c.EGLDisplay,
    config: c.EGLConfig,
    context: c.EGLContext,
    surface: c.EGLSurface = c.EGL_NO_SURFACE,
    window: ?*c.struct_wl_egl_window = null,
    samples: c.EGLint = 0,

    /// native: the wl_display, or null for an offscreen (surfaceless) context.
    fn preferMesa() void {
        if (c.getenv("__EGL_VENDOR_LIBRARY_FILENAMES") != null or c.getenv("__EGL_VENDOR_LIBRARY_DIRS") != null) return;
        var mesa_gpu = false;
        var k: u32 = 128;
        while (k < 136) : (k += 1) {
            var pb: [64]u8 = undefined;
            const p = std.fmt.bufPrintSentinel(&pb, "/sys/class/drm/renderD{d}/device/vendor", .{k}, 0) catch continue;
            const f = c.fopen(p.ptr, "r") orelse continue;
            defer _ = c.fclose(f);
            var vb: [16]u8 = undefined;
            const got = c.fread(&vb, 1, vb.len, f);
            const v = std.mem.trim(u8, vb[0..got], " \n");
            if (std.mem.eql(u8, v, "0x8086") or std.mem.eql(u8, v, "0x1002")) mesa_gpu = true;
        }
        if (!mesa_gpu) return;
        const files = [_][:0]const u8{ "/usr/share/glvnd/egl_vendor.d/50_mesa.json", "/etc/glvnd/egl_vendor.d/50_mesa.json" };
        for (files) |f| if (c.access(f.ptr, c.R_OK) == 0) {
            _ = c.setenv("__EGL_VENDOR_LIBRARY_FILENAMES", f.ptr, 1);
            return;
        };
    }

    fn bootGpu(node: ?[*:0]const u8) bool {
        const n = std.mem.span(node orelse return false);
        const slash = std.mem.lastIndexOfScalar(u8, n, '/') orelse return false;
        var pb: [128]u8 = undefined;
        const p = std.fmt.bufPrintSentinel(&pb, "/sys/class/drm{s}/device/boot_vga", .{n[slash..]}, 0) catch return false;
        const f = c.fopen(p.ptr, "r") orelse return false;
        defer _ = c.fclose(f);
        return c.fgetc(f) == '1';
    }

    fn bootDevice() c.EGLDisplay {
        const QueryDevices = *const fn (c.EGLint, [*]?*anyopaque, *c.EGLint) callconv(.c) c.EGLBoolean;
        const QueryString = *const fn (?*anyopaque, c.EGLint) callconv(.c) ?[*:0]const u8;
        const qd: QueryDevices = @ptrCast(c.eglGetProcAddress("eglQueryDevicesEXT") orelse return c.EGL_NO_DISPLAY);
        const qs: QueryString = @ptrCast(c.eglGetProcAddress("eglQueryDeviceStringEXT") orelse return c.EGL_NO_DISPLAY);
        var dev: [8]?*anyopaque = @splat(null);
        var n: c.EGLint = 0;
        if (qd(dev.len, &dev, &n) == 0) return c.EGL_NO_DISPLAY;
        for (dev[0..@intCast(@max(n, 0))]) |d| {
            if (!bootGpu(qs(d, EGL_DRM_RENDER_NODE_FILE_EXT))) continue;
            const dpy = c.eglGetPlatformDisplay(EGL_PLATFORM_DEVICE_EXT, d, null);
            if (dpy != c.EGL_NO_DISPLAY and c.eglInitialize(dpy, null, null) != 0) return dpy;
        }
        return c.EGL_NO_DISPLAY;
    }

    pub fn init(native: ?*c.struct_wl_display) Error!Egl {
        preferMesa();
        var dpy: c.EGLDisplay = if (native == null) bootDevice() else c.EGL_NO_DISPLAY;
        if (dpy == c.EGL_NO_DISPLAY) {
            const platform = if (native != null) EGL_PLATFORM_WAYLAND_KHR else EGL_PLATFORM_SURFACELESS_MESA;
            dpy = c.eglGetPlatformDisplay(platform, if (native) |n| @ptrCast(n) else null, null);
        }
        if (dpy == c.EGL_NO_DISPLAY) return error.Egl;
        var major: c.EGLint = 0;
        var minor: c.EGLint = 0;
        if (c.eglInitialize(dpy, &major, &minor) == 0) return error.Egl;
        if (c.eglBindAPI(c.EGL_OPENGL_ES_API) == 0) return error.Egl;

        const surface_bit: c.EGLint = if (native != null) c.EGL_WINDOW_BIT else c.EGL_PBUFFER_BIT;
        var cfg: c.EGLConfig = null;
        var n: c.EGLint = 0;
        var samples: c.EGLint = 4;
        while (true) : (samples = 0) {
            const attrs = [_]c.EGLint{
                c.EGL_SURFACE_TYPE,    surface_bit,
                c.EGL_RENDERABLE_TYPE, c.EGL_OPENGL_ES3_BIT,
                c.EGL_RED_SIZE,        8,
                c.EGL_GREEN_SIZE,      8,
                c.EGL_BLUE_SIZE,       8,
                c.EGL_ALPHA_SIZE,      0,
                c.EGL_STENCIL_SIZE,    8,
                c.EGL_SAMPLE_BUFFERS,  if (samples > 0) 1 else 0,
                c.EGL_SAMPLES,         samples,
                c.EGL_NONE,
            };
            if (c.eglChooseConfig(dpy, &attrs, &cfg, 1, &n) != 0 and n > 0) break;
            if (samples == 0) return error.Egl;
        }
        const ctx_attrs = [_]c.EGLint{ c.EGL_CONTEXT_MAJOR_VERSION, 3, c.EGL_CONTEXT_MINOR_VERSION, 0, c.EGL_NONE };
        const ctx = c.eglCreateContext(dpy, cfg, c.EGL_NO_CONTEXT, &ctx_attrs);
        if (ctx == c.EGL_NO_CONTEXT) return error.Egl;
        var e: Egl = .{ .display = dpy, .config = cfg, .context = ctx, .samples = samples };
        if (native == null) {
            if (c.eglMakeCurrent(dpy, c.EGL_NO_SURFACE, c.EGL_NO_SURFACE, ctx) == 0) return error.Egl;
        }
        _ = &e;
        return e;
    }

    pub fn attach(e: *Egl, surface: *c.struct_wl_surface, w: i32, h: i32) Error!void {
        e.window = c.wl_egl_window_create(surface, w, h) orelse return error.Egl;
        e.surface = c.eglCreatePlatformWindowSurface(e.display, e.config, @ptrCast(e.window.?), null);
        if (e.surface == c.EGL_NO_SURFACE) return error.Egl;
        if (c.eglMakeCurrent(e.display, e.surface, e.surface, e.context) == 0) return error.Egl;
        // lekha paces frames itself with wl_surface.frame; never block in eglSwapBuffers
        _ = c.eglSwapInterval(e.display, 0);
    }

    pub fn resize(e: *Egl, w: i32, h: i32) void {
        if (e.window) |win| c.wl_egl_window_resize(win, w, h, 0, 0);
    }

    pub fn swap(e: *Egl) void {
        _ = c.eglSwapBuffers(e.display, e.surface);
    }

    pub fn deinit(e: *Egl) void {
        _ = c.eglMakeCurrent(e.display, c.EGL_NO_SURFACE, c.EGL_NO_SURFACE, c.EGL_NO_CONTEXT);
        if (e.surface != c.EGL_NO_SURFACE) _ = c.eglDestroySurface(e.display, e.surface);
        if (e.window) |w| c.wl_egl_window_destroy(w);
        _ = c.eglDestroyContext(e.display, e.context);
        _ = c.eglTerminate(e.display);
    }
};

// ---------------------------------------------------------------- shaders

const quad_vs =
    \\#version 300 es
    \\layout(location=0) in vec4 a_rect;
    \\layout(location=1) in vec4 a_uv;
    \\layout(location=2) in vec4 a_color;
    \\layout(location=3) in vec4 a_bcolor;
    \\layout(location=4) in vec4 a_params;
    \\uniform vec2 u_screen;
    \\out vec2 v_local;
    \\out vec2 v_uv;
    \\flat out vec2 v_half;
    \\flat out vec4 v_color;
    \\flat out vec4 v_bcolor;
    \\flat out vec4 v_params;
    \\void main() {
    \\  vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
    \\  float kind = a_params.z;
    \\  float pad = (kind == 0.0 || kind == 3.0 || kind == 4.0) ? 1.0 + a_params.w * 2.0 : 0.0;
    \\  vec2 pos = a_rect.xy - pad + corner * (a_rect.zw + 2.0 * pad);
    \\  v_half = a_rect.zw * 0.5;
    \\  v_local = pos - (a_rect.xy + v_half);
    \\  vec2 t = (pos - a_rect.xy) / max(a_rect.zw, vec2(1e-6));
    \\  v_uv = mix(a_uv.xy, a_uv.zw, t);
    \\  v_color = a_color;
    \\  v_bcolor = a_bcolor;
    \\  v_params = a_params;
    \\  vec2 ndc = pos / u_screen * 2.0 - 1.0;
    \\  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
    \\}
;

/// The quad shader comes in two builds: with LCD, a second output carries how much each of red,
/// green and blue covers what is below (dual source blending), so text uses the panel's
/// subpixels: three times the detail across.
const quad_fs_head = "#version 300 es\nout vec4 o;\n#define cover(a)\n";
const quad_fs_head_lcd =
    \\#version 300 es
    \\#extension GL_EXT_blend_func_extended : require
    \\#define LCD 1
    \\layout(location = 0, index = 0) out highp vec4 o;
    \\layout(location = 0, index = 1) out highp vec4 o_cover;
    \\#define cover(a) o_cover = a
    \\
;

const quad_fs_body =
    \\precision highp float;
    \\uniform sampler2D u_mask;
    \\uniform sampler2D u_rgba;
    \\uniform sampler2D u_image;
    \\uniform float u_gamma;
    \\in vec2 v_local;
    \\in vec2 v_uv;
    \\flat in vec2 v_half;
    \\flat in vec4 v_color;
    \\flat in vec4 v_bcolor;
    \\flat in vec4 v_params;
    \\float sdRound(vec2 p, vec2 b, float r) {
    \\  vec2 q = abs(p) - b + r;
    \\  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
    \\}
    \\void main() {
    \\  float kind = v_params.z;
    \\  float r = min(v_params.x, min(v_half.x, v_half.y));
    \\  if (kind == 1.0) {
    \\    float a = texture(u_mask, v_uv).r;
    \\    o = v_color * pow(a, u_gamma);
    \\    cover(vec4(o.a));
    \\  } else if (kind == 5.0) {
    \\    // three mask texels side by side: the coverage of the red, green and blue subpixel
    \\    float dx = 1.0 / float(textureSize(u_mask, 0).x);
    \\    vec3 a = vec3(texture(u_mask, v_uv - vec2(dx, 0.0)).r, texture(u_mask, v_uv).r, texture(u_mask, v_uv + vec2(dx, 0.0)).r);
    \\    a = pow(a, vec3(u_gamma));
    \\    o = vec4(v_color.rgb * a, v_color.a * a.g);
    \\    cover(vec4(v_color.a * a, v_color.a * a.g));
    \\  } else if (kind == 2.0) {
    \\    o = texture(u_rgba, v_uv) * v_color.a;
    \\    cover(vec4(o.a));
    \\  } else if (kind == 3.0) {
    \\    float blur = max(v_params.w, 0.5);
    \\    float d = sdRound(v_local, v_half, r);
    \\    o = v_color * (1.0 - smoothstep(-blur, blur, d));
    \\    cover(vec4(o.a));
    \\  } else {
    \\    float d = sdRound(v_local, v_half, r);
    \\    float cov = clamp(0.5 - d, 0.0, 1.0);
    \\    vec4 fill = kind == 4.0 ? texture(u_image, v_uv) * v_color.a : v_color;
    \\    float bw = v_params.y;
    \\    if (bw > 0.0) {
    \\      float inner = sdRound(v_local, v_half - bw, max(r - bw, 0.0));
    \\      float edge = clamp(0.5 + inner, 0.0, 1.0);
    \\      fill = mix(fill, v_bcolor, edge);
    \\    }
    \\    o = fill * cov;
    \\    cover(vec4(o.a));
    \\  }
    \\}
;

const mesh_vs =
    \\#version 300 es
    \\layout(location=0) in vec2 a_pos;
    \\uniform vec2 u_screen;
    \\uniform vec3 u_xform;
    \\out vec2 v_pos;
    \\void main() {
    \\  v_pos = a_pos * u_xform.z;
    \\  vec2 p = a_pos * u_xform.z + u_xform.xy;
    \\  vec2 ndc = p / u_screen * 2.0 - 1.0;
    \\  gl_Position = vec4(ndc.x, -ndc.y, 0.0, 1.0);
    \\}
;

const mesh_fs =
    \\#version 300 es
    \\// highp: the grain hash needs a fraction that fp16 (Mesa lowers mediump to it) drops
    \\precision highp float;
    \\uniform vec4 u_color;
    \\uniform float u_grain;
    \\in vec2 v_pos;
    \\out vec4 o;
    \\float hash(vec2 q) { return fract(sin(dot(q, vec2(127.1, 311.7))) * 43758.5453); }
    \\float noise(vec2 q) {
    \\  vec2 i = floor(q); vec2 f = fract(q); f = f * f * (3.0 - 2.0 * f);
    \\  return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
    \\}
    \\void main() {
    \\  if (u_grain > 0.0) {
    \\    // graphite on paper: fine tooth plus a slower drift, stuck to the stroke
    \\    vec2 q = v_pos;
    \\    float g = 0.6 * noise(q * 0.9) + 0.4 * noise(q * 0.23 + 7.0);
    \\    o = u_color * mix(1.0, 0.3 + 0.7 * smoothstep(0.15, 0.7, g), u_grain);
    \\  } else o = u_color;
    \\}
;

fn compile(kind: c.GLenum, src: []const u8) Error!c.GLuint {
    const s = c.glCreateShader(kind);
    const ptr: [*c]const u8 = src.ptr;
    const len: c.GLint = @intCast(src.len);
    c.glShaderSource(s, 1, &ptr, &len);
    c.glCompileShader(s);
    var ok: c.GLint = 0;
    c.glGetShaderiv(s, c.GL_COMPILE_STATUS, &ok);
    if (ok == 0) {
        var log: [2048]u8 = undefined;
        var n: c.GLsizei = 0;
        c.glGetShaderInfoLog(s, log.len, &n, &log);
        std.log.err("shader: {s}", .{log[0..@intCast(n)]});
        return error.Shader;
    }
    return s;
}

fn link(vs: []const u8, fs: []const u8) Error!c.GLuint {
    const p = c.glCreateProgram();
    const v = try compile(c.GL_VERTEX_SHADER, vs);
    const f = try compile(c.GL_FRAGMENT_SHADER, fs);
    c.glAttachShader(p, v);
    c.glAttachShader(p, f);
    c.glLinkProgram(p);
    c.glDeleteShader(v);
    c.glDeleteShader(f);
    var ok: c.GLint = 0;
    c.glGetProgramiv(p, c.GL_LINK_STATUS, &ok);
    if (ok == 0) return error.Shader;
    return p;
}

// ---------------------------------------------------------------- renderer

/// from GL_EXT_blend_func_extended
const gl_one_minus_src1_color: c.GLenum = 0x88FA;

pub const Quad = extern struct {
    rect: [4]f32,
    uv: [4]f32 = .{ 0, 0, 0, 0 },
    color: [4]u8,
    bcolor: [4]u8 = .{ 0, 0, 0, 0 },
    params: [4]f32 = .{ 0, 0, 0, 0 }, // radius, border width, kind, blur
};

pub const Rect = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    pub fn contains(r: Rect, px: f32, py: f32) bool {
        return px >= r.x and py >= r.y and px < r.x + r.w and py < r.y + r.h;
    }
    pub fn intersects(a: Rect, b: Rect) bool {
        return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h;
    }
    pub fn inset(r: Rect, d: f32) Rect {
        return .{ .x = r.x + d, .y = r.y + d, .w = r.w - 2 * d, .h = r.h - 2 * d };
    }
};

/// A triangle mesh on the GPU (ink). Vertices are 2D positions in the owner's local space.
/// How a mesh fills: plainly, covering each pixel once however often the stroke crosses itself
/// (highlighter), or once with a paper grain (pencil).
/// `multiply` and `screen` also cover once, and tint what is below without hiding it: dark text on
/// light paper, or light text on dark paper, stays as it was.
pub const Fill = enum { solid, once, grain, multiply, screen, add };

pub const Mesh = struct {
    vbo: c.GLuint = 0,
    count: i32 = 0,

    pub fn upload(m: *Mesh, verts: []const [2]f32) void {
        if (m.vbo == 0) c.glGenBuffers(1, &m.vbo);
        c.glBindBuffer(c.GL_ARRAY_BUFFER, m.vbo);
        c.glBufferData(c.GL_ARRAY_BUFFER, @intCast(verts.len * 8), verts.ptr, c.GL_STATIC_DRAW);
        m.count = @intCast(verts.len);
    }
    pub fn deinit(m: *Mesh) void {
        if (m.vbo != 0) c.glDeleteBuffers(1, &m.vbo);
        m.* = .{};
    }
};

const Cmd = union(enum) {
    quads: struct { start: u32, count: u32, image: c.GLuint },
    mesh: struct { vbo: c.GLuint, count: i32, xform: [3]f32, color: [4]f32, fill: Fill },
    stream: struct { start: u32, count: u32, xform: [3]f32, color: [4]f32, fill: Fill, lines: bool = false },
    clip: ?[4]i32,
};

pub const Renderer = struct {
    gpa: std.mem.Allocator,
    quad_prog: c.GLuint,
    mesh_prog: c.GLuint,
    vao: c.GLuint,
    inst_vbo: c.GLuint,
    stream_vbo: c.GLuint,
    mesh_vao: c.GLuint,
    mask_tex: c.GLuint,
    rgba_tex: c.GLuint,
    quads: std.ArrayList(Quad) = .empty,
    stream: std.ArrayList([2]f32) = .empty,
    cmds: std.ArrayList(Cmd) = .empty,
    svg: ?*Svg = null,
    vec: ?*vecout.Doc = null,
    width: f32 = 1,
    height: f32 = 1,
    image: c.GLuint = 0,
    /// nothing is drawn outside it, whatever clip() is asked for
    bound: ?Rect = null,
    marker_ref: u8 = 0,
    u_screen_q: c.GLint,
    u_screen_m: c.GLint,
    u_xform: c.GLint,
    u_color: c.GLint,
    u_grain: c.GLint = 0,
    u_gamma: c.GLint,
    /// Glyph coverage curve: coverage^(1/1.3) fills partly covered stem pixels, so text on this
    /// 144 ppi panel keeps the weight it has on a Mac (the same curve as loka).
    gamma: f32 = 1.0 / 1.3,
    /// the GPU can blend red, green and blue by different amounts (needed for LCD text)
    dual: bool = false,

    pub const atlas_size = 2048;

    pub fn init(gpa: std.mem.Allocator) Error!Renderer {
        var r: Renderer = undefined;
        r = .{
            .gpa = gpa,
            .quad_prog = 0,
            .mesh_prog = try link(mesh_vs, mesh_fs),
            .vao = 0,
            .inst_vbo = 0,
            .stream_vbo = 0,
            .mesh_vao = 0,
            .mask_tex = 0,
            .rgba_tex = 0,
            .u_screen_q = 0,
            .u_screen_m = 0,
            .u_xform = 0,
            .u_color = 0,
            .u_gamma = 0,
        };
        if (hasDualSource()) {
            if (link(quad_vs, quad_fs_head_lcd ++ quad_fs_body)) |p| {
                r.quad_prog = p;
                r.dual = true;
            } else |_| {}
        }
        if (r.quad_prog == 0) r.quad_prog = try link(quad_vs, quad_fs_head ++ quad_fs_body);
        r.u_screen_q = c.glGetUniformLocation(r.quad_prog, "u_screen");
        r.u_gamma = c.glGetUniformLocation(r.quad_prog, "u_gamma");
        r.u_screen_m = c.glGetUniformLocation(r.mesh_prog, "u_screen");
        r.u_xform = c.glGetUniformLocation(r.mesh_prog, "u_xform");
        r.u_color = c.glGetUniformLocation(r.mesh_prog, "u_color");
        r.u_grain = c.glGetUniformLocation(r.mesh_prog, "u_grain");
        c.glUseProgram(r.quad_prog);
        c.glUniform1i(c.glGetUniformLocation(r.quad_prog, "u_mask"), 0);
        c.glUniform1i(c.glGetUniformLocation(r.quad_prog, "u_rgba"), 1);
        c.glUniform1i(c.glGetUniformLocation(r.quad_prog, "u_image"), 2);

        c.glGenVertexArrays(1, &r.vao);
        c.glBindVertexArray(r.vao);
        c.glGenBuffers(1, &r.inst_vbo);
        c.glBindBuffer(c.GL_ARRAY_BUFFER, r.inst_vbo);
        const stride: c.GLsizei = @sizeOf(Quad);
        attrib(0, 4, c.GL_FLOAT, false, stride, @offsetOf(Quad, "rect"));
        attrib(1, 4, c.GL_FLOAT, false, stride, @offsetOf(Quad, "uv"));
        attrib(2, 4, c.GL_UNSIGNED_BYTE, true, stride, @offsetOf(Quad, "color"));
        attrib(3, 4, c.GL_UNSIGNED_BYTE, true, stride, @offsetOf(Quad, "bcolor"));
        attrib(4, 4, c.GL_FLOAT, false, stride, @offsetOf(Quad, "params"));

        c.glGenVertexArrays(1, &r.mesh_vao);
        c.glGenBuffers(1, &r.stream_vbo);

        r.mask_tex = makeTex(c.GL_R8, c.GL_RED);
        c.glBindVertexArray(0);
        return r;
    }

    fn hasDualSource() bool {
        var n: c.GLint = 0;
        c.glGetIntegerv(c.GL_NUM_EXTENSIONS, &n);
        var i: c.GLuint = 0;
        while (i < @as(c.GLuint, @intCast(@max(n, 0)))) : (i += 1) {
            const s = c.glGetStringi(c.GL_EXTENSIONS, i);
            if (s != null and std.mem.eql(u8, std.mem.span(@as([*:0]const u8, @ptrCast(s))), "GL_EXT_blend_func_extended")) return true;
        }
        return false;
    }

    fn attrib(loc: c.GLuint, n: c.GLint, ty: c.GLenum, norm: bool, stride: c.GLsizei, off: usize) void {
        c.glEnableVertexAttribArray(loc);
        c.glVertexAttribPointer(loc, n, ty, if (norm) c.GL_TRUE else c.GL_FALSE, stride, @ptrFromInt(off));
        c.glVertexAttribDivisor(loc, 1);
    }

    fn makeTex(internal: c.GLenum, format: c.GLenum) c.GLuint {
        var t: c.GLuint = 0;
        c.glGenTextures(1, &t);
        c.glBindTexture(c.GL_TEXTURE_2D, t);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_LINEAR);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_LINEAR);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_CLAMP_TO_EDGE);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_CLAMP_TO_EDGE);
        c.glPixelStorei(c.GL_UNPACK_ALIGNMENT, 1);
        c.glTexImage2D(c.GL_TEXTURE_2D, 0, @intCast(internal), atlas_size, atlas_size, 0, format, c.GL_UNSIGNED_BYTE, null);
        return t;
    }

    /// Copies changed rows of a CPU atlas to its texture.
    pub fn uploadAtlas(r: *Renderer, rgba: bool, pixels: []const u8, y0: u32, y1: u32) void {
        if (y1 <= y0) return;
        const bpp: usize = if (rgba) 4 else 1;
        if (rgba and r.rgba_tex == 0) r.rgba_tex = makeTex(c.GL_RGBA8, c.GL_RGBA);
        c.glBindTexture(c.GL_TEXTURE_2D, if (rgba) r.rgba_tex else r.mask_tex);
        c.glPixelStorei(c.GL_UNPACK_ALIGNMENT, 1);
        const off = @as(usize, y0) * atlas_size * bpp;
        c.glTexSubImage2D(c.GL_TEXTURE_2D, 0, 0, @intCast(y0), atlas_size, @intCast(y1 - y0), if (rgba) c.GL_RGBA else c.GL_RED, c.GL_UNSIGNED_BYTE, pixels.ptr + off);
    }

    pub fn begin(r: *Renderer, w: u32, h: u32) void {
        r.width = @floatFromInt(@max(w, 1));
        r.height = @floatFromInt(@max(h, 1));
        r.quads.clearRetainingCapacity();
        r.stream.clearRetainingCapacity();
        r.cmds.clearRetainingCapacity();
        r.image = 0;
        r.bound = null;
    }

    fn pushQuad(r: *Renderer, q: Quad, image: c.GLuint) void {
        const idx: u32 = @intCast(r.quads.items.len);
        r.quads.append(r.gpa, q) catch return;
        if (r.cmds.items.len > 0) {
            const last = &r.cmds.items[r.cmds.items.len - 1];
            if (last.* == .quads and last.quads.image == image and last.quads.start + last.quads.count == idx) {
                last.quads.count += 1;
                return;
            }
        }
        r.cmds.append(r.gpa, .{ .quads = .{ .start = idx, .count = 1, .image = image } }) catch {};
    }

    pub fn rect(r: *Renderer, x: f32, y: f32, w: f32, h: f32, col: Color, radius: f32) void {
        if (col.a <= 0) return;
        if (r.svg) |s| s.rect(x, y, w, h, col, radius, null, 0);
        if (r.vec) |v| v.rect(x, y, w, h, col, radius, null, 0);
        r.pushQuad(.{ .rect = .{ x, y, w, h }, .color = col.pack(), .params = .{ radius, 0, 0, 0 } }, 0);
    }

    pub fn rectR(r: *Renderer, rc: Rect, col: Color, radius: f32) void {
        r.rect(rc.x, rc.y, rc.w, rc.h, col, radius);
    }

    pub fn border(r: *Renderer, rc: Rect, fill: Color, line: Color, width: f32, radius: f32) void {
        if (r.svg) |s| s.rect(rc.x, rc.y, rc.w, rc.h, fill, radius, line, width);
        if (r.vec) |v| v.rect(rc.x, rc.y, rc.w, rc.h, fill, radius, line, width);
        r.pushQuad(.{ .rect = .{ rc.x, rc.y, rc.w, rc.h }, .color = fill.pack(), .bcolor = line.pack(), .params = .{ radius, width, 0, 0 } }, 0);
    }

    pub fn shadow(r: *Renderer, rc: Rect, col: Color, radius: f32, blur: f32) void {
        r.pushQuad(.{ .rect = .{ rc.x, rc.y, rc.w, rc.h }, .color = col.pack(), .params = .{ radius, 0, 3, blur } }, 0);
    }

    pub fn glyph(r: *Renderer, x: f32, y: f32, w: f32, h: f32, uv: [4]f32, col: Color, look: enum { mask, lcd, rgba }) void {
        r.pushQuad(.{ .rect = .{ x, y, w, h }, .uv = uv, .color = col.pack(), .params = .{ 0, 0, switch (look) {
            .mask => 1,
            .rgba => 2,
            .lcd => 5,
        }, 0 } }, 0);
    }

    pub fn imageQuadPx(r: *Renderer, rc: Rect, tex: c.GLuint, pw: u32, ph: u32, radius: f32, opacity: f32) void {
        if (r.vec) |v| {
            if (readTexture(r.gpa, tex, pw, ph)) |px| {
                defer r.gpa.free(px);
                v.image(rc.x, rc.y, rc.w, rc.h, px, pw, ph, radius, opacity);
            } else |_| {}
            return;
        }
        r.imageQuad(rc, tex, radius, opacity);
    }

    pub fn imageQuad(r: *Renderer, rc: Rect, tex: c.GLuint, radius: f32, opacity: f32) void {
        r.pushQuad(.{ .rect = .{ rc.x, rc.y, rc.w, rc.h }, .uv = .{ 0, 0, 1, 1 }, .color = .{ 255, 255, 255, @intFromFloat(@round(std.math.clamp(opacity, 0, 1) * 255)) }, .params = .{ radius, 0, 4, 0 } }, tex);
    }

    pub fn mesh(r: *Renderer, m: *const Mesh, tx: f32, ty: f32, scale: f32, col: Color, fill: Fill) void {
        if (m.count == 0) return;
        const p = col.pack();
        r.cmds.append(r.gpa, .{ .mesh = .{ .vbo = m.vbo, .count = m.count, .xform = .{ tx, ty, scale }, .color = .{
            @as(f32, @floatFromInt(p[0])) / 255, @as(f32, @floatFromInt(p[1])) / 255,
            @as(f32, @floatFromInt(p[2])) / 255, @as(f32, @floatFromInt(p[3])) / 255,
        }, .fill = fill } }) catch {};
    }

    /// Vertices uploaded this frame (the stroke being drawn right now).
    pub fn streamLines(r: *Renderer, verts: []const [2]f32, col: Color) void {
        if (verts.len < 2) return;
        if (r.svg) |s| {
            var k: usize = 0;
            while (k + 1 < verts.len) : (k += 2) s.print("<line x1=\"{d:.2}\" y1=\"{d:.2}\" x2=\"{d:.2}\" y2=\"{d:.2}\" stroke-width=\"1\"", .{ verts[k][0], verts[k][1], verts[k + 1][0], verts[k + 1][1] });
        }
        const start: u32 = @intCast(r.stream.items.len);
        r.stream.appendSlice(r.gpa, verts) catch return;
        const p = col.pack();
        r.cmds.append(r.gpa, .{ .stream = .{ .start = start, .count = @intCast(verts.len), .xform = .{ 0, 0, 1 }, .color = .{
            @as(f32, @floatFromInt(p[0])) / 255, @as(f32, @floatFromInt(p[1])) / 255,
            @as(f32, @floatFromInt(p[2])) / 255, @as(f32, @floatFromInt(p[3])) / 255,
        }, .fill = .solid, .lines = true } }) catch {};
    }

    pub fn streamMesh(r: *Renderer, verts: []const [2]f32, tx: f32, ty: f32, scale: f32, col: Color, fill: Fill) void {
        if (verts.len == 0) return;
        if (r.svg) |s| s.mesh(verts, tx, ty, scale, col);
        if (r.vec) |v| v.mesh(verts, tx, ty, scale, col);
        const start: u32 = @intCast(r.stream.items.len);
        r.stream.appendSlice(r.gpa, verts) catch return;
        const p = col.pack();
        r.cmds.append(r.gpa, .{ .stream = .{ .start = start, .count = @intCast(verts.len), .xform = .{ tx, ty, scale }, .color = .{
            @as(f32, @floatFromInt(p[0])) / 255, @as(f32, @floatFromInt(p[1])) / 255,
            @as(f32, @floatFromInt(p[2])) / 255, @as(f32, @floatFromInt(p[3])) / 255,
        }, .fill = fill } }) catch {};
    }

    pub fn clip(r: *Renderer, rc_in: ?Rect) void {
        var rc = rc_in;
        if (r.bound) |b| if (rc) |v| {
            const x = @max(b.x, v.x);
            const y = @max(b.y, v.y);
            rc = .{ .x = x, .y = y, .w = @max(0, @min(b.x + b.w, v.x + v.w) - x), .h = @max(0, @min(b.y + b.h, v.y + v.h) - y) };
        } else {
            rc = b;
        };
        if (rc) |v| {
            const x0: i32 = @intFromFloat(@floor(@max(v.x, 0)));
            const y0: i32 = @intFromFloat(@floor(@max(v.y, 0)));
            const x1: i32 = @intFromFloat(@ceil(@min(v.x + v.w, r.width)));
            const y1: i32 = @intFromFloat(@ceil(@min(v.y + v.h, r.height)));
            r.cmds.append(r.gpa, .{ .clip = .{ x0, y0, @max(x1 - x0, 0), @max(y1 - y0, 0) } }) catch {};
        } else r.cmds.append(r.gpa, .{ .clip = null }) catch {};
    }

    /// Draws everything submitted since begin(), in order.
    pub fn flush(r: *Renderer, clear: Color) void {
        const w: c.GLsizei = @intFromFloat(r.width);
        const h: c.GLsizei = @intFromFloat(r.height);
        c.glViewport(0, 0, w, h);
        c.glDisable(c.GL_SCISSOR_TEST);
        c.glDisable(c.GL_STENCIL_TEST);
        c.glClearColor(clear.r, clear.g, clear.b, 1);
        c.glClearStencil(0);
        c.glClear(c.GL_COLOR_BUFFER_BIT | c.GL_STENCIL_BUFFER_BIT);
        c.glEnable(c.GL_BLEND);
        c.glBlendFunc(c.GL_ONE, c.GL_ONE_MINUS_SRC_ALPHA);
        r.marker_ref = 0;

        c.glBindBuffer(c.GL_ARRAY_BUFFER, r.inst_vbo);
        c.glBufferData(c.GL_ARRAY_BUFFER, @intCast(r.quads.items.len * @sizeOf(Quad)), if (r.quads.items.len > 0) r.quads.items.ptr else null, c.GL_STREAM_DRAW);
        c.glBindBuffer(c.GL_ARRAY_BUFFER, r.stream_vbo);
        c.glBufferData(c.GL_ARRAY_BUFFER, @intCast(r.stream.items.len * 8), if (r.stream.items.len > 0) r.stream.items.ptr else null, c.GL_STREAM_DRAW);

        c.glActiveTexture(c.GL_TEXTURE0);
        c.glBindTexture(c.GL_TEXTURE_2D, r.mask_tex);
        c.glActiveTexture(c.GL_TEXTURE1);
        c.glBindTexture(c.GL_TEXTURE_2D, r.rgba_tex);

        var prog: c.GLuint = 0;
        for (r.cmds.items) |cmd| switch (cmd) {
            .clip => |cl| if (cl) |v| {
                c.glEnable(c.GL_SCISSOR_TEST);
                c.glScissor(v[0], h - v[1] - v[3], v[2], v[3]);
            } else c.glDisable(c.GL_SCISSOR_TEST),
            .quads => |q| {
                if (prog != r.quad_prog) {
                    prog = r.quad_prog;
                    c.glUseProgram(prog);
                    c.glUniform2f(r.u_screen_q, r.width, r.height);
                    c.glUniform1f(r.u_gamma, r.gamma);
                    if (r.dual) c.glBlendFunc(c.GL_ONE, gl_one_minus_src1_color);
                    c.glBindVertexArray(r.vao);
                    c.glDisable(c.GL_STENCIL_TEST);
                }
                if (q.image != 0) {
                    c.glActiveTexture(c.GL_TEXTURE2);
                    c.glBindTexture(c.GL_TEXTURE_2D, q.image);
                }
                c.glBindBuffer(c.GL_ARRAY_BUFFER, r.inst_vbo);
                // attribute offsets are fixed; move the base by rebinding pointers
                const stride: c.GLsizei = @sizeOf(Quad);
                const base: usize = @as(usize, q.start) * @sizeOf(Quad);
                c.glVertexAttribPointer(0, 4, c.GL_FLOAT, c.GL_FALSE, stride, @ptrFromInt(base + @offsetOf(Quad, "rect")));
                c.glVertexAttribPointer(1, 4, c.GL_FLOAT, c.GL_FALSE, stride, @ptrFromInt(base + @offsetOf(Quad, "uv")));
                c.glVertexAttribPointer(2, 4, c.GL_UNSIGNED_BYTE, c.GL_TRUE, stride, @ptrFromInt(base + @offsetOf(Quad, "color")));
                c.glVertexAttribPointer(3, 4, c.GL_UNSIGNED_BYTE, c.GL_TRUE, stride, @ptrFromInt(base + @offsetOf(Quad, "bcolor")));
                c.glVertexAttribPointer(4, 4, c.GL_FLOAT, c.GL_FALSE, stride, @ptrFromInt(base + @offsetOf(Quad, "params")));
                c.glDrawArraysInstanced(c.GL_TRIANGLE_STRIP, 0, 4, @intCast(q.count));
            },
            .mesh, .stream => {
                if (prog != r.mesh_prog) {
                    prog = r.mesh_prog;
                    c.glUseProgram(prog);
                    c.glBlendFunc(c.GL_ONE, c.GL_ONE_MINUS_SRC_ALPHA);
                    c.glUniform2f(r.u_screen_m, r.width, r.height);
                    c.glBindVertexArray(r.mesh_vao);
                    c.glEnableVertexAttribArray(0);
                }
                const xf, const col, const fill, const vbo, const first, const count = switch (cmd) {
                    .mesh => |m| .{ m.xform, m.color, m.fill, m.vbo, @as(i32, 0), m.count },
                    .stream => |s| .{ s.xform, s.color, s.fill, r.stream_vbo, @as(i32, @intCast(s.start)), @as(i32, @intCast(s.count)) },
                    else => unreachable,
                };
                c.glBindBuffer(c.GL_ARRAY_BUFFER, vbo);
                c.glVertexAttribPointer(0, 2, c.GL_FLOAT, c.GL_FALSE, 8, null);
                c.glUniform3f(r.u_xform, xf[0], xf[1], xf[2]);
                c.glUniform4f(r.u_color, col[0], col[1], col[2], col[3]);
                c.glUniform1f(r.u_grain, if (fill == .grain) 1 else 0);
                switch (fill) {
                    .multiply => c.glBlendFunc(c.GL_DST_COLOR, c.GL_ONE_MINUS_SRC_ALPHA),
                    .screen => c.glBlendFunc(c.GL_ONE_MINUS_DST_COLOR, c.GL_ONE),
                    .add => c.glBlendFunc(c.GL_ONE, c.GL_ONE),
                    else => c.glBlendFunc(c.GL_ONE, c.GL_ONE_MINUS_SRC_ALPHA),
                }
                if (fill != .solid) {
                    // a highlighter (or pencil) stroke covers each pixel once, however often it crosses itself
                    if (r.marker_ref == 255) {
                        c.glClear(c.GL_STENCIL_BUFFER_BIT);
                        r.marker_ref = 0;
                    }
                    r.marker_ref += 1;
                    c.glEnable(c.GL_STENCIL_TEST);
                    c.glStencilFunc(c.GL_NOTEQUAL, r.marker_ref, 0xff);
                    c.glStencilOp(c.GL_KEEP, c.GL_KEEP, c.GL_REPLACE);
                } else c.glDisable(c.GL_STENCIL_TEST);
                const as_lines = switch (cmd) {
                    .stream => |s| s.lines,
                    else => false,
                };
                c.glDrawArrays(if (as_lines) c.GL_LINES else c.GL_TRIANGLES, first, count);
            },
        };
        c.glDisable(c.GL_STENCIL_TEST);
        c.glDisable(c.GL_SCISSOR_TEST);
        c.glBindVertexArray(0);
    }

    pub fn deinit(r: *Renderer) void {
        r.quads.deinit(r.gpa);
        r.stream.deinit(r.gpa);
        r.cmds.deinit(r.gpa);
    }
};

pub const Svg = struct {
    gpa: std.mem.Allocator,
    out: std.ArrayList(u8) = .empty,

    pub fn deinit(s: *Svg) void {
        s.out.deinit(s.gpa);
    }

    pub fn print(s: *Svg, comptime fmt: []const u8, args: anytype) void {
        s.out.print(s.gpa, fmt, args) catch {};
    }

    fn byte(v: f32) u8 {
        return @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255));
    }

    pub fn paint(s: *Svg, attr: []const u8, col: Color) void {
        if (col.a <= 0) return s.print(" {s}=\"none\"", .{attr});
        s.print(" {s}=\"#{x:0>2}{x:0>2}{x:0>2}\"", .{ attr, byte(col.r), byte(col.g), byte(col.b) });
        if (col.a < 0.999) s.print(" {s}-opacity=\"{d:.3}\"", .{ attr, col.a });
    }

    pub fn rect(s: *Svg, x: f32, y: f32, w: f32, h: f32, fill: Color, radius: f32, line: ?Color, lw: f32) void {
        if (w <= 0 or h <= 0) return;
        const stroked = line != null and lw > 0 and line.?.a > 0;
        if (fill.a <= 0 and !stroked) return;
        const k = if (stroked) lw / 2 else 0;
        const rr = @max(0, @min(radius - k, @min(w, h) / 2 - k));
        s.print("<rect x=\"{d:.2}\" y=\"{d:.2}\" width=\"{d:.2}\" height=\"{d:.2}\" rx=\"{d:.2}\"", .{ x + k, y + k, w - 2 * k, h - 2 * k, rr });
        s.paint("fill", fill);
        if (stroked) {
            s.paint("stroke", line.?);
            s.print(" stroke-width=\"{d:.2}\"", .{lw});
        }
        s.print("/>\n", .{});
    }

    pub fn mesh(s: *Svg, verts: []const [2]f32, tx: f32, ty: f32, k: f32, col: Color) void {
        if (col.a <= 0 or verts.len < 3) return;
        s.print("<path d=\"", .{});
        var i: usize = 0;
        while (i + 2 < verts.len) : (i += 3) {
            var a = verts[i];
            var b = verts[i + 1];
            const cc = verts[i + 2];
            const cross = (b[0] - a[0]) * (cc[1] - a[1]) - (b[1] - a[1]) * (cc[0] - a[0]);
            if (@abs(cross) < 1e-6) continue;
            if (cross < 0) std.mem.swap([2]f32, &a, &b);
            s.print("M{d:.2} {d:.2}L{d:.2} {d:.2}L{d:.2} {d:.2}Z", .{ tx + a[0] * k, ty + a[1] * k, tx + b[0] * k, ty + b[1] * k, tx + cc[0] * k, ty + cc[1] * k });
        }
        s.print("\"", .{});
        s.paint("fill", col);
        s.print("/>\n", .{});
    }

    pub fn text(s: *Svg, str: []const u8, x: f32, y: f32, size: f32, col: Color, weight: u16, alignment: f32) void {
        const anchor = if (alignment > 0.75) "end" else if (alignment > 0.25) "middle" else "start";
        s.print("<text x=\"{d:.2}\" y=\"{d:.2}\" font-family=\"Inter, sans-serif\" font-style=\"normal\" font-size=\"{d:.2}\" font-weight=\"{d}\" text-anchor=\"{s}\"", .{ x, y, size, weight, anchor });
        s.paint("fill", col);
        s.print(">", .{});
        for (str) |ch| switch (ch) {
            '<' => s.print("&lt;", .{}),
            '>' => s.print("&gt;", .{}),
            '&' => s.print("&amp;", .{}),
            '"' => s.print("&quot;", .{}),
            else => s.out.append(s.gpa, ch) catch {},
        };
        s.print("</text>\n", .{});
    }
};

/// Offscreen target for `lekha --render`: a 4x MSAA framebuffer resolved into a plain one.
pub const Offscreen = struct {
    msaa_fbo: c.GLuint = 0,
    msaa_color: c.GLuint = 0,
    msaa_stencil: c.GLuint = 0,
    fbo: c.GLuint = 0,
    color: c.GLuint = 0,
    w: i32,
    h: i32,

    pub fn init(w: i32, h: i32) Offscreen {
        var o: Offscreen = .{ .w = w, .h = h };
        var max_samples: c.GLint = 0;
        c.glGetIntegerv(c.GL_MAX_SAMPLES, &max_samples);
        const samples: c.GLint = @min(4, max_samples);
        c.glGenFramebuffers(1, &o.msaa_fbo);
        c.glBindFramebuffer(c.GL_FRAMEBUFFER, o.msaa_fbo);
        c.glGenRenderbuffers(1, &o.msaa_color);
        c.glBindRenderbuffer(c.GL_RENDERBUFFER, o.msaa_color);
        c.glRenderbufferStorageMultisample(c.GL_RENDERBUFFER, samples, c.GL_RGBA8, w, h);
        c.glFramebufferRenderbuffer(c.GL_FRAMEBUFFER, c.GL_COLOR_ATTACHMENT0, c.GL_RENDERBUFFER, o.msaa_color);
        c.glGenRenderbuffers(1, &o.msaa_stencil);
        c.glBindRenderbuffer(c.GL_RENDERBUFFER, o.msaa_stencil);
        c.glRenderbufferStorageMultisample(c.GL_RENDERBUFFER, samples, c.GL_DEPTH24_STENCIL8, w, h);
        c.glFramebufferRenderbuffer(c.GL_FRAMEBUFFER, c.GL_DEPTH_STENCIL_ATTACHMENT, c.GL_RENDERBUFFER, o.msaa_stencil);
        c.glGenFramebuffers(1, &o.fbo);
        c.glBindFramebuffer(c.GL_FRAMEBUFFER, o.fbo);
        c.glGenRenderbuffers(1, &o.color);
        c.glBindRenderbuffer(c.GL_RENDERBUFFER, o.color);
        c.glRenderbufferStorage(c.GL_RENDERBUFFER, c.GL_RGBA8, w, h);
        c.glFramebufferRenderbuffer(c.GL_FRAMEBUFFER, c.GL_COLOR_ATTACHMENT0, c.GL_RENDERBUFFER, o.color);
        c.glBindFramebuffer(c.GL_FRAMEBUFFER, o.msaa_fbo);
        return o;
    }

    pub fn deinit(o: *Offscreen) void {
        c.glDeleteFramebuffers(1, &o.msaa_fbo);
        c.glDeleteFramebuffers(1, &o.fbo);
        c.glDeleteRenderbuffers(1, &o.msaa_color);
        c.glDeleteRenderbuffers(1, &o.msaa_stencil);
        c.glDeleteRenderbuffers(1, &o.color);
    }

    /// Resolves the samples and returns top-down RGBA rows.
    pub fn read(o: *Offscreen, gpa: std.mem.Allocator) ![]u8 {
        c.glBindFramebuffer(c.GL_READ_FRAMEBUFFER, o.msaa_fbo);
        c.glBindFramebuffer(c.GL_DRAW_FRAMEBUFFER, o.fbo);
        c.glBlitFramebuffer(0, 0, o.w, o.h, 0, 0, o.w, o.h, c.GL_COLOR_BUFFER_BIT, c.GL_NEAREST);
        c.glBindFramebuffer(c.GL_READ_FRAMEBUFFER, o.fbo);
        const stride: usize = @as(usize, @intCast(o.w)) * 4;
        const px = try gpa.alloc(u8, stride * @as(usize, @intCast(o.h)));
        c.glPixelStorei(c.GL_PACK_ALIGNMENT, 1);
        c.glReadPixels(0, 0, o.w, o.h, c.GL_RGBA, c.GL_UNSIGNED_BYTE, px.ptr);
        // GL rows are bottom-up
        const tmp = try gpa.alloc(u8, stride);
        defer gpa.free(tmp);
        var y: usize = 0;
        const hh: usize = @intCast(o.h);
        while (y < hh / 2) : (y += 1) {
            const a = px[y * stride ..][0..stride];
            const b = px[(hh - 1 - y) * stride ..][0..stride];
            @memcpy(tmp, a);
            @memcpy(a, b);
            @memcpy(b, tmp);
        }
        c.glBindFramebuffer(c.GL_FRAMEBUFFER, o.msaa_fbo);
        return px;
    }
};

pub fn readTexture(gpa: std.mem.Allocator, tex: c.GLuint, w: u32, h: u32) ![]u8 {
    if (tex == 0 or w == 0 or h == 0) return error.Empty;
    var prev: c.GLint = 0;
    c.glGetIntegerv(c.GL_FRAMEBUFFER_BINDING, &prev);
    var fbo: c.GLuint = 0;
    c.glGenFramebuffers(1, &fbo);
    defer c.glDeleteFramebuffers(1, &fbo);
    c.glBindFramebuffer(c.GL_FRAMEBUFFER, fbo);
    defer c.glBindFramebuffer(c.GL_FRAMEBUFFER, @intCast(prev));
    c.glFramebufferTexture2D(c.GL_FRAMEBUFFER, c.GL_COLOR_ATTACHMENT0, c.GL_TEXTURE_2D, tex, 0);
    if (c.glCheckFramebufferStatus(c.GL_FRAMEBUFFER) != c.GL_FRAMEBUFFER_COMPLETE) return error.Fbo;
    const px = try gpa.alloc(u8, @as(usize, w) * h * 4);
    c.glPixelStorei(c.GL_PACK_ALIGNMENT, 1);
    c.glReadPixels(0, 0, @intCast(w), @intCast(h), c.GL_RGBA, c.GL_UNSIGNED_BYTE, px.ptr);
    return px;
}
