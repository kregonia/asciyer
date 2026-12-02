const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const asciyer = @import("asciyer");

const version_str = "0.1.0";

var stop_animation: std.atomic.Value(bool) = .init(false);

fn handleSigInt(_: std.posix.SIG) callconv(.c) void {
    stop_animation.store(true, .release);
}

const CliConfig = struct {
    input_path: ?[]const u8 = null,
    output_path: ?[]const u8 = null,
    width: ?u32 = null,
    height: u32 = 0,
    aspect: ?f32 = null,
    charset: asciyer.CharsetKind = .standard,
    custom_chars: ?[]const u8 = null,
    color_arg: ?[]const u8 = null,
    invert: bool = false,
    contrast: f32 = 1.0,
    brightness: f32 = 0.0,
    threshold: f32 = 0.5,
    dither: bool = false,
    edge: bool = false,
    bg_arg: []const u8 = "#000000",
    svg_max_dim: u32 = 512,
    frame_index: ?usize = null,
    loops_override: ?u32 = null,
    fps_override: ?f32 = null,
    once: bool = false,
    no_anim: bool = false,
    nerd_info: bool = false,
    list_charsets: bool = false,
    show_help: bool = false,
    show_version: bool = false,
};

pub fn main(init: std.process.Init) !void {
    runMain(init) catch |err| {
        std.debug.print("asciyer: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
}

fn runMain(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    const cfg = parseArgs(args) catch |err| {
        std.debug.print("Error: {s}\nRun `asciyer --help` for usage.\n", .{@errorName(err)});
        std.process.exit(1);
    };

    var stdout_buf: [65536]u8 = undefined;
    var stdout_fw: Io.File.Writer = .init(.stdout(), io, &stdout_buf);
    const stdout = &stdout_fw.interface;

    if (cfg.show_help) {
        try printHelp(stdout);
        try stdout.flush();
        return;
    }
    if (cfg.show_version) {
        try stdout.print("asciyer {s}\n", .{version_str});
        try stdout.flush();
        return;
    }
    if (cfg.list_charsets) {
        try printCharsets(stdout);
        try stdout.flush();
        return;
    }

    const input_path = cfg.input_path orelse {
        try printHelp(stdout);
        try stdout.flush();
        std.process.exit(1);
    };

    // Read input file or stdin ("-")
    const input_bytes: []u8 = if (std.mem.eql(u8, input_path, "-")) blk: {
        var stdin_buf: [16384]u8 = undefined;
        var stdin_fr: Io.File.Reader = .init(.stdin(), io, &stdin_buf);
        break :blk try stdin_fr.interface.allocRemaining(gpa, .unlimited);
    } else try Io.Dir.cwd().readFileAlloc(io, input_path, gpa, .unlimited);
    defer gpa.free(input_bytes);

    // Resolve TTY, color mode, and width
    const is_tty = (Io.File.stdout().isTty(io) catch false) and (cfg.output_path == null);
    const term_cols = detectTerminalCols(io, Io.File.stdout(), init.environ_map);

    const color_mode = resolveColorMode(cfg.color_arg, is_tty, init.environ_map);
    const target_width: u32 = cfg.width orelse if (is_tty) @min(term_cols, 100) else 80;
    const aspect = cfg.aspect orelse 0.5;

    var custom_glyphs: ?[]const []const u8 = null;
    defer if (custom_glyphs) |cg| gpa.free(cg);
    if (cfg.custom_chars) |cc| {
        custom_glyphs = try asciyer.charsets.splitUtf8Glyphs(gpa, cc);
        if (custom_glyphs.?.len == 0) return error.EmptyCustomCharset;
    }

    const bg_color: ?asciyer.Rgba = if (std.ascii.eqlIgnoreCase(cfg.bg_arg, "transparent") or
        std.ascii.eqlIgnoreCase(cfg.bg_arg, "trans") or
        std.ascii.eqlIgnoreCase(cfg.bg_arg, "none"))
        null
    else
        asciyer.decoders.svg.parseColor(cfg.bg_arg, asciyer.Rgba.black) orelse return error.InvalidBackgroundColor;

    const render_opts = asciyer.RenderOptions{
        .width = target_width,
        .height = cfg.height,
        .aspect_ratio = aspect,
        .charset = if (custom_glyphs != null) .custom else cfg.charset,
        .custom_glyphs = custom_glyphs,
        .color = color_mode,
        .invert = cfg.invert,
        .contrast = cfg.contrast,
        .brightness = cfg.brightness,
        .threshold = cfg.threshold,
        .dither = cfg.dither,
        .edge_overlay = cfg.edge,
        .bg_color = bg_color,
    };

    // For SVG, rasterize at higher resolution than target grid so area-averaging & Nerd edges look crisp
    const dims_hint_w = @max(cfg.svg_max_dim, target_width * 4);
    var decoded = try asciyer.decoders.decode(gpa, input_bytes, if (std.mem.eql(u8, input_path, "-")) null else input_path, .{
        .svg_max_dim = dims_hint_w,
    });
    defer decoded.deinit(gpa);

    if (decoded.frames.len == 0) return error.NoFramesDecoded;

    // Single frame mode (non-GIF, --frame, --no-anim, or writing to file)
    if (decoded.frames.len == 1 or cfg.no_anim or cfg.frame_index != null or cfg.output_path != null) {
        const f_idx = @min(decoded.frames.len - 1, cfg.frame_index orelse 0);
        const frame = decoded.frames[f_idx];
        const dims = asciyer.ascii.computeTargetDimensions(frame.width, frame.height, render_opts);

        if (cfg.output_path) |out_path| {
            var out_alloc: Io.Writer.Allocating = .init(gpa);
            defer out_alloc.deinit();
            if (cfg.nerd_info) {
                try asciyer.ascii.renderNerdBanner(&out_alloc.writer, decoded.format, decoded.source_width, decoded.source_height, dims, decoded.frames.len, render_opts.charset, color_mode);
            }
            try asciyer.ascii.renderFrame(gpa, frame, render_opts, &out_alloc.writer);
            try Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = out_alloc.written() });
        } else {
            if (cfg.nerd_info) {
                try asciyer.ascii.renderNerdBanner(stdout, decoded.format, decoded.source_width, decoded.source_height, dims, decoded.frames.len, render_opts.charset, color_mode);
            }
            try asciyer.ascii.renderFrame(gpa, frame, render_opts, stdout);
            try stdout.flush();
        }
        return;
    }

    // Animated GIF playback in terminal
    var pre_frames = try gpa.alloc([]u8, decoded.frames.len);
    for (0..decoded.frames.len) |i| pre_frames[i] = &.{};
    defer {
        for (pre_frames) |buf| {
            if (buf.len > 0) gpa.free(buf);
        }
        gpa.free(pre_frames);
    }

    for (decoded.frames, 0..) |frame, i| {
        var out_alloc: Io.Writer.Allocating = .init(gpa);
        defer out_alloc.deinit();
        if (cfg.nerd_info) {
            const dims = asciyer.ascii.computeTargetDimensions(frame.width, frame.height, render_opts);
            try asciyer.ascii.renderNerdBanner(&out_alloc.writer, decoded.format, decoded.source_width, decoded.source_height, dims, decoded.frames.len, render_opts.charset, color_mode);
        }
        try asciyer.ascii.renderFrame(gpa, frame, render_opts, &out_alloc.writer);
        pre_frames[i] = try gpa.dupe(u8, out_alloc.written());
    }

    // When stdout is NOT a TTY (piped/redirected), default to 1 loop so pipes don't hang forever
    const total_loops: u32 = if (cfg.once)
        1
    else if (cfg.loops_override) |l|
        l
    else if (!is_tty)
        1
    else
        decoded.loop_count;

    const use_ansi_cursor = is_tty;

    if (use_ansi_cursor) {
        if (builtin.os.tag != .windows) {
            const sa: std.posix.Sigaction = .{
                .handler = .{ .handler = handleSigInt },
                .mask = std.posix.sigemptyset(),
                .flags = 0,
            };
            std.posix.sigaction(std.posix.SIG.INT, &sa, null);
        }
        // Hide cursor & clear screen
        try stdout.writeAll("\x1b[?25l\x1b[2J");
        try stdout.flush();
    }

    var loop_i: u32 = 0;
    outer: while (!stop_animation.load(.acquire) and (total_loops == 0 or loop_i < total_loops)) : (loop_i += 1) {
        for (decoded.frames, 0..) |frame, fi| {
            if (stop_animation.load(.acquire)) break :outer;
            if (use_ansi_cursor) {
                try stdout.writeAll("\x1b[H");
            }
            try stdout.writeAll(pre_frames[fi]);
            try stdout.flush();

            if (!is_tty and cfg.fps_override == null and !cfg.once) {
                // In non-TTY pipe mode without explicit --fps, emit frames without stalling
                continue;
            }

            const delay_ms: u32 = if (cfg.fps_override) |fps|
                @max(10, @as(u32, @intFromFloat(@round(1000.0 / @max(0.1, fps)))))
            else
                @max(16, frame.delay_ms);

            var remaining: u32 = delay_ms;
            while (remaining > 0 and !stop_animation.load(.acquire)) {
                const step = @min(remaining, 50);
                io.sleep(Io.Duration.fromMilliseconds(@intCast(step)), .awake) catch break :outer;
                remaining -= step;
            }
        }
    }

    if (use_ansi_cursor) {
        try stdout.writeAll("\x1b[?25h\x1b[0m");
        try stdout.flush();
    }
}

fn resolveColorMode(arg: ?[]const u8, is_tty: bool, env: *std.process.Environ.Map) asciyer.ColorMode {
    if (arg) |a| {
        if (!std.mem.eql(u8, a, "auto")) {
            return asciyer.ColorMode.fromString(a) orelse .truecolor;
        }
    }
    if (env.get("NO_COLOR")) |nc| {
        if (nc.len > 0) return .none;
    }
    if (!is_tty) return .none;
    if (env.get("COLORTERM")) |ct| {
        if (std.mem.eql(u8, ct, "truecolor") or std.mem.eql(u8, ct, "24bit")) return .truecolor;
    }
    return .truecolor;
}

fn detectTerminalCols(io: Io, file: Io.File, env: *std.process.Environ.Map) u32 {
    if (builtin.os.tag != .windows) {
        var winsize: std.posix.winsize = .{ .row = 0, .col = 0, .xpixel = 0, .ypixel = 0 };
        if (io.operate(.{ .device_io_control = .{
            .file = file,
            .code = std.posix.T.IOCGWINSZ,
            .arg = &winsize,
        } })) |res| {
            if (res.device_io_control >= 0 and winsize.col > 0) {
                return winsize.col;
            }
        } else |_| {}
    }
    if (env.get("COLUMNS")) |cols_s| {
        if (std.fmt.parseInt(u32, cols_s, 10)) |c| {
            if (c > 0) return c;
        } else |_| {}
    }
    return 80;
}

fn parseArgs(args: []const []const u8) !CliConfig {
    var cfg = CliConfig{};
    var end_of_flags = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (!end_of_flags and std.mem.eql(u8, arg, "--")) {
            end_of_flags = true;
            continue;
        }
        if (end_of_flags) {
            cfg.input_path = arg;
            continue;
        }
        if (std.mem.eql(u8, arg, "--help")) {
            cfg.show_help = true;
        } else if (std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-V")) {
            cfg.show_version = true;
        } else if (std.mem.eql(u8, arg, "--list-charsets")) {
            cfg.list_charsets = true;
        } else if (std.mem.eql(u8, arg, "-w") or std.mem.eql(u8, arg, "--width")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            const w = try std.fmt.parseInt(u32, args[i], 10);
            if (w == 0) return error.InvalidWidth;
            cfg.width = w;
        } else if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--height")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.height = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, arg, "-a") or std.mem.eql(u8, arg, "--aspect")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            const a = try std.fmt.parseFloat(f32, args[i]);
            if (!(a > 0.0)) return error.InvalidAspect;
            cfg.aspect = a;
        } else if (std.mem.eql(u8, arg, "-c") or std.mem.eql(u8, arg, "--charset")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.charset = asciyer.CharsetKind.fromString(args[i]) orelse return error.UnknownCharset;
        } else if (std.mem.eql(u8, arg, "--chars")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            if (args[i].len == 0) return error.EmptyCustomCharset;
            cfg.custom_chars = args[i];
        } else if (std.mem.eql(u8, arg, "--color")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            if (!std.mem.eql(u8, args[i], "auto") and asciyer.ColorMode.fromString(args[i]) == null) {
                return error.UnknownColorMode;
            }
            cfg.color_arg = args[i];
        } else if (std.mem.eql(u8, arg, "-i") or std.mem.eql(u8, arg, "--invert")) {
            cfg.invert = true;
        } else if (std.mem.eql(u8, arg, "--contrast")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.contrast = try std.fmt.parseFloat(f32, args[i]);
        } else if (std.mem.eql(u8, arg, "--brightness")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.brightness = try std.fmt.parseFloat(f32, args[i]);
        } else if (std.mem.eql(u8, arg, "--threshold")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.threshold = try std.fmt.parseFloat(f32, args[i]);
        } else if (std.mem.eql(u8, arg, "-d") or std.mem.eql(u8, arg, "--dither")) {
            cfg.dither = true;
        } else if (std.mem.eql(u8, arg, "-e") or std.mem.eql(u8, arg, "--edge")) {
            cfg.edge = true;
        } else if (std.mem.eql(u8, arg, "--bg")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.bg_arg = args[i];
        } else if (std.mem.eql(u8, arg, "--svg-scale")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            const sc = try std.fmt.parseInt(u32, args[i], 10);
            if (sc == 0) return error.InvalidSvgScale;
            cfg.svg_max_dim = sc;
        } else if (std.mem.eql(u8, arg, "--frame")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.frame_index = try std.fmt.parseInt(usize, args[i], 10);
        } else if (std.mem.eql(u8, arg, "--loops")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.loops_override = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, arg, "--fps")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            const fps = try std.fmt.parseFloat(f32, args[i]);
            if (!(fps > 0.0)) return error.InvalidFps;
            cfg.fps_override = fps;
        } else if (std.mem.eql(u8, arg, "--once")) {
            cfg.once = true;
        } else if (std.mem.eql(u8, arg, "--no-anim")) {
            cfg.no_anim = true;
        } else if (std.mem.eql(u8, arg, "--nerd-info")) {
            cfg.nerd_info = true;
        } else if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--out")) {
            i += 1;
            if (i >= args.len) return error.MissingArgumentValue;
            cfg.output_path = args[i];
        } else if (std.mem.startsWith(u8, arg, "-") and arg.len > 1) {
            return error.UnknownFlag;
        } else {
            cfg.input_path = arg;
        }
    }
    return cfg;
}

fn printHelp(w: *Io.Writer) !void {
    try w.writeAll(
        \\asciyer - Convert images, SVG, and animated GIFs into ASCII & Nerd Font terminal art
        \\
        \\USAGE:
        \\  asciyer <input> [options]
        \\  cat image.png | asciyer - [options]
        \\
        \\SUPPORTED INPUTS:
        \\  Images : PNG, JPEG, WebP, BMP, PPM/PGM/PBM, TGA, QOI, TIFF, HEIC
        \\  Vector : SVG (pure-Zig parser & 4x4 supersampled rasterizer)
        \\  Anim   : GIF87a / GIF89a (multi-frame terminal playback)
        \\
        \\OPTIONS:
        \\  -w, --width <N>         Output width in terminal columns (default: auto TTY / 80)
        \\  -h, --height <N>        Output height in rows (default: preserve aspect ratio)
        \\  -a, --aspect <F>        Terminal character aspect ratio (default: 0.5)
        \\  -c, --charset <NAME>    Charset preset (see --list-charsets)
        \\      --chars <UTF8>      Custom UTF-8 glyph ramp (supports Nerd Font icons)
        \\      --color <MODE>      Color mode: auto, truecolor, 256, 16, none
        \\  -i, --invert            Invert luminance (useful for light terminal backgrounds)
        \\      --contrast <F>      Contrast multiplier (default: 1.0)
        \\      --brightness <F>    Brightness offset -1.0..1.0 (default: 0.0)
        \\      --threshold <F>     Subpixel threshold 0.0..1.0 (default: 0.5)
        \\  -d, --dither            Enable Floyd-Steinberg dithering
        \\  -e, --edge              Overlay Sobel edges (Nerd/Unicode lines in Nerd modes)
        \\      --bg <HEX|trans>    Background color for alpha flattening (default: #000000)
        \\      --svg-scale <N>     Max SVG rasterize size in px (default: 512)
        \\      --frame <N>         Render specific GIF frame index (0-based)
        \\      --fps <F>           Override animated GIF framerate
        \\      --loops <N>         Override GIF loop count (0 = infinite)
        \\      --once              Play animated GIF once and exit
        \\      --no-anim           Render only first frame of GIF
        \\      --nerd-info         Print Nerd Font metadata badge above art
        \\  -o, --out <PATH>        Write output to file
        \\      --list-charsets     List all ASCII, Unicode, and Nerd Font presets
        \\      --help              Show this help
        \\  -V, --version           Show version
        \\
    );
}

fn printCharsets(w: *Io.Writer) !void {
    try w.writeAll("Available charsets:\n\n");
    const kinds = [_]asciyer.CharsetKind{
        .standard,
        .short,
        .blocks,
        .halfblock,
        .quarter,
        .braille,
        .nerd,
        .nerd_circles,
        .nerd_pixel,
        .nerd_icons,
        .nerd_dev,
    };
    for (kinds) |k| {
        try w.print("  {s: <14} - {s}\n", .{ @tagName(k), k.label() });
        if (asciyer.charsets.getRamp(k)) |ramp| {
            try w.writeAll("                   sample: ");
            for (ramp) |g| try w.writeAll(g);
            try w.writeByte('\n');
        } else if (k == .nerd) {
            try w.writeAll("                   sample: \u{E0C7}░\u{E0C6}▒▓█ \u{E0B8}\u{E0BA}\u{E0BC}\u{E0BE} \u{E0B0}\u{E0B2}\u{E0B4}\u{E0B6}\n");
        } else if (k == .braille) {
            try w.writeAll("                   sample: ⠀⠄⠆⠇⠏⠟⠿⣿\n");
        } else if (k == .halfblock) {
            try w.writeAll("                   sample: ▀▄█\n");
        } else if (k == .quarter) {
            try w.writeAll("                   sample: ▘▝▀▖▌▞▛▗▚▐▜▄▙▟█\n");
        }
    }
}

test "parseArgs basic flags and validation" {
    const argv = [_][]const u8{
        "asciyer",
        "logo.svg",
        "-w",
        "64",
        "-c",
        "nerd",
        "--color",
        "truecolor",
        "-d",
        "-e",
        "--nerd-info",
    };
    const cfg = try parseArgs(&argv);
    try std.testing.expectEqualStrings("logo.svg", cfg.input_path.?);
    try std.testing.expectEqual(@as(?u32, 64), cfg.width);
    try std.testing.expectEqual(asciyer.CharsetKind.nerd, cfg.charset);
    try std.testing.expect(cfg.dither);
    try std.testing.expect(cfg.edge);
    try std.testing.expect(cfg.nerd_info);

    const bad_chars = [_][]const u8{ "asciyer", "a.png", "--chars", "" };
    try std.testing.expectError(error.EmptyCustomCharset, parseArgs(&bad_chars));

    const bad_width = [_][]const u8{ "asciyer", "a.png", "-w", "0" };
    try std.testing.expectError(error.InvalidWidth, parseArgs(&bad_width));
}
