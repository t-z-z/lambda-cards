# 内置字体

游戏不再依赖 `SystemFont` 查找系统字体，以下字体随项目打包（均为 SIL OFL 1.1）：

- `NotoSansCJKsc-{Regular,Medium,Bold}.otf`：取自系统 `NotoSansCJK-*.ttc` 的 SC 字面（face 2），用于正文、半粗、粗体。
- `SourceCodePro-{Semibold,Bold}.otf`：取自系统 Source Code Pro，用于数字、快捷键与英文标签；中文回退到 Noto Sans CJK SC。
- `AdwaitaMono-{Regular,Bold}.ttf`：取自系统 Adwaita Mono，仅保留 Noto Sans CJK SC 缺失的图标符号（`↺ ↻ ∘ ◈ ✦`），作为字重对应的回退字体，不依赖系统字体或浏览器字体。

为避免体积过大，字体已严格子集化到：`scripts/` 与 `tests/` 中实际出现的所有字符、完整 ASCII 与 `©`（Noto Sans CJK SC 去掉竖排度量与未使用的 OpenType 特性）。

若后续在脚本中新增了当前子集之外的汉字或新图标符号，需要重新生成子集，或把该字符加入子集后重新导入。
