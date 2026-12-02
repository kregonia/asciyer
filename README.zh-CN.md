# asciyer

[![Zig](https://img.shields.io/badge/Zig-0.17.1+-f7a41d?logo=zig&logoColor=white)](https://ziglang.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[English](README.md) | **简体中文**

`asciyer` 是一个使用 **Zig** 编写的命令行工具与函数库，可将**图片、SVG 矢量图、多帧 GIF 动图**转换为 **ASCII、Unicode 与 Nerd Font** 终端艺术图。

## 效果展示

![asciyer Kuromi 效果展示](assets/kuromi-demo.png)

<details>
<summary>展开复制盲文点阵文本（<code>asciyer kuromi.png -w 84 -c braille --invert --threshold 0.46 --color none</code>）</summary>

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

## 核心特性

- **纯 Zig 零依赖核心解码器**：
  - **PNG**：基于标准库 `std.compress.flate` 解压，支持 Filter 0–4、Adam7 隔行扫描、1/2/4/8/16 位色深、调色板及 `tRNS` 透明通道。
  - **GIF87a / GIF89a**：支持 LZW 解码、多帧动画播放、帧延迟、透明色、Disposal Methods（0–3）及 `NETSCAPE2.0` 循环次数。
  - **SVG**：内置 XML 与 `<style>` CSS 解析器，支持 `<defs>` / `<use>` / `<symbol>`、线性/径向渐变（`objectBoundingBox` 与 `userSpaceOnUse`、`gradientTransform`）、`transform` 变换、全量 `<path>` 指令（含椭圆弧 `A/a`）、线帽与拐角（`butt`/`round`/`square`、`miter`/`bevel`/`round`），以及 4×4 超采样抗锯齿扫描线光栅化器。
  - **BMP / PPM / PGM / PBM / TGA / QOI**：支持 8/24/32 位 BMP、P1–P6（含 16 位）PNM、未压缩/RLE TGA 与 QOI。
- **macOS 原生 ImageIO 集成**：在 macOS 上自动调用 `ImageIO` + `CoreGraphics` 解码 **JPEG、WebP、HEIC、TIFF、ICO** 等系统支持格式。
- **深度支持 Nerd Font**：
  - `nerd` 形状感知模式：结合 Powerline Extra 45° 斜角三角（`   `）、象限块与像素渐变（` `），让矢量曲线和斜边在终端中保持锐利。
  - 内置 `nerd-circles`（Material 圆形进度 `󰧞  󰪞..󰪥 `）、`nerd-pixel`（像素与蜂窝渐变 `    `）、`nerd-icons`（图标马赛克）、`nerd-dev`（开发者图标），并支持通过 `--chars` 传入任意 UTF-8 / Nerd Font 字符序列。
  - 支持 `--nerd-info` 输出带 Nerd Font 文件类型与尺寸徽章的信息头。
- **高分辨率与图像处理**：
  - 支持 `halfblock`（2× 垂直真彩色）、`quarter`（2×2 象限块）、`braille`（2×4 盲文点阵，8× 分辨率）、`blocks`、`standard`（70 阶 ASCII）、`short`（10 阶 ASCII）。
  - 支持 Truecolor（24-bit）、256 色、ANSI 16 色与单色输出，配备区域平均降采样、Floyd-Steinberg 抖动（`-d`）、Sobel 边缘叠加（`-e`）、亮度反相（`-i`）、对比度/亮度调节与 `stdin`（`-`）管道输入。

## 构建与测试

需要 **Zig `0.17.1`** 或更高版本：

```sh
git clone https://github.com/kregonia/asciyer.git
cd asciyer

# 编译 Release 版本
zig build -Doptimize=ReleaseFast

# 运行单元测试
zig build test
```

## 快速上手

```sh
# 查看所有内置 ASCII / Unicode / Nerd Font 字符集示例
./zig-out/bin/asciyer --list-charsets

# 将 SVG 转为 Nerd Font 斜角与像素真彩色图并附带信息栏
./zig-out/bin/asciyer logo.svg -c nerd --nerd-info

# 用 2x 垂直真彩色半块渲染照片
./zig-out/bin/asciyer photo.jpg -w 80 -c halfblock --color truecolor

# 用盲文点阵 + 抖动渲染浅底线稿/人像（适合深色终端）
./zig-out/bin/asciyer portrait.png -w 72 -c braille -d --invert --threshold 0.5

# 在终端播放 GIF 动图（按 Ctrl+C 安全退出并恢复光标）
./zig-out/bin/asciyer anim.gif -c halfblock --fps 15

# 提取 GIF 指定帧并导出纯文本
./zig-out/bin/asciyer anim.gif --frame 0 -c standard --color none -o frame0.txt

# 通过管道读取图片或 SVG
cat icon.svg | ./zig-out/bin/asciyer - -w 48 -c nerd
```

完整参数说明可通过 `./zig-out/bin/asciyer --help` 查看，或参阅 [README.md](README.md)。

## 开源协议

[MIT](LICENSE)
