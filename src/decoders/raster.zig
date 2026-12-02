const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("../image.zig");
const Rgba = img.Rgba;
const Frame = img.Frame;
const Image = img.Image;

pub fn isBmp(data: []const u8) bool {
    return data.len >= 26 and data[0] == 'B' and data[1] == 'M';
}

pub fn isQoi(data: []const u8) bool {
    return data.len >= 14 and std.mem.eql(u8, data[0..4], "qoif");
}

pub fn isPnm(data: []const u8) bool {
    return data.len >= 3 and data[0] == 'P' and (data[1] >= '1' and data[1] <= '6') and
        (data[2] == ' ' or data[2] == '\n' or data[2] == '\r' or data[2] == '\t');
}

pub fn decodeBmp(allocator: Allocator, data: []const u8) !Image {
    if (!isBmp(data) or data.len < 54) return error.InvalidBmp;
    const pixel_offset = std.mem.readInt(u32, data[10..14], .little);
    const dib_size = std.mem.readInt(u32, data[14..18], .little);
    const w_raw = std.mem.readInt(i32, data[18..22], .little);
    const h_raw = std.mem.readInt(i32, data[22..26], .little);
    const bpp = std.mem.readInt(u16, data[28..30], .little);
    const compression = std.mem.readInt(u32, data[30..34], .little);
    const colors_used = std.mem.readInt(u32, data[46..50], .little);

    if (w_raw <= 0 or h_raw == 0 or (compression != 0 and compression != 3)) {
        return error.UnsupportedBmp;
    }
    if (bpp != 8 and bpp != 24 and bpp != 32) return error.UnsupportedBmpBpp;

    const width: u32 = @intCast(w_raw);
    const top_down = h_raw < 0;
    const height: u32 = @intCast(@abs(h_raw));
    if (@as(u64, width) * @as(u64, height) > 65536 * 65536) return error.ImageTooLarge;

    var palette: [256]Rgba = @splat(Rgba.black);
    if (bpp == 8) {
        const pal_start: usize = 14 + @max(@as(usize, 40), @as(usize, dib_size));
        const pal_count: usize = if (colors_used == 0) 256 else @min(256, colors_used);
        for (0..pal_count) |i| {
            const p = pal_start + i * 4;
            if (p + 4 > data.len) break;
            palette[i] = .{ .r = data[p + 2], .g = data[p + 1], .b = data[p], .a = 255 };
        }
    }

    const pixels = try allocator.alloc(Rgba, @as(usize, width) * @as(usize, height));
    errdefer allocator.free(pixels);
    @memset(pixels, Rgba.transparent);

    const bytes_per_pixel: usize = bpp / 8;
    const row_stride = ((@as(usize, width) * bytes_per_pixel) + 3) & ~@as(usize, 3);

    for (0..height) |y| {
        const dst_y = if (top_down) y else (height - 1 - y);
        const row_start = @as(usize, pixel_offset) + y * row_stride;
        if (row_start + @as(usize, width) * bytes_per_pixel > data.len) break;

        for (0..width) |x| {
            const p = row_start + x * bytes_per_pixel;
            if (bpp == 8) {
                pixels[dst_y * width + x] = palette[data[p]];
            } else {
                const b = data[p];
                const g = data[p + 1];
                const r = data[p + 2];
                const a: u8 = if (bpp == 32) data[p + 3] else 255;
                pixels[dst_y * width + x] = .{ .r = r, .g = g, .b = b, .a = a };
            }
        }
    }

    const frames = try allocator.alloc(Frame, 1);
    frames[0] = .{ .width = width, .height = height, .pixels = pixels, .delay_ms = 0 };
    return .{
        .frames = frames,
        .format = .bmp,
        .source_width = width,
        .source_height = height,
    };
}

pub fn decodeQoi(allocator: Allocator, data: []const u8) !Image {
    if (!isQoi(data)) return error.InvalidQoi;
    const width = std.mem.readInt(u32, data[4..8], .big);
    const height = std.mem.readInt(u32, data[8..12], .big);
    if (width == 0 or height == 0) return error.InvalidQoi;

    const total = @as(usize, width) * @as(usize, height);
    const pixels = try allocator.alloc(Rgba, total);
    errdefer allocator.free(pixels);

    var index: [64]Rgba = @splat(.{ .r = 0, .g = 0, .b = 0, .a = 0 });
    var px: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    var pos: usize = 14;
    var run: usize = 0;

    for (0..total) |i| {
        if (run > 0) {
            run -= 1;
        } else if (pos < data.len -| 8) {
            const b1 = data[pos];
            pos += 1;
            if (b1 == 0xFE) {
                if (pos + 3 > data.len) break;
                px.r = data[pos];
                px.g = data[pos + 1];
                px.b = data[pos + 2];
                pos += 3;
            } else if (b1 == 0xFF) {
                if (pos + 4 > data.len) break;
                px.r = data[pos];
                px.g = data[pos + 1];
                px.b = data[pos + 2];
                px.a = data[pos + 3];
                pos += 4;
            } else {
                switch (b1 & 0xC0) {
                    0x00 => px = index[b1 & 0x3F],
                    0x40 => {
                        px.r +%= @as(u8, @intCast((b1 >> 4) & 3)) -% 2;
                        px.g +%= @as(u8, @intCast((b1 >> 2) & 3)) -% 2;
                        px.b +%= @as(u8, @intCast(b1 & 3)) -% 2;
                    },
                    0x80 => {
                        if (pos >= data.len) break;
                        const b2 = data[pos];
                        pos += 1;
                        const vg: u8 = (b1 & 0x3F) -% 32;
                        px.r +%= vg +% ((b2 >> 4) & 0x0F) -% 8;
                        px.g +%= vg;
                        px.b +%= vg +% (b2 & 0x0F) -% 8;
                    },
                    0xC0 => {
                        run = b1 & 0x3F;
                    },
                    else => {},
                }
            }
            const hash = (@as(usize, px.r) * 3 + @as(usize, px.g) * 5 + @as(usize, px.b) * 7 + @as(usize, px.a) * 11) % 64;
            index[hash] = px;
        }
        pixels[i] = px;
    }

    const frames = try allocator.alloc(Frame, 1);
    frames[0] = .{ .width = width, .height = height, .pixels = pixels, .delay_ms = 0 };
    return .{
        .frames = frames,
        .format = .qoi,
        .source_width = width,
        .source_height = height,
    };
}

pub fn decodePnm(allocator: Allocator, data: []const u8) !Image {
    if (!isPnm(data)) return error.InvalidPnm;
    const magic = data[1];
    var pos: usize = 2;

    const width = try readPnmUint(data, &pos);
    const height = try readPnmUint(data, &pos);
    if (width == 0 or height == 0) return error.InvalidPnm;

    const maxval: u32 = if (magic == '1' or magic == '4') 1 else try readPnmUint(data, &pos);
    if (maxval == 0) return error.InvalidPnm;

    // Single whitespace after header for binary formats (P4, P5, P6)
    if ((magic == '4' or magic == '5' or magic == '6') and pos < data.len) {
        pos += 1;
    }

    const total = @as(usize, width) * @as(usize, height);
    const pixels = try allocator.alloc(Rgba, total);
    errdefer allocator.free(pixels);
    @memset(pixels, Rgba.transparent);

    const is_16bit = maxval > 255;

    switch (magic) {
        '6' => {
            if (!is_16bit) {
                for (0..total) |i| {
                    if (pos + 3 > data.len) break;
                    pixels[i] = .{
                        .r = @intCast(@min(255, @as(u32, data[pos]) * 255 / maxval)),
                        .g = @intCast(@min(255, @as(u32, data[pos + 1]) * 255 / maxval)),
                        .b = @intCast(@min(255, @as(u32, data[pos + 2]) * 255 / maxval)),
                        .a = 255,
                    };
                    pos += 3;
                }
            } else {
                for (0..total) |i| {
                    if (pos + 6 > data.len) break;
                    const r = std.mem.readInt(u16, data[pos..][0..2], .big);
                    const g = std.mem.readInt(u16, data[pos + 2 ..][0..2], .big);
                    const b = std.mem.readInt(u16, data[pos + 4 ..][0..2], .big);
                    pixels[i] = .{
                        .r = @intCast(@min(255, @as(u32, r) * 255 / maxval)),
                        .g = @intCast(@min(255, @as(u32, g) * 255 / maxval)),
                        .b = @intCast(@min(255, @as(u32, b) * 255 / maxval)),
                        .a = 255,
                    };
                    pos += 6;
                }
            }
        },
        '5' => {
            if (!is_16bit) {
                for (0..total) |i| {
                    if (pos >= data.len) break;
                    const g: u8 = @intCast(@min(255, @as(u32, data[pos]) * 255 / maxval));
                    pixels[i] = .{ .r = g, .g = g, .b = g, .a = 255 };
                    pos += 1;
                }
            } else {
                for (0..total) |i| {
                    if (pos + 2 > data.len) break;
                    const gv = std.mem.readInt(u16, data[pos..][0..2], .big);
                    const g: u8 = @intCast(@min(255, @as(u32, gv) * 255 / maxval));
                    pixels[i] = .{ .r = g, .g = g, .b = g, .a = 255 };
                    pos += 2;
                }
            }
        },
        '3' => {
            for (0..total) |i| {
                const r = readPnmUint(data, &pos) catch 0;
                const g = readPnmUint(data, &pos) catch 0;
                const b = readPnmUint(data, &pos) catch 0;
                pixels[i] = .{
                    .r = @intCast(@min(255, r * 255 / maxval)),
                    .g = @intCast(@min(255, g * 255 / maxval)),
                    .b = @intCast(@min(255, b * 255 / maxval)),
                    .a = 255,
                };
            }
        },
        '2' => {
            for (0..total) |i| {
                const g_raw = readPnmUint(data, &pos) catch 0;
                const g: u8 = @intCast(@min(255, g_raw * 255 / maxval));
                pixels[i] = .{ .r = g, .g = g, .b = g, .a = 255 };
            }
        },
        '1' => {
            for (0..total) |i| {
                const bit = readPnmUint(data, &pos) catch 0;
                const v: u8 = if (bit == 0) 255 else 0;
                pixels[i] = .{ .r = v, .g = v, .b = v, .a = 255 };
            }
        },
        '4' => {
            const row_bytes = (width + 7) / 8;
            for (0..height) |y| {
                for (0..width) |x| {
                    const byte_idx = pos + y * row_bytes + (x >> 3);
                    if (byte_idx >= data.len) break;
                    const bit = (data[byte_idx] >> @as(u3, @intCast(7 - (x & 7)))) & 1;
                    const v: u8 = if (bit == 0) 255 else 0;
                    pixels[y * width + x] = .{ .r = v, .g = v, .b = v, .a = 255 };
                }
            }
        },
        else => return error.UnsupportedPnm,
    }

    const frames = try allocator.alloc(Frame, 1);
    frames[0] = .{ .width = width, .height = height, .pixels = pixels, .delay_ms = 0 };
    return .{
        .frames = frames,
        .format = .ppm,
        .source_width = width,
        .source_height = height,
    };
}

fn readPnmUint(data: []const u8, pos: *usize) !u32 {
    while (pos.* < data.len) {
        const ch = data[pos.*];
        if (ch == '#') {
            while (pos.* < data.len and data[pos.*] != '\n') pos.* += 1;
        } else if (ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r') {
            pos.* += 1;
        } else {
            break;
        }
    }
    if (pos.* >= data.len) return error.InvalidPnm;
    const start = pos.*;
    while (pos.* < data.len and data[pos.*] >= '0' and data[pos.*] <= '9') {
        pos.* += 1;
    }
    if (pos.* == start) return error.InvalidPnm;
    return std.fmt.parseInt(u32, data[start..pos.*], 10);
}

pub fn decodeTga(allocator: Allocator, data: []const u8) !Image {
    if (data.len < 18) return error.InvalidTga;
    const id_len = data[0];
    const color_map_type = data[1];
    const img_type = data[2];
    const width = std.mem.readInt(u16, data[12..14], .little);
    const height = std.mem.readInt(u16, data[14..16], .little);
    const bpp = data[16];
    const descriptor = data[17];

    if (color_map_type != 0 or width == 0 or height == 0) return error.UnsupportedTga;
    if (bpp != 24 and bpp != 32 and bpp != 8) return error.UnsupportedTga;
    if (img_type != 2 and img_type != 3 and img_type != 10 and img_type != 11) return error.UnsupportedTga;

    const top_origin = (descriptor & 0x20) != 0;
    const total = @as(usize, width) * @as(usize, height);
    const pixels = try allocator.alloc(Rgba, total);
    errdefer allocator.free(pixels);
    @memset(pixels, Rgba.transparent);

    var pos: usize = 18 + id_len;
    const bytes_pp: usize = bpp / 8;
    const is_rle = (img_type == 10 or img_type == 11);

    var idx: usize = 0;
    while (idx < total and pos < data.len) {
        if (!is_rle) {
            const p = readTgaPixel(data, &pos, bytes_pp) orelse break;
            setTgaPixel(pixels, idx, width, height, top_origin, p);
            idx += 1;
        } else {
            const header = data[pos];
            pos += 1;
            const count: usize = (header & 0x7F) + 1;
            if ((header & 0x80) != 0) {
                const p = readTgaPixel(data, &pos, bytes_pp) orelse break;
                for (0..count) |_| {
                    if (idx >= total) break;
                    setTgaPixel(pixels, idx, width, height, top_origin, p);
                    idx += 1;
                }
            } else {
                for (0..count) |_| {
                    if (idx >= total) break;
                    const p = readTgaPixel(data, &pos, bytes_pp) orelse break;
                    setTgaPixel(pixels, idx, width, height, top_origin, p);
                    idx += 1;
                }
            }
        }
    }

    const frames = try allocator.alloc(Frame, 1);
    frames[0] = .{ .width = width, .height = height, .pixels = pixels, .delay_ms = 0 };
    return .{
        .frames = frames,
        .format = .tga,
        .source_width = width,
        .source_height = height,
    };
}

fn readTgaPixel(data: []const u8, pos: *usize, bytes_pp: usize) ?Rgba {
    if (pos.* + bytes_pp > data.len) return null;
    const s = data[pos.* .. pos.* + bytes_pp];
    pos.* += bytes_pp;
    return switch (bytes_pp) {
        1 => .{ .r = s[0], .g = s[0], .b = s[0], .a = 255 },
        3 => .{ .r = s[2], .g = s[1], .b = s[0], .a = 255 },
        4 => .{ .r = s[2], .g = s[1], .b = s[0], .a = s[3] },
        else => null,
    };
}

fn setTgaPixel(pixels: []Rgba, idx: usize, w: u16, h: u16, top_origin: bool, c: Rgba) void {
    const x = idx % w;
    const raw_y = idx / w;
    const y = if (top_origin) raw_y else (h - 1 - raw_y);
    pixels[y * w + x] = c;
}

test "decode P6 PPM and BMP" {
    const gpa = std.testing.allocator;
    const ppm = "P6\n2 1\n255\n\xFF\x00\x00\x00\xFF\x00";
    var d_ppm = try decodePnm(gpa, ppm);
    defer d_ppm.deinit(gpa);
    try std.testing.expectEqual(@as(u32, 2), d_ppm.frames[0].width);
    try std.testing.expectEqual(@as(u8, 255), d_ppm.frames[0].pixels[0].r);
    try std.testing.expectEqual(@as(u8, 255), d_ppm.frames[0].pixels[1].g);

    // 1x1 24-bit BMP (BGR = 0x11, 0x22, 0x33)
    const bmp = [_]u8{
        'B', 'M',
        58, 0, 0, 0, 0, 0, 0, 0,
        54, 0, 0, 0,
        40, 0, 0, 0,
        1, 0, 0, 0, 1, 0, 0, 0,
        1, 0, 24, 0,
        0, 0, 0, 0, 4, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
        0x11, 0x22, 0x33, 0x00,
    };
    var d_bmp = try decodeBmp(gpa, &bmp);
    defer d_bmp.deinit(gpa);
    try std.testing.expectEqual(@as(u8, 0x33), d_bmp.frames[0].pixels[0].r);
    try std.testing.expectEqual(@as(u8, 0x22), d_bmp.frames[0].pixels[0].g);
    try std.testing.expectEqual(@as(u8, 0x11), d_bmp.frames[0].pixels[0].b);
}

test "decode QOI RGB" {
    const gpa = std.testing.allocator;
    const qoi = [_]u8{
        'q', 'o', 'i', 'f',
        0, 0, 0, 2, // width = 2
        0, 0, 0, 1, // height = 1
        3, 0, // RGB, sRGB
        0xFE, 0x10, 0x20, 0x30,
        0xFE, 0x40, 0x50, 0x60,
        0, 0, 0, 0, 0, 0, 0, 1,
    };
    var d_qoi = try decodeQoi(gpa, &qoi);
    defer d_qoi.deinit(gpa);
    try std.testing.expectEqual(@as(u8, 0x10), d_qoi.frames[0].pixels[0].r);
    try std.testing.expectEqual(@as(u8, 0x60), d_qoi.frames[0].pixels[1].b);
}
