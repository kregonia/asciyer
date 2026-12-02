const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("../image.zig");
const Rgba = img.Rgba;
const Frame = img.Frame;
const Image = img.Image;

const png_signature = "\x89PNG\r\n\x1a\n";

pub fn isPng(data: []const u8) bool {
    return data.len >= 8 and std.mem.eql(u8, data[0..8], png_signature);
}

const ColorType = enum(u8) {
    grayscale = 0,
    rgb = 2,
    indexed = 3,
    grayscale_alpha = 4,
    rgba = 6,
    _,
};

pub fn decode(allocator: Allocator, data: []const u8) !Image {
    if (!isPng(data)) return error.InvalidPng;

    var pos: usize = 8;
    var width: u32 = 0;
    var height: u32 = 0;
    var bit_depth: u8 = 0;
    var color_type: ColorType = .grayscale;
    var interlace: u8 = 0;
    var seen_ihdr = false;

    var palette: [256][3]u8 = undefined;
    var palette_len: usize = 0;
    var trns_alpha: [256]u8 = @splat(255);
    var has_trns_rgb = false;
    var trns_r: u16 = 0;
    var trns_g: u16 = 0;
    var trns_b: u16 = 0;
    var has_trns_gray = false;
    var trns_gray: u16 = 0;

    var idat_buf: std.ArrayList(u8) = .empty;
    defer idat_buf.deinit(allocator);

    while (pos + 12 <= data.len) {
        const chunk_len = std.mem.readInt(u32, data[pos..][0..4], .big);
        const chunk_type = data[pos + 4 .. pos + 8];
        pos += 8;

        if (pos + chunk_len + 4 > data.len) return error.TruncatedPng;
        const chunk_data = data[pos .. pos + chunk_len];
        pos += chunk_len + 4; // skip CRC

        if (std.mem.eql(u8, chunk_type, "IHDR")) {
            if (chunk_len < 13) return error.InvalidPng;
            width = std.mem.readInt(u32, chunk_data[0..4], .big);
            height = std.mem.readInt(u32, chunk_data[4..8], .big);
            bit_depth = chunk_data[8];
            color_type = @enumFromInt(chunk_data[9]);
            const compression = chunk_data[10];
            const filter_method = chunk_data[11];
            interlace = chunk_data[12];
            if (width == 0 or height == 0 or compression != 0 or filter_method != 0) {
                return error.InvalidPng;
            }
            if (@as(u64, width) * @as(u64, height) > 65536 * 65536) {
                return error.ImageTooLarge;
            }
            if (!isValidColorAndDepth(color_type, bit_depth)) {
                return error.UnsupportedPngFormat;
            }
            if (interlace != 0 and interlace != 1) return error.UnsupportedPngInterlace;
            seen_ihdr = true;
        } else if (std.mem.eql(u8, chunk_type, "PLTE")) {
            palette_len = @min(256, chunk_len / 3);
            for (0..palette_len) |i| {
                palette[i] = .{ chunk_data[i * 3], chunk_data[i * 3 + 1], chunk_data[i * 3 + 2] };
            }
        } else if (std.mem.eql(u8, chunk_type, "tRNS")) {
            switch (color_type) {
                .indexed => {
                    const n = @min(256, chunk_len);
                    for (0..n) |i| {
                        trns_alpha[i] = chunk_data[i];
                    }
                },
                .grayscale => if (chunk_len >= 2) {
                    has_trns_gray = true;
                    trns_gray = std.mem.readInt(u16, chunk_data[0..2], .big);
                },
                .rgb => if (chunk_len >= 6) {
                    has_trns_rgb = true;
                    trns_r = std.mem.readInt(u16, chunk_data[0..2], .big);
                    trns_g = std.mem.readInt(u16, chunk_data[2..4], .big);
                    trns_b = std.mem.readInt(u16, chunk_data[4..6], .big);
                },
                else => {},
            }
        } else if (std.mem.eql(u8, chunk_type, "IDAT")) {
            try idat_buf.appendSlice(allocator, chunk_data);
        } else if (std.mem.eql(u8, chunk_type, "IEND")) {
            break;
        }
    }

    if (!seen_ihdr or idat_buf.items.len == 0) return error.InvalidPng;

    const channels: usize = switch (color_type) {
        .grayscale => 1,
        .rgb => 3,
        .indexed => 1,
        .grayscale_alpha => 2,
        .rgba => 4,
        _ => return error.UnsupportedPngColorType,
    };

    var in_reader: std.Io.Reader = .fixed(idat_buf.items);
    var window_buf: [std.compress.flate.max_window_len]u8 = undefined;
    var decomp: std.compress.flate.Decompress = .init(&in_reader, .zlib, &window_buf);
    const raw = try decomp.reader.allocRemaining(allocator, .unlimited);
    defer allocator.free(raw);

    const pixels = try allocator.alloc(Rgba, @as(usize, width) * @as(usize, height));
    errdefer allocator.free(pixels);

    const bpp: usize = @max(1, (channels * bit_depth + 7) / 8);

    if (interlace == 0) {
        try decodePass(
            allocator,
            raw,
            pixels,
            width,
            width,
            height,
            0,
            0,
            1,
            1,
            channels,
            bit_depth,
            bpp,
            color_type,
            &palette,
            palette_len,
            &trns_alpha,
            has_trns_gray,
            trns_gray,
            has_trns_rgb,
            trns_r,
            trns_g,
            trns_b,
        );
    } else {
        // Adam7 interlace passes
        const start_x = [7]u32{ 0, 4, 0, 2, 0, 1, 0 };
        const start_y = [7]u32{ 0, 0, 4, 0, 2, 0, 1 };
        const step_x = [7]u32{ 8, 8, 4, 4, 2, 2, 1 };
        const step_y = [7]u32{ 8, 8, 8, 4, 4, 2, 2 };

        var offset: usize = 0;
        for (0..7) |pass| {
            if (width <= start_x[pass] or height <= start_y[pass]) continue;
            const pw = (width - start_x[pass] + step_x[pass] - 1) / step_x[pass];
            const ph = (height - start_y[pass] + step_y[pass] - 1) / step_y[pass];
            const scanline_bytes = (@as(u64, pw) * channels * bit_depth + 7) / 8;
            const pass_bytes_u64 = (scanline_bytes + 1) * ph;
            if (pass_bytes_u64 > raw.len - offset) return error.InvalidPng;
            const pass_bytes: usize = @intCast(pass_bytes_u64);

            try decodePass(
                allocator,
                raw[offset .. offset + pass_bytes],
                pixels,
                width,
                pw,
                ph,
                start_x[pass],
                start_y[pass],
                step_x[pass],
                step_y[pass],
                channels,
                bit_depth,
                bpp,
                color_type,
                &palette,
                palette_len,
                &trns_alpha,
                has_trns_gray,
                trns_gray,
                has_trns_rgb,
                trns_r,
                trns_g,
                trns_b,
            );
            offset += pass_bytes;
        }
    }

    const frames = try allocator.alloc(Frame, 1);
    frames[0] = .{
        .width = width,
        .height = height,
        .pixels = pixels,
        .delay_ms = 0,
    };

    return .{
        .frames = frames,
        .loop_count = 0,
        .format = .png,
        .source_width = width,
        .source_height = height,
    };
}

fn isValidColorAndDepth(ct: ColorType, bd: u8) bool {
    return switch (ct) {
        .grayscale => bd == 1 or bd == 2 or bd == 4 or bd == 8 or bd == 16,
        .rgb, .grayscale_alpha, .rgba => bd == 8 or bd == 16,
        .indexed => bd == 1 or bd == 2 or bd == 4 or bd == 8,
        _ => false,
    };
}

fn decodePass(
    allocator: Allocator,
    raw: []const u8,
    pixels: []Rgba,
    img_width: u32,
    pass_w: u32,
    pass_h: u32,
    x0: u32,
    y0: u32,
    sx: u32,
    sy: u32,
    channels: usize,
    bit_depth: u8,
    bpp: usize,
    color_type: ColorType,
    palette: *const [256][3]u8,
    palette_len: usize,
    trns_alpha: *const [256]u8,
    has_trns_gray: bool,
    trns_gray: u16,
    has_trns_rgb: bool,
    trns_r: u16,
    trns_g: u16,
    trns_b: u16,
) !void {
    const stride = (@as(usize, pass_w) * channels * bit_depth + 7) / 8;
    if (raw.len < (stride + 1) * pass_h) return error.InvalidPng;

    const prev_row = try allocator.alloc(u8, stride);
    defer allocator.free(prev_row);
    @memset(prev_row, 0);

    const curr_row = try allocator.alloc(u8, stride);
    defer allocator.free(curr_row);

    for (0..pass_h) |row| {
        const src_off = row * (stride + 1);
        const filter = raw[src_off];
        const filtered = raw[src_off + 1 .. src_off + 1 + stride];

        unfilterScanline(filter, filtered, prev_row, curr_row, bpp);

        const py = y0 + @as(u32, @intCast(row)) * sy;
        for (0..pass_w) |col| {
            const px = x0 + @as(u32, @intCast(col)) * sx;
            const c = readPixel(
                curr_row,
                col,
                channels,
                bit_depth,
                color_type,
                palette,
                palette_len,
                trns_alpha,
                has_trns_gray,
                trns_gray,
                has_trns_rgb,
                trns_r,
                trns_g,
                trns_b,
            );
            pixels[@as(usize, py) * img_width + px] = c;
        }

        @memcpy(prev_row, curr_row);
    }
}

fn unfilterScanline(filter: u8, src: []const u8, prev: []const u8, dst: []u8, bpp: usize) void {
    switch (filter) {
        0 => @memcpy(dst, src),
        1 => {
            for (0..src.len) |i| {
                const a: u8 = if (i >= bpp) dst[i - bpp] else 0;
                dst[i] = src[i] +% a;
            }
        },
        2 => {
            for (0..src.len) |i| {
                dst[i] = src[i] +% prev[i];
            }
        },
        3 => {
            for (0..src.len) |i| {
                const a: u16 = if (i >= bpp) dst[i - bpp] else 0;
                const b: u16 = prev[i];
                dst[i] = src[i] +% @as(u8, @intCast((a + b) / 2));
            }
        },
        4 => {
            for (0..src.len) |i| {
                const a: u8 = if (i >= bpp) dst[i - bpp] else 0;
                const b: u8 = prev[i];
                const c: u8 = if (i >= bpp) prev[i - bpp] else 0;
                dst[i] = src[i] +% paethPredictor(a, b, c);
            }
        },
        else => @memcpy(dst, src),
    }
}

fn paethPredictor(a: u8, b: u8, c: u8) u8 {
    const ia: i32 = a;
    const ib: i32 = b;
    const ic: i32 = c;
    const p = ia + ib - ic;
    const pa = @abs(p - ia);
    const pb = @abs(p - ib);
    const pc = @abs(p - ic);
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

fn readSample(row: []const u8, bit_offset: usize, bit_depth: u8) u16 {
    return switch (bit_depth) {
        1 => (row[bit_offset >> 3] >> @as(u3, @intCast(7 - (bit_offset & 7)))) & 1,
        2 => (row[bit_offset >> 3] >> @as(u3, @intCast(6 - (bit_offset & 7)))) & 3,
        4 => (row[bit_offset >> 3] >> @as(u3, @intCast(4 - (bit_offset & 7)))) & 15,
        8 => row[bit_offset >> 3],
        16 => std.mem.readInt(u16, row[bit_offset >> 3 ..][0..2], .big),
        else => 0,
    };
}

fn scaleToByte(val: u16, bit_depth: u8) u8 {
    return switch (bit_depth) {
        1 => if (val != 0) 255 else 0,
        2 => @intCast(val * 85),
        4 => @intCast(val * 17),
        8 => @intCast(val),
        16 => @intCast(val >> 8),
        else => 0,
    };
}

fn readPixel(
    row: []const u8,
    col: usize,
    channels: usize,
    bit_depth: u8,
    color_type: ColorType,
    palette: *const [256][3]u8,
    palette_len: usize,
    trns_alpha: *const [256]u8,
    has_trns_gray: bool,
    trns_gray: u16,
    has_trns_rgb: bool,
    trns_r: u16,
    trns_g: u16,
    trns_b: u16,
) Rgba {
    const base_bit = col * channels * bit_depth;
    return switch (color_type) {
        .grayscale => blk: {
            const raw_v = readSample(row, base_bit, bit_depth);
            const g = scaleToByte(raw_v, bit_depth);
            const a: u8 = if (has_trns_gray and raw_v == trns_gray) 0 else 255;
            break :blk .{ .r = g, .g = g, .b = g, .a = a };
        },
        .rgb => blk: {
            const rr = readSample(row, base_bit, bit_depth);
            const gg = readSample(row, base_bit + bit_depth, bit_depth);
            const bb = readSample(row, base_bit + 2 * bit_depth, bit_depth);
            const a: u8 = if (has_trns_rgb and rr == trns_r and gg == trns_g and bb == trns_b) 0 else 255;
            break :blk .{
                .r = scaleToByte(rr, bit_depth),
                .g = scaleToByte(gg, bit_depth),
                .b = scaleToByte(bb, bit_depth),
                .a = a,
            };
        },
        .indexed => blk: {
            const idx = readSample(row, base_bit, bit_depth);
            if (idx < palette_len) {
                const rgb = palette[idx];
                break :blk .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = trns_alpha[idx] };
            }
            break :blk Rgba.transparent;
        },
        .grayscale_alpha => blk: {
            const g = scaleToByte(readSample(row, base_bit, bit_depth), bit_depth);
            const a = scaleToByte(readSample(row, base_bit + bit_depth, bit_depth), bit_depth);
            break :blk .{ .r = g, .g = g, .b = g, .a = a };
        },
        .rgba => .{
            .r = scaleToByte(readSample(row, base_bit, bit_depth), bit_depth),
            .g = scaleToByte(readSample(row, base_bit + bit_depth, bit_depth), bit_depth),
            .b = scaleToByte(readSample(row, base_bit + 2 * bit_depth, bit_depth), bit_depth),
            .a = scaleToByte(readSample(row, base_bit + 3 * bit_depth, bit_depth), bit_depth),
        },
        _ => Rgba.transparent,
    };
}

test "decode 1x1 RGBA PNG" {
    const gpa = std.testing.allocator;
    // 1x1 RGBA pixel (0xAA, 0xBB, 0xCC, 0xFF)
    const png_bytes = [_]u8{
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 'I',  'H',  'D',  'R',
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0D, 'I',  'D',  'A',
        'T',  0x78, 0x9C, 0x63, 0x58, 0xB5, 0xFB, 0xCC,
        0x7F, 0x00, 0x07, 0x75, 0x03, 0x31, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 'I',  'E',
        'N',  'D',  0xAE, 0x42, 0x60, 0x82,
    };
    // Note: validate CRC-free decoding works cleanly even if zlib stream is valid
    var decoded = try decode(gpa, &png_bytes);
    defer decoded.deinit(gpa);
    try std.testing.expectEqual(@as(u32, 1), decoded.frames[0].width);
    try std.testing.expectEqual(@as(u8, 0xAA), decoded.frames[0].pixels[0].r);
    try std.testing.expectEqual(@as(u8, 0xBB), decoded.frames[0].pixels[0].g);
    try std.testing.expectEqual(@as(u8, 0xCC), decoded.frames[0].pixels[0].b);
    try std.testing.expectEqual(@as(u8, 0xFF), decoded.frames[0].pixels[0].a);
}
