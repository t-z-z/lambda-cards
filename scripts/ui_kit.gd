class_name UIKit
extends RefCounted
## 界面绘制工具箱：配色、字体、圆角矩形、文字测量与中文换行。
## 全部为纯静态函数，不依赖场景树。

## 当前使用的配色方案：可改回 "original" 恢复原配色。
const ACTIVE_PALETTE := "godot"

## 配色集合。各方案保持相同键位，c(key) 按 ACTIVE_PALETTE 取色。
static var PALETTES: Dictionary = {
	# 原配色（深蓝夜空风格），完整保留，未改动。
	"original": {
		"text": Color("#e8eef9"),
		"sub": Color("#9fb0cf"),
		"muted": Color("#64769a"),
		"cyan": Color("#38bdf8"),
		"amber": Color("#fbbf24"),
		"violet": Color("#a78bfa"),
		"coral": Color("#fb7185"),
		"teal": Color("#2dd4bf"),
		"green": Color("#34d399"),
		"orange": Color("#fb923c"),
		"panel": Color("#0b1226"),
		"panel_hi": Color("#131c36"),
		"card": Color("#111a32"),
		"card_hi": Color("#1a2544"),
		"line": Color("#263254"),
		"ink": Color("#070b18"),
		# 背景与面板（原为 game_board.gd 内硬编码的深蓝叠色）。
		"bg": Color(0.027, 0.039, 0.082),
		"topbar": Color(0.024, 0.038, 0.082, 0.78),
		"zone": Color(0.03, 0.05, 0.112, 0.42),
		"panel_bg": Color(0.038, 0.06, 0.126, 0.78),
		"panel_bg_soft": Color(0.038, 0.06, 0.126, 0.8),
		"panel_bg_status": Color(0.042, 0.065, 0.138, 0.84),
		"toast_bg": Color(0.035, 0.055, 0.12, 0.95),
		"overlay_panel": Color(0.045, 0.07, 0.15, 0.985),
		"cell": Color(0.03, 0.05, 0.11, 0.62),
		"scrim": Color(0.012, 0.022, 0.055, 0.76),
		"cost_ink": Color(0.03, 0.07, 0.14),
		"band_text": Color(0.93, 0.96, 1.0),
		"text_shadow": Color(0.02, 0.03, 0.08),
		"log_bg": Color("#05070c"),
		"log_text": Color("#bfc6d4"),
	},
	# Godot 4.8 编辑器默认深色主题（Modern / Default 预设）取色：
	# base_color #292929、accent_color #569eff，以及编辑器语法高亮与表面色。
	"godot": {
		"text": Color("#e6e6e6"),
		"sub": Color("#b8b8b8"),
		"muted": Color("#8c8c8c"),
		"cyan": Color("#569eff"),   # accent_color (0.337, 0.62, 1)
		"amber": Color("#ffeda1"),  # 语法高亮 string_color
		"violet": Color("#a3a3f5"), # GDScript global_function_color
		"coral": Color("#ff786b"),  # error_color (1, 0.47, 0.42)
		"teal": Color("#42ffc2"),   # base_type_color (0.26, 1, 0.76)
		"green": Color("#73f280"),  # success_color (0.45, 0.95, 0.5)
		"orange": Color("#ffb373"), # annotation_color (1, 0.7, 0.45)
		"panel": Color("#1b1b1b"),  # dark_color_1
		"panel_hi": Color("#292929"), # base_color (0.161, 0.161, 0.161)
		"card": Color("#252525"),
		"card_hi": Color("#303030"),
		"line": Color("#3c3c3c"),
		"ink": Color("#121212"),
		"bg": Color("#1b1b1b"),
		"topbar": Color(0.114, 0.114, 0.114, 0.90),
		"zone": Color("#1a1a1a"),   # 代码编辑器背景：base_color 向黑 lerp 0.36
		"panel_bg": Color(0.145, 0.145, 0.145, 0.86),
		"panel_bg_soft": Color(0.145, 0.145, 0.145, 0.86),
		"panel_bg_status": Color(0.16, 0.16, 0.16, 0.90),
		"toast_bg": Color(0.12, 0.12, 0.12, 0.96),
		"overlay_panel": Color(0.141, 0.141, 0.141, 0.985),
		"cell": Color(0.12, 0.12, 0.12, 0.70),
		"scrim": Color(0.02, 0.02, 0.02, 0.70),
		"cost_ink": Color(0.075, 0.075, 0.075),
		"band_text": Color(0.93, 0.93, 0.93),
		"text_shadow": Color(0.0, 0.0, 0.0),
		"log_bg": Color("#050505"),
		"log_text": Color("#b8b8b8"),
	},
}

static var PAL: Dictionary = PALETTES.get(ACTIVE_PALETTE, PALETTES["original"])
static var _fonts: Dictionary = {}
static var _sb_cache: Dictionary = {}

# 随游戏打包的字体（由系统 Noto Sans CJK SC / Source Code Pro / Adwaita Mono 子集化而来，SIL OFL 1.1）。
# Noto 子集仅保留源码中出现的全部字符、完整 ASCII 与 ©，体积更小；图标符号由 Adwaita Mono 兜底。
const FONT_SANS_REGULAR: Font = preload("res://assets/fonts/NotoSansCJKsc-Regular.otf")
const FONT_SANS_MEDIUM: Font = preload("res://assets/fonts/NotoSansCJKsc-Medium.otf")
const FONT_SANS_BOLD: Font = preload("res://assets/fonts/NotoSansCJKsc-Bold.otf")
const FONT_MONO_SEMIBOLD: Font = preload("res://assets/fonts/SourceCodePro-Semibold.otf")
const FONT_MONO_BOLD: Font = preload("res://assets/fonts/SourceCodePro-Bold.otf")
# Noto Sans CJK SC 不含部分图标符号（↺ ↻ ∘ ◈ ✦），用内置 Adwaita Mono 子集兜底，保证 Web 构建不依赖系统字体。
const FONT_SYMBOLS_REGULAR: Font = preload("res://assets/fonts/AdwaitaMono-Regular.ttf")
const FONT_SYMBOLS_BOLD: Font = preload("res://assets/fonts/AdwaitaMono-Bold.ttf")


static func c(key: String) -> Color:
	return PAL.get(key, Color.WHITE)


static func a(col: Color, alpha: float) -> Color:
	return Color(col.r, col.g, col.b, col.a * alpha)


static func mix(c1: Color, c2: Color, t: float) -> Color:
	return c1.lerp(c2, clamp(t, 0.0, 1.0))


# ---------------------------------------------------------------------------
# 字体
# ---------------------------------------------------------------------------

## weight: 400 正文 / 600 半粗 / 700 粗体。使用内置 Noto Sans CJK SC 静态字重，不依赖系统字体。
static func font(weight: int = 400) -> Font:
	var key: String = "sans_%d" % weight
	if not _fonts.has(key):
		var base: Font = FONT_SANS_REGULAR
		if weight >= 700:
			base = FONT_SANS_BOLD
		elif weight >= 600:
			base = FONT_SANS_MEDIUM
		var f := FontVariation.new()
		f.base_font = base
		f.fallbacks = [FONT_SYMBOLS_BOLD if weight >= 700 else FONT_SYMBOLS_REGULAR]
		_fonts[key] = f
	return _fonts[key]


## 等宽字体：用于数字、快捷键、卡牌英文名与符号。中文与符号回退到内置 Noto Sans CJK SC，图标回退到符号字体。
static func mono(weight: int = 600) -> Font:
	var key: String = "mono_%d" % weight
	if not _fonts.has(key):
		var f := FontVariation.new()
		f.base_font = FONT_MONO_BOLD if weight >= 700 else FONT_MONO_SEMIBOLD
		f.fallbacks = [font(weight), FONT_SYMBOLS_BOLD if weight >= 700 else FONT_SYMBOLS_REGULAR]
		_fonts[key] = f
	return _fonts[key]


static func tw(text: String, size: int, f: Font) -> float:
	return f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


## 以 (x, baseline_y) 为基线左对齐绘制单行文字。
static func text(ci: CanvasItem, pos: Vector2, s: String, size: int, color: Color, f: Font = null) -> void:
	if f == null:
		f = font(400)
	ci.draw_string(f, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


static func text_r(ci: CanvasItem, right_x: float, baseline_y: float, s: String, size: int, color: Color, f: Font = null) -> void:
	if f == null:
		f = font(400)
	var w: float = tw(s, size, f)
	ci.draw_string(f, Vector2(right_x - w, baseline_y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


static func text_c(ci: CanvasItem, cx: float, baseline_y: float, s: String, size: int, color: Color, f: Font = null) -> void:
	if f == null:
		f = font(400)
	var w: float = tw(s, size, f)
	ci.draw_string(f, Vector2(cx - w * 0.5, baseline_y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


## 在矩形内水平、垂直居中绘制单行文字（按字体度量居中，视觉更稳）。
static func text_cv(ci: CanvasItem, rect: Rect2, s: String, size: int, color: Color, f: Font = null) -> void:
	if f == null:
		f = font(400)
	var w: float = tw(s, size, f)
	var asc: float = f.get_ascent(size)
	var desc: float = f.get_descent(size)
	var x: float = rect.position.x + (rect.size.x - w) * 0.5
	var y: float = rect.position.y + (rect.size.y + asc - desc) * 0.5
	ci.draw_string(f, Vector2(x, y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


## 按宽度逐字换行（支持中英文混排与手动换行符）。
static func wrap_text(s: String, size: int, f: Font, max_width: float) -> Array:
	var lines: Array = []
	for para in s.split("\n"):
		if para == "":
			lines.append("")
			continue
		var cur: String = ""
		for i in range(para.length()):
			var ch: String = para[i]
			var trial: String = cur + ch
			if cur != "" and tw(trial, size, f) > max_width:
				# 行首避免标点
				if ch in ["，", "。", "；", "：", "！", "？", "）", "、", "」", "》"]:
					lines.append(trial)
					cur = ""
				else:
					lines.append(cur)
					cur = ch
			else:
				cur = trial
		lines.append(cur)
	return lines


# ---------------------------------------------------------------------------
# 图形
# ---------------------------------------------------------------------------

## 圆角矩形（带缓存 StyleBoxFlat）。border 宽度向内侧绘制。
static func rounded(ci: CanvasItem, rect: Rect2, radius: int, fill: Color, border: Color = Color(0, 0, 0, 0), bw: int = 0) -> void:
	var r: Rect2 = Rect2(rect.position.snapped(Vector2(0.5, 0.5)), rect.size.snapped(Vector2(0.5, 0.5)))
	var key: String = "%s|%s|%d|%s|%s|%d" % [str(r.position), str(r.size), radius, fill.to_html(true), border.to_html(true), bw]
	if not _sb_cache.has(key):
		if _sb_cache.size() > 6000:
			_sb_cache.clear()
		var sb := StyleBoxFlat.new()
		sb.bg_color = fill
		sb.set_corner_radius_all(radius)
		sb.corner_detail = 6
		sb.anti_aliasing = true
		if bw > 0:
			sb.set_border_width_all(bw)
			sb.border_color = border
		_sb_cache[key] = sb
	ci.draw_style_box(_sb_cache[key], r)


static func circle(ci: CanvasItem, center: Vector2, radius: float, fill: Color, border: Color = Color(0, 0, 0, 0), bw: float = 0.0) -> void:
	ci.draw_circle(center, radius, fill, true, -1.0, true)
	if bw > 0.0:
		ci.draw_arc(center, radius, 0.0, TAU, 28, border, bw, true)


static func line(ci: CanvasItem, from: Vector2, to: Vector2, color: Color, width: float = 1.0) -> void:
	ci.draw_line(from, to, color, width, true)


static func dashed_rounded(ci: CanvasItem, rect: Rect2, radius: float, color: Color, width: float = 1.5, dash: float = 7.0) -> void:
	var pts: Array = _round_rect_points(rect, radius, 6)
	for i in range(pts.size()):
		var p0: Vector2 = pts[i]
		var p1: Vector2 = pts[(i + 1) % pts.size()]
		ci.draw_dashed_line(p0, p1, color, width, dash, true, true)


static func _round_rect_points(rect: Rect2, radius: float, seg: int) -> Array:
	var pts: Array = []
	var x0: float = rect.position.x
	var y0: float = rect.position.y
	var x1: float = rect.end.x
	var y1: float = rect.end.y
	var r: float = min(radius, min(rect.size.x, rect.size.y) * 0.5)
	var corners: Array = [
		[Vector2(x0 + r, y0 + r), PI, PI * 1.5],
		[Vector2(x1 - r, y0 + r), -PI * 0.5, 0.0],
		[Vector2(x1 - r, y1 - r), 0.0, PI * 0.5],
		[Vector2(x0 + r, y1 - r), PI * 0.5, PI],
	]
	for corner in corners:
		var center: Vector2 = corner[0]
		var a0: float = corner[1]
		var a1: float = corner[2]
		for s in range(seg + 1):
			var ang: float = lerp(a0, a1, float(s) / float(seg))
			pts.append(center + Vector2(cos(ang), sin(ang)) * r)
	return pts


## 三次贝塞尔曲线采样点。
static func bezier_points(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, seg: int = 18) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	for i in range(seg + 1):
		var t: float = float(i) / float(seg)
		var u: float = 1.0 - t
		pts.append(p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t))
	return pts


## 圆角进度条。
static func bar(ci: CanvasItem, rect: Rect2, ratio: float, fill: Color, bg: Color, border: Color = Color(0, 0, 0, 0)) -> void:
	var rad: int = int(rect.size.y * 0.5)
	rounded(ci, rect, rad, bg, border, 1 if border.a > 0.0 else 0)
	var r: float = clamp(ratio, 0.0, 1.0)
	if r > 0.001:
		var w: float = max(rect.size.y, rect.size.x * r)
		rounded(ci, Rect2(rect.position, Vector2(w, rect.size.y)), rad, fill)


## 菱形（用于体力点、指示标记）。
static func diamond(ci: CanvasItem, center: Vector2, radius: float, fill: Color, border: Color = Color(0, 0, 0, 0), bw: float = 0.0) -> void:
	var pts: PackedVector2Array = PackedVector2Array([
		center + Vector2(0, -radius), center + Vector2(radius, 0),
		center + Vector2(0, radius), center + Vector2(-radius, 0),
	])
	if fill.a > 0.0:
		ci.draw_colored_polygon(pts, fill)
	if bw > 0.0:
		var loop: PackedVector2Array = PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]])
		ci.draw_polyline(loop, border, bw, true)


## 胶囊形标签（返回占用宽度，方便连续排版）。
static func pill(ci: CanvasItem, pos: Vector2, s: String, size: int, color: Color, f: Font = null, bg_alpha: float = 0.16, pad_x: float = 8.0, height: float = 0.0) -> float:
	if f == null:
		f = font(600)
	var h: float = height if height > 0.0 else float(size) + 10.0
	var w: float = tw(s, size, f) + pad_x * 2.0
	var rect := Rect2(pos.x, pos.y, w, h)
	rounded(ci, rect, int(h * 0.5), a(color, bg_alpha), a(color, 0.35 * max(bg_alpha * 3.0, 0.4)), 1)
	text_cv(ci, rect, s, size, color, f)
	return w
