const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("image.zig");
const charsets = @import("charsets.zig");
const Rgba = img.Rgba;
const Frame = img.Frame;
const CharsetKind = charsets.CharsetKind;
const NerdGlyphs = charsets.NerdGlyphs;

pub const ColorMode = enum {
    none,
    ansi16,
    ansi256,
    truecolor,

    pub fn fromString(s: []const u8) ?ColorMode {
        if (std.mem.eql(u8, s, "none") or std.mem.eql(u8, s, "mono")) return .none;
        if (std.mem.eql(u8, s, "16") or std.mem.eql(u8, s, "ansi16")) return .ansi16;
        if (std.mem.eql(u8, s, "256") or std.mem.eql(u8, s, "ansi256")) return .ansi256;
        if (std.mem.eql(u8, s, "truecolor") or std.mem.eql(u8, s, "24bit") or std.mem.eql(u8, s, "rgb")) return .truecolor;
        return null;
    }
};

pub const RenderOptions = struct {
    width: u32 = 80,
    height: u32 = 0, // 0 = auto preserving aspect ratio
    aspect_ratio: f32 = 0.5, // terminal character width/height ratio (~0.5)
    charset: CharsetKind = .standard,
    custom_glyphs: ?[]const []const u8 = null,
    color: ColorMode = .truecolor,
    invert: bool = false,
    contrast: f32 = 1.0,
    brightness: f32 = 0.0, // -1.0 .. 1.0
    threshold: f32 = 0.5, // for braille / quarter / nerd shape detection
    dither: bool = false,
    edge_overlay: bool = false,
    edge_threshold: f32 = 0.28,
    bg_color: ?Rgba = Rgba.black, // null = skip transparent cells
    alpha_cutoff: u8 = 24,
};

pub const Dimensions = struct {
    cols: u32,
    rows: u32,
};

pub fn computeTargetDimensions(src_w: u32, src_h: u32, opts: RenderOptions) Dimensions {
    const cols: u32 = @max(1, opts.width);
    if (opts.height > 0) {
        return .{ .cols = cols, .rows = @max(1, opts.height) };
    }
    const sw = @as(f32, @floatFromInt(@max(1, src_w)));
    const sh = @as(f32, @floatFromInt(@max(1, src_h)));
    const rows_f = (@as(f32, @floatFromInt(cols)) * (sh / sw) * opts.aspect_ratio);
    return .{
        .cols = cols,
        .rows = @max(1, @as(u32, @intFromFloat(@round(rows_f)))),
    };
}

/// Render a single frame to ANSI/UTF-8 text written into `writer`.
pub fn renderFrame(
    allocator: Allocator,
    frame: Frame,
    opts: RenderOptions,
    writer: *std.Io.Writer,
) !void {
    const dims = computeTargetDimensions(frame.width, frame.height, opts);
    switch (opts.charset) {
        .halfblock => try renderHalfblock(allocator, frame, dims, opts, writer),
        .braille => try renderBraille(allocator, frame, dims, opts, writer),
        .quarter => try renderQuarter(allocator, frame, dims, opts, writer),
        .nerd => try renderNerdShape(allocator, frame, dims, opts, writer),
        else => try renderRamp(allocator, frame, dims, opts, writer),
    }
}

/// Render a Nerd Font info banner above the art (e.g. `󰋩 PNG  1200×800  80×24  nf`)
pub fn renderNerdBanner(
    writer: *std.Io.Writer,
    format: img.Format,
    src_w: u32,
    src_h: u32,
    dims: Dimensions,
    frame_count: usize,
    charset: CharsetKind,
    color: ColorMode,
) !void {
    const is_color = color != .none;
    if (is_color) try writer.writeAll("\x1b[1;36m");
    try writer.print("{s} {s}", .{ format.nerdIcon(), format.name() });
    if (is_color) try writer.writeAll("\x1b[0m\x1b[2m");
    try writer.print("  \u{F0379} {d}×{d}  \u{F0644} {d}×{d}  \u{F05BC} {s}", .{
        src_w,
        src_h,
        dims.cols,
        dims.rows,
        @tagName(charset),
    });
    if (frame_count > 1) {
        try writer.print("  \u{F0954} {d}f", .{frame_count});
    }
    if (is_color) try writer.writeAll("\x1b[0m");
    try writer.writeByte('\n');
}

// ============================================================================
// Standard / Nerd Ramp Renderer (with optional Dithering & Sobel Edge Overlay)
// ============================================================================

fn renderRamp(
    allocator: Allocator,
    frame: Frame,
    dims: Dimensions,
    opts: RenderOptions,
    writer: *std.Io.Writer,
) !void {
    const ramp = if (opts.charset == .custom)
        (opts.custom_glyphs orelse charsets.standard_ramp)
    else
        (charsets.getRamp(opts.charset) orelse charsets.standard_ramp);

    if (ramp.len == 0) return;

    const sampled = try img.resizeFrame(allocator, frame.pixels, frame.width, frame.height, dims.cols, dims.rows);
    defer allocator.free(sampled);

    const n = @as(usize, dims.cols) * @as(usize, dims.rows);
    const lums = try allocator.alloc(f32, n);
    defer allocator.free(lums);

    for (0..n) |i| {
        const p = resolvePixel(sampled[i], opts.bg_color);
        lums[i] = adjustLuma(p.luminance(), opts);
    }

    if (opts.dither) {
        applyFloydSteinbergLevels(lums, dims.cols, dims.rows, ramp.len);
    }

    const use_nerd_edges = (opts.charset == .nerd_circles or
        opts.charset == .nerd_pixel or
        opts.charset == .nerd_icons or
        opts.charset == .nerd_dev);

    for (0..dims.rows) |y| {
        for (0..dims.cols) |x| {
            const idx = y * dims.cols + x;
            const raw_p = sampled[idx];
            if (opts.bg_color == null and raw_p.a < opts.alpha_cutoff) {
                try writer.writeByte(' ');
                continue;
            }
            const p = resolvePixel(raw_p, opts.bg_color);

            var glyph: []const u8 = undefined;
            if (opts.edge_overlay) {
                if (detectEdgeGlyph(lums, dims.cols, dims.rows, x, y, opts.edge_threshold, use_nerd_edges)) |eg| {
                    glyph = eg;
                } else {
                    glyph = mapLumaToGlyph(lums[idx], ramp);
                }
            } else {
                glyph = mapLumaToGlyph(lums[idx], ramp);
            }

            try writeColoredGlyph(writer, opts.color, p, glyph);
        }
        try finishLine(writer, opts.color);
    }
}

fn mapLumaToGlyph(luma: f32, ramp: []const []const u8) []const u8 {
    const clamped = std.math.clamp(luma, 0.0, 1.0);
    const idx: usize = @intFromFloat(@round(clamped * @as(f32, @floatFromInt(ramp.len - 1))));
    return ramp[@min(ramp.len - 1, idx)];
}

// ============================================================================
// High-Res Halfblock Renderer (2x vertical resolution, FG + BG)
// ============================================================================

fn renderHalfblock(
    allocator: Allocator,
    frame: Frame,
    dims: Dimensions,
    opts: RenderOptions,
    writer: *std.Io.Writer,
) !void {
    const sub_h = dims.rows * 2;
    const sampled = try img.resizeFrame(allocator, frame.pixels, frame.width, frame.height, dims.cols, sub_h);
    defer allocator.free(sampled);

    for (0..dims.rows) |y| {
        const top_row = (y * 2) * dims.cols;
        const bot_row = (y * 2 + 1) * dims.cols;

        for (0..dims.cols) |x| {
            const raw_top = sampled[top_row + x];
            const raw_bot = sampled[bot_row + x];
            const top_vis = opts.bg_color != null or raw_top.a >= opts.alpha_cutoff;
            const bot_vis = opts.bg_color != null or raw_bot.a >= opts.alpha_cutoff;

            if (!top_vis and !bot_vis) {
                if (opts.color != .none) try writer.writeAll("\x1b[0m");
                try writer.writeByte(' ');
                continue;
            }

            const top_c = adjustColor(resolvePixel(raw_top, opts.bg_color), opts);
            const bot_c = adjustColor(resolvePixel(raw_bot, opts.bg_color), opts);

            if (opts.color == .none) {
                if (!top_vis) {
                    try writer.writeAll(if (bot_c.luminance() >= 0.25) "▄" else " ");
                } else if (!bot_vis) {
                    try writer.writeAll(if (top_c.luminance() >= 0.25) "▀" else " ");
                } else {
                    const avg = (top_c.luminance() + bot_c.luminance()) * 0.5;
                    try writer.writeAll(mapLumaToGlyph(avg, charsets.blocks_ramp));
                }
            } else if (!top_vis) {
                try writeFgColor(writer, opts.color, bot_c);
                try writer.writeAll("\x1b[49m▄");
            } else if (!bot_vis) {
                try writeFgColor(writer, opts.color, top_c);
                try writer.writeAll("\x1b[49m▀");
            } else {
                try writeFgColor(writer, opts.color, top_c);
                try writeBgColor(writer, opts.color, bot_c);
                try writer.writeAll("▀");
            }
        }
        try finishLine(writer, opts.color);
    }
}

// ============================================================================
// Quarter-Block Renderer (2x2 subpixels per cell)
// ============================================================================

fn renderQuarter(
    allocator: Allocator,
    frame: Frame,
    dims: Dimensions,
    opts: RenderOptions,
    writer: *std.Io.Writer,
) !void {
    const sub_w = dims.cols * 2;
    const sub_h = dims.rows * 2;
    const sampled = try img.resizeFrame(allocator, frame.pixels, frame.width, frame.height, sub_w, sub_h);
    defer allocator.free(sampled);

    const lums = try allocator.alloc(f32, @as(usize, sub_w) * @as(usize, sub_h));
    defer allocator.free(lums);

    for (0..lums.len) |i| {
        const p = resolvePixel(sampled[i], opts.bg_color);
        lums[i] = adjustLuma(p.luminance(), opts);
    }
    if (opts.dither) {
        applyFloydSteinbergBinary(lums, sub_w, sub_h, opts.threshold);
    }

    for (0..dims.rows) |y| {
        const y0 = y * 2;
        const y1 = y0 + 1;
        for (0..dims.cols) |x| {
            const x0 = x * 2;
            const x1 = x0 + 1;

            const i_tl = y0 * sub_w + x0;
            const i_tr = y0 * sub_w + x1;
            const i_bl = y1 * sub_w + x0;
            const i_br = y1 * sub_w + x1;

            if (opts.bg_color == null and
                sampled[i_tl].a < opts.alpha_cutoff and
                sampled[i_tr].a < opts.alpha_cutoff and
                sampled[i_bl].a < opts.alpha_cutoff and
                sampled[i_br].a < opts.alpha_cutoff)
            {
                try writer.writeByte(' ');
                continue;
            }

            var mask: u4 = 0;
            if (lums[i_tl] >= opts.threshold) mask |= 1;
            if (lums[i_tr] >= opts.threshold) mask |= 2;
            if (lums[i_bl] >= opts.threshold) mask |= 4;
            if (lums[i_br] >= opts.threshold) mask |= 8;

            const avg_col = average4(
                resolvePixel(sampled[i_tl], opts.bg_color),
                resolvePixel(sampled[i_tr], opts.bg_color),
                resolvePixel(sampled[i_bl], opts.bg_color),
                resolvePixel(sampled[i_br], opts.bg_color),
            );
            try writeColoredGlyph(writer, opts.color, avg_col, charsets.quarter_blocks[mask]);
        }
        try finishLine(writer, opts.color);
    }
}

// ============================================================================
// Braille Renderer (2x4 subpixels per cell -> 8x resolution!)
// ============================================================================

fn renderBraille(
    allocator: Allocator,
    frame: Frame,
    dims: Dimensions,
    opts: RenderOptions,
    writer: *std.Io.Writer,
) !void {
    const sub_w = dims.cols * 2;
    const sub_h = dims.rows * 4;
    const sampled = try img.resizeFrame(allocator, frame.pixels, frame.width, frame.height, sub_w, sub_h);
    defer allocator.free(sampled);

    const lums = try allocator.alloc(f32, @as(usize, sub_w) * @as(usize, sub_h));
    defer allocator.free(lums);

    for (0..lums.len) |i| {
        const p = resolvePixel(sampled[i], opts.bg_color);
        lums[i] = adjustLuma(p.luminance(), opts);
    }
    if (opts.dither) {
        applyFloydSteinbergBinary(lums, sub_w, sub_h, opts.threshold);
    }

    const dot_bits = [4][2]u8{
        .{ 0x01, 0x08 },
        .{ 0x02, 0x10 },
        .{ 0x04, 0x20 },
        .{ 0x40, 0x80 },
    };

    var utf8_buf: [4]u8 = undefined;

    for (0..dims.rows) |y| {
        for (0..dims.cols) |x| {
            var mask: u8 = 0;
            var sum_r: u32 = 0;
            var sum_g: u32 = 0;
            var sum_b: u32 = 0;
            var vis_count: u32 = 0;

            for (0..4) |dy| {
                const sy = y * 4 + dy;
                for (0..2) |dx| {
                    const sx = x * 2 + dx;
                    const idx = sy * sub_w + sx;
                    const raw_p = sampled[idx];
                    if (opts.bg_color != null or raw_p.a >= opts.alpha_cutoff) {
                        vis_count += 1;
                    }
                    const p = resolvePixel(raw_p, opts.bg_color);
                    sum_r += p.r;
                    sum_g += p.g;
                    sum_b += p.b;
                    if (lums[idx] >= opts.threshold) {
                        mask |= dot_bits[dy][dx];
                    }
                }
            }

            if (vis_count == 0) {
                try writer.writeByte(' ');
                continue;
            }

            const cp: u21 = 0x2800 + @as(u21, mask);
            const len = std.unicode.utf8Encode(cp, &utf8_buf) catch 1;
            const avg_col = Rgba{
                .r = @intCast(sum_r / 8),
                .g = @intCast(sum_g / 8),
                .b = @intCast(sum_b / 8),
                .a = 255,
            };
            try writeColoredGlyph(writer, opts.color, avg_col, utf8_buf[0..len]);
        }
        try finishLine(writer, opts.color);
    }
}

// ============================================================================
// Shape-Aware Nerd Font Renderer (Powerline Diagonals + Geometric + Pixel)
// ============================================================================

fn renderNerdShape(
    allocator: Allocator,
    frame: Frame,
    dims: Dimensions,
    opts: RenderOptions,
    writer: *std.Io.Writer,
) !void {
    const sub_w = dims.cols * 2;
    const sub_h = dims.rows * 2;
    const sampled = try img.resizeFrame(allocator, frame.pixels, frame.width, frame.height, sub_w, sub_h);
    defer allocator.free(sampled);

    for (0..dims.rows) |y| {
        const y0 = y * 2;
        const y1 = y0 + 1;
        for (0..dims.cols) |x| {
            const x0 = x * 2;
            const x1 = x0 + 1;

            const p_tl = sampled[y0 * sub_w + x0];
            const p_tr = sampled[y0 * sub_w + x1];
            const p_bl = sampled[y1 * sub_w + x0];
            const p_br = sampled[y1 * sub_w + x1];

            if (opts.bg_color == null and
                p_tl.a < opts.alpha_cutoff and
                p_tr.a < opts.alpha_cutoff and
                p_bl.a < opts.alpha_cutoff and
                p_br.a < opts.alpha_cutoff)
            {
                try writer.writeByte(' ');
                continue;
            }

            const c_tl = resolvePixel(p_tl, opts.bg_color);
            const c_tr = resolvePixel(p_tr, opts.bg_color);
            const c_bl = resolvePixel(p_bl, opts.bg_color);
            const c_br = resolvePixel(p_br, opts.bg_color);

            const l_tl = adjustLuma(c_tl.luminance(), opts);
            const l_tr = adjustLuma(c_tr.luminance(), opts);
            const l_bl = adjustLuma(c_bl.luminance(), opts);
            const l_br = adjustLuma(c_br.luminance(), opts);

            const l_avg = (l_tl + l_tr + l_bl + l_br) * 0.25;
            const l_min = @min(@min(l_tl, l_tr), @min(l_bl, l_br));
            const l_max = @max(@max(l_tl, l_tr), @max(l_bl, l_br));
            const spread = l_max - l_min;

            var glyph: []const u8 = NerdGlyphs.space;

            if (spread < 0.18) {
                // Smooth region -> use Nerd pixel/shade density ramp
                if (l_avg < 0.08) {
                    glyph = NerdGlyphs.space;
                } else if (l_avg < 0.20) {
                    glyph = "\u{E0C7}"; //  small mirrored pixel fade
                } else if (l_avg < 0.34) {
                    glyph = NerdGlyphs.shade_light;
                } else if (l_avg < 0.50) {
                    glyph = NerdGlyphs.pixel_sm; // 
                } else if (l_avg < 0.66) {
                    glyph = NerdGlyphs.shade_med;
                } else if (l_avg < 0.82) {
                    glyph = NerdGlyphs.shade_dark;
                } else {
                    glyph = NerdGlyphs.full;
                }
            } else {
                // Sharp edge / corner -> match 2x2 mask to Powerline diagonals & quadrants!
                const mid = (l_min + l_max) * 0.5;
                var mask: u4 = 0;
                if (l_tl >= mid) mask |= 1;
                if (l_tr >= mid) mask |= 2;
                if (l_bl >= mid) mask |= 4;
                if (l_br >= mid) mask |= 8;

                // 3-corner patterns map naturally to Powerline 45° diagonal wedges!
                // Note: Powerline wedges fill the named triangle side:
                //  (E0B8): bottom-left triangle,  (E0BA): bottom-right triangle
                //  (E0BC): top-left triangle,     (E0BE): top-right triangle
                glyph = switch (mask) {
                    0b0000 => NerdGlyphs.space,
                    0b1111 => NerdGlyphs.full,
                    // 3 filled -> diagonal wedge covering the heavy side, or 3/4 block
                    0b1101 => NerdGlyphs.tri_bl, // TL+BL+BR filled -> bottom-left wedge 
                    0b1110 => NerdGlyphs.tri_br, // TR+BL+BR filled -> bottom-right wedge 
                    0b0111 => NerdGlyphs.tri_tl, // TL+TR+BL filled -> top-left wedge 
                    0b1011 => NerdGlyphs.tri_tr, // TL+TR+BR filled -> top-right wedge 
                    // Single corner -> clean quadrant
                    0b0100 => "▖",
                    0b1000 => "▗",
                    0b0001 => "▘",
                    0b0010 => "▝",
                    // Clean halves & diagonals
                    0b0011 => "▀",
                    0b1100 => "▄",
                    0b0101 => "▌",
                    0b1010 => "▐",
                    0b0110 => "▞",
                    0b1001 => "▚",
                };
            }

            // Pick foreground color from the brightest/representative subpixels so colors stay vivid
            const fg_col = dominantColor(c_tl, c_tr, c_bl, c_br, l_tl, l_tr, l_bl, l_br);
            try writeColoredGlyph(writer, opts.color, fg_col, glyph);
        }
        try finishLine(writer, opts.color);
    }
}

fn dominantColor(
    c0: Rgba,
    c1: Rgba,
    c2: Rgba,
    c3: Rgba,
    l0: f32,
    l1: f32,
    l2: f32,
    l3: f32,
) Rgba {
    const mid = (@min(@min(l0, l1), @min(l2, l3)) + @max(@max(l0, l1), @max(l2, l3))) * 0.5;
    var sr: u32 = 0;
    var sg: u32 = 0;
    var sb: u32 = 0;
    var cnt: u32 = 0;
    const cols = [4]Rgba{ c0, c1, c2, c3 };
    const ls = [4]f32{ l0, l1, l2, l3 };
    for (0..4) |i| {
        if (ls[i] >= mid) {
            sr += cols[i].r;
            sg += cols[i].g;
            sb += cols[i].b;
            cnt += 1;
        }
    }
    if (cnt == 0) return average4(c0, c1, c2, c3);
    return .{
        .r = @intCast(sr / cnt),
        .g = @intCast(sg / cnt),
        .b = @intCast(sb / cnt),
        .a = 255,
    };
}

// ============================================================================
// Image Processing Helpers (Dithering, Sobel Edge, Color Mapping)
// ============================================================================

fn resolvePixel(p: Rgba, bg: ?Rgba) Rgba {
    if (bg) |b| return p.flattenOn(b);
    return p;
}

fn adjustLuma(l: f32, opts: RenderOptions) f32 {
    var v = if (opts.invert) 1.0 - l else l;
    v = (v - 0.5) * opts.contrast + 0.5 + opts.brightness;
    return std.math.clamp(v, 0.0, 1.0);
}

fn adjustColor(c: Rgba, opts: RenderOptions) Rgba {
    if (opts.contrast == 1.0 and opts.brightness == 0.0 and !opts.invert) return c;
    var r = @as(f32, @floatFromInt(c.r)) / 255.0;
    var g = @as(f32, @floatFromInt(c.g)) / 255.0;
    var b = @as(f32, @floatFromInt(c.b)) / 255.0;
    if (opts.invert) {
        r = 1.0 - r;
        g = 1.0 - g;
        b = 1.0 - b;
    }
    r = (r - 0.5) * opts.contrast + 0.5 + opts.brightness;
    g = (g - 0.5) * opts.contrast + 0.5 + opts.brightness;
    b = (b - 0.5) * opts.contrast + 0.5 + opts.brightness;
    return .{
        .r = img.clampByte(r * 255.0),
        .g = img.clampByte(g * 255.0),
        .b = img.clampByte(b * 255.0),
        .a = c.a,
    };
}

fn average4(a: Rgba, b: Rgba, c: Rgba, d: Rgba) Rgba {
    return .{
        .r = @intCast((@as(u32, a.r) + b.r + c.r + d.r) / 4),
        .g = @intCast((@as(u32, a.g) + b.g + c.g + d.g) / 4),
        .b = @intCast((@as(u32, a.b) + b.b + c.b + d.b) / 4),
        .a = 255,
    };
}

fn applyFloydSteinbergBinary(lums: []f32, w: u32, h: u32, threshold: f32) void {
    for (0..h) |y| {
        for (0..w) |x| {
            const idx = y * w + x;
            const old = lums[idx];
            const new_v: f32 = if (old >= threshold) 1.0 else 0.0;
            lums[idx] = new_v;
            const err = old - new_v;
            if (x + 1 < w) lums[idx + 1] += err * (7.0 / 16.0);
            if (y + 1 < h) {
                if (x > 0) lums[(y + 1) * w + (x - 1)] += err * (3.0 / 16.0);
                lums[(y + 1) * w + x] += err * (5.0 / 16.0);
                if (x + 1 < w) lums[(y + 1) * w + (x + 1)] += err * (1.0 / 16.0);
            }
        }
    }
}

fn applyFloydSteinbergLevels(lums: []f32, w: u32, h: u32, levels: usize) void {
    if (levels <= 1) return;
    const max_idx = @as(f32, @floatFromInt(levels - 1));
    for (0..h) |y| {
        for (0..w) |x| {
            const idx = y * w + x;
            const old = std.math.clamp(lums[idx], 0.0, 1.0);
            const new_v = @round(old * max_idx) / max_idx;
            lums[idx] = new_v;
            const err = old - new_v;
            if (x + 1 < w) lums[idx + 1] += err * (7.0 / 16.0);
            if (y + 1 < h) {
                if (x > 0) lums[(y + 1) * w + (x - 1)] += err * (3.0 / 16.0);
                lums[(y + 1) * w + x] += err * (5.0 / 16.0);
                if (x + 1 < w) lums[(y + 1) * w + (x + 1)] += err * (1.0 / 16.0);
            }
        }
    }
}

fn detectEdgeGlyph(
    lums: []const f32,
    w: u32,
    h: u32,
    x: usize,
    y: usize,
    threshold: f32,
    nerd_style: bool,
) ?[]const u8 {
    if (x == 0 or y == 0 or x + 1 >= w or y + 1 >= h) return null;

    const tl = lums[(y - 1) * w + (x - 1)];
    const tc = lums[(y - 1) * w + x];
    const tr = lums[(y - 1) * w + (x + 1)];
    const ml = lums[y * w + (x - 1)];
    const mr = lums[y * w + (x + 1)];
    const bl = lums[(y + 1) * w + (x - 1)];
    const bc = lums[(y + 1) * w + x];
    const br = lums[(y + 1) * w + (x + 1)];

    const gx = -tl + tr - 2.0 * ml + 2.0 * mr - bl + br;
    const gy = -tl - 2.0 * tc - tr + bl + 2.0 * bc + br;
    const mag = @sqrt(gx * gx + gy * gy) * 0.25;
    if (mag < threshold) return null;

    // Edge tangent is perpendicular to gradient (gx, gy)
    const angle = std.math.atan2(gy, gx) * (180.0 / std.math.pi);
    const abs_a = @abs(angle);

    if (nerd_style) {
        if (abs_a < 22.5 or abs_a > 157.5) return "│";
        if (abs_a >= 67.5 and abs_a <= 112.5) return "─";
        if ((angle > 22.5 and angle < 67.5) or (angle < -112.5 and angle > -157.5)) return NerdGlyphs.diag_up;
        return NerdGlyphs.diag_down;
    } else {
        if (abs_a < 22.5 or abs_a > 157.5) return "|";
        if (abs_a >= 67.5 and abs_a <= 112.5) return "-";
        if ((angle > 22.5 and angle < 67.5) or (angle < -112.5 and angle > -157.5)) return "/";
        return "\\";
    }
}

// ============================================================================
// ANSI Color Writers
// ============================================================================

fn writeColoredGlyph(writer: *std.Io.Writer, mode: ColorMode, c: Rgba, glyph: []const u8) !void {
    if (mode != .none) {
        try writeFgColor(writer, mode, c);
    }
    try writer.writeAll(glyph);
}

fn finishLine(writer: *std.Io.Writer, mode: ColorMode) !void {
    if (mode != .none) {
        try writer.writeAll("\x1b[0m");
    }
    try writer.writeByte('\n');
}

fn writeFgColor(writer: *std.Io.Writer, mode: ColorMode, c: Rgba) !void {
    switch (mode) {
        .none => {},
        .truecolor => try writer.print("\x1b[38;2;{d};{d};{d}m", .{ c.r, c.g, c.b }),
        .ansi256 => try writer.print("\x1b[38;5;{d}m", .{rgbToAnsi256(c)}),
        .ansi16 => try writer.print("\x1b[{d}m", .{rgbToAnsi16Fg(c)}),
    }
}

fn writeBgColor(writer: *std.Io.Writer, mode: ColorMode, c: Rgba) !void {
    switch (mode) {
        .none => {},
        .truecolor => try writer.print("\x1b[48;2;{d};{d};{d}m", .{ c.r, c.g, c.b }),
        .ansi256 => try writer.print("\x1b[48;5;{d}m", .{rgbToAnsi256(c)}),
        .ansi16 => try writer.print("\x1b[{d}m", .{rgbToAnsi16Bg(c)}),
    }
}

fn rgbToAnsi256(c: Rgba) u8 {
    // Check grayscale ramp first if saturation is low
    const max_c = @max(@max(c.r, c.g), c.b);
    const min_c = @min(@min(c.r, c.g), c.b);
    if (max_c - min_c <= 8) {
        const avg = (@as(u16, c.r) + c.g + c.b) / 3;
        if (avg < 8) return 16;
        if (avg > 243) return 231;
        return @intCast(232 + (avg - 8) * 23 / 235);
    }
    const r: u8 = @intCast((@as(u16, c.r) * 5 + 127) / 255);
    const g: u8 = @intCast((@as(u16, c.g) * 5 + 127) / 255);
    const b: u8 = @intCast((@as(u16, c.b) * 5 + 127) / 255);
    return 16 + 36 * r + 6 * g + b;
}

fn rgbToAnsi16Fg(c: Rgba) u8 {
    const bright = (c.r > 170 or c.g > 170 or c.b > 170);
    var code: u8 = 0;
    if (c.r >= 96) code |= 1;
    if (c.g >= 96) code |= 2;
    if (c.b >= 96) code |= 4;
    return (if (bright) @as(u8, 90) else @as(u8, 30)) + code;
}

fn rgbToAnsi16Bg(c: Rgba) u8 {
    return rgbToAnsi16Fg(c) + 10;
}

test "renderFrame monochrome standard and nerd" {
    const gpa = std.testing.allocator;
    const pixels = try gpa.alloc(Rgba, 16);
    defer gpa.free(pixels);
    for (0..16) |i| {
        const v: u8 = @intCast(i * 16);
        pixels[i] = .{ .r = v, .g = v, .b = v, .a = 255 };
    }
    const frame = Frame{ .width = 4, .height = 4, .pixels = pixels, .delay_ms = 0 };

    var buf: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);

    try renderFrame(gpa, frame, .{
        .width = 4,
        .height = 2,
        .charset = .short,
        .color = .none,
    }, &w);
    const out_ascii = w.buffered();
    try std.testing.expect(out_ascii.len > 0);
    try std.testing.expect(std.mem.indexOfScalar(u8, out_ascii, '\n') != null);

    var w2: std.Io.Writer = .fixed(&buf);
    try renderFrame(gpa, frame, .{
        .width = 4,
        .height = 2,
        .charset = .nerd,
        .color = .none,
    }, &w2);
    try std.testing.expect(w2.buffered().len > 0);
}

test "rgbToAnsi256 handles entire 0..255 grayscale range without overflow" {
    for (0..256) |v| {
        const c = Rgba{ .r = @intCast(v), .g = @intCast(v), .b = @intCast(v), .a = 255 };
        const code = rgbToAnsi256(c);
        try std.testing.expect(code == 16 or code == 231 or (code >= 232 and code <= 255));
    }
    try std.testing.expectEqual(@as(u8, 231), rgbToAnsi256(.{ .r = 248, .g = 248, .b = 248, .a = 255 }));
}
