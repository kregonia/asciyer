# asciyer

[![Zig](https://img.shields.io/badge/Zig-0.17.1+-f7a41d?logo=zig&logoColor=white)](https://ziglang.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**English** | [简体中文](README.zh-CN.md)

`asciyer` is a fast, self-contained CLI tool and Zig library that converts **raster images**, **SVG vector graphics**, and **animated GIFs** into **ASCII, Unicode, and Nerd Font** terminal art.

## Showcase

![asciyer Kuromi Showcase](assets/kuromi-demo.png)

<details>
<summary>Copyable Braille Output (<code>asciyer kuromi.png -w 84 -c braille --invert --threshold 0.46 --color none</code>)</summary>

```text
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⡖⣉⡢⣄⡠⠖⠒⠋⠉⠀⠰⢄⣀⡴⣒⢢⠀⠀⠀⠀⠀⠀⣠⣤⡀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣾⡛⣷⠀⠀⠀⠀⠀⠀⠱⠵⣺⠏⠀⠀⠀⠀⠀⠀⠀⠀⠙⡎⣲⠜⠀⠀⠀⢀⣀⣤⣿⣼⠇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠈⢻⠟⠛⠳⠶⣤⣤⣀⠀⢀⠏⠀⠄⣀⠀⠀⠀⠀⡀⢄⠀⢹⣀⣠⣤⠶⠟⠋⠉⠀⢸⡆⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣿⣤⣤⣤⣤⣤⣤⡍⠛⣿⠀⠀⠓⠚⠁⢚⡂⠈⠒⠊⠀⠀⡟⠉⠀⠀⠀⠀⠀⠀⢸⡇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣿⣿⣿⣿⣿⣿⣿⡇⠀⠙⣶⠖⠲⣀⣀⣀⣀⣀⡰⠚⡖⣾⠁⠀⠀⠀⠀⠀⠀⠀⢸⡇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠻⣿⣿⣿⣿⣿⣿⣧⣴⠾⠻⣴⡴⠏⠉⠉⠉⠁⠳⠶⠴⠟⢷⣦⠀⠀⠀⠀⠀⠀⢸⡇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢺⣿⣿⣿⣿⣿⣿⡏⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠸⣷⣄⠀⠀⢀⣾⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠘⠿⠿⣿⣿⣿⣿⡇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠻⣇⠚⠋⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣼⣿⣿⣿⡇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠹⣇⠀⠀⢀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢀⢤⣰⠊⢳⡀⢰⣿⣿⣿⣿⡇⠀⣀⣤⡤⣤⣀⠀⠀⠀⠀⣀⣤⠄⣀⣀⠀⠀⠀⠀⠀⢻⡄⢰⠉⠳⠊⢱⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠘⢄⡀⠀⢸⠁⢸⣿⣿⣿⣿⣷⠟⡉⠀⠀⠀⠉⠛⠲⠶⠛⠉⠀⠀⠈⢙⠳⣦⠀⠀⠀⢸⡇⠸⡄⠠⠒⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠈⠁⠁⠀⢸⣿⣿⣿⣿⠁⠀⣾⣷⣦⠀⠀⠀⠀⠀⠀⠀⠀⣴⣾⣷⠀⠘⣧⠀⠀⣾⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠻⠀⠀⡇⠀⠀⠻⠿⠏⠀⠀⠀⡠⢤⠀⠀⠀⠹⠿⠟⠀⠀⣿⢀⣼⠇⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠘⢦⣿⣄⠀⠀⠀⠀⠀⠀⠀⠤⠥⠀⠀⠀⠀⠀⠀⠀⢰⣿⠟⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠉⠛⣳⣦⣤⣤⣄⣀⣀⣀⣀⣀⣀⣤⣤⡤⢶⣞⠉⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⣀⣀⠖⢢⠀⠰⡏⣹⠿⡶⠒⢶⣄⠀⣉⣽⢯⣅⠀⣠⡟⠛⢳⡿⡏⣱⠀⠀⠀⡴⢢⣀⣀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠸⣄⠈⠀⡸⠀⠀⠀⢁⡬⠅⡜⢀⡽⢾⠋⠀⠀⠙⡷⢯⡀⢱⠀⠧⡀⠁⠀⠀⠀⠣⠈⢁⡼⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠈⠙⠊⠁⠀⠀⠀⢿⠀⠀⡇⠈⠲⠚⠀⠀⠀⠀⠁⠒⠁⢸⡆⠀⣸⣀⣀⣀⠀⠀⠈⠁⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠈⠙⠛⢳⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⢸⠛⠋⣡⡿⢀⣿⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀
```

</details>

## Features

- **Zero-dependency core decoders in pure Zig**:
  - **PNG**: `std.compress.flate` decompression, filters `0`–`4`, Adam7 interlacing, 1/2/4/8/16-bit color, indexed palettes (`PLTE` + `tRNS`).
  - **GIF87a / GIF89a**: multi-frame animated playback, LZW decompression, frame delays, transparency, disposal methods (`0`–`3`), and `NETSCAPE2.0` looping.
  - **SVG**: built-in XML + `<style>` CSS parser, `<defs>`/`<use>`/`<symbol>`, `<linearGradient>`/`<radialGradient>` (`objectBoundingBox` & `userSpaceOnUse`, `gradientTransform`), transforms, all `<path>` commands (`M/L/H/V/C/S/Q/T/A/Z`), stroke caps/joins (`butt`/`round`/`square`, `miter`/`bevel`/`round`), and a 4×4 supersampled anti-aliased scanline rasterizer.
  - **BMP / PPM / PGM / PBM / TGA / QOI**: 8/24/32-bit BMP, P1–P6 PNM (8-bit & 16-bit), uncompressed/RLE TGA, and QOI.
- **macOS native ImageIO integration**: automatically decodes **JPEG, WebP, HEIC, TIFF, ICO** and other system-supported formats on macOS.
- **Nerd Font first-class support**:
  - Shape-aware `nerd` mode using Powerline Extra 45° diagonal wedges (`   `), quadrants, and pixel fades (` `) for razor-sharp diagonal edges.
  - Built-in presets for Material Design circle-slices (`nerd-circles`), pixel/honeycomb ramps (`nerd-pixel`), icon mosaics (`nerd-icons`), developer glyphs (`nerd-dev`), and arbitrary UTF-8 / Nerd Font `--chars` ramps.
  - Optional `--nerd-info` metadata banner (`󰋩 PNG`, `󰜡 SVG`, `󰵸 GIF`, dimensions, frame count).
- **High-resolution Unicode & Image Processing**:
  - `halfblock` (2× vertical truecolor), `quarter` (2×2 subpixels), `braille` (2×4 subpixels = 8× resolution), `blocks`, `standard` (70-level ASCII), `short` (10-level ASCII).
  - 24-bit Truecolor (`truecolor`), xterm 256-color (`256`), ANSI 16-color (`16`), and monochrome (`none`).
  - Area-averaging downsampler, Floyd-Steinberg dithering (`--dither`), Sobel edge overlay (`--edge`), `--invert`, `--contrast`, `--brightness`, `--bg transparent`, and `stdin` (`-`) piping.

## Supported Formats

| Category | Formats | Implementation |
| --- | --- | --- |
| **Vector** | SVG | Pure Zig parser + 4×4 supersampled rasterizer |
| **Animation** | GIF (`GIF87a`, `GIF89a`) | Pure Zig multi-frame decoder + terminal player |
| **Raster (Pure Zig)** | PNG, BMP (8/24/32-bit), PPM/PGM/PBM (P1–P6), TGA (raw/RLE), QOI | Pure Zig (all platforms) |
| **Raster (macOS)** | JPEG, WebP, HEIC, TIFF, ICO, etc. | macOS `ImageIO` + `CoreGraphics` |

## Charset Presets

Run `asciyer --list-charsets` to inspect all presets in your terminal:

| Preset | Resolution / Style | Description |
| --- | --- | --- |
| `standard` | 1×1 ASCII | Classic 70-level luminance ramp |
| `short` | 1×1 ASCII | Compact 10-level ramp (` .:-=+*#%@`) |
| `blocks` | 1×1 Unicode | Shade blocks (` ░▒▓█`) |
| `halfblock` | 1×2 Truecolor | Upper/lower half-blocks (`▀▄`) with independent FG + BG colors |
| `quarter` | 2×2 Subpixel | Unicode quadrant blocks (`▘▝▀▖▌▞▛▗▚▐▜▄▙▟█`) |
| `braille` | 2×4 Subpixel | Unicode Braille patterns (`⠀`–`⣿`), ideal with `-d` dithering |
| `nerd` | 2×2 Shape-aware | Powerline diagonals (`   `) + quadrants + Nerd pixel shades (` `) |
| `nerd-circles` | 1×1 Nerd Font | Material circle-slice progression (`󰧞  󰪞..󰪥 `) |
| `nerd-pixel` | 1×1 Nerd Font | Powerline pixelation & honeycomb ramp (`    `) |
| `nerd-icons` | 1×1 Nerd Font | Nerd Font icon mosaic |
| `nerd-dev` | 1×1 Nerd Font | Developer/tech Nerd Font glyphs |

## Build & Install

Requires **Zig `0.17.1`** or later.

```sh
git clone https://github.com/kregonia/asciyer.git
cd asciyer

# Build release binary
zig build -Doptimize=ReleaseFast

# Run unit tests
zig build test

# Install to ~/.local/bin (optional)
cp zig-out/bin/asciyer ~/.local/bin/
```

Cross-compilation example:

```sh
zig build -Doptimize=ReleaseFast -Dtarget=x86_64-linux-gnu
zig build -Doptimize=ReleaseFast -Dtarget=x86_64-windows-gnu
```

## Usage

```sh
asciyer <input> [options]
cat image.png | asciyer - [options]
```

### Examples

```sh
# Render an SVG logo with Nerd Font diagonal wedges and metadata banner
asciyer logo.svg -c nerd --nerd-info

# Render a photo with 2x vertical truecolor half-blocks
asciyer photo.jpg -w 80 -c halfblock --color truecolor

# High-resolution Braille portrait with Floyd-Steinberg dithering
asciyer portrait.png -w 72 -c braille -d --invert --threshold 0.5

# Play an animated GIF smoothly in the terminal
asciyer animation.gif -c halfblock --fps 15

# Extract a specific GIF frame as plain ASCII text
asciyer animation.gif --frame 0 -c standard --color none -o frame0.txt

# Custom UTF-8 / Nerd Font ramp with Sobel edge overlay
asciyer icon.svg -w 48 --chars " 󰧞󰪞󰪠󰪢󰪤󰪥" --edge

# Transparent background handling on dark or light terminals
asciyer sticker.png -c nerd --bg transparent
```

### CLI Options

| Flag | Default | Description |
| --- | --- | --- |
| `-w, --width <N>` | auto TTY / `80` | Output width in terminal columns |
| `-h, --height <N>` | auto | Output height in rows (preserves aspect ratio if omitted) |
| `-a, --aspect <F>` | `0.5` | Character cell width/height aspect ratio |
| `-c, --charset <NAME>` | `standard` | Preset charset (see `--list-charsets`) |
| `--chars <UTF8>` | — | Custom UTF-8 glyph ramp (supports multi-byte Nerd Font icons) |
| `--color <MODE>` | `auto` | `auto`, `truecolor`, `256`, `16`, or `none` |
| `-i, --invert` | `false` | Invert luminance (recommended for light images on dark terminals) |
| `--contrast <F>` | `1.0` | Contrast multiplier |
| `--brightness <F>` | `0.0` | Brightness offset (`-1.0` to `1.0`) |
| `--threshold <F>` | `0.5` | Subpixel threshold (`0.0` to `1.0`) for `braille` / `quarter` |
| `-d, --dither` | `false` | Enable Floyd-Steinberg dithering |
| `-e, --edge` | `false` | Overlay Sobel edges (Nerd/Unicode strokes in Nerd modes) |
| `--bg <HEX\|trans>` | `#000000` | Background color for alpha flattening, or `transparent`/`none` |
| `--svg-scale <N>` | `512` | Max SVG rasterization dimension in pixels before sampling |
| `--frame <N>` | `0` | Render a single GIF frame by 0-based index |
| `--fps <F>` | GIF timing | Override animated GIF framerate |
| `--loops <N>` | GIF header | Override GIF loop count (`0` = infinite in TTY) |
| `--once` | `false` | Play animated GIF once and exit |
| `--no-anim` | `false` | Render only the first frame of an animated GIF |
| `--nerd-info` | `false` | Print a Nerd Font metadata badge above the output |
| `-o, --out <PATH>` | stdout | Write output to a file |
| `--list-charsets` | — | List all built-in ASCII, Unicode, and Nerd Font charsets |
| `--help` | — | Show help message |
| `-V, --version` | — | Show version |

## Library Usage

`build.zig` exposes the `asciyer` Zig module for embedding into other Zig projects:

```zig
const asciyer = @import("asciyer");

var decoded = try asciyer.decoders.decode(allocator, bytes, "logo.svg", .{});
defer decoded.deinit(allocator);

try asciyer.ascii.renderFrame(allocator, decoded.frames[0], .{
    .width = 64,
    .charset = .nerd,
    .color = .truecolor,
}, writer);
```

## Project Layout

```text
src/
├── main.zig              # CLI argument parser, TTY/SIGINT handling, GIF player
├── root.zig              # Public library module exports
├── image.zig             # Rgba, Frame, Image, alpha blending, area-averaging resampler
├── charsets.zig          # ASCII, Unicode, Braille, and Nerd Font glyph sets
├── ascii.zig             # Renderer, Sobel edges, Floyd-Steinberg dithering, ANSI colors
└── decoders/
    ├── mod.zig           # Magic-byte detection and unified decoder dispatch
    ├── png.zig           # Pure-Zig PNG decoder (zlib, Adam7, filters 0-4)
    ├── gif.zig           # Pure-Zig animated GIF87a/89a decoder (LZW, disposal)
    ├── svg.zig           # Pure-Zig SVG parser & 4x4 supersampled rasterizer
    ├── raster.zig        # Pure-Zig BMP, PPM/PGM/PBM, TGA, QOI decoders
    └── imageio.m         # macOS ImageIO bridge (JPEG, WebP, HEIC, TIFF, ICO)
```

## License

[MIT](LICENSE)
