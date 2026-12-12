//! lekha: notes with typed text, ink and diagrams on one page.
//! Native Wayland client, OpenGL ES 3 renderer, FreeType + HarfBuzz text.
//! Build: zig build -Doptimize=ReleaseFast   (Zig 0.17.1)
const std = @import("std");

/// System libraries, found through pkg-config.
const libs = [_][]const u8{
    "wayland-client", "wayland-egl", "egl",    "glesv2", "freetype2", "harfbuzz",
    "xkbcommon",      "fontconfig",  "libpng", "zlib",   "icu-uc",
};

/// Wayland protocols the client speaks, relative to wayland-protocols' pkgdatadir.
const protocols = [_][]const u8{
    "stable/xdg-shell/xdg-shell.xml",
    "stable/tablet/tablet-v2.xml",
    "stable/viewporter/viewporter.xml",
    "staging/fractional-scale/fractional-scale-v1.xml",
    "staging/cursor-shape/cursor-shape-v1.xml",
    "unstable/xdg-decoration/xdg-decoration-unstable-v1.xml",
    "unstable/text-input/text-input-unstable-v3.xml",
    "unstable/pointer-gestures/pointer-gestures-unstable-v1.xml",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const pkgdata = std.mem.trim(u8, b.run(&.{ "pkg-config", "--variable=pkgdatadir", "wayland-protocols" }), " \n");

    // wayland-scanner writes a header and the interface tables for every protocol
    const gen = b.addWriteFiles();
    var headers: std.ArrayList(u8) = .empty;
    const code = b.allocator.alloc(std.Build.LazyPath, protocols.len) catch @panic("oom");
    for (protocols, 0..) |p, i| {
        const xml = b.fmt("{s}/{s}", .{ pkgdata, p });
        const base = std.fs.path.stem(p);
        const hdr = b.addSystemCommand(&.{ "wayland-scanner", "client-header", xml });
        const hdr_out = hdr.addOutputFileArg(b.fmt("{s}-client.h", .{base}));
        _ = gen.addCopyFile(hdr_out, b.fmt("{s}-client.h", .{base}));
        const src = b.addSystemCommand(&.{ "wayland-scanner", "private-code", xml });
        code[i] = src.addOutputFileArg(b.fmt("{s}.c", .{base}));
        headers.appendSlice(b.allocator, b.fmt("#include \"{s}-client.h\"\n", .{base})) catch @panic("oom");
    }
    const proto_h = gen.add("protocols.h", headers.items);

    const tc = b.addTranslateC(.{ .root_source_file = b.path("src/c/c.h"), .target = target, .optimize = optimize });
    tc.addIncludePath(proto_h.dirname());
    for (libs) |l| tc.linkSystemLibrary(l, .{});

    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    mod.addImport("c", tc.createModule());
    mod.addAnonymousImport("math_font", .{ .root_source_file = b.path("assets/fonts/STIXTwoMath-Regular.otf") });
    mod.addIncludePath(proto_h.dirname());
    for (code) |c| mod.addCSourceFile(.{ .file = c, .flags = &.{"-std=c11"} });
    mod.addCSourceFile(.{ .file = b.path("src/c/icu.c"), .flags = &.{"-std=c11"} });
    for (libs) |l| mod.linkSystemLibrary(l, .{});

    const exe = b.addExecutable(.{ .name = "lekha", .root_module = mod });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    b.step("run", "Run lekha").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = mod });
    b.step("test", "Unit tests").dependOn(&b.addRunArtifact(tests).step);
}
