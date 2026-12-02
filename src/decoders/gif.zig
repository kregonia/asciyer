const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("../image.zig");
const Rgba = img.Rgba;
const Frame = img.Frame;
const Image = img.Image;

pub fn isGif(data: []const u8) bool {
    return data.len >= 6 and (std.mem.eql(u8, data[0..6], "GIF87a") or std.mem.eql(u8, data[0..6], "GIF89a"));
}

pub fn decode(allocator: Allocator, data: []const u8) !Image {
    if (!isGif(data) or data.len < 13) return error.InvalidGif;

    const screen_w = std.mem.readInt(u16, data[6..8], .little);
    const screen_h = std.mem.readInt(u16, data[8..10], .little);
    if (screen_w == 0 or screen_h == 0) return error.InvalidGif;

    const packed_fields = data[10];
    const has_gct = (packed_fields & 0x80) != 0;
    const gct_size: usize = if (has_gct) (@as(usize, 1) << @as(u4, @intCast((packed_fields & 0x07) + 1))) else 0;
    var pos: usize = 13;

    var gct: [256][3]u8 = @splat(.{ 0, 0, 0 });
    if (has_gct) {
        if (pos + gct_size * 3 > data.len) return error.TruncatedGif;
        for (0..gct_size) |i| {
            gct[i] = .{ data[pos + i * 3], data[pos + i * 3 + 1], data[pos + i * 3 + 2] };
        }
        pos += gct_size * 3;
    }

    const canvas_len = @as(usize, screen_w) * @as(usize, screen_h);
    const canvas = try allocator.alloc(Rgba, canvas_len);
    defer allocator.free(canvas);
    @memset(canvas, Rgba.transparent);

    const prev_canvas = try allocator.alloc(Rgba, canvas_len);
    defer allocator.free(prev_canvas);
    @memset(prev_canvas, Rgba.transparent);

    var frames_list: std.ArrayList(Frame) = .empty;
    errdefer {
        for (frames_list.items) |*f| f.deinit(allocator);
        frames_list.deinit(allocator);
    }

    var loop_count: u32 = 0;
    var gce_delay_ms: u32 = 100;
    var gce_disposal: u8 = 0;
    var gce_has_trans = false;
    var gce_trans_idx: u8 = 0;

    // Track previous frame's region + disposal
    var prev_disposal: u8 = 0;
    var prev_x: u16 = 0;
    var prev_y: u16 = 0;
    var prev_w: u16 = 0;
    var prev_h: u16 = 0;

    while (pos < data.len) {
        const block_id = data[pos];
        pos += 1;

        if (block_id == 0x3B) {
            // Trailer
            break;
        } else if (block_id == 0x21) {
            // Extension block
            if (pos >= data.len) break;
            const label = data[pos];
            pos += 1;

            if (label == 0xF9) {
                // Graphic Control Extension
                if (pos + 5 > data.len) break;
                const block_size = data[pos];
                if (block_size >= 4 and pos + 1 + block_size <= data.len) {
                    const gce_packed = data[pos + 1];
                    gce_disposal = (gce_packed >> 2) & 0x07;
                    gce_has_trans = (gce_packed & 0x01) != 0;
                    const delay_cs = std.mem.readInt(u16, data[pos + 2 ..][0..2], .little);
                    gce_delay_ms = if (delay_cs <= 1) 100 else @as(u32, delay_cs) * 10;
                    gce_trans_idx = data[pos + 4];
                }
                pos += 1 + block_size;
                pos = skipSubBlocks(data, pos);
            } else if (label == 0xFF) {
                // Application Extension (check NETSCAPE2.0 loop count)
                if (pos < data.len) {
                    const app_size = data[pos];
                    pos += 1;
                    const is_netscape = app_size == 11 and pos + 11 <= data.len and
                        (std.mem.eql(u8, data[pos .. pos + 11], "NETSCAPE2.0") or
                        std.mem.eql(u8, data[pos .. pos + 11], "ANIMEXTS1.0"));
                    pos += @min(app_size, data.len - pos);
                    while (pos < data.len) {
                        const sub_len = data[pos];
                        pos += 1;
                        if (sub_len == 0) break;
                        if (is_netscape and sub_len >= 3 and pos + sub_len <= data.len and data[pos] == 1) {
                            loop_count = std.mem.readInt(u16, data[pos + 1 ..][0..2], .little);
                        }
                        pos += @min(sub_len, data.len - pos);
                    }
                }
            } else {
                pos = skipSubBlocks(data, pos);
            }
        } else if (block_id == 0x2C) {
            // Image Descriptor
            if (pos + 9 > data.len) break;
            const img_x = std.mem.readInt(u16, data[pos..][0..2], .little);
            const img_y = std.mem.readInt(u16, data[pos + 2 ..][0..2], .little);
            const img_w = std.mem.readInt(u16, data[pos + 4 ..][0..2], .little);
            const img_h = std.mem.readInt(u16, data[pos + 6 ..][0..2], .little);
            const img_packed = data[pos + 8];
            pos += 9;

            const has_lct = (img_packed & 0x80) != 0;
            const interlaced = (img_packed & 0x40) != 0;
            const lct_size: usize = if (has_lct) (@as(usize, 1) << @as(u4, @intCast((img_packed & 0x07) + 1))) else 0;

            var lct: [256][3]u8 = undefined;
            if (has_lct) {
                if (pos + lct_size * 3 > data.len) break;
                for (0..lct_size) |i| {
                    lct[i] = .{ data[pos + i * 3], data[pos + i * 3 + 1], data[pos + i * 3 + 2] };
                }
                pos += lct_size * 3;
            }
            const active_ct = if (has_lct) &lct else &gct;

            if (pos >= data.len) break;
            const min_code_size = data[pos];
            pos += 1;

            // Gather sub-blocks for LZW stream
            var lzw_data: std.ArrayList(u8) = .empty;
            defer lzw_data.deinit(allocator);
            while (pos < data.len) {
                const sub_len = data[pos];
                pos += 1;
                if (sub_len == 0) break;
                const avail = @min(sub_len, data.len - pos);
                try lzw_data.appendSlice(allocator, data[pos .. pos + avail]);
                pos += avail;
            }

            // Apply previous frame disposal BEFORE drawing current frame
            if (frames_list.items.len > 0) {
                switch (prev_disposal) {
                    2 => {
                        // Restore bounding box to transparent
                        const y_end = @min(screen_h, prev_y +| prev_h);
                        const x_end = @min(screen_w, prev_x +| prev_w);
                        var ry: u16 = prev_y;
                        while (ry < y_end) : (ry += 1) {
                            var rx: u16 = prev_x;
                            while (rx < x_end) : (rx += 1) {
                                canvas[@as(usize, ry) * screen_w + rx] = Rgba.transparent;
                            }
                        }
                    },
                    3 => {
                        @memcpy(canvas, prev_canvas);
                    },
                    else => {},
                }
            }

            if (gce_disposal == 3) {
                @memcpy(prev_canvas, canvas);
            }

            const pixel_count = @as(usize, img_w) * @as(usize, img_h);
            const indices = try decodeLzw(allocator, lzw_data.items, min_code_size, pixel_count);
            defer allocator.free(indices);

            // Blit indices onto canvas (handling interlacing)
            if (img_w > 0 and img_h > 0) {
                if (!interlaced) {
                    for (0..img_h) |ly| {
                        const cy = @as(usize, img_y) + ly;
                        if (cy >= screen_h) break;
                        for (0..img_w) |lx| {
                            const cx = @as(usize, img_x) + lx;
                            if (cx >= screen_w) break;
                            const idx = indices[ly * img_w + lx];
                            if (gce_has_trans and idx == gce_trans_idx) continue;
                            const rgb = active_ct[idx];
                            canvas[cy * screen_w + cx] = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = 255 };
                        }
                    }
                } else {
                    const pass_start = [4]usize{ 0, 4, 2, 1 };
                    const pass_step = [4]usize{ 8, 8, 4, 2 };
                    var src_row: usize = 0;
                    for (0..4) |p| {
                        var ly = pass_start[p];
                        while (ly < img_h and src_row < img_h) : (ly += pass_step[p]) {
                            const cy = @as(usize, img_y) + ly;
                            if (cy < screen_h) {
                                for (0..img_w) |lx| {
                                    const cx = @as(usize, img_x) + lx;
                                    if (cx >= screen_w) break;
                                    const idx = indices[src_row * img_w + lx];
                                    if (gce_has_trans and idx == gce_trans_idx) continue;
                                    const rgb = active_ct[idx];
                                    canvas[cy * screen_w + cx] = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = 255 };
                                }
                            }
                            src_row += 1;
                        }
                    }
                }
            }

            const frame_pixels = try allocator.dupe(Rgba, canvas);
            try frames_list.append(allocator, .{
                .width = screen_w,
                .height = screen_h,
                .pixels = frame_pixels,
                .delay_ms = gce_delay_ms,
            });

            prev_disposal = gce_disposal;
            prev_x = img_x;
            prev_y = img_y;
            prev_w = img_w;
            prev_h = img_h;

            // Reset GCE state for next frame
            gce_delay_ms = 100;
            gce_disposal = 0;
            gce_has_trans = false;
            gce_trans_idx = 0;
        } else {
            // Unknown block; stop cleanly if we already have frames
            break;
        }
    }

    if (frames_list.items.len == 0) return error.InvalidGif;

    return .{
        .frames = try frames_list.toOwnedSlice(allocator),
        .loop_count = loop_count,
        .format = .gif,
        .source_width = screen_w,
        .source_height = screen_h,
    };
}

fn skipSubBlocks(data: []const u8, start: usize) usize {
    var pos = start;
    while (pos < data.len) {
        const sub_len = data[pos];
        pos += 1;
        if (sub_len == 0) break;
        pos += @min(sub_len, data.len - pos);
    }
    return pos;
}

fn decodeLzw(allocator: Allocator, stream: []const u8, min_code_size: u8, expected_pixels: usize) ![]u8 {
    if (min_code_size < 1 or min_code_size > 8) return error.InvalidGifLzw;

    const out = try allocator.alloc(u8, expected_pixels);
    @memset(out, 0);
    errdefer allocator.free(out);

    const clear_code: u16 = @as(u16, 1) << @as(u4, @intCast(min_code_size));
    const eoi_code: u16 = clear_code + 1;

    var prefix: [4096]u16 = undefined;
    var suffix: [4096]u8 = undefined;
    var stack: [4096]u8 = undefined;

    var code_size: u5 = @intCast(min_code_size + 1);
    var next_code: u16 = eoi_code + 1;
    var code_mask: u16 = (@as(u16, 1) << @as(u4, @intCast(code_size))) - 1;
    var old_code: ?u16 = null;
    var first_char: u8 = 0;

    for (0..clear_code) |i| {
        prefix[i] = 0;
        suffix[i] = @intCast(i);
    }

    var bit_pos: usize = 0;
    const total_bits = stream.len * 8;
    var out_pos: usize = 0;

    while (bit_pos + code_size <= total_bits and out_pos < expected_pixels) {
        const code = readBits(stream, bit_pos, code_size) & code_mask;
        bit_pos += code_size;

        if (code == clear_code) {
            code_size = @intCast(min_code_size + 1);
            next_code = eoi_code + 1;
            code_mask = (@as(u16, 1) << @as(u4, @intCast(code_size))) - 1;
            old_code = null;
            continue;
        }
        if (code == eoi_code) break;

        var sp: usize = 0;
        var cur: u16 = undefined;

        if (old_code == null) {
            if (code >= clear_code) continue;
            out[out_pos] = @intCast(code);
            out_pos += 1;
            old_code = code;
            first_char = @intCast(code);
            continue;
        }

        if (code < next_code) {
            cur = code;
        } else if (code == next_code) {
            stack[sp] = first_char;
            sp += 1;
            cur = old_code.?;
        } else {
            break;
        }

        while (cur >= clear_code) {
            if (sp >= 4095) break;
            stack[sp] = suffix[cur];
            sp += 1;
            cur = prefix[cur];
        }
        first_char = @intCast(cur & 0xFF);
        stack[sp] = first_char;
        sp += 1;

        while (sp > 0 and out_pos < expected_pixels) {
            sp -= 1;
            out[out_pos] = stack[sp];
            out_pos += 1;
        }

        if (next_code < 4096) {
            prefix[next_code] = old_code.?;
            suffix[next_code] = first_char;
            next_code += 1;
            if (next_code > code_mask and code_size < 12) {
                code_size += 1;
                code_mask = (@as(u16, 1) << @as(u4, @intCast(code_size))) - 1;
            }
        }

        old_code = code;
    }

    return out;
}

fn readBits(data: []const u8, bit_pos: usize, count: u5) u16 {
    const byte_idx = bit_pos >> 3;
    const bit_off: u5 = @intCast(bit_pos & 7);
    var accum: u32 = data[byte_idx];
    if (byte_idx + 1 < data.len) accum |= @as(u32, data[byte_idx + 1]) << 8;
    if (byte_idx + 2 < data.len) accum |= @as(u32, data[byte_idx + 2]) << 16;
    return @intCast((accum >> bit_off) & ((@as(u32, 1) << count) - 1));
}

test "decode 2-frame animated GIF89a" {
    const gpa = std.testing.allocator;
    // Minimal 2x2 2-frame GIF89a with 2-color GCT (black, white)
    const gif_bytes = [_]u8{
        'G', 'I', 'F', '8', '9', 'a',
        0x02, 0x00, 0x02, 0x00, // 2x2
        0x80, 0x00, 0x00, // GCT flag, 2 colors
        0x00, 0x00, 0x00, // color 0: black
        0xFF, 0xFF, 0xFF, // color 1: white
        // GCE frame 0
        0x21, 0xF9, 0x04, 0x00, 0x05, 0x00, 0x00, 0x00,
        // Image 0 (all color 0)
        0x2C, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x02, 0x00, 0x00,
        0x02, 0x04, 0x84, 0x01, 0x01, 0x05, 0x00,
        // GCE frame 1
        0x21, 0xF9, 0x04, 0x00, 0x0A, 0x00, 0x00, 0x00,
        // Image 1 (all color 1)
        0x2C, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x02, 0x00, 0x00,
        0x02, 0x04, 0x8C, 0x05, 0x09, 0x05, 0x00,
        0x3B,
    };
    var decoded = try decode(gpa, &gif_bytes);
    defer decoded.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 2), decoded.frames.len);
    try std.testing.expectEqual(@as(u32, 50), decoded.frames[0].delay_ms);
    try std.testing.expectEqual(@as(u32, 100), decoded.frames[1].delay_ms);
    try std.testing.expectEqual(@as(u8, 0), decoded.frames[0].pixels[0].r);
    try std.testing.expectEqual(@as(u8, 255), decoded.frames[1].pixels[0].r);
}
