const std = @import("std");
const Allocator = std.mem.Allocator;

pub const CharsetKind = enum {
    standard,
    short,
    blocks,
    halfblock,
    quarter,
    braille,
    nerd,
    nerd_circles,
    nerd_pixel,
    nerd_icons,
    nerd_dev,
    custom,

    pub fn fromString(s: []const u8) ?CharsetKind {
        if (std.mem.eql(u8, s, "standard") or std.mem.eql(u8, s, "ascii")) return .standard;
        if (std.mem.eql(u8, s, "short") or std.mem.eql(u8, s, "compact")) return .short;
        if (std.mem.eql(u8, s, "blocks") or std.mem.eql(u8, s, "shade")) return .blocks;
        if (std.mem.eql(u8, s, "halfblock") or std.mem.eql(u8, s, "half")) return .halfblock;
        if (std.mem.eql(u8, s, "quarter") or std.mem.eql(u8, s, "quad")) return .quarter;
        if (std.mem.eql(u8, s, "braille")) return .braille;
        if (std.mem.eql(u8, s, "nerd") or std.mem.eql(u8, s, "nf")) return .nerd;
        if (std.mem.eql(u8, s, "nerd-circles") or std.mem.eql(u8, s, "nf-circles")) return .nerd_circles;
        if (std.mem.eql(u8, s, "nerd-pixel") or std.mem.eql(u8, s, "nf-pixel")) return .nerd_pixel;
        if (std.mem.eql(u8, s, "nerd-icons") or std.mem.eql(u8, s, "nf-icons")) return .nerd_icons;
        if (std.mem.eql(u8, s, "nerd-dev") or std.mem.eql(u8, s, "nf-dev")) return .nerd_dev;
        return null;
    }

    pub fn label(self: CharsetKind) []const u8 {
        return switch (self) {
            .standard => "standard (70-level ASCII)",
            .short => "short (10-level ASCII)",
            .blocks => "blocks (Unicode shades)",
            .halfblock => "halfblock (2x vertical truecolor)",
            .quarter => "quarter (2x2 quadrant blocks)",
            .braille => "braille (2x4 Unicode Braille)",
            .nerd => "nerd (Nerd Font Powerline wedges + geometric + shades)",
            .nerd_circles => "nerd-circles (Nerd Font Material circle progression)",
            .nerd_pixel => "nerd-pixel (Nerd Font pixel & honeycomb ramp)",
            .nerd_icons => "nerd-icons (Nerd Font icon mosaic)",
            .nerd_dev => "nerd-dev (Nerd Font developer/tech glyphs)",
            .custom => "custom (user-provided UTF-8 glyphs)",
        };
    }
};

pub const standard_ramp: []const []const u8 = &.{
    " ", ".", "'", "`", "^", "\"", ",", ":", ";", "I",
    "l", "!", "i", ">", "<", "~",  "+", "_", "-", "?",
    "]", "[", "}", "{", "1", ")",  "(", "|", "/", "t",
    "f", "j", "r", "x", "n", "u",  "v", "c", "z", "X",
    "Y", "U", "J", "C", "L", "Q",  "0", "O", "Z", "m",
    "w", "q", "p", "d", "b", "k",  "h", "a", "o", "*",
    "#", "M", "W", "&", "8", "%",  "B", "@", "$",
};

pub const short_ramp: []const []const u8 = &.{
    " ", ".", ":", "-", "=", "+", "*", "#", "%", "@",
};

pub const blocks_ramp: []const []const u8 = &.{
    " ", "░", "▒", "▓", "█",
};

/// Nerd Font Material Design circle-slice / dot progression (U+F09DE .. U+F0AA5)
pub const nerd_circles_ramp: []const []const u8 = &.{
    " ",
    "\u{F09DE}", // 󰧞 nf-md-circle_small
    "\u{EBB5}",  //  nf-cod-circle_small
    "\u{F0A9E}", // 󰪞 nf-md-circle_slice_1
    "\u{F0A9F}", // 󰪟 nf-md-circle_slice_2
    "\u{F0AA0}", // 󰪠 nf-md-circle_slice_3
    "\u{F0AA1}", // 󰪡 nf-md-circle_slice_4
    "\u{F0AA2}", // 󰪢 nf-md-circle_slice_5
    "\u{F0AA3}", // 󰪣 nf-md-circle_slice_6
    "\u{F0AA4}", // 󰪤 nf-md-circle_slice_7
    "\u{F0AA5}", // 󰪥 nf-md-circle_slice_8
    "\u{F111}",  //  nf-fa-circle
};

/// Nerd Font Powerline Extra pixelation + honeycomb + shades
pub const nerd_pixel_ramp: []const []const u8 = &.{
    " ",
    "\u{E0C7}", //  nf-ple-pixelated_squares_small_mirrored
    "\u{E0C6}", //  nf-ple-pixelated_squares_small
    "░",
    "\u{E0C5}", //  nf-ple-pixelated_squares_big_mirrored
    "\u{E0C4}", //  nf-ple-pixelated_squares_big
    "▒",
    "\u{E0CC}", //  nf-ple-honeycomb
    "▓",
    "█",
};

/// Nerd Font icon mosaic ramp ordered by visual ink density
pub const nerd_icons_ramp: []const []const u8 = &.{
    " ",
    "·",
    "\u{F09DE}", // 󰧞 circle_small
    "\u{EABC}",  //  circle_outline
    "\u{F10C}",  //  fa-circle-o
    "\u{EA71}",  //  cod-circle_filled
    "\u{F444}",  //  oct-dot_fill
    "\u{F006}",  //  fa-star-o
    "\u{F005}",  //  fa-star
    "\u{F111}",  //  fa-circle
    "\u{F0C8}",  //  fa-square
    "\u{F0763}", // 󰝣 nf-md-checkbox_blank
};

/// Nerd Font developer/hacker glyphs ordered by visual density
pub const nerd_dev_ramp: []const []const u8 = &.{
    " ",
    "·",
    "\u{E725}",  //  git-branch
    "\u{F489}",  //  oct-terminal
    "\u{E62B}",  //  vim
    "\u{E795}",  //  dev-terminal
    "\u{E73C}",  //  python
    "\u{F09B}",  //  github
    "\u{E6A9}",  //  zig
    "\u{F031B}", // 󰌛 language
    "\u{F08C0}", // 󰣀 arch/chip
    "█",
};

/// Nerd Font Powerline Extra diagonal wedges & semi-circles used by shape-aware Nerd mode
pub const NerdGlyphs = struct {
    pub const space = " ";
    pub const full = "█";
    pub const shade_light = "░";
    pub const shade_med = "▒";
    pub const shade_dark = "▓";

    // Powerline Extra diagonal wedges (bottom-left, bottom-right, top-left, top-right)
    pub const tri_bl = "\u{E0B8}"; // 
    pub const tri_br = "\u{E0BA}"; // 
    pub const tri_tl = "\u{E0BC}"; // 
    pub const tri_tr = "\u{E0BE}"; // 

    // Powerline arrowheads & rounded caps
    pub const arrow_right = "\u{E0B0}"; // 
    pub const arrow_left = "\u{E0B2}"; // 
    pub const round_right = "\u{E0B4}"; // 
    pub const round_left = "\u{E0B6}"; // 

    // Pixelated transition squares
    pub const pixel_sm = "\u{E0C6}"; // 
    pub const pixel_lg = "\u{E0C4}"; // 

    // Diagonal thin lines (for Nerd edge overlay)
    pub const diag_down = "\u{E0B9}"; // 
    pub const diag_up = "\u{E0BB}"; // 
};

/// Quarter-block lookup table indexed by 4-bit mask:
/// bit 0 (1): top-left, bit 1 (2): top-right, bit 2 (4): bottom-left, bit 3 (8): bottom-right
pub const quarter_blocks: [16][]const u8 = .{
    " ", // 0000
    "▘", // 0001 TL
    "▝", // 0010 TR
    "▀", // 0011 TL+TR
    "▖", // 0100 BL
    "▌", // 0101 TL+BL
    "▞", // 0110 TR+BL
    "▛", // 0111 TL+TR+BL
    "▗", // 1000 BR
    "▚", // 1001 TL+BR
    "▐", // 1010 TR+BR
    "▜", // 1011 TL+TR+BR
    "▄", // 1100 BL+BR
    "▙", // 1101 TL+BL+BR
    "▟", // 1110 TR+BL+BR
    "█", // 1111 all
};

pub fn getRamp(kind: CharsetKind) ?[]const []const u8 {
    return switch (kind) {
        .standard => standard_ramp,
        .short => short_ramp,
        .blocks => blocks_ramp,
        .nerd_circles => nerd_circles_ramp,
        .nerd_pixel => nerd_pixel_ramp,
        .nerd_icons => nerd_icons_ramp,
        .nerd_dev => nerd_dev_ramp,
        else => null,
    };
}

/// Split a UTF-8 string into individual glyph slices (each codepoint as a slice)
/// so `--chars` works seamlessly with both ASCII and multi-byte Nerd Font icons.
pub fn splitUtf8Glyphs(allocator: Allocator, utf8: []const u8) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    errdefer list.deinit(allocator);

    var i: usize = 0;
    while (i < utf8.len) {
        const len = std.unicode.utf8ByteSequenceLength(utf8[i]) catch 1;
        const end = @min(utf8.len, i + len);
        try list.append(allocator, utf8[i..end]);
        i = end;
    }
    return list.toOwnedSlice(allocator);
}

test "splitUtf8Glyphs handles ASCII and Nerd Font glyphs" {
    const gpa = std.testing.allocator;
    const s = " \u{E0B8}\u{F0AA5}@";
    const glyphs = try splitUtf8Glyphs(gpa, s);
    defer gpa.free(glyphs);
    try std.testing.expectEqual(@as(usize, 4), glyphs.len);
    try std.testing.expectEqualStrings(" ", glyphs[0]);
    try std.testing.expectEqualStrings("\u{E0B8}", glyphs[1]);
    try std.testing.expectEqualStrings("\u{F0AA5}", glyphs[2]);
    try std.testing.expectEqualStrings("@", glyphs[3]);
}
