# 内置字体

游戏不再依赖 `SystemFont` 查找系统字体，以下字体随项目打包（均为 SIL OFL 1.1）：

- `NotoSansCJKsc-{Regular,Medium,Bold}.otf`：取自系统 `NotoSansCJK-*.ttc` 的 SC 字面（face 2），用于正文、半粗、粗体。
- `SourceCodePro-{Semibold,Bold}.otf`：取自系统 Source Code Pro，用于数字、快捷键与英文标签；中文回退到 Noto Sans CJK SC。

为避免体积过大，字体已子集化到：GB2312 全部字符、`scripts/` 与 `tests/` 中出现的所有字符，以及常用拉丁/希腊/标点/箭头/数学符号。

若后续新增了 GB2312 之外的生僻字，需要重新生成子集，或把该字符加入子集后重新导入。
