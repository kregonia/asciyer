const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Rgba = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    pub const transparent: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const black: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    pub const white: Rgba = .{ .r = 255, .g = 255, .b = 255, .a = 255 };

    /// Perceived luminance in [0.0, 1.0] (Rec. 709).
    pub fn luminance(self: Rgba) f32 {
        const rf = @as(f32, @floatFromInt(self.r)) / 255.0;
        const gf = @as(f32, @floatFromInt(self.g)) / 255.0;
        const bf = @as(f32, @floatFromInt(self.b)) / 255.0;
        return 0.2126 * rf + 0.7152 * gf + 0.0722 * bf;
    }

    /// Porter-Duff "over" compositing of `self` on top of `bg`.
    pub fn blendOver(self: Rgba, bg: Rgba) Rgba {
        if (self.a == 255) return self;
        if (self.a == 0) return bg;

        const sa = @as(f32, @floatFromInt(self.a)) / 255.0;
        const da = @as(f32, @floatFromInt(bg.a)) / 255.0;
        const out_a = sa + da * (1.0 - sa);
        if (out_a <= 0.0001) return Rgba.transparent;

        const sr = @as(f32, @floatFromInt(self.r)) * sa;
        const sg = @as(f32, @floatFromInt(self.g)) * sa;
        const sb = @as(f32, @floatFromInt(self.b)) * sa;

        const dr = @as(f32, @floatFromInt(bg.r)) * da * (1.0 - sa);
        const dg = @as(f32, @floatFromInt(bg.g)) * da * (1.0 - sa);
        const db = @as(f32, @floatFromInt(bg.b)) * da * (1.0 - sa);

        return .{
            .r = clampByte((sr + dr) / out_a),
            .g = clampByte((sg + dg) / out_a),
            .b = clampByte((sb + db) / out_a),
            .a = clampByte(out_a * 255.0),
        };
    }

    /// Flatten against an opaque background color (for terminal cells without alpha).
    pub fn flattenOn(self: Rgba, bg: Rgba) Rgba {
        if (self.a == 255) return self;
        const a = @as(u32, self.a);
        const inv = 255 - a;
        return .{
            .r = @intCast((@as(u32, self.r) * a + @as(u32, bg.r) * inv) / 255),
            .g = @intCast((@as(u32, self.g) * a + @as(u32, bg.g) * inv) / 255),
            .b = @intCast((@as(u32, self.b) * a + @as(u32, bg.b) * inv) / 255),
            .a = 255,
        };
    }
};

pub fn clampByte(v: f32) u8 {
    if (v <= 0.0) return 0;
    if (v >= 255.0) return 255;
    return @intFromFloat(@round(v));
}

pub const Format = enum {
    png,
    gif,
    svg,
    bmp,
    ppm,
    tga,
    qoi,
    jpeg,
    webp,
    other,

    pub fn name(self: Format) []const u8 {
        return switch (self) {
            .png => "PNG",
            .gif => "GIF",
            .svg => "SVG",
            .bmp => "BMP",
            .ppm => "PPM",
            .tga => "TGA",
            .qoi => "QOI",
            .jpeg => "JPEG",
            .webp => "WebP",
            .other => "IMG",
        };
    }

    pub fn nerdIcon(self: Format) []const u8 {
        return switch (self) {
            .png => "\u{F02E9}", // 󰋩 nf-md-image
            .gif => "\u{F0D78}", // 󰵸 nf-md-file_gif_box
            .svg => "\u{F0721}", // 󰜡 nf-md-svg
            .jpeg => "\u{F021F}", // 󰈟 nf-md-file_image
            else => "\u{F02E9}",
        };
    }
};

pub const Frame = struct {
    width: u32,
    height: u32,
    pixels: []Rgba,
    delay_ms: u32 = 100,

    pub fn deinit(self: *Frame, allocator: Allocator) void {
        allocator.free(self.pixels);
        self.pixels = &.{};
    }

    pub fn clone(self: Frame, allocator: Allocator) !Frame {
        const copy = try allocator.dupe(Rgba, self.pixels);
        return .{
            .width = self.width,
            .height = self.height,
            .pixels = copy,
            .delay_ms = self.delay_ms,
        };
    }
};

pub const Image = struct {
    frames: []Frame,
    loop_count: u32 = 0, // 0 = infinite loop
    format: Format = .other,
    source_width: u32 = 0,
    source_height: u32 = 0,

    pub fn deinit(self: *Image, allocator: Allocator) void {
        for (self.frames) |*f| {
            f.deinit(allocator);
        }
        allocator.free(self.frames);
        self.frames = &.{};
    }

    pub fn isAnimated(self: Image) bool {
        return self.frames.len > 1;
    }
};

/// High-quality resampling: area-averaging when downscaling (or mixed),
/// bilinear interpolation when upscaling.
pub fn resizeFrame(
    allocator: Allocator,
    src_pixels: []const Rgba,
    src_w: u32,
    src_h: u32,
    dst_w: u32,
    dst_h: u32,
) ![]Rgba {
    if (src_w == 0 or src_h == 0 or dst_w == 0 or dst_h == 0) {
        return error.InvalidDimensions;
    }
    const out = try allocator.alloc(Rgba, @as(usize, dst_w) * @as(usize, dst_h));

    if (src_w == dst_w and src_h == dst_h) {
        @memcpy(out, src_pixels);
        return out;
    }

    const scale_x = @as(f32, @floatFromInt(src_w)) / @as(f32, @floatFromInt(dst_w));
    const scale_y = @as(f32, @floatFromInt(src_h)) / @as(f32, @floatFromInt(dst_h));

    if (scale_x >= 1.0 or scale_y >= 1.0) {
        // Area averaging box filter (weighted by alpha for clean edges)
        for (0..dst_h) |dy| {
            const fy0 = @as(f32, @floatFromInt(dy)) * scale_y;
            const fy1 = @as(f32, @floatFromInt(dy + 1)) * scale_y;
            const sy0: u32 = @intFromFloat(@floor(fy0));
            const sy1: u32 = @min(src_h, @as(u32, @intFromFloat(@ceil(fy1))));

            for (0..dst_w) |dx| {
                const fx0 = @as(f32, @floatFromInt(dx)) * scale_x;
                const fx1 = @as(f32, @floatFromInt(dx + 1)) * scale_x;
                const sx0: u32 = @intFromFloat(@floor(fx0));
                const sx1: u32 = @min(src_w, @as(u32, @intFromFloat(@ceil(fx1))));

                var sum_r: f32 = 0;
                var sum_g: f32 = 0;
                var sum_b: f32 = 0;
                var sum_a: f32 = 0;
                var total_w: f32 = 0;

                var sy = sy0;
                while (sy < sy1) : (sy += 1) {
                    const y_top = @max(fy0, @as(f32, @floatFromInt(sy)));
                    const y_bot = @min(fy1, @as(f32, @floatFromInt(sy + 1)));
                    const wy = @max(0.0, y_bot - y_top);

                    var sx = sx0;
                    while (sx < sx1) : (sx += 1) {
                        const x_left = @max(fx0, @as(f32, @floatFromInt(sx)));
                        const x_right = @min(fx1, @as(f32, @floatFromInt(sx + 1)));
                        const wx = @max(0.0, x_right - x_left);
                        const w = wx * wy;
                        if (w <= 0.0) continue;

                        const p = src_pixels[@as(usize, sy) * src_w + sx];
                        const pa = (@as(f32, @floatFromInt(p.a)) / 255.0) * w;
                        sum_r += @as(f32, @floatFromInt(p.r)) * pa;
                        sum_g += @as(f32, @floatFromInt(p.g)) * pa;
                        sum_b += @as(f32, @floatFromInt(p.b)) * pa;
                        sum_a += pa;
                        total_w += w;
                    }
                }

                const idx = @as(usize, dy) * dst_w + dx;
                if (total_w <= 0.0 or sum_a <= 0.0001) {
                    out[idx] = Rgba.transparent;
                } else {
                    out[idx] = .{
                        .r = clampByte(sum_r / sum_a),
                        .g = clampByte(sum_g / sum_a),
                        .b = clampByte(sum_b / sum_a),
                        .a = clampByte((sum_a / total_w) * 255.0),
                    };
                }
            }
        }
    } else {
        // Bilinear interpolation for upscaling
        for (0..dst_h) |dy| {
            const gy = (@as(f32, @floatFromInt(dy)) + 0.5) * scale_y - 0.5;
            const y0f = @floor(@max(0.0, gy));
            const y0: u32 = @min(src_h - 1, @as(u32, @intFromFloat(y0f)));
            const y1: u32 = @min(src_h - 1, y0 + 1);
            const ty = std.math.clamp(gy - @as(f32, @floatFromInt(y0)), 0.0, 1.0);

            for (0..dst_w) |dx| {
                const gx = (@as(f32, @floatFromInt(dx)) + 0.5) * scale_x - 0.5;
                const x0f = @floor(@max(0.0, gx));
                const x0: u32 = @min(src_w - 1, @as(u32, @intFromFloat(x0f)));
                const x1: u32 = @min(src_w - 1, x0 + 1);
                const tx = std.math.clamp(gx - @as(f32, @floatFromInt(x0)), 0.0, 1.0);

                const p00 = src_pixels[@as(usize, y0) * src_w + x0];
                const p10 = src_pixels[@as(usize, y0) * src_w + x1];
                const p01 = src_pixels[@as(usize, y1) * src_w + x0];
                const p11 = src_pixels[@as(usize, y1) * src_w + x1];

                const w00 = (1.0 - tx) * (1.0 - ty);
                const w10 = tx * (1.0 - ty);
                const w01 = (1.0 - tx) * ty;
                const w11 = tx * ty;

                out[@as(usize, dy) * dst_w + dx] = .{
                    .r = clampByte(@as(f32, @floatFromInt(p00.r)) * w00 + @as(f32, @floatFromInt(p10.r)) * w10 + @as(f32, @floatFromInt(p01.r)) * w01 + @as(f32, @floatFromInt(p11.r)) * w11),
                    .g = clampByte(@as(f32, @floatFromInt(p00.g)) * w00 + @as(f32, @floatFromInt(p10.g)) * w10 + @as(f32, @floatFromInt(p01.g)) * w01 + @as(f32, @floatFromInt(p11.g)) * w11),
                    .b = clampByte(@as(f32, @floatFromInt(p00.b)) * w00 + @as(f32, @floatFromInt(p10.b)) * w10 + @as(f32, @floatFromInt(p01.b)) * w01 + @as(f32, @floatFromInt(p11.b)) * w11),
                    .a = clampByte(@as(f32, @floatFromInt(p00.a)) * w00 + @as(f32, @floatFromInt(p10.a)) * w10 + @as(f32, @floatFromInt(p01.a)) * w01 + @as(f32, @floatFromInt(p11.a)) * w11),
                };
            }
        }
    }

    return out;
}

test "resizeFrame area downscale and blend" {
    const gpa = std.testing.allocator;
    const pixels = try gpa.alloc(Rgba, 4);
    defer gpa.free(pixels);
    pixels[0] = .{ .r = 255, .g = 0, .b = 0, .a = 255 };
    pixels[1] = .{ .r = 0, .g = 255, .b = 0, .a = 255 };
    pixels[2] = .{ .r = 0, .g = 0, .b = 255, .a = 255 };
    pixels[3] = .{ .r = 255, .g = 255, .b = 255, .a = 255 };

    const down = try resizeFrame(gpa, pixels, 2, 2, 1, 1);
    defer gpa.free(down);
    try std.testing.expectEqual(@as(u8, 128), down[0].r);
    try std.testing.expectEqual(@as(u8, 128), down[0].g);
    try std.testing.expectEqual(@as(u8, 128), down[0].b);
    try std.testing.expectEqual(@as(u8, 255), down[0].a);
}
