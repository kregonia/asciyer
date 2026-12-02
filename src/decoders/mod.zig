const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const img = @import("../image.zig");
const Image = img.Image;
const Frame = img.Frame;
const Rgba = img.Rgba;

pub const png = @import("png.zig");
pub const gif = @import("gif.zig");
pub const raster = @import("raster.zig");
pub const svg = @import("svg.zig");

const has_imageio = builtin.os.tag == .macos;

extern fn asciyer_decode_imageio(
    data: [*]const u8,
    len: usize,
    out_w: *u32,
    out_h: *u32,
    out_rgba: *[*]u8,
) c_int;
extern fn asciyer_free_imageio(ptr: [*]u8) void;

pub const DecodeOptions = struct {
    svg_width: u32 = 0,
    svg_height: u32 = 0,
    svg_max_dim: u32 = 512,
};

pub fn decode(allocator: Allocator, data: []const u8, filename: ?[]const u8, opts: DecodeOptions) !Image {
    if (data.len == 0) return error.EmptyInput;

    // 1. Magic-byte detection (most reliable)
    if (png.isPng(data)) {
        return png.decode(allocator, data);
    }
    if (gif.isGif(data)) {
        return gif.decode(allocator, data);
    }
    if (svg.isSvg(data)) {
        return svg.decode(allocator, data, .{
            .target_width = opts.svg_width,
            .target_height = opts.svg_height,
            .max_dim = opts.svg_max_dim,
        });
    }
    if (raster.isBmp(data)) {
        return raster.decodeBmp(allocator, data);
    }
    if (raster.isQoi(data)) {
        return raster.decodeQoi(allocator, data);
    }
    if (raster.isPnm(data)) {
        return raster.decodePnm(allocator, data);
    }

    // 2. Extension hints for formats without unambiguous magic (e.g. TGA or SVG without <svg in first 1KB)
    if (filename) |name| {
        if (endsWithIgnoreCase(name, ".svg")) {
            return svg.decode(allocator, data, .{
                .target_width = opts.svg_width,
                .target_height = opts.svg_height,
                .max_dim = opts.svg_max_dim,
            });
        }
        if (endsWithIgnoreCase(name, ".tga")) {
            return raster.decodeTga(allocator, data);
        }
    }

    // 3. macOS ImageIO fallback (JPEG, WebP, HEIC, TIFF, ICO, etc.)
    if (has_imageio) {
        return decodeWithImageIO(allocator, data, detectFormatFromMagic(data));
    }

    // 4. Last resort try TGA
    if (data.len >= 18) {
        if (raster.decodeTga(allocator, data)) |tga_img| {
            return tga_img;
        } else |_| {}
    }

    return error.UnsupportedImageFormat;
}

fn detectFormatFromMagic(data: []const u8) img.Format {
    if (data.len >= 3 and data[0] == 0xFF and data[1] == 0xD8 and data[2] == 0xFF) return .jpeg;
    if (data.len >= 12 and std.mem.eql(u8, data[0..4], "RIFF") and std.mem.eql(u8, data[8..12], "WEBP")) return .webp;
    return .other;
}

fn decodeWithImageIO(allocator: Allocator, data: []const u8, fmt: img.Format) !Image {
    var w: u32 = 0;
    var h: u32 = 0;
    var raw_ptr: [*]u8 = undefined;

    const rc = asciyer_decode_imageio(data.ptr, data.len, &w, &h, &raw_ptr);
    if (rc != 0 or w == 0 or h == 0) return error.ImageIODecodeFailed;
    defer asciyer_free_imageio(raw_ptr);

    const count = @as(usize, w) * @as(usize, h);
    const pixels = try allocator.alloc(Rgba, count);
    errdefer allocator.free(pixels);

    const src = raw_ptr[0 .. count * 4];
    for (0..count) |i| {
        pixels[i] = .{
            .r = src[i * 4 + 0],
            .g = src[i * 4 + 1],
            .b = src[i * 4 + 2],
            .a = src[i * 4 + 3],
        };
    }

    const frames = try allocator.alloc(Frame, 1);
    frames[0] = .{
        .width = w,
        .height = h,
        .pixels = pixels,
        .delay_ms = 0,
    };

    return .{
        .frames = frames,
        .loop_count = 0,
        .format = fmt,
        .source_width = w,
        .source_height = h,
    };
}

fn endsWithIgnoreCase(haystack: []const u8, suffix: []const u8) bool {
    if (haystack.len < suffix.len) return false;
    return std.ascii.eqlIgnoreCase(haystack[haystack.len - suffix.len ..], suffix);
}
