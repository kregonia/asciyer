const std = @import("std");
const Allocator = std.mem.Allocator;
const img = @import("../image.zig");
const Rgba = img.Rgba;
const Frame = img.Frame;
const Image = img.Image;

pub fn isSvg(data: []const u8) bool {
    var s = data;
    if (s.len >= 3 and s[0] == 0xEF and s[1] == 0xBB and s[2] == 0xBF) s = s[3..];
    const check_len = @min(s.len, 8192);
    const prefix = s[0..check_len];
    return std.mem.indexOf(u8, prefix, "<svg") != null or
        std.mem.indexOf(u8, prefix, "<SVG") != null;
}

pub const DecodeOptions = struct {
    target_width: u32 = 0, // 0 = auto from SVG width/viewBox (clamped to sensible size)
    target_height: u32 = 0,
    max_dim: u32 = 512,
};

pub fn decode(allocator: Allocator, data: []const u8, opts: DecodeOptions) !Image {
    var arena_inst = std.heap.ArenaAllocator.init(allocator);
    defer arena_inst.deinit();
    const arena = arena_inst.allocator();

    var parser = XmlParser{ .src = data, .pos = 0, .arena = arena };
    const root = (try parser.parseDocument()) orelse return error.InvalidSvg;
    const svg_node = findSvgNode(root) orelse return error.InvalidSvg;

    var ctx = SvgContext{
        .arena = arena,
        .id_map = .empty,
        .css_rules = .empty,
    };

    try ctx.collectDefsAndStyles(svg_node);

    // Determine viewBox and target pixel dimensions
    const attr_w = parseLength(svg_node.getAttr("width"));
    const attr_h = parseLength(svg_node.getAttr("height"));
    const vb = parseViewBox(svg_node.getAttr("viewBox")) orelse ViewBox{
        .x = 0,
        .y = 0,
        .w = attr_w orelse 100.0,
        .h = attr_h orelse 100.0,
    };
    const vb_w = if (vb.w > 0) vb.w else 100.0;
    const vb_h = if (vb.h > 0) vb.h else 100.0;

    const intrinsic_w = attr_w orelse vb_w;
    const intrinsic_h = attr_h orelse vb_h;
    const aspect = intrinsic_w / @max(0.001, intrinsic_h);

    var out_w: u32 = undefined;
    var out_h: u32 = undefined;
    if (opts.target_width > 0 and opts.target_height > 0) {
        out_w = opts.target_width;
        out_h = opts.target_height;
    } else if (opts.target_width > 0) {
        out_w = opts.target_width;
        out_h = @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out_w)) / aspect))));
    } else if (opts.target_height > 0) {
        out_h = opts.target_height;
        out_w = @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out_h)) * aspect))));
    } else {
        const max_d = @as(f32, @floatFromInt(opts.max_dim));
        if (intrinsic_w >= intrinsic_h) {
            out_w = @max(1, @as(u32, @intFromFloat(@round(@min(max_d, @max(128.0, intrinsic_w))))));
            out_h = @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out_w)) / aspect))));
        } else {
            out_h = @max(1, @as(u32, @intFromFloat(@round(@min(max_d, @max(128.0, intrinsic_h))))));
            out_w = @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out_h)) * aspect))));
        }
    }

    const pixels = try allocator.alloc(Rgba, @as(usize, out_w) * @as(usize, out_h));
    errdefer allocator.free(pixels);
    @memset(pixels, Rgba.transparent);

    const sx = @as(f32, @floatFromInt(out_w)) / vb_w;
    const sy = @as(f32, @floatFromInt(out_h)) / vb_h;
    const par_none = if (svg_node.getAttr("preserveAspectRatio")) |par|
        std.mem.eql(u8, std.mem.trim(u8, par, " \t\r\n"), "none")
    else
        false;
    const base_xform: Matrix = if (par_none) .{
        .a = sx,
        .b = 0,
        .c = 0,
        .d = sy,
        .e = -vb.x * sx,
        .f = -vb.y * sy,
    } else blk: {
        const scale = @min(sx, sy);
        const tx = (@as(f32, @floatFromInt(out_w)) - vb_w * scale) * 0.5 - vb.x * scale;
        const ty = (@as(f32, @floatFromInt(out_h)) - vb_h * scale) * 0.5 - vb.y * scale;
        break :blk .{ .a = scale, .b = 0, .c = 0, .d = scale, .e = tx, .f = ty };
    };
    const base_style = Style{};

    var rast = Rasterizer{
        .arena = arena,
        .width = out_w,
        .height = out_h,
        .pixels = pixels,
        .ctx = &ctx,
    };

    try rast.renderNode(svg_node, base_xform, base_style, true);

    const frames = try allocator.alloc(Frame, 1);
    frames[0] = .{
        .width = out_w,
        .height = out_h,
        .pixels = pixels,
        .delay_ms = 0,
    };

    return .{
        .frames = frames,
        .loop_count = 0,
        .format = .svg,
        .source_width = out_w,
        .source_height = out_h,
    };
}

// ============================================================================
// XML DOM & CSS Parser
// ============================================================================

const Attr = struct {
    name: []const u8,
    value: []const u8,
};

const XmlNode = struct {
    tag: []const u8,
    attrs: []Attr,
    children: []*XmlNode,
    text: []const u8,

    fn getAttr(self: *const XmlNode, key: []const u8) ?[]const u8 {
        for (self.attrs) |a| {
            if (std.mem.eql(u8, a.name, key)) return a.value;
        }
        return null;
    }
};

fn findSvgNode(node: *XmlNode) ?*XmlNode {
    if (std.ascii.eqlIgnoreCase(node.tag, "svg")) return node;
    for (node.children) |ch| {
        if (findSvgNode(ch)) |found| return found;
    }
    return null;
}

const XmlParser = struct {
    src: []const u8,
    pos: usize,
    arena: Allocator,

    fn skipWs(self: *XmlParser) void {
        while (self.pos < self.src.len and std.ascii.isWhitespace(self.src[self.pos])) {
            self.pos += 1;
        }
    }

    fn parseDocument(self: *XmlParser) anyerror!?*XmlNode {
        while (self.pos < self.src.len) {
            self.skipWs();
            if (self.pos >= self.src.len) break;
            if (self.src[self.pos] != '<') {
                self.pos += 1;
                continue;
            }
            if (self.startsWith("<!--")) {
                self.skipUntil("-->");
                continue;
            }
            if (self.startsWith("<?")) {
                self.skipUntil("?>");
                continue;
            }
            if (self.startsWith("<!")) {
                self.skipDoctype();
                continue;
            }
            if (self.startsWith("</")) {
                self.skipUntil(">");
                continue;
            }
            return try self.parseElement();
        }
        return null;
    }

    fn startsWith(self: *const XmlParser, prefix: []const u8) bool {
        return self.pos + prefix.len <= self.src.len and
            std.mem.eql(u8, self.src[self.pos .. self.pos + prefix.len], prefix);
    }

    fn skipUntil(self: *XmlParser, end_seq: []const u8) void {
        if (std.mem.indexOfPos(u8, self.src, self.pos, end_seq)) |idx| {
            self.pos = idx + end_seq.len;
        } else {
            self.pos = self.src.len;
        }
    }

    fn skipDoctype(self: *XmlParser) void {
        var depth: usize = 0;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            self.pos += 1;
            if (c == '[') depth += 1 else if (c == ']' and depth > 0) depth -= 1 else if (c == '>' and depth == 0) break;
        }
    }

    fn parseElement(self: *XmlParser) anyerror!*XmlNode {
        self.pos += 1; // '<'
        const tag_start = self.pos;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (std.ascii.isWhitespace(c) or c == '>' or c == '/') break;
            self.pos += 1;
        }
        const raw_tag = self.src[tag_start..self.pos];
        const tag = if (std.mem.lastIndexOfScalar(u8, raw_tag, ':')) |colon| raw_tag[colon + 1 ..] else raw_tag;

        var attrs: std.ArrayList(Attr) = .empty;
        var self_closing = false;

        while (self.pos < self.src.len) {
            self.skipWs();
            if (self.pos >= self.src.len) break;
            if (self.startsWith("/>")) {
                self.pos += 2;
                self_closing = true;
                break;
            }
            if (self.src[self.pos] == '>') {
                self.pos += 1;
                break;
            }
            const name_start = self.pos;
            while (self.pos < self.src.len) {
                const c = self.src[self.pos];
                if (std.ascii.isWhitespace(c) or c == '=' or c == '>' or c == '/') break;
                self.pos += 1;
            }
            const attr_name = self.src[name_start..self.pos];
            self.skipWs();
            var attr_val: []const u8 = "";
            if (self.pos < self.src.len and self.src[self.pos] == '=') {
                self.pos += 1;
                self.skipWs();
                if (self.pos < self.src.len and (self.src[self.pos] == '"' or self.src[self.pos] == '\'')) {
                    const quote = self.src[self.pos];
                    self.pos += 1;
                    const val_start = self.pos;
                    while (self.pos < self.src.len and self.src[self.pos] != quote) {
                        self.pos += 1;
                    }
                    attr_val = try decodeXmlEntities(self.arena, self.src[val_start..self.pos]);
                    if (self.pos < self.src.len) self.pos += 1;
                }
            }
            if (attr_name.len > 0) {
                try attrs.append(self.arena, .{ .name = attr_name, .value = attr_val });
            }
        }

        var children: std.ArrayList(*XmlNode) = .empty;
        var text_buf: std.ArrayList(u8) = .empty;

        if (!self_closing) {
            while (self.pos < self.src.len) {
                if (self.src[self.pos] != '<') {
                    const t_start = self.pos;
                    while (self.pos < self.src.len and self.src[self.pos] != '<') self.pos += 1;
                    try text_buf.appendSlice(self.arena, self.src[t_start..self.pos]);
                    continue;
                }
                if (self.startsWith("<!--")) {
                    self.skipUntil("-->");
                    continue;
                }
                if (self.startsWith("<![CDATA[")) {
                    self.pos += 9;
                    const c_start = self.pos;
                    if (std.mem.indexOfPos(u8, self.src, self.pos, "]]>")) |end_i| {
                        try text_buf.appendSlice(self.arena, self.src[c_start..end_i]);
                        self.pos = end_i + 3;
                    } else {
                        self.pos = self.src.len;
                    }
                    continue;
                }
                if (self.startsWith("</")) {
                    self.skipUntil(">");
                    break;
                }
                if (self.startsWith("<!") or self.startsWith("<?")) {
                    self.skipUntil(">");
                    continue;
                }
                const child = try self.parseElement();
                try children.append(self.arena, child);
            }
        }

        const node = try self.arena.create(XmlNode);
        node.* = .{
            .tag = tag,
            .attrs = try attrs.toOwnedSlice(self.arena),
            .children = try children.toOwnedSlice(self.arena),
            .text = try text_buf.toOwnedSlice(self.arena),
        };
        return node;
    }
};

fn decodeXmlEntities(arena: Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, s, '&') == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') {
            if (std.mem.startsWith(u8, s[i..], "&lt;")) {
                try out.append(arena, '<');
                i += 4;
                continue;
            } else if (std.mem.startsWith(u8, s[i..], "&gt;")) {
                try out.append(arena, '>');
                i += 4;
                continue;
            } else if (std.mem.startsWith(u8, s[i..], "&amp;")) {
                try out.append(arena, '&');
                i += 5;
                continue;
            } else if (std.mem.startsWith(u8, s[i..], "&quot;")) {
                try out.append(arena, '"');
                i += 6;
                continue;
            } else if (std.mem.startsWith(u8, s[i..], "&apos;")) {
                try out.append(arena, '\'');
                i += 6;
                continue;
            }
        }
        try out.append(arena, s[i]);
        i += 1;
    }
    return out.toOwnedSlice(arena);
}

// ============================================================================
// Context, CSS Rules, Gradients, Styles
// ============================================================================

const CssRule = struct {
    selector: []const u8,
    declarations: []const u8,
};

const SvgContext = struct {
    arena: Allocator,
    id_map: std.StringHashMapUnmanaged(*XmlNode),
    css_rules: std.ArrayList(CssRule),

    fn collectDefsAndStyles(self: *SvgContext, node: *XmlNode) anyerror!void {
        if (node.getAttr("id")) |id| {
            try self.id_map.put(self.arena, id, node);
        }
        if (std.ascii.eqlIgnoreCase(node.tag, "style")) {
            try self.parseCss(node.text);
        }
        for (node.children) |ch| {
            try self.collectDefsAndStyles(ch);
        }
    }

    fn parseCss(self: *SvgContext, css: []const u8) !void {
        var i: usize = 0;
        while (i < css.len) {
            // Skip comments
            if (i + 1 < css.len and css[i] == '/' and css[i + 1] == '*') {
                if (std.mem.indexOfPos(u8, css, i + 2, "*/")) |end_c| {
                    i = end_c + 2;
                    continue;
                } else break;
            }
            const open = std.mem.indexOfScalarPos(u8, css, i, '{') orelse break;
            const close = std.mem.indexOfScalarPos(u8, css, open + 1, '}') orelse break;
            const sel_group = std.mem.trim(u8, css[i..open], " \t\r\n");
            const decls = std.mem.trim(u8, css[open + 1 .. close], " \t\r\n");
            var it = std.mem.splitScalar(u8, sel_group, ',');
            while (it.next()) |raw_sel| {
                const sel = std.mem.trim(u8, raw_sel, " \t\r\n");
                if (sel.len > 0 and decls.len > 0) {
                    try self.css_rules.append(self.arena, .{ .selector = sel, .declarations = decls });
                }
            }
            i = close + 1;
        }
    }
};

const Paint = union(enum) {
    none,
    solid: Rgba,
    gradient: *XmlNode,
};

const FillRule = enum { nonzero, evenodd };
const LineCap = enum { butt, round, square };
const LineJoin = enum { miter, round, bevel };

const Style = struct {
    fill: Paint = .{ .solid = Rgba.black },
    stroke: Paint = .none,
    stroke_width: f32 = 1.0,
    stroke_linecap: LineCap = .butt,
    stroke_linejoin: LineJoin = .miter,
    fill_rule: FillRule = .nonzero,
    fill_opacity: f32 = 1.0,
    stroke_opacity: f32 = 1.0,
    opacity: f32 = 1.0,
    current_color: Rgba = Rgba.black,
    visible: bool = true,
};

fn resolveStyle(ctx: *const SvgContext, node: *const XmlNode, parent: Style) Style {
    var st = parent;
    // Inherited properties remain; opacity does not inherit multiplicatively in SVG (it creates a group, we multiply locally)
    st.opacity = 1.0;

    if (node.getAttr("color")) |c| {
        if (parseColor(c, st.current_color)) |rgba| st.current_color = rgba;
    }

    // Apply matching CSS rules (tag, .class, #id)
    for (ctx.css_rules.items) |rule| {
        if (matchesSelector(node, rule.selector)) {
            applyStyleString(ctx, &st, rule.declarations);
        }
    }

    // Presentation attributes
    const pres_keys = [_][]const u8{
        "fill",       "stroke",      "stroke-width",   "stroke-linecap",
        "stroke-linejoin", "fill-rule", "fill-opacity", "stroke-opacity",
        "opacity",    "display",     "visibility",
    };
    for (pres_keys) |k| {
        if (node.getAttr(k)) |v| {
            applyStyleProp(ctx, &st, k, v);
        }
    }

    // Inline style="..." has highest precedence
    if (node.getAttr("style")) |style_str| {
        applyStyleString(ctx, &st, style_str);
    }

    // Multiply group opacity
    st.opacity = parent.opacity * st.opacity;
    return st;
}

fn matchesSelector(node: *const XmlNode, sel: []const u8) bool {
    if (sel.len == 0) return false;
    if (sel[0] == '#') {
        const id_attr = node.getAttr("id") orelse return false;
        return std.mem.eql(u8, id_attr, sel[1..]);
    }
    if (std.mem.indexOfScalar(u8, sel, '.')) |dot_i| {
        const tag_part = sel[0..dot_i];
        if (tag_part.len > 0 and !std.ascii.eqlIgnoreCase(node.tag, tag_part)) {
            return false;
        }
        const cls_attr = node.getAttr("class") orelse return false;
        var req_it = std.mem.splitScalar(u8, sel[dot_i + 1 ..], '.');
        while (req_it.next()) |req_cls| {
            if (req_cls.len == 0) continue;
            var found = false;
            var tok_it = std.mem.tokenizeAny(u8, cls_attr, " \t\r\n");
            while (tok_it.next()) |tok| {
                if (std.mem.eql(u8, tok, req_cls)) {
                    found = true;
                    break;
                }
            }
            if (!found) return false;
        }
        return true;
    }
    return std.ascii.eqlIgnoreCase(node.tag, sel);
}

fn applyStyleString(ctx: *const SvgContext, st: *Style, s: []const u8) void {
    var it = std.mem.splitScalar(u8, s, ';');
    while (it.next()) |decl| {
        const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
        const key = std.mem.trim(u8, decl[0..colon], " \t\r\n");
        const val = std.mem.trim(u8, decl[colon + 1 ..], " \t\r\n");
        applyStyleProp(ctx, st, key, val);
    }
}

fn applyStyleProp(ctx: *const SvgContext, st: *Style, key: []const u8, val: []const u8) void {
    if (std.mem.eql(u8, key, "fill")) {
        st.fill = parsePaint(ctx, val, st.current_color);
    } else if (std.mem.eql(u8, key, "stroke")) {
        st.stroke = parsePaint(ctx, val, st.current_color);
    } else if (std.mem.eql(u8, key, "stroke-width")) {
        if (parseLength(val)) |w| st.stroke_width = @max(0.0, w);
    } else if (std.mem.eql(u8, key, "stroke-linecap")) {
        if (std.mem.eql(u8, val, "round")) st.stroke_linecap = .round else if (std.mem.eql(u8, val, "square")) st.stroke_linecap = .square else st.stroke_linecap = .butt;
    } else if (std.mem.eql(u8, key, "stroke-linejoin")) {
        if (std.mem.eql(u8, val, "round")) st.stroke_linejoin = .round else if (std.mem.eql(u8, val, "bevel")) st.stroke_linejoin = .bevel else st.stroke_linejoin = .miter;
    } else if (std.mem.eql(u8, key, "fill-rule")) {
        if (std.mem.eql(u8, val, "evenodd")) st.fill_rule = .evenodd else st.fill_rule = .nonzero;
    } else if (std.mem.eql(u8, key, "fill-opacity")) {
        if (parseFloat(val)) |f| st.fill_opacity = std.math.clamp(f, 0.0, 1.0);
    } else if (std.mem.eql(u8, key, "stroke-opacity")) {
        if (parseFloat(val)) |f| st.stroke_opacity = std.math.clamp(f, 0.0, 1.0);
    } else if (std.mem.eql(u8, key, "opacity")) {
        if (parseFloat(val)) |f| st.opacity = std.math.clamp(f, 0.0, 1.0);
    } else if (std.mem.eql(u8, key, "color")) {
        if (parseColor(val, st.current_color)) |c| st.current_color = c;
    } else if (std.mem.eql(u8, key, "display")) {
        if (std.mem.eql(u8, val, "none")) st.visible = false;
    } else if (std.mem.eql(u8, key, "visibility")) {
        if (std.mem.eql(u8, val, "hidden") or std.mem.eql(u8, val, "collapse")) st.visible = false;
    }
}

fn parsePaint(ctx: *const SvgContext, raw: []const u8, current_color: Rgba) Paint {
    const val = std.mem.trim(u8, raw, " \t\r\n");
    if (std.ascii.eqlIgnoreCase(val, "none") or std.ascii.eqlIgnoreCase(val, "transparent")) return .none;
    if (std.mem.startsWith(u8, val, "url(")) {
        if (std.mem.indexOfScalar(u8, val, '#')) |hash_i| {
            const end_i = std.mem.indexOfAnyPos(u8, val, hash_i + 1, ") \t'\"") orelse val.len;
            const id = val[hash_i + 1 .. end_i];
            if (ctx.id_map.get(id)) |grad_node| {
                return .{ .gradient = grad_node };
            }
        }
        return .none;
    }
    if (parseColor(val, current_color)) |c| return .{ .solid = c };
    return .none;
}

// ============================================================================
// Geometry, Transforms & Path Parsing
// ============================================================================

const Vec2 = struct {
    x: f32,
    y: f32,
};

const Matrix = struct {
    a: f32 = 1,
    b: f32 = 0,
    c: f32 = 0,
    d: f32 = 1,
    e: f32 = 0,
    f: f32 = 0,

    pub const identity: Matrix = .{};

    pub fn mul(self: Matrix, other: Matrix) Matrix {
        return .{
            .a = self.a * other.a + self.c * other.b,
            .b = self.b * other.a + self.d * other.b,
            .c = self.a * other.c + self.c * other.d,
            .d = self.b * other.c + self.d * other.d,
            .e = self.a * other.e + self.c * other.f + self.e,
            .f = self.b * other.e + self.d * other.f + self.f,
        };
    }

    pub fn apply(self: Matrix, p: Vec2) Vec2 {
        return .{
            .x = self.a * p.x + self.c * p.y + self.e,
            .y = self.b * p.x + self.d * p.y + self.f,
        };
    }

    pub fn approxScale(self: Matrix) f32 {
        const sx = @sqrt(self.a * self.a + self.b * self.b);
        const sy = @sqrt(self.c * self.c + self.d * self.d);
        return (sx + sy) * 0.5;
    }

    pub fn inverse(self: Matrix) ?Matrix {
        const det = self.a * self.d - self.b * self.c;
        if (@abs(det) < 1e-12) return null;
        const inv_det = 1.0 / det;
        return .{
            .a = self.d * inv_det,
            .b = -self.b * inv_det,
            .c = -self.c * inv_det,
            .d = self.a * inv_det,
            .e = (self.c * self.f - self.d * self.e) * inv_det,
            .f = (self.b * self.e - self.a * self.f) * inv_det,
        };
    }
};

fn parseTransformList(s: ?[]const u8) Matrix {
    const raw = s orelse return Matrix.identity;
    var mat = Matrix.identity;
    var i: usize = 0;
    while (i < raw.len) {
        while (i < raw.len and (std.ascii.isWhitespace(raw[i]) or raw[i] == ',')) i += 1;
        if (i >= raw.len) break;
        const name_start = i;
        while (i < raw.len and raw[i] != '(') i += 1;
        if (i >= raw.len) break;
        const fname = std.mem.trim(u8, raw[name_start..i], " \t\r\n");
        i += 1; // '('
        const args_start = i;
        while (i < raw.len and raw[i] != ')') i += 1;
        const args_str = raw[args_start..i];
        if (i < raw.len) i += 1;

        var args_buf: [8]f32 = undefined;
        var nargs: usize = 0;
        var num_pos: usize = 0;
        while (nargs < 8) {
            if (nextNumber(args_str, &num_pos)) |v| {
                args_buf[nargs] = v;
                nargs += 1;
            } else break;
        }

        if (std.mem.eql(u8, fname, "matrix") and nargs >= 6) {
            mat = mat.mul(.{ .a = args_buf[0], .b = args_buf[1], .c = args_buf[2], .d = args_buf[3], .e = args_buf[4], .f = args_buf[5] });
        } else if (std.mem.eql(u8, fname, "translate") and nargs >= 1) {
            const tx = args_buf[0];
            const ty: f32 = if (nargs >= 2) args_buf[1] else 0;
            mat = mat.mul(.{ .e = tx, .f = ty });
        } else if (std.mem.eql(u8, fname, "scale") and nargs >= 1) {
            const sx = args_buf[0];
            const sy: f32 = if (nargs >= 2) args_buf[1] else sx;
            mat = mat.mul(.{ .a = sx, .d = sy });
        } else if (std.mem.eql(u8, fname, "rotate") and nargs >= 1) {
            const rad = args_buf[0] * std.math.pi / 180.0;
            const cs = @cos(rad);
            const sn = @sin(rad);
            if (nargs >= 3) {
                const cx = args_buf[1];
                const cy = args_buf[2];
                mat = mat.mul(.{ .e = cx, .f = cy });
                mat = mat.mul(.{ .a = cs, .b = sn, .c = -sn, .d = cs });
                mat = mat.mul(.{ .e = -cx, .f = -cy });
            } else {
                mat = mat.mul(.{ .a = cs, .b = sn, .c = -sn, .d = cs });
            }
        } else if (std.mem.eql(u8, fname, "skewX") and nargs >= 1) {
            const t = @tan(args_buf[0] * std.math.pi / 180.0);
            mat = mat.mul(.{ .c = t });
        } else if (std.mem.eql(u8, fname, "skewY") and nargs >= 1) {
            const t = @tan(args_buf[0] * std.math.pi / 180.0);
            mat = mat.mul(.{ .b = t });
        }
    }
    return mat;
}

const Subpath = struct {
    pts: std.ArrayList(Vec2),
    closed: bool = false,
};

const PathBuilder = struct {
    arena: Allocator,
    subpaths: std.ArrayList(Subpath),

    fn init(arena: Allocator) PathBuilder {
        return .{ .arena = arena, .subpaths = .empty };
    }

    fn moveTo(self: *PathBuilder, p: Vec2) !void {
        var sp = Subpath{ .pts = .empty, .closed = false };
        try sp.pts.append(self.arena, p);
        try self.subpaths.append(self.arena, sp);
    }

    fn lineTo(self: *PathBuilder, p: Vec2) !void {
        if (self.subpaths.items.len == 0) {
            try self.moveTo(p);
            return;
        }
        try self.subpaths.items[self.subpaths.items.len - 1].pts.append(self.arena, p);
    }

    fn close(self: *PathBuilder) void {
        if (self.subpaths.items.len > 0) {
            self.subpaths.items[self.subpaths.items.len - 1].closed = true;
        }
    }

    fn quadTo(self: *PathBuilder, p0: Vec2, p1: Vec2, p2: Vec2) !void {
        const steps: usize = 12;
        for (1..steps + 1) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
            const u = 1.0 - t;
            const x = u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x;
            const y = u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y;
            try self.lineTo(.{ .x = x, .y = y });
        }
    }

    fn cubicTo(self: *PathBuilder, p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2) !void {
        const steps: usize = 16;
        for (1..steps + 1) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
            const u = 1.0 - t;
            const u_sq = u * u;
            const t2 = t * t;
            const x = u_sq * u * p0.x + 3 * u_sq * t * p1.x + 3 * u * t2 * p2.x + t2 * t * p3.x;
            const y = u_sq * u * p0.y + 3 * u_sq * t * p1.y + 3 * u * t2 * p2.y + t2 * t * p3.y;
            try self.lineTo(.{ .x = x, .y = y });
        }
    }

    fn arcTo(self: *PathBuilder, p0: Vec2, rx_in: f32, ry_in: f32, x_rot_deg: f32, large_arc: bool, sweep: bool, p1: Vec2) !void {
        if (@abs(p0.x - p1.x) < 1e-5 and @abs(p0.y - p1.y) < 1e-5) return;
        var rx = @abs(rx_in);
        var ry = @abs(ry_in);
        if (rx < 1e-5 or ry < 1e-5) {
            try self.lineTo(p1);
            return;
        }

        const phi = x_rot_deg * std.math.pi / 180.0;
        const cos_phi = @cos(phi);
        const sin_phi = @sin(phi);

        const dx2 = (p0.x - p1.x) * 0.5;
        const dy2 = (p0.y - p1.y) * 0.5;
        const x1p = cos_phi * dx2 + sin_phi * dy2;
        const y1p = -sin_phi * dx2 + cos_phi * dy2;

        // Radii correction
        const rx2 = rx * rx;
        const ry2 = ry * ry;
        const x1p2 = x1p * x1p;
        const y1p2 = y1p * y1p;
        const lambda = x1p2 / rx2 + y1p2 / ry2;
        if (lambda > 1.0) {
            const s = @sqrt(lambda);
            rx *= s;
            ry *= s;
        }

        const nr_x2 = rx * rx;
        const nr_y2 = ry * ry;
        const num = @max(0.0, nr_x2 * nr_y2 - nr_x2 * y1p2 - nr_y2 * x1p2);
        const den = nr_x2 * y1p2 + nr_y2 * x1p2;
        const factor = if (den > 1e-9) @sqrt(num / den) * @as(f32, if (large_arc == sweep) -1.0 else 1.0) else 0.0;

        const cxp = factor * (rx * y1p / ry);
        const cyp = factor * (-ry * x1p / rx);

        const cx = cos_phi * cxp - sin_phi * cyp + (p0.x + p1.x) * 0.5;
        const cy = sin_phi * cxp + cos_phi * cyp + (p0.y + p1.y) * 0.5;

        const ux = (x1p - cxp) / rx;
        const uy = (y1p - cyp) / ry;
        const vx = (-x1p - cxp) / rx;
        const vy = (-y1p - cyp) / ry;

        const theta1 = vecAngle(1, 0, ux, uy);
        var dtheta = vecAngle(ux, uy, vx, vy);
        if (!sweep and dtheta > 0) dtheta -= 2.0 * std.math.pi;
        if (sweep and dtheta < 0) dtheta += 2.0 * std.math.pi;

        const segs: usize = @max(8, @as(usize, @intFromFloat(@ceil(@abs(dtheta) / (std.math.pi / 16.0)))));
        for (1..segs + 1) |i| {
            const ang = theta1 + dtheta * (@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(segs)));
            const ex = rx * @cos(ang);
            const ey = ry * @sin(ang);
            const px = cos_phi * ex - sin_phi * ey + cx;
            const py = sin_phi * ex + cos_phi * ey + cy;
            try self.lineTo(.{ .x = px, .y = py });
        }
    }
};

fn vecAngle(ux: f32, uy: f32, vx: f32, vy: f32) f32 {
    const dot = ux * vx + uy * vy;
    const len = @sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy));
    const ratio = if (len > 1e-9) std.math.clamp(dot / len, -1.0, 1.0) else 1.0;
    const ang = std.math.acos(ratio);
    return if (ux * vy - uy * vx < 0) -ang else ang;
}

fn parsePathData(pb: *PathBuilder, d: []const u8) !void {
    var pos: usize = 0;
    var cmd: u8 = 0;
    var cur = Vec2{ .x = 0, .y = 0 };
    var start = Vec2{ .x = 0, .y = 0 };
    var last_ctrl: ?Vec2 = null;
    var last_cmd: u8 = 0;

    while (pos < d.len) {
        skipPathSep(d, &pos);
        if (pos >= d.len) break;

        if (std.ascii.isAlphabetic(d[pos])) {
            cmd = d[pos];
            pos += 1;
        } else if (cmd == 0) {
            break;
        } else if (cmd == 'M') {
            cmd = 'L';
        } else if (cmd == 'm') {
            cmd = 'l';
        }

        const rel = std.ascii.isLower(cmd);
        const upper = std.ascii.toUpper(cmd);

        switch (upper) {
            'Z' => {
                pb.close();
                cur = start;
                last_ctrl = null;
                last_cmd = upper;
                cmd = 0;
            },
            'M' => {
                const x = nextNumber(d, &pos) orelse break;
                const y = nextNumber(d, &pos) orelse break;
                cur = if (rel) .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                start = cur;
                try pb.moveTo(cur);
                last_ctrl = null;
                last_cmd = 'M';
                cmd = if (rel) 'l' else 'L';
            },
            'L' => {
                const x = nextNumber(d, &pos) orelse break;
                const y = nextNumber(d, &pos) orelse break;
                cur = if (rel) .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                try pb.lineTo(cur);
                last_ctrl = null;
                last_cmd = 'L';
            },
            'H' => {
                const x = nextNumber(d, &pos) orelse break;
                cur.x = if (rel) cur.x + x else x;
                try pb.lineTo(cur);
                last_ctrl = null;
                last_cmd = 'H';
            },
            'V' => {
                const y = nextNumber(d, &pos) orelse break;
                cur.y = if (rel) cur.y + y else y;
                try pb.lineTo(cur);
                last_ctrl = null;
                last_cmd = 'V';
            },
            'C' => {
                const x1 = nextNumber(d, &pos) orelse break;
                const y1 = nextNumber(d, &pos) orelse break;
                const x2 = nextNumber(d, &pos) orelse break;
                const y2 = nextNumber(d, &pos) orelse break;
                const x = nextNumber(d, &pos) orelse break;
                const y = nextNumber(d, &pos) orelse break;
                const p1: Vec2 = if (rel) .{ .x = cur.x + x1, .y = cur.y + y1 } else .{ .x = x1, .y = y1 };
                const p2: Vec2 = if (rel) .{ .x = cur.x + x2, .y = cur.y + y2 } else .{ .x = x2, .y = y2 };
                const p3: Vec2 = if (rel) .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                try pb.cubicTo(cur, p1, p2, p3);
                last_ctrl = p2;
                cur = p3;
                last_cmd = 'C';
            },
            'S' => {
                const x2 = nextNumber(d, &pos) orelse break;
                const y2 = nextNumber(d, &pos) orelse break;
                const x = nextNumber(d, &pos) orelse break;
                const y = nextNumber(d, &pos) orelse break;
                const p1: Vec2 = if ((last_cmd == 'C' or last_cmd == 'S') and last_ctrl != null)
                    .{ .x = 2 * cur.x - last_ctrl.?.x, .y = 2 * cur.y - last_ctrl.?.y }
                else
                    cur;
                const p2: Vec2 = if (rel) .{ .x = cur.x + x2, .y = cur.y + y2 } else .{ .x = x2, .y = y2 };
                const p3: Vec2 = if (rel) .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                try pb.cubicTo(cur, p1, p2, p3);
                last_ctrl = p2;
                cur = p3;
                last_cmd = 'S';
            },
            'Q' => {
                const x1 = nextNumber(d, &pos) orelse break;
                const y1 = nextNumber(d, &pos) orelse break;
                const x = nextNumber(d, &pos) orelse break;
                const y = nextNumber(d, &pos) orelse break;
                const p1: Vec2 = if (rel) .{ .x = cur.x + x1, .y = cur.y + y1 } else .{ .x = x1, .y = y1 };
                const p2: Vec2 = if (rel) .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                try pb.quadTo(cur, p1, p2);
                last_ctrl = p1;
                cur = p2;
                last_cmd = 'Q';
            },
            'T' => {
                const x = nextNumber(d, &pos) orelse break;
                const y = nextNumber(d, &pos) orelse break;
                const p1: Vec2 = if ((last_cmd == 'Q' or last_cmd == 'T') and last_ctrl != null)
                    .{ .x = 2 * cur.x - last_ctrl.?.x, .y = 2 * cur.y - last_ctrl.?.y }
                else
                    cur;
                const p2: Vec2 = if (rel) .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                try pb.quadTo(cur, p1, p2);
                last_ctrl = p1;
                cur = p2;
                last_cmd = 'T';
            },
            'A' => {
                const rx = nextNumber(d, &pos) orelse break;
                const ry = nextNumber(d, &pos) orelse break;
                const rot = nextNumber(d, &pos) orelse break;
                const large_f = nextArcFlag(d, &pos) orelse break;
                const sweep_f = nextArcFlag(d, &pos) orelse break;
                const x = nextNumber(d, &pos) orelse break;
                const y = nextNumber(d, &pos) orelse break;
                const p1: Vec2 = if (rel) .{ .x = cur.x + x, .y = cur.y + y } else .{ .x = x, .y = y };
                try pb.arcTo(cur, rx, ry, rot, large_f, sweep_f, p1);
                cur = p1;
                last_ctrl = null;
                last_cmd = 'A';
            },
            else => {
                pos += 1;
            },
        }
    }
}

fn nextArcFlag(s: []const u8, pos: *usize) ?bool {
    skipPathSep(s, pos);
    if (pos.* >= s.len) return null;
    const c = s[pos.*];
    if (c == '0') {
        pos.* += 1;
        return false;
    } else if (c == '1') {
        pos.* += 1;
        return true;
    }
    return null;
}

// ============================================================================
// Stroke Expansion & 4x4 Supersampled Scanline Rasterizer
// ============================================================================

const Edge = struct {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    dir: i8,
};

const BBox = struct {
    min_x: f32 = std.math.inf(f32),
    min_y: f32 = std.math.inf(f32),
    max_x: f32 = -std.math.inf(f32),
    max_y: f32 = -std.math.inf(f32),

    fn expand(self: *BBox, p: Vec2) void {
        self.min_x = @min(self.min_x, p.x);
        self.min_y = @min(self.min_y, p.y);
        self.max_x = @max(self.max_x, p.x);
        self.max_y = @max(self.max_y, p.y);
    }

    fn valid(self: BBox) bool {
        return self.min_x <= self.max_x and self.min_y <= self.max_y;
    }
};

const Rasterizer = struct {
    arena: Allocator,
    width: u32,
    height: u32,
    pixels: []Rgba,
    ctx: *const SvgContext,

    fn renderNode(self: *Rasterizer, node: *const XmlNode, parent_xform: Matrix, parent_style: Style, is_root: bool) anyerror!void {
        if (!is_root and (std.ascii.eqlIgnoreCase(node.tag, "defs") or
            std.ascii.eqlIgnoreCase(node.tag, "style") or
            std.ascii.eqlIgnoreCase(node.tag, "symbol") or
            std.ascii.eqlIgnoreCase(node.tag, "linearGradient") or
            std.ascii.eqlIgnoreCase(node.tag, "radialGradient") or
            std.ascii.eqlIgnoreCase(node.tag, "clipPath") or
            std.ascii.eqlIgnoreCase(node.tag, "mask") or
            std.ascii.eqlIgnoreCase(node.tag, "title") or
            std.ascii.eqlIgnoreCase(node.tag, "desc")))
        {
            return;
        }

        const st = resolveStyle(self.ctx, node, parent_style);
        if (!st.visible) return;

        const local_xform = parseTransformList(node.getAttr("transform"));
        const xform = parent_xform.mul(local_xform);

        if (std.ascii.eqlIgnoreCase(node.tag, "use")) {
            const href = node.getAttr("href") orelse node.getAttr("xlink:href") orelse return;
            const id = if (std.mem.startsWith(u8, href, "#")) href[1..] else href;
            if (self.ctx.id_map.get(id)) |target| {
                const ux = parseLength(node.getAttr("x")) orelse 0;
                const uy = parseLength(node.getAttr("y")) orelse 0;
                var use_xform = xform.mul(.{ .e = ux, .f = uy });
                if (std.ascii.eqlIgnoreCase(target.tag, "symbol")) {
                    if (parseViewBox(target.getAttr("viewBox"))) |sym_vb| {
                        const uw = parseLength(node.getAttr("width")) orelse sym_vb.w;
                        const uh = parseLength(node.getAttr("height")) orelse sym_vb.h;
                        const sx = uw / @max(0.001, sym_vb.w);
                        const sy = uh / @max(0.001, sym_vb.h);
                        const s = @min(sx, sy);
                        use_xform = use_xform.mul(.{
                            .a = s,
                            .d = s,
                            .e = (uw - sym_vb.w * s) * 0.5 - sym_vb.x * s,
                            .f = (uh - sym_vb.h * s) * 0.5 - sym_vb.y * s,
                        });
                    }
                    const sym_st = resolveStyle(self.ctx, target, st);
                    for (target.children) |ch| {
                        try self.renderNode(ch, use_xform, sym_st, false);
                    }
                } else {
                    try self.renderNode(target, use_xform, st, false);
                }
            }
            return;
        }

        if (std.ascii.eqlIgnoreCase(node.tag, "svg") or std.ascii.eqlIgnoreCase(node.tag, "g") or std.ascii.eqlIgnoreCase(node.tag, "symbol")) {
            for (node.children) |ch| {
                try self.renderNode(ch, xform, st, false);
            }
            return;
        }

        var pb = PathBuilder.init(self.arena);
        var valid_shape = true;

        if (std.ascii.eqlIgnoreCase(node.tag, "path")) {
            if (node.getAttr("d")) |d| {
                try parsePathData(&pb, d);
            } else valid_shape = false;
        } else if (std.ascii.eqlIgnoreCase(node.tag, "rect")) {
            try buildRect(&pb, node);
        } else if (std.ascii.eqlIgnoreCase(node.tag, "circle")) {
            try buildCircle(&pb, node);
        } else if (std.ascii.eqlIgnoreCase(node.tag, "ellipse")) {
            try buildEllipse(&pb, node);
        } else if (std.ascii.eqlIgnoreCase(node.tag, "line")) {
            try buildLine(&pb, node);
        } else if (std.ascii.eqlIgnoreCase(node.tag, "polyline")) {
            try buildPoly(&pb, node, false);
        } else if (std.ascii.eqlIgnoreCase(node.tag, "polygon")) {
            try buildPoly(&pb, node, true);
        } else {
            valid_shape = false;
        }

        if (valid_shape and pb.subpaths.items.len > 0) {
            var bbox = BBox{};
            for (pb.subpaths.items) |sp| {
                for (sp.pts.items) |pt| {
                    bbox.expand(xform.apply(pt));
                }
            }

            if (st.fill != .none) {
                try self.fillSubpaths(pb.subpaths.items, xform, st.fill, st.fill_rule, st.fill_opacity * st.opacity, bbox);
            }
            if (st.stroke != .none and st.stroke_width > 0) {
                const stroke_paths = try self.expandStroke(pb.subpaths.items, st.stroke_width, st.stroke_linecap, st.stroke_linejoin);
                try self.fillSubpaths(stroke_paths, xform, st.stroke, .nonzero, st.stroke_opacity * st.opacity, bbox);
            }
        }
    }

    fn fillSubpaths(
        self: *Rasterizer,
        subpaths: []const Subpath,
        xform: Matrix,
        paint: Paint,
        fill_rule: FillRule,
        alpha_mul: f32,
        bbox: BBox,
    ) !void {
        if (alpha_mul <= 0.001) return;

        var edges: std.ArrayList(Edge) = .empty;
        var min_y: f32 = std.math.inf(f32);
        var max_y: f32 = -std.math.inf(f32);

        for (subpaths) |sp| {
            if (sp.pts.items.len < 2) continue;
            const n = sp.pts.items.len;
            for (0..n) |i| {
                const next_i = if (i + 1 < n) i + 1 else 0;
                const p0 = xform.apply(sp.pts.items[i]);
                const p1 = xform.apply(sp.pts.items[next_i]);
                if (@abs(p0.y - p1.y) < 1e-6) continue;
                if (p0.y < p1.y) {
                    try edges.append(self.arena, .{ .x0 = p0.x, .y0 = p0.y, .x1 = p1.x, .y1 = p1.y, .dir = 1 });
                    min_y = @min(min_y, p0.y);
                    max_y = @max(max_y, p1.y);
                } else {
                    try edges.append(self.arena, .{ .x0 = p1.x, .y0 = p1.y, .x1 = p0.x, .y1 = p0.y, .dir = -1 });
                    min_y = @min(min_y, p1.y);
                    max_y = @max(max_y, p0.y);
                }
            }
        }

        if (edges.items.len == 0) return;

        const y_start: i32 = @max(0, @as(i32, @intFromFloat(@floor(min_y))));
        const y_end: i32 = @min(@as(i32, @intCast(self.height)) - 1, @as(i32, @intFromFloat(@ceil(max_y))));
        if (y_start > y_end) return;

        const Hit = struct { x: f32, dir: i8 };
        var hits: std.ArrayList(Hit) = .empty;

        const row_cov = try self.arena.alloc(u8, self.width);

        const inv_xform = xform.inverse() orelse Matrix.identity;

        var py = y_start;
        while (py <= y_end) : (py += 1) {
            @memset(row_cov, 0);
            var min_hit_x: i32 = @intCast(self.width);
            var max_hit_x: i32 = -1;

            // 4x4 subpixel grid
            for (0..4) |sy_i| {
                const sample_y = @as(f32, @floatFromInt(py)) + (@as(f32, @floatFromInt(sy_i)) + 0.5) * 0.25;
                hits.clearRetainingCapacity();

                for (edges.items) |e| {
                    if (sample_y >= e.y0 and sample_y < e.y1) {
                        const t = (sample_y - e.y0) / (e.y1 - e.y0);
                        const ix = e.x0 + t * (e.x1 - e.x0);
                        try hits.append(self.arena, .{ .x = ix, .dir = e.dir });
                    }
                }
                if (hits.items.len < 2) continue;

                std.mem.sort(Hit, hits.items, {}, struct {
                    fn lessThan(_: void, a: Hit, b: Hit) bool {
                        return a.x < b.x;
                    }
                }.lessThan);

                var winding: i32 = 0;
                for (0..hits.items.len - 1) |hi| {
                    winding += hits.items[hi].dir;
                    const inside = switch (fill_rule) {
                        .nonzero => winding != 0,
                        .evenodd => (@mod(winding, 2) != 0),
                    };
                    if (!inside) continue;

                    const x0 = hits.items[hi].x;
                    const x1 = hits.items[hi + 1].x;
                    if (x1 <= 0 or x0 >= @as(f32, @floatFromInt(self.width))) continue;

                    const sx0: i32 = @max(0, @as(i32, @intFromFloat(@floor(x0))));
                    const sx1: i32 = @min(@as(i32, @intCast(self.width)) - 1, @as(i32, @intFromFloat(@floor(x1))));
                    if (sx0 > sx1) continue;
                    min_hit_x = @min(min_hit_x, sx0);
                    max_hit_x = @max(max_hit_x, sx1);

                    var px = sx0;
                    while (px <= sx1) : (px += 1) {
                        var sub_hits: u8 = 0;
                        const pxf = @as(f32, @floatFromInt(px));
                        inline for (0..4) |sxi| {
                            const sample_x = pxf + (@as(f32, @floatFromInt(sxi)) + 0.5) * 0.25;
                            if (sample_x >= x0 and sample_x < x1) sub_hits += 1;
                        }
                        row_cov[@intCast(px)] += sub_hits;
                    }
                }
            }

            if (min_hit_x <= max_hit_x) {
                var px = min_hit_x;
                while (px <= max_hit_x) : (px += 1) {
                    const cov = row_cov[@intCast(px)];
                    if (cov == 0) continue;
                    const cov_f = (@as(f32, @floatFromInt(cov)) / 16.0) * alpha_mul;
                    var col = self.evalPaint(paint, @as(f32, @floatFromInt(px)) + 0.5, @as(f32, @floatFromInt(py)) + 0.5, bbox, inv_xform);
                    const final_a = (@as(f32, @floatFromInt(col.a)) / 255.0) * cov_f;
                    col.a = img.clampByte(final_a * 255.0);
                    const idx = @as(usize, @intCast(py)) * self.width + @as(usize, @intCast(px));
                    self.pixels[idx] = col.blendOver(self.pixels[idx]);
                }
            }
        }
    }

    fn evalPaint(self: *const Rasterizer, paint: Paint, x: f32, y: f32, bbox: BBox, inv_xform: Matrix) Rgba {
        return switch (paint) {
            .none => Rgba.transparent,
            .solid => |c| c,
            .gradient => |grad| evalGradient(self.ctx, grad, x, y, bbox, inv_xform),
        };
    }

    fn expandStroke(
        self: *Rasterizer,
        subpaths: []const Subpath,
        stroke_width: f32,
        cap: LineCap,
        join: LineJoin,
    ) ![]Subpath {
        const hw = stroke_width * 0.5;
        var out: std.ArrayList(Subpath) = .empty;

        for (subpaths) |sp| {
            const pts = sp.pts.items;
            if (pts.len == 0) continue;
            if (pts.len == 1) {
                if (cap == .round) {
                    try self.appendDisc(&out, pts[0], hw);
                } else if (cap == .square) {
                    var sq = Subpath{ .pts = .empty, .closed = true };
                    try sq.pts.append(self.arena, .{ .x = pts[0].x - hw, .y = pts[0].y - hw });
                    try sq.pts.append(self.arena, .{ .x = pts[0].x + hw, .y = pts[0].y - hw });
                    try sq.pts.append(self.arena, .{ .x = pts[0].x + hw, .y = pts[0].y + hw });
                    try sq.pts.append(self.arena, .{ .x = pts[0].x - hw, .y = pts[0].y + hw });
                    try out.append(self.arena, sq);
                }
                continue;
            }

            const seg_count = if (sp.closed) pts.len else pts.len - 1;
            for (0..seg_count) |i| {
                const a = pts[i];
                const b = pts[(i + 1) % pts.len];
                const dx = b.x - a.x;
                const dy = b.y - a.y;
                const len = @sqrt(dx * dx + dy * dy);
                if (len < 1e-6) continue;
                const nx = -dy / len * hw;
                const ny = dx / len * hw;

                var quad = Subpath{ .pts = .empty, .closed = true };
                try quad.pts.append(self.arena, .{ .x = a.x + nx, .y = a.y + ny });
                try quad.pts.append(self.arena, .{ .x = b.x + nx, .y = b.y + ny });
                try quad.pts.append(self.arena, .{ .x = b.x - nx, .y = b.y - ny });
                try quad.pts.append(self.arena, .{ .x = a.x - nx, .y = a.y - ny });
                try out.append(self.arena, quad);

                // Line join at vertex b (between segment i and next segment if closed or i+1 < seg_count)
                if (sp.closed or i + 1 < seg_count) {
                    if (join == .round) {
                        try self.appendDisc(&out, b, hw);
                    } else {
                        const c = pts[(i + 2) % pts.len];
                        const dx2 = c.x - b.x;
                        const dy2 = c.y - b.y;
                        const len2 = @sqrt(dx2 * dx2 + dy2 * dy2);
                        if (len2 >= 1e-6) {
                            const nx2 = -dy2 / len2 * hw;
                            const ny2 = dx2 / len2 * hw;
                            const cross = dx * dy2 - dy * dx2;
                            // Outer side depends on turn direction
                            const p_a = if (cross >= 0) Vec2{ .x = b.x - nx, .y = b.y - ny } else Vec2{ .x = b.x + nx, .y = b.y + ny };
                            const p_c = if (cross >= 0) Vec2{ .x = b.x - nx2, .y = b.y - ny2 } else Vec2{ .x = b.x + nx2, .y = b.y + ny2 };

                            var join_poly = Subpath{ .pts = .empty, .closed = true };
                            try join_poly.pts.append(self.arena, b);
                            try join_poly.pts.append(self.arena, p_a);
                            if (join == .miter) {
                                // Compute miter apex intersection of the two outer lines
                                const denom = dx * dy2 - dy * dx2;
                                if (@abs(denom) > 1e-6) {
                                    const rx = p_c.x - p_a.x;
                                    const ry = p_c.y - p_a.y;
                                    const t = (rx * dy2 - ry * dx2) / denom;
                                    const apex = Vec2{ .x = p_a.x + t * dx, .y = p_a.y + t * dy };
                                    const dist = @sqrt((apex.x - b.x) * (apex.x - b.x) + (apex.y - b.y) * (apex.y - b.y));
                                    // Standard SVG miter-limit = 4.0 -> max dist = 4.0 * hw
                                    if (dist <= 4.0 * hw) {
                                        try join_poly.pts.append(self.arena, apex);
                                    }
                                }
                            }
                            try join_poly.pts.append(self.arena, p_c);
                            try out.append(self.arena, join_poly);
                        }
                    }
                }
            }
            if (!sp.closed and cap == .round) {
                try self.appendDisc(&out, pts[0], hw);
                try self.appendDisc(&out, pts[pts.len - 1], hw);
            } else if (!sp.closed and cap == .square) {
                try self.appendSquareCap(&out, pts[0], pts[1], hw);
                try self.appendSquareCap(&out, pts[pts.len - 1], pts[pts.len - 2], hw);
            }
        }
        return out.toOwnedSlice(self.arena);
    }

    fn appendSquareCap(self: *Rasterizer, out: *std.ArrayList(Subpath), tip: Vec2, next_pt: Vec2, hw: f32) !void {
        const dx = next_pt.x - tip.x;
        const dy = next_pt.y - tip.y;
        const len = @sqrt(dx * dx + dy * dy);
        if (len <= 1e-6) return;
        const ux = dx / len * hw;
        const uy = dy / len * hw;
        const nx = -uy;
        const ny = ux;
        var cap_q = Subpath{ .pts = .empty, .closed = true };
        try cap_q.pts.append(self.arena, .{ .x = tip.x - ux + nx, .y = tip.y - uy + ny });
        try cap_q.pts.append(self.arena, .{ .x = tip.x + nx, .y = tip.y + ny });
        try cap_q.pts.append(self.arena, .{ .x = tip.x - nx, .y = tip.y - ny });
        try cap_q.pts.append(self.arena, .{ .x = tip.x - ux - nx, .y = tip.y - uy - ny });
        try out.append(self.arena, cap_q);
    }

    fn appendDisc(self: *Rasterizer, out: *std.ArrayList(Subpath), c: Vec2, r: f32) !void {
        var sp = Subpath{ .pts = .empty, .closed = true };
        const steps: usize = 12;
        for (0..steps) |i| {
            const ang = @as(f32, @floatFromInt(i)) * (2.0 * std.math.pi / @as(f32, @floatFromInt(steps)));
            try sp.pts.append(self.arena, .{ .x = c.x + r * @cos(ang), .y = c.y + r * @sin(ang) });
        }
        try out.append(self.arena, sp);
    }
};

fn evalGradient(ctx: *const SvgContext, grad: *const XmlNode, px: f32, py: f32, bbox: BBox, inv_xform: Matrix) Rgba {
    // Follow xlink:href / href for stops if current gradient has no stops
    var stop_node: *const XmlNode = grad;
    if (stop_node.children.len == 0) {
        if (grad.getAttr("href") orelse grad.getAttr("xlink:href")) |href| {
            const id = if (std.mem.startsWith(u8, href, "#")) href[1..] else href;
            if (ctx.id_map.get(id)) |linked| stop_node = linked;
        }
    }

    const bw = @max(1e-4, bbox.max_x - bbox.min_x);
    const bh = @max(1e-4, bbox.max_y - bbox.min_y);
    const user_space = if (grad.getAttr("gradientUnits")) |un| std.mem.eql(u8, un, "userSpaceOnUse") else false;

    var pt = if (user_space)
        inv_xform.apply(.{ .x = px, .y = py })
    else
        Vec2{ .x = (px - bbox.min_x) / bw, .y = (py - bbox.min_y) / bh };

    if (grad.getAttr("gradientTransform")) |gt| {
        if (parseTransformList(gt).inverse()) |inv_gt| {
            pt = inv_gt.apply(pt);
        }
    }

    const u = pt.x;
    const v = pt.y;

    var t: f32 = 0;
    if (std.ascii.eqlIgnoreCase(grad.tag, "linearGradient")) {
        const x1 = parsePercentOrFloat(grad.getAttr("x1")) orelse 0.0;
        const y1 = parsePercentOrFloat(grad.getAttr("y1")) orelse 0.0;
        const x2 = parsePercentOrFloat(grad.getAttr("x2")) orelse 1.0;
        const y2 = parsePercentOrFloat(grad.getAttr("y2")) orelse 0.0;
        const dx = x2 - x1;
        const dy = y2 - y1;
        const len2 = dx * dx + dy * dy;
        t = if (len2 > 1e-9) ((u - x1) * dx + (v - y1) * dy) / len2 else 0.0;
    } else {
        // radialGradient
        const cx = parsePercentOrFloat(grad.getAttr("cx")) orelse 0.5;
        const cy = parsePercentOrFloat(grad.getAttr("cy")) orelse 0.5;
        const r = parsePercentOrFloat(grad.getAttr("r")) orelse 0.5;
        const dx = u - cx;
        const dy = v - cy;
        t = if (r > 1e-6) @sqrt(dx * dx + dy * dy) / r else 0.0;
    }
    t = std.math.clamp(t, 0.0, 1.0);

    var prev_off: f32 = 0.0;
    var prev_col: Rgba = Rgba.black;
    var has_prev = false;

    for (stop_node.children) |ch| {
        if (!std.ascii.eqlIgnoreCase(ch.tag, "stop")) continue;
        const off = std.math.clamp(parsePercentOrFloat(ch.getAttr("offset")) orelse 0.0, 0.0, 1.0);
        var col = parseStopColor(ch) orelse Rgba.black;
        const stop_op = parseStopOpacity(ch);
        col.a = img.clampByte(@as(f32, @floatFromInt(col.a)) * stop_op);

        if (!has_prev) {
            if (t <= off) return col;
            prev_off = off;
            prev_col = col;
            has_prev = true;
        } else {
            if (t <= off) {
                const span = @max(1e-6, off - prev_off);
                const k = (t - prev_off) / span;
                return .{
                    .r = img.clampByte(@as(f32, @floatFromInt(prev_col.r)) * (1 - k) + @as(f32, @floatFromInt(col.r)) * k),
                    .g = img.clampByte(@as(f32, @floatFromInt(prev_col.g)) * (1 - k) + @as(f32, @floatFromInt(col.g)) * k),
                    .b = img.clampByte(@as(f32, @floatFromInt(prev_col.b)) * (1 - k) + @as(f32, @floatFromInt(col.b)) * k),
                    .a = img.clampByte(@as(f32, @floatFromInt(prev_col.a)) * (1 - k) + @as(f32, @floatFromInt(col.a)) * k),
                };
            }
            prev_off = off;
            prev_col = col;
        }
    }
    return prev_col;
}

fn parseStopColor(stop: *const XmlNode) ?Rgba {
    if (stop.getAttr("style")) |s| {
        var it = std.mem.splitScalar(u8, s, ';');
        while (it.next()) |decl| {
            const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
            const k = std.mem.trim(u8, decl[0..colon], " \t");
            const v = std.mem.trim(u8, decl[colon + 1 ..], " \t");
            if (std.mem.eql(u8, k, "stop-color")) return parseColor(v, Rgba.black);
        }
    }
    if (stop.getAttr("stop-color")) |c| return parseColor(c, Rgba.black);
    return null;
}

fn parseStopOpacity(stop: *const XmlNode) f32 {
    if (stop.getAttr("style")) |s| {
        var it = std.mem.splitScalar(u8, s, ';');
        while (it.next()) |decl| {
            const colon = std.mem.indexOfScalar(u8, decl, ':') orelse continue;
            const k = std.mem.trim(u8, decl[0..colon], " \t");
            const v = std.mem.trim(u8, decl[colon + 1 ..], " \t");
            if (std.mem.eql(u8, k, "stop-opacity")) return std.math.clamp(parseFloat(v) orelse 1.0, 0.0, 1.0);
        }
    }
    if (stop.getAttr("stop-opacity")) |o| return std.math.clamp(parseFloat(o) orelse 1.0, 0.0, 1.0);
    return 1.0;
}

// ============================================================================
// Primitive Shapes
// ============================================================================

fn buildRect(pb: *PathBuilder, node: *const XmlNode) !void {
    const x = parseLength(node.getAttr("x")) orelse 0;
    const y = parseLength(node.getAttr("y")) orelse 0;
    const w = parseLength(node.getAttr("width")) orelse 0;
    const h = parseLength(node.getAttr("height")) orelse 0;
    if (w <= 0 or h <= 0) return;

    var rx = parseLength(node.getAttr("rx"));
    var ry = parseLength(node.getAttr("ry"));
    if (rx == null and ry != null) rx = ry;
    if (ry == null and rx != null) ry = rx;
    const r_x = @min(w * 0.5, @max(0.0, rx orelse 0.0));
    const r_y = @min(h * 0.5, @max(0.0, ry orelse 0.0));

    if (r_x <= 0.01 or r_y <= 0.01) {
        try pb.moveTo(.{ .x = x, .y = y });
        try pb.lineTo(.{ .x = x + w, .y = y });
        try pb.lineTo(.{ .x = x + w, .y = y + h });
        try pb.lineTo(.{ .x = x, .y = y + h });
        pb.close();
    } else {
        const k: f32 = 0.55228475;
        const kx = r_x * k;
        const ky = r_y * k;
        try pb.moveTo(.{ .x = x + r_x, .y = y });
        try pb.lineTo(.{ .x = x + w - r_x, .y = y });
        try pb.cubicTo(.{ .x = x + w - r_x, .y = y }, .{ .x = x + w - r_x + kx, .y = y }, .{ .x = x + w, .y = y + r_y - ky }, .{ .x = x + w, .y = y + r_y });
        try pb.lineTo(.{ .x = x + w, .y = y + h - r_y });
        try pb.cubicTo(.{ .x = x + w, .y = y + h - r_y }, .{ .x = x + w, .y = y + h - r_y + ky }, .{ .x = x + w - r_x + kx, .y = y + h }, .{ .x = x + w - r_x, .y = y + h });
        try pb.lineTo(.{ .x = x + r_x, .y = y + h });
        try pb.cubicTo(.{ .x = x + r_x, .y = y + h }, .{ .x = x + r_x - kx, .y = y + h }, .{ .x = x, .y = y + h - r_y + ky }, .{ .x = x, .y = y + h - r_y });
        try pb.lineTo(.{ .x = x, .y = y + r_y });
        try pb.cubicTo(.{ .x = x, .y = y + r_y }, .{ .x = x, .y = y + r_y - ky }, .{ .x = x + r_x - kx, .y = y }, .{ .x = x + r_x, .y = y });
        pb.close();
    }
}

fn buildCircle(pb: *PathBuilder, node: *const XmlNode) !void {
    const cx = parseLength(node.getAttr("cx")) orelse 0;
    const cy = parseLength(node.getAttr("cy")) orelse 0;
    const r = parseLength(node.getAttr("r")) orelse 0;
    if (r <= 0) return;
    try buildEllipseValues(pb, cx, cy, r, r);
}

fn buildEllipse(pb: *PathBuilder, node: *const XmlNode) !void {
    const cx = parseLength(node.getAttr("cx")) orelse 0;
    const cy = parseLength(node.getAttr("cy")) orelse 0;
    const rx = parseLength(node.getAttr("rx")) orelse 0;
    const ry = parseLength(node.getAttr("ry")) orelse 0;
    if (rx <= 0 or ry <= 0) return;
    try buildEllipseValues(pb, cx, cy, rx, ry);
}

fn buildEllipseValues(pb: *PathBuilder, cx: f32, cy: f32, rx: f32, ry: f32) !void {
    const steps: usize = 48;
    for (0..steps) |i| {
        const ang = @as(f32, @floatFromInt(i)) * (2.0 * std.math.pi / @as(f32, @floatFromInt(steps)));
        const pt = Vec2{ .x = cx + rx * @cos(ang), .y = cy + ry * @sin(ang) };
        if (i == 0) try pb.moveTo(pt) else try pb.lineTo(pt);
    }
    pb.close();
}

fn buildLine(pb: *PathBuilder, node: *const XmlNode) !void {
    const x1 = parseLength(node.getAttr("x1")) orelse 0;
    const y1 = parseLength(node.getAttr("y1")) orelse 0;
    const x2 = parseLength(node.getAttr("x2")) orelse 0;
    const y2 = parseLength(node.getAttr("y2")) orelse 0;
    try pb.moveTo(.{ .x = x1, .y = y1 });
    try pb.lineTo(.{ .x = x2, .y = y2 });
}

fn buildPoly(pb: *PathBuilder, node: *const XmlNode, closed: bool) !void {
    const pts_str = node.getAttr("points") orelse return;
    var pos: usize = 0;
    var first = true;
    while (true) {
        const x = nextNumber(pts_str, &pos) orelse break;
        const y = nextNumber(pts_str, &pos) orelse break;
        if (first) {
            try pb.moveTo(.{ .x = x, .y = y });
            first = false;
        } else {
            try pb.lineTo(.{ .x = x, .y = y });
        }
    }
    if (closed and !first) pb.close();
}

// ============================================================================
// Number & Color Parsing Helpers
// ============================================================================

const ViewBox = struct { x: f32, y: f32, w: f32, h: f32 };

fn parseViewBox(s: ?[]const u8) ?ViewBox {
    const raw = s orelse return null;
    var pos: usize = 0;
    const x = nextNumber(raw, &pos) orelse return null;
    const y = nextNumber(raw, &pos) orelse return null;
    const w = nextNumber(raw, &pos) orelse return null;
    const h = nextNumber(raw, &pos) orelse return null;
    return .{ .x = x, .y = y, .w = w, .h = h };
}

fn parseFloat(s: []const u8) ?f32 {
    const trimmed = std.mem.trim(u8, s, " \t\r\n");
    return std.fmt.parseFloat(f32, trimmed) catch null;
}

fn parseLength(s: ?[]const u8) ?f32 {
    const raw = s orelse return null;
    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
    if (trimmed.len == 0) return null;
    if (std.mem.endsWith(u8, trimmed, "px")) return parseFloat(trimmed[0 .. trimmed.len - 2]);
    if (std.mem.endsWith(u8, trimmed, "pt")) {
        if (parseFloat(trimmed[0 .. trimmed.len - 2])) |v| return v * 1.333333;
    }
    if (std.mem.endsWith(u8, trimmed, "%")) return null;
    return parseFloat(trimmed);
}

fn parsePercentOrFloat(s: ?[]const u8) ?f32 {
    const raw = s orelse return null;
    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
    if (std.mem.endsWith(u8, trimmed, "%")) {
        if (parseFloat(trimmed[0 .. trimmed.len - 1])) |v| return v / 100.0;
        return null;
    }
    return parseFloat(trimmed);
}

fn skipPathSep(s: []const u8, pos: *usize) void {
    while (pos.* < s.len) {
        const c = s[pos.*];
        if (std.ascii.isWhitespace(c) or c == ',') {
            pos.* += 1;
        } else break;
    }
}

fn nextNumber(s: []const u8, pos: *usize) ?f32 {
    skipPathSep(s, pos);
    if (pos.* >= s.len) return null;
    const start = pos.*;
    var seen_dot = false;
    var seen_exp = false;
    var seen_digit = false;

    if (s[pos.*] == '+' or s[pos.*] == '-') pos.* += 1;
    while (pos.* < s.len) {
        const c = s[pos.*];
        if (c >= '0' and c <= '9') {
            seen_digit = true;
            pos.* += 1;
        } else if (c == '.' and !seen_dot and !seen_exp) {
            seen_dot = true;
            pos.* += 1;
        } else if ((c == 'e' or c == 'E') and !seen_exp and seen_digit) {
            seen_exp = true;
            pos.* += 1;
            if (pos.* < s.len and (s[pos.*] == '+' or s[pos.*] == '-')) pos.* += 1;
        } else break;
    }
    if (!seen_digit) {
        pos.* = start;
        return null;
    }
    return std.fmt.parseFloat(f32, s[start..pos.*]) catch null;
}

pub fn parseColor(raw: []const u8, current_color: Rgba) ?Rgba {
    const s = std.mem.trim(u8, raw, " \t\r\n");
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "currentColor")) return current_color;

    if (s[0] == '#') {
        const hex = s[1..];
        if (hex.len == 3) {
            const r = hexNibble(hex[0]) orelse return null;
            const g = hexNibble(hex[1]) orelse return null;
            const b = hexNibble(hex[2]) orelse return null;
            return .{ .r = r * 17, .g = g * 17, .b = b * 17, .a = 255 };
        } else if (hex.len == 4) {
            const r = hexNibble(hex[0]) orelse return null;
            const g = hexNibble(hex[1]) orelse return null;
            const b = hexNibble(hex[2]) orelse return null;
            const a = hexNibble(hex[3]) orelse return null;
            return .{ .r = r * 17, .g = g * 17, .b = b * 17, .a = a * 17 };
        } else if (hex.len == 6) {
            const r = std.fmt.parseInt(u8, hex[0..2], 16) catch return null;
            const g = std.fmt.parseInt(u8, hex[2..4], 16) catch return null;
            const b = std.fmt.parseInt(u8, hex[4..6], 16) catch return null;
            return .{ .r = r, .g = g, .b = b, .a = 255 };
        } else if (hex.len == 8) {
            const r = std.fmt.parseInt(u8, hex[0..2], 16) catch return null;
            const g = std.fmt.parseInt(u8, hex[2..4], 16) catch return null;
            const b = std.fmt.parseInt(u8, hex[4..6], 16) catch return null;
            const a = std.fmt.parseInt(u8, hex[6..8], 16) catch return null;
            return .{ .r = r, .g = g, .b = b, .a = a };
        }
        return null;
    }

    if (std.mem.startsWith(u8, s, "rgb(") or std.mem.startsWith(u8, s, "rgba(")) {
        const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
        const close = std.mem.lastIndexOfScalar(u8, s, ')') orelse return null;
        var pos: usize = open + 1;
        const inner = s[0..close];
        const r = nextColorChannel(inner, &pos, 255.0) orelse return null;
        const g = nextColorChannel(inner, &pos, 255.0) orelse return null;
        const b = nextColorChannel(inner, &pos, 255.0) orelse return null;
        skipColorSep(inner, &pos);
        const a = nextColorChannel(inner, &pos, 1.0);
        return .{
            .r = img.clampByte(r),
            .g = img.clampByte(g),
            .b = img.clampByte(b),
            .a = if (a) |af| img.clampByte(if (af <= 1.0) af * 255.0 else af) else 255,
        };
    }

    if (std.mem.startsWith(u8, s, "hsl(") or std.mem.startsWith(u8, s, "hsla(")) {
        const open = std.mem.indexOfScalar(u8, s, '(') orelse return null;
        const close = std.mem.lastIndexOfScalar(u8, s, ')') orelse return null;
        var pos: usize = open + 1;
        const inner = s[0..close];
        const h = nextNumber(inner, &pos) orelse return null;
        const sat = (nextColorChannel(inner, &pos, 1.0) orelse return null);
        const light = (nextColorChannel(inner, &pos, 1.0) orelse return null);
        skipColorSep(inner, &pos);
        const a = nextColorChannel(inner, &pos, 1.0);
        const sat_n = std.math.clamp(if (sat > 1.0) sat / 100.0 else sat, 0.0, 1.0);
        const light_n = std.math.clamp(if (light > 1.0) light / 100.0 else light, 0.0, 1.0);
        return hslToRgba(h, sat_n, light_n, if (a) |af| std.math.clamp(if (af > 1.0) af / 100.0 else af, 0.0, 1.0) else 1.0);
    }

    return lookupNamedColor(s);
}

fn skipColorSep(s: []const u8, pos: *usize) void {
    while (pos.* < s.len) {
        const c = s[pos.*];
        if (std.ascii.isWhitespace(c) or c == ',' or c == '/') {
            pos.* += 1;
        } else break;
    }
}

fn nextColorChannel(s: []const u8, pos: *usize, pct_scale: f32) ?f32 {
    skipColorSep(s, pos);
    const v = nextNumber(s, pos) orelse return null;
    if (pos.* < s.len and s[pos.*] == '%') {
        pos.* += 1;
        return (v / 100.0) * pct_scale;
    }
    return v;
}

fn hslToRgba(h_deg: f32, s: f32, l: f32, a: f32) Rgba {
    const h = @mod(h_deg, 360.0) / 360.0;
    if (s <= 0.0001) {
        const v = img.clampByte(l * 255.0);
        return .{ .r = v, .g = v, .b = v, .a = img.clampByte(a * 255.0) };
    }
    const q = if (l < 0.5) l * (1.0 + s) else l + s - l * s;
    const p = 2.0 * l - q;
    return .{
        .r = img.clampByte(hue2rgb(p, q, h + 1.0 / 3.0) * 255.0),
        .g = img.clampByte(hue2rgb(p, q, h) * 255.0),
        .b = img.clampByte(hue2rgb(p, q, h - 1.0 / 3.0) * 255.0),
        .a = img.clampByte(a * 255.0),
    };
}

fn hue2rgb(p: f32, q: f32, t_in: f32) f32 {
    var t = t_in;
    if (t < 0.0) t += 1.0;
    if (t > 1.0) t -= 1.0;
    if (t < 1.0 / 6.0) return p + (q - p) * 6.0 * t;
    if (t < 0.5) return q;
    if (t < 2.0 / 3.0) return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
    return p;
}

fn hexNibble(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

const NamedColor = struct { name: []const u8, rgb: u24 };
const named_colors = [_]NamedColor{
    .{ .name = "black", .rgb = 0x000000 },
    .{ .name = "white", .rgb = 0xFFFFFF },
    .{ .name = "red", .rgb = 0xFF0000 },
    .{ .name = "green", .rgb = 0x008000 },
    .{ .name = "lime", .rgb = 0x00FF00 },
    .{ .name = "blue", .rgb = 0x0000FF },
    .{ .name = "yellow", .rgb = 0xFFFF00 },
    .{ .name = "cyan", .rgb = 0x00FFFF },
    .{ .name = "aqua", .rgb = 0x00FFFF },
    .{ .name = "magenta", .rgb = 0xFF00FF },
    .{ .name = "fuchsia", .rgb = 0xFF00FF },
    .{ .name = "silver", .rgb = 0xC0C0C0 },
    .{ .name = "gray", .rgb = 0x808080 },
    .{ .name = "grey", .rgb = 0x808080 },
    .{ .name = "maroon", .rgb = 0x800000 },
    .{ .name = "olive", .rgb = 0x808000 },
    .{ .name = "purple", .rgb = 0x800080 },
    .{ .name = "teal", .rgb = 0x008080 },
    .{ .name = "navy", .rgb = 0x000080 },
    .{ .name = "orange", .rgb = 0xFFA500 },
    .{ .name = "orangered", .rgb = 0xFF4500 },
    .{ .name = "gold", .rgb = 0xFFD700 },
    .{ .name = "pink", .rgb = 0xFFC0CB },
    .{ .name = "hotpink", .rgb = 0xFF69B4 },
    .{ .name = "deeppink", .rgb = 0xFF1493 },
    .{ .name = "crimson", .rgb = 0xDC143C },
    .{ .name = "coral", .rgb = 0xFF7F50 },
    .{ .name = "tomato", .rgb = 0xFF6347 },
    .{ .name = "salmon", .rgb = 0xFA8072 },
    .{ .name = "khaki", .rgb = 0xF0E68C },
    .{ .name = "violet", .rgb = 0xEE82EE },
    .{ .name = "indigo", .rgb = 0x4B0082 },
    .{ .name = "turquoise", .rgb = 0x40E0D0 },
    .{ .name = "skyblue", .rgb = 0x87CEEB },
    .{ .name = "deepskyblue", .rgb = 0x00BFFF },
    .{ .name = "dodgerblue", .rgb = 0x1E90FF },
    .{ .name = "royalblue", .rgb = 0x4169E1 },
    .{ .name = "steelblue", .rgb = 0x4682B4 },
    .{ .name = "slategray", .rgb = 0x708090 },
    .{ .name = "slategrey", .rgb = 0x708090 },
    .{ .name = "darkgray", .rgb = 0xA9A9A9 },
    .{ .name = "darkgrey", .rgb = 0xA9A9A9 },
    .{ .name = "lightgray", .rgb = 0xD3D3D3 },
    .{ .name = "lightgrey", .rgb = 0xD3D3D3 },
    .{ .name = "dimgray", .rgb = 0x696969 },
    .{ .name = "dimgrey", .rgb = 0x696969 },
    .{ .name = "brown", .rgb = 0xA52A2A },
    .{ .name = "chocolate", .rgb = 0xD2691E },
    .{ .name = "tan", .rgb = 0xD2B48C },
    .{ .name = "beige", .rgb = 0xF5F5DC },
    .{ .name = "ivory", .rgb = 0xFFFFF0 },
    .{ .name = "lavender", .rgb = 0xE6E6FA },
    .{ .name = "plum", .rgb = 0xDDA0DD },
    .{ .name = "orchid", .rgb = 0xDA70D6 },
    .{ .name = "seagreen", .rgb = 0x2E8B57 },
    .{ .name = "forestgreen", .rgb = 0x228B22 },
    .{ .name = "limegreen", .rgb = 0x32CD32 },
    .{ .name = "springgreen", .rgb = 0x00FF7F },
    .{ .name = "mintcream", .rgb = 0xF5FFFA },
    .{ .name = "midnightblue", .rgb = 0x191970 },
    .{ .name = "darkblue", .rgb = 0x00008B },
    .{ .name = "darkred", .rgb = 0x8B0000 },
    .{ .name = "darkgreen", .rgb = 0x006400 },
    .{ .name = "darkcyan", .rgb = 0x008B8B },
    .{ .name = "darkmagenta", .rgb = 0x8B008B },
    .{ .name = "darkorange", .rgb = 0xFF8C00 },
    .{ .name = "darkviolet", .rgb = 0x9400D3 },
    .{ .name = "lightgreen", .rgb = 0x90EE90 },
    .{ .name = "lightblue", .rgb = 0xADD8E6 },
    .{ .name = "lightcoral", .rgb = 0xF08080 },
    .{ .name = "lightyellow", .rgb = 0xFFFFE0 },
    .{ .name = "rebeccapurple", .rgb = 0x663399 },
};

fn lookupNamedColor(name: []const u8) ?Rgba {
    for (named_colors) |entry| {
        if (std.ascii.eqlIgnoreCase(name, entry.name)) {
            return .{
                .r = @intCast((entry.rgb >> 16) & 0xFF),
                .g = @intCast((entry.rgb >> 8) & 0xFF),
                .b = @intCast(entry.rgb & 0xFF),
                .a = 255,
            };
        }
    }
    return null;
}

test "svg rasterizes circle and path" {
    const gpa = std.testing.allocator;
    const svg_doc =
        \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
        \\  <rect x="0" y="0" width="100" height="100" fill="#102030"/>
        \\  <circle cx="50" cy="50" r="30" fill="#ff5500"/>
        \\</svg>
    ;
    var decoded = try decode(gpa, svg_doc, .{ .target_width = 50, .target_height = 50 });
    defer decoded.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 1), decoded.frames.len);
    const center = decoded.frames[0].pixels[25 * 50 + 25];
    try std.testing.expect(center.r > 240);
    try std.testing.expect(center.g > 70 and center.g < 100);
    const corner = decoded.frames[0].pixels[0];
    try std.testing.expectEqual(@as(u8, 0x10), corner.r);
}

test "svg supports userSpaceOnUse gradient, rgb%, hsl, and symbol/use" {
    const gpa = std.testing.allocator;
    const svg_doc =
        \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
        \\  <defs>
        \\    <linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="100" y2="0">
        \\      <stop offset="0%" stop-color="rgb(100%, 0%, 0%)"/>
        \\      <stop offset="100%" stop-color="hsl(240, 100%, 50%)"/>
        \\    </linearGradient>
        \\    <symbol id="dot" viewBox="0 0 10 10">
        \\      <circle cx="5" cy="5" r="4" fill="#00ff00"/>
        \\    </symbol>
        \\  </defs>
        \\  <rect x="0" y="0" width="100" height="100" fill="url(#g)"/>
        \\  <use href="#dot" x="40" y="40" width="20" height="20"/>
        \\</svg>
    ;
    var decoded = try decode(gpa, svg_doc, .{ .target_width = 100, .target_height = 100 });
    defer decoded.deinit(gpa);
    const left_px = decoded.frames[0].pixels[50 * 100 + 5];
    const center_px = decoded.frames[0].pixels[50 * 100 + 50];
    const right_px = decoded.frames[0].pixels[50 * 100 + 95];
    try std.testing.expect(left_px.r > 220 and left_px.b < 30);
    try std.testing.expect(center_px.g > 230 and center_px.r < 20);
    try std.testing.expect(right_px.b > 220 and right_px.r < 30);
}
