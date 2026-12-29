# 内置字体

游戏不再依赖 `SystemFont` 查找系统字体，以下字体随项目打包（均为 SIL OFL 1.1）：

- `NotoSansCJKsc-{Regular,Medium,Bold}.otf`：取自系统 `NotoSansCJK-*.ttc` 的 SC 字面（face 2），用于正文、半粗、粗体。
- `SourceCodePro-{Semibold,Bold}.otf`：取自系统 Source Code Pro，用于数字、快捷键与英文标签；中文回退到 Noto Sans CJK SC。
- `AdwaitaMono-{Regular,Bold}.ttf`：取自系统 Adwaita Mono，仅保留 Noto Sans CJK SC 缺失的图标符号（`↺ ↻ ∘ ◈ ✦`），作为字重对应的回退字体，不依赖系统字体或浏览器字体。

为避免体积过大，字体已严格子集化到：`scripts/` 与 `tests/` 中实际出现的所有字符、完整 ASCII 与 `©`（Noto Sans CJK SC 去掉竖排度量与未使用的 OpenType 特性）。

若后续在脚本中新增了当前子集之外的汉字或新图标符号，需要从系统 Noto Sans CJK SC（face 2）重新子集，而不是直接加入完整字体。重新子集时收集 `scripts/` 与 `tests/` 当前全部用字、完整 ASCII 与 `©`，并保留 `ccmp,liga,kern` 特性、去掉竖排表，例如：

```bash
pyftsubset /usr/share/fonts/google-noto-sans-cjk-fonts/NotoSansCJK-Regular.ttc \
  --font-number=2 --text-file=chars.txt --layout-features='ccmp,liga,kern' \
  --drop-tables+=vhea,vmtx,VORG,GDEF --output-file=NotoSansCJKsc-Regular.otf
```

这样只打包实际用字，新增字符时还会顺带剔除已不再使用的旧字形，文件体积不会膨胀。替换 OTF 后运行 `godot --headless --path . --import` 刷新导入缓存。
