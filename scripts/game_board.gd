extends Control
## Lambda Cards 主界面：1600×900 基准画布，全部界面元素由 _draw 自绘。
## 负责：手牌树布局与绘制、平移/选中/旋转/出牌交互、AI 回合调度、动效与弹窗。

const W := 1600.0
const H := 900.0
const CARD_W := 96.0
const CARD_H := 124.0
const CARD_HW := 48.0
const CARD_HH := 62.0
const OWNERS: Array = ["player", "enemy"]

# 拖拽操作：拖到另一张牌上交换位置，拖到缺参数槽位补成新参数（整棵子树一起移动）。
const DRAG_ENABLED := true
const DRAG_SLOT_HIT_RADIUS := 32.0
const DRAG_SLOT_DRAW_RADIUS := 15.0
const LAYOUT_SPACING := 112.0
const LAYOUT_PITCH := 98.0
const LAYOUT_MIN_SPACING := 84.0
const LAYOUT_MIN_PITCH := 72.0
const RESET_BTN_SIZE := 28.0
const UISurfaceScript := preload("res://scripts/ui_surface.gd")

const BTN_RULES := Rect2(1344.0, 12.0, 74.0, 32.0)
const BTN_CODEX := Rect2(1424.0, 12.0, 76.0, 32.0)
const BTN_RESTART := Rect2(1506.0, 12.0, 78.0, 32.0)
## 顶栏当前规则模式指示（不可点击；切换规则只在「重开」弹窗中进行）。
const MODE_INDICATOR := Rect2(282.0, 12.0, 138.0, 32.0)

# 可拖拽调整的三栏/上下布局（默认值保持 1600×900 设计稿比例）。
const MARGIN := 16.0
const LEFT_GAP := 16.0
const RIGHT_GAP := 12.0
const ZONE_TOP := 62.0
const ZONE_BOTTOM := 890.0
const ZONE_GAP := 10.0
const LEFT_W_DEFAULT := 212.0
const RIGHT_W_DEFAULT := 212.0
const ENEMY_H_DEFAULT := 398.0
const LEFT_W_MIN := 200.0
const LEFT_W_MAX := 340.0
const RIGHT_W_MIN := 200.0
const RIGHT_W_MAX := 360.0
const ZONE_MIN_W := 560.0
const ZONE_MIN_H := 220.0
const STATUS_TOP := 66.0
const STATUS_PANEL_H := 166.0
const RIGHT_TOP := 66.0
const RIGHT_BOTTOM := 878.0
const BTN_PLAY_H := 46.0
const BTN_ROT_H := 38.0
const BTN_END_H := 56.0

# 手牌区背景日志（终端式向上滚动，玩家区底部起始，向上流入对手区）。
const LOG_LINE_H := 18.0
const LOG_BOTTOM_INSET := 10.0
const LOG_PAD_X := 24.0

const HINT_ROWS: Array = [
	["单击", "选中并预览"],
	["双击 / Enter", "打出选中牌"],
	["拖动卡牌", "交换 / 补参数 · 4 体力"],
	["拖动空白处", "平移手牌视图"],
	["Q / E", "旋转 · 1 体力"],
	["Space", "结束你的回合"],
	["F1 / F2", "规则 / 图鉴"],
	["顶栏重开", "选择规则并重开"],
	["点击角色面板", "调整类型 / 血量 / 体力"],
]

const ARITY_SHORT := {
	"none": "无参数",
	"left": "单参数",
	"right": "单参数",
	"both": "左右参数 L·R",
}

# ---------------------------------------------------------------------------
# 对局与界面状态
# ---------------------------------------------------------------------------

var state: GameState = null
var epoch: int = 0
var busy: bool = false
var overlay_stack: Array = []
var time: float = 0.0
var dirty: bool = true
## 角色设定（类型 / 血量上限 / 体力上限），跨「再来一局」保留；当前对局内可随时点击左侧角色面板调整。
var char_setup: Dictionary = {}
## 规则模式（取模默认 / 有限模式），跨重开保留；只在「重开」弹窗里选择并立即重开。
var rule_mode: String = GameState.MODE_MODULO
## 角色调整弹窗：正在编辑的角色与尚未应用的草稿。
var char_owner: String = ""
var char_draft: Dictionary = {}
## 协程令牌：重开对局、暂停 AI 或应用角色调整时递增，用于作废旧 AI 回合。
var ai_token: int = 0

var previews: Dictionary = {}
var playable: Dictionary = {}
var vis: Dictionary = {}
var layouts: Dictionary = {"enemy": {}, "player": {}}

var selected_owner: String = ""
var selected_uid: int = -1
var hover_owner: String = ""
var hover_uid: int = -1
var mouse_pos: Vector2 = Vector2(-200, -200)

var press: Dictionary = {}
var dragging: bool = false
var view_offsets: Dictionary = {"enemy": Vector2.ZERO, "player": Vector2.ZERO}
var view_pan: Dictionary = {}
var left_w: float = LEFT_W_DEFAULT
var right_w: float = RIGHT_W_DEFAULT
var enemy_h: float = ENEMY_H_DEFAULT
var resize_mode: String = ""
var resize_hover: String = ""
var resize_anchor: Dictionary = {}
var log_anim: float = 0.0
var zone_clips: Dictionary = {"enemy": {}, "player": {}}
var last_click_uid: int = -1
var last_click_time: float = -100.0
var hover_btn: String = ""
var hot: Dictionary = {}
var hot_over: Dictionary = {}
var ov_panel: Rect2 = Rect2()

var logs: Array = []
var toast_text: String = ""
var toast_color: Color = Color.WHITE
var toast_at: float = -10.0
var toast_until: float = -10.0

var shake: Dictionary = {"player": 0.0, "enemy": 0.0}
var hit_flash: Dictionary = {"player": 0.0, "enemy": 0.0}
var node_flash: Dictionary = {}
var floats: Array = []
var ghosts: Array = []
var rings: Array = []
var sparks: Array = []
var fx_queue: Array = []
var _surfaces: Array = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	set_process(true)
	RenderingServer.set_default_clear_color(UIKit.c("bg"))
	if char_setup.is_empty():
		char_setup = GameState.default_setup()
	_build_layers()
	_start_new_game()


## 构建绘制分层（自下而上）：
## 1. GameBoard 自身 _draw 只画底色；
## 2. 对手 / 我方各有一个裁剪容器 + 背景自绘层，画深黑底板与向上滚动的日志文字；
## 3. 对手 / 我方各有一个裁剪容器 + 手牌自绘层，卡牌只在各自框内可见并遮住日志；
## 4. HUD 自绘层画框体描边、顶栏、面板、按钮、弹窗等，始终位于最上方。
func _build_layers() -> void:
	for owner in OWNERS:
		var zone: Rect2 = _zone_rect(owner)
		var bg_clip := Control.new()
		bg_clip.name = "ZoneBgClip_" + owner
		bg_clip.position = zone.position
		bg_clip.size = zone.size
		bg_clip.clip_contents = true
		bg_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bg_clip.focus_mode = Control.FOCUS_NONE
		add_child(bg_clip)
		var bg_surf: UISurfaceScript = UISurfaceScript.new()
		bg_surf.name = "ZoneBg_" + owner
		bg_surf.painter = _draw_zone_bg.bind(owner)
		bg_surf.position = -zone.position
		bg_surf.size = Vector2(W, H)
		bg_clip.add_child(bg_surf)
		_surfaces.append(bg_surf)

		var clip := Control.new()
		clip.name = "ZoneClip_" + owner
		clip.position = zone.position
		clip.size = zone.size
		clip.clip_contents = true
		clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip.focus_mode = Control.FOCUS_NONE
		add_child(clip)
		var surf: UISurfaceScript = UISurfaceScript.new()
		surf.name = "ZoneDraw_" + owner
		surf.painter = _draw_tree.bind(owner)
		surf.position = -zone.position
		surf.size = Vector2(W, H)
		clip.add_child(surf)
		_surfaces.append(surf)
		zone_clips[owner] = {"bg_clip": bg_clip, "bg_surf": bg_surf, "clip": clip, "surf": surf}
	var hud: UISurfaceScript = UISurfaceScript.new()
	hud.name = "HudLayer"
	hud.painter = _draw_hud
	hud.size = Vector2(W, H)
	add_child(hud)
	_surfaces.append(hud)
	_sync_zone_clips()


## 让裁剪容器与自绘层跟随可拖拽的框体几何。
func _sync_zone_clips() -> void:
	for owner in OWNERS:
		var zone: Rect2 = _zone_rect(owner)
		var nodes: Dictionary = zone_clips.get(owner, {})
		for ck in ["bg_clip", "clip"]:
			var c: Control = nodes.get(ck)
			if c != null:
				c.position = zone.position
				c.size = zone.size
		for sk in ["bg_surf", "surf"]:
			var s: Control = nodes.get(sk)
			if s != null:
				s.position = -zone.position


## 触发整棵绘制图层重绘，避免只刷新父节点导致子层停留在旧画面。
func _invalidate() -> void:
	queue_redraw()
	for surf in _surfaces:
		if is_instance_valid(surf):
			surf.queue_redraw()


# ---------------------------------------------------------------------------
# 可拖拽布局：左右侧栏宽度 + 敌我手牌区高度
# ---------------------------------------------------------------------------

func _zone_x() -> float:
	return MARGIN + left_w + LEFT_GAP


func _right_x() -> float:
	return W - MARGIN - right_w


func _zone_rect(owner: String) -> Rect2:
	var zx: float = _zone_x()
	var zw: float = _right_x() - RIGHT_GAP - zx
	if owner == "enemy":
		return Rect2(zx, ZONE_TOP, zw, enemy_h)
	var py: float = ZONE_TOP + enemy_h + ZONE_GAP
	return Rect2(zx, py, zw, ZONE_BOTTOM - py)


func _status_panel_rect(owner: String) -> Rect2:
	if owner == "enemy":
		return Rect2(MARGIN, STATUS_TOP, left_w, STATUS_PANEL_H)
	# 日志移到手牌区后，左侧敌我状态面板紧挨着上下靠拢。
	return Rect2(MARGIN, STATUS_TOP + STATUS_PANEL_H + 10.0, left_w, STATUS_PANEL_H)


func _btn_end_rect() -> Rect2:
	return Rect2(_right_x(), RIGHT_BOTTOM - BTN_END_H, right_w, BTN_END_H)


func _btn_rot_rect(right_side: bool) -> Rect2:
	var y: float = RIGHT_BOTTOM - BTN_END_H - 10.0 - BTN_ROT_H
	var w: float = (right_w - 8.0) * 0.5
	var x: float = _right_x() + (w + 8.0 if right_side else 0.0)
	return Rect2(x, y, w, BTN_ROT_H)


func _btn_play_rect() -> Rect2:
	var y: float = _btn_rot_rect(true).position.y - 8.0 - BTN_PLAY_H
	return Rect2(_right_x(), y, right_w, BTN_PLAY_H)


func _inspect_rect() -> Rect2:
	var bottom: float = _btn_play_rect().position.y - 10.0
	return Rect2(_right_x(), RIGHT_TOP, right_w, bottom - RIGHT_TOP)


func _resize_hit(pos: Vector2) -> String:
	var ze: Rect2 = _zone_rect("enemy")
	var zp: Rect2 = _zone_rect("player")
	var band: float = 7.0
	# 上下手牌区之间的中线（与敌我卡片分界线重合）
	var split_y: float = ze.end.y + ZONE_GAP * 0.5
	if pos.x >= ze.position.x and pos.x <= ze.end.x and absf(pos.y - split_y) <= band + ZONE_GAP * 0.5:
		return "h"
	# 手牌区左右两侧边框
	if pos.y >= ZONE_TOP and pos.y <= ZONE_BOTTOM:
		if absf(pos.x - ze.position.x) <= band:
			return "left"
		if absf(pos.x - ze.end.x) <= band:
			return "right"
	# 兜底：直接落在中线附近（允许从侧栏边缘起拖）
	if absf(pos.y - split_y) <= band + ZONE_GAP * 0.5 and pos.x >= MARGIN and pos.x <= W - MARGIN:
		return "h"
	return ""


func _begin_resize(mode: String, pos: Vector2) -> void:
	resize_mode = mode
	resize_hover = mode
	resize_anchor = {
		"start": pos,
		"left_w": left_w,
		"right_w": right_w,
		"enemy_h": enemy_h,
	}
	press = {}
	dragging = false
	view_pan = {}
	hover_btn = ""
	hover_owner = ""
	hover_uid = -1
	_update_cursor()


func _apply_resize(pos: Vector2) -> void:
	if resize_anchor.is_empty():
		return
	var start: Vector2 = resize_anchor["start"]
	var dx: float = pos.x - start.x
	var dy: float = pos.y - start.y
	var span_h: float = ZONE_BOTTOM - ZONE_TOP - ZONE_GAP
	match resize_mode:
		"left":
			var max_lw: float = minf(LEFT_W_MAX, W - right_w - (LEFT_GAP + RIGHT_GAP + MARGIN * 2.0) - ZONE_MIN_W)
			left_w = clampf(float(resize_anchor["left_w"]) + dx, LEFT_W_MIN, maxf(LEFT_W_MIN, max_lw))
		"right":
			var max_rw: float = minf(RIGHT_W_MAX, W - left_w - (LEFT_GAP + RIGHT_GAP + MARGIN * 2.0) - ZONE_MIN_W)
			right_w = clampf(float(resize_anchor["right_w"]) - dx, RIGHT_W_MIN, maxf(RIGHT_W_MIN, max_rw))
		"h":
			enemy_h = clampf(float(resize_anchor["enemy_h"]) + dy, ZONE_MIN_H, span_h - ZONE_MIN_H)
	_sync_zone_clips()
	_invalidate()


func _update_cursor() -> void:
	var mode: String = resize_mode if resize_mode != "" else resize_hover
	if mode == "left" or mode == "right":
		mouse_default_cursor_shape = Control.CURSOR_HSIZE
	elif mode == "h":
		mouse_default_cursor_shape = Control.CURSOR_VSIZE
	elif dragging and mode == "":
		mouse_default_cursor_shape = Control.CURSOR_DRAG
	elif hover_btn.begins_with("char_") or hover_btn.begins_with("ov_"):
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	else:
		mouse_default_cursor_shape = Control.CURSOR_ARROW


# ---------------------------------------------------------------------------
# 开局与状态刷新
# ---------------------------------------------------------------------------

func _start_new_game() -> void:
	epoch += 1
	ai_token += 1
	overlay_stack.clear()
	char_owner = ""
	char_draft = {}
	if char_setup.is_empty():
		char_setup = GameState.default_setup()
	state = GameState.new()
	state.new_game(-1, char_setup, rule_mode)
	# 按当前模式的数值范围回写设定（例如取模模式下血量上限至少为 2）。
	if not (char_setup.get("player") is Dictionary):
		char_setup["player"] = {}
	if not (char_setup.get("enemy") is Dictionary):
		char_setup["enemy"] = {}
	for w in OWNERS:
		char_setup[w] = state.player_setup(w)
	AIController.reset_optimal_plan()
	busy = false
	dirty = true
	selected_owner = ""
	selected_uid = -1
	hover_owner = ""
	hover_uid = -1
	press = {}
	dragging = false
	view_offsets = {"enemy": Vector2.ZERO, "player": Vector2.ZERO}
	view_pan = {}
	resize_mode = ""
	resize_hover = ""
	resize_anchor = {}
	_update_cursor()
	log_anim = 0.0
	last_click_uid = -1
	last_click_time = -100.0
	vis.clear()
	previews.clear()
	playable.clear()
	logs.clear()
	floats.clear()
	ghosts.clear()
	rings.clear()
	sparks.clear()
	fx_queue.clear()
	node_flash.clear()
	shake = {"player": 0.0, "enemy": 0.0}
	hit_flash = {"player": 0.0, "enemy": 0.0}
	toast_text = ""
	toast_at = -10.0
	toast_until = -10.0
	var mode_name: String = "取模模式" if state.is_modulo() else "有限模式"
	_log("新对局开始（%s）：你（调用者） vs 柯里化幽灵。" % mode_name, UIKit.c("sub"))
	var p_kind: String = "人机" if state.player.is_ai else "玩家"
	var e_kind: String = "人机" if state.enemy.is_ai else "玩家"
	_log("角色设定：调用者（%s）%d 血 / %d 体力 ｜ 柯里化幽灵（%s）%d 血 / %d 体力。" % [
		p_kind, state.player.max_hp, state.player.max_stamina,
		e_kind, state.enemy.max_hp, state.enemy.max_stamina,
	], UIKit.c("muted"))
	if state.is_modulo():
		_log("取模规则：每张牌的伤害合并后先扣护甲，再对目标血量上限取模；余数为 0 击破，否则余数成为新生命（溢出伤害绕回）。治疗同样按自身血量上限取模回绕，余数为 0 视为满血。", UIKit.c("violet"))
	_log("起手：先手 6 张、后手 8 张；双方首回合不抽牌，此后每回合开始抽 2 张。", UIKit.c("sub"))
	_log("单击选中并查看求值预览，双击或 Enter 打出。", UIKit.c("muted"))
	log_anim = 0.0
	_sync_zone_clips()
	_invalidate()
	# 若先手由人机控制，开局后立即让它自动行动。
	if state.winner == "" and _is_ai(state.active):
		busy = true
		_run_ai_turn(epoch, ai_token, state.active, false)


func _nkey(owner: String, uid: int) -> String:
	return "%s:%d" % [owner, uid]


func _resolve(owner: String, uid: int) -> TreeNode:
	if state == null or owner == "" or uid < 0:
		return null
	return state.get_player(owner).find_node(uid)


func _log(text: String, color: Color = Color(0, 0, 0, 0)) -> void:
	var col: Color = color if color.a > 0.0 else UIKit.c("sub")
	logs.append({"text": text, "color": col})
	if logs.size() > 80:
		logs.pop_front()
	var wrap_w: float = maxf(120.0, _zone_rect("player").size.x - LOG_PAD_X * 2.0)
	var nlines: int = UIKit.wrap_text(text, 12, UIKit.font(400), wrap_w).size()
	log_anim = minf(LOG_LINE_H * 8.0, log_anim + maxf(1.0, float(nlines)) * LOG_LINE_H)


func _say(text: String, color: Color = Color(0, 0, 0, 0), duration: float = 2.0) -> void:
	toast_text = text
	toast_color = color if color.a > 0.0 else UIKit.c("text")
	toast_at = time
	toast_until = time + duration


func _refresh_logic() -> void:
	previews.clear()
	playable.clear()
	for owner in OWNERS:
		var p: PlayerState = state.get_player(owner)
		var human_active: bool = state.active == owner and not p.is_ai
		for node in p.all_nodes():
			var key: String = _nkey(owner, node.uid)
			previews[key] = state.evaluate_node(node)
			if human_active:
				playable[key] = bool(state.can_play_node(owner, node)["ok"])
	dirty = false


func _compute_layout() -> void:
	layouts = {"enemy": {}, "player": {}}
	for owner in OWNERS:
		var p: PlayerState = state.get_player(owner)
		if p.hand_root == null:
			continue
		var zone: Rect2 = _zone_rect(owner)
		var items: Array = []
		_inorder(p.hand_root, 0, items, -1, "")
		var n: int = items.size()
		var md: int = 0
		for it in items:
			md = maxi(md, int(it["depth"]))
		var spacing: float = LAYOUT_SPACING
		if n > 1:
			# 放不下时保持最小可读间距，允许卡牌超出边框。
			spacing = clampf((zone.size.x - 150.0) / float(n - 1), LAYOUT_MIN_SPACING, LAYOUT_SPACING)
		var cx: float = zone.position.x + zone.size.x * 0.5
		var root_y: float = zone.position.y + 86.0
		var pitch: float = LAYOUT_PITCH
		if md > 0:
			# 同样不把层距压到不可读；树太深时允许向下出框。
			pitch = clampf((zone.size.y - 86.0 - 70.0) / float(md), LAYOUT_MIN_PITCH, LAYOUT_PITCH)
		var node_scale: float = 1.0
		if md > 4:
			node_scale = clampf(1.0 - 0.055 * float(md - 4), 0.74, 1.0)
		for i in range(n):
			var node: TreeNode = items[i]["node"]
			var d: int = int(items[i]["depth"])
			var x: float = cx + (float(i) - float(n - 1) * 0.5) * spacing
			var y: float = root_y + float(d) * pitch
			layouts[owner][node.uid] = {
				"pos": Vector2(x, y),
				"depth": d,
				"scale": node_scale,
				"parent": int(items[i]["parent"]),
				"side": str(items[i]["side"]),
			}


func _inorder(node: TreeNode, depth: int, out: Array, parent_uid: int, side: String) -> void:
	if node == null:
		return
	_inorder(node.left, depth + 1, out, node.uid, "left")
	out.append({"node": node, "depth": depth, "parent": parent_uid, "side": side})
	_inorder(node.right, depth + 1, out, node.uid, "right")


func _view_offset(owner: String) -> Vector2:
	return view_offsets.get(owner, Vector2.ZERO)


func _vis_of(owner: String, uid: int) -> Dictionary:
	var key: String = _nkey(owner, uid)
	var offset: Vector2 = _view_offset(owner)
	if vis.has(key):
		var v: Dictionary = vis[key]
		return {"pos": (v["pos"] as Vector2) + offset, "scale": float(v["scale"])}
	if layouts.has(owner) and layouts[owner].has(uid):
		return {"pos": (layouts[owner][uid]["pos"] as Vector2) + offset, "scale": float(layouts[owner][uid]["scale"])}
	return {}


func _node_pos(owner: String, uid: int) -> Vector2:
	var v: Dictionary = _vis_of(owner, uid)
	if v.is_empty():
		return Vector2(802, 450)
	return v["pos"]


func _zone_at(pos: Vector2) -> String:
	if _zone_rect("enemy").has_point(pos):
		return "enemy"
	if _zone_rect("player").has_point(pos):
		return "player"
	return ""


## 飘字与受击特效的锚点（对应状态面板的数值区域）。
## 角色当前是否由人机控制。
func _is_ai(owner: String) -> bool:
	return state != null and state.get_player(owner).is_ai


## 当前行动方若由玩家手动操作则返回其 key（"player"/"enemy"），否则返回 ""。
func _human_turn_owner() -> String:
	if state == null or state.winner != "":
		return ""
	var who: String = state.active
	if who == "" or state.get_player(who).is_ai:
		return ""
	return who


func _anchor(owner: String) -> Vector2:
	if owner == "enemy":
		return Vector2(MARGIN + 104.0, STATUS_TOP + 78.0)
	return Vector2(MARGIN + 104.0, _status_panel_rect("player").position.y + 84.0)


# ---------------------------------------------------------------------------
# 帧循环
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	time += delta
	if state == null:
		return
	for owner in OWNERS:
		shake[owner] = maxf(0.0, float(shake[owner]) - delta * 3.4)
		hit_flash[owner] = maxf(0.0, float(hit_flash[owner]) - delta * 2.6)
	# 延迟触发的事件特效
	if not fx_queue.is_empty():
		fx_queue[0]["delay"] = float(fx_queue[0]["delay"]) - delta
		var guard: int = 0
		while not fx_queue.is_empty() and float(fx_queue[0]["delay"]) <= 0.0 and guard < 8:
			guard += 1
			var item: Dictionary = fx_queue.pop_front()
			_fire_fx(item)
	# 飘字 / 残影 / 光环 / 火花
	var i: int = floats.size() - 1
	while i >= 0:
		var fl: Dictionary = floats[i]
		fl["t"] = float(fl["t"]) + delta
		if float(fl["t"]) >= float(fl["dur"]):
			floats.remove_at(i)
		i -= 1
	i = ghosts.size() - 1
	while i >= 0:
		var gh: Dictionary = ghosts[i]
		gh["t"] = float(gh["t"]) + delta
		if float(gh["t"]) >= float(gh["dur"]):
			ghosts.remove_at(i)
		i -= 1
	i = rings.size() - 1
	while i >= 0:
		var rg: Dictionary = rings[i]
		rg["t"] = float(rg["t"]) + delta
		if float(rg["t"]) >= float(rg["dur"]):
			rings.remove_at(i)
		i -= 1
	i = sparks.size() - 1
	while i >= 0:
		var sp: Dictionary = sparks[i]
		sp["t"] = float(sp["t"]) + delta
		var vel: Vector2 = sp["vel"]
		vel.y += 420.0 * delta
		sp["vel"] = vel
		sp["pos"] = (sp["pos"] as Vector2) + vel * delta
		if float(sp["t"]) >= float(sp["dur"]):
			sparks.remove_at(i)
		i -= 1
	var flash_keys: Array = node_flash.keys()
	for k in flash_keys:
		node_flash[k] = float(node_flash[k]) - delta
		if float(node_flash[k]) <= 0.0:
			node_flash.erase(k)

	if dirty:
		_refresh_logic()
	_compute_layout()

	# 节点可视位置缓动 + 新节点入场
	var next_vis: Dictionary = {}
	var k_pos: float = 1.0 - exp(-delta * 13.0)
	var k_scale: float = 1.0 - exp(-delta * 15.0)
	var spawn_i: int = 0
	for owner in OWNERS:
		var lmap: Dictionary = layouts[owner]
		for uid in lmap.keys():
			var key: String = _nkey(owner, uid)
			var entry: Dictionary = lmap[uid]
			var target: Vector2 = entry["pos"]
			var tscale: float = float(entry["scale"])
			var v: Dictionary = {}
			if vis.has(key):
				v = vis[key]
				v["pos"] = (v["pos"] as Vector2).lerp(target, k_pos)
				var age: float = time - float(v["born"])
				var appear: float = clampf(age / 0.26, 0.0, 1.0)
				appear = 1.0 - pow(1.0 - appear, 3.0)
				v["scale"] = lerpf(float(v["scale"]), tscale * appear, k_scale)
			else:
				v = {
					"owner": owner,
					"pos": target + Vector2(0, 14),
					"scale": 0.0,
					"born": time + 0.035 * float(spawn_i),
				}
				spawn_i += 1
			next_vis[key] = v
	vis = next_vis
	log_anim = maxf(0.0, log_anim - delta * (LOG_LINE_H / 0.12))
	_sync_zone_clips()
	_invalidate()

# ---------------------------------------------------------------------------
# 绘制总入口
# ---------------------------------------------------------------------------

func _draw() -> void:
	_draw_backdrop(self)


## 底色（手牌区深黑底板与日志由各自裁剪层绘制在其上方）。
func _draw_backdrop(ci: CanvasItem) -> void:
	ci.draw_rect(Rect2(0.0, 0.0, W, H), UIKit.c("bg"))


## 手牌区背景层：深黑底板 + 终端式浅灰日志文字（被上方卡牌与 HUD 边框遮盖）。
## 日志从玩家手牌区底部开始，逐行向上穿过中线进入对手手牌区背景，直到超出对手手牌区顶部被裁切。
func _zone_title(owner: String) -> String:
	return "对手手牌 · 柯里化幽灵" if owner == "enemy" else "你的手牌 · 调用者"


func _draw_zone_bg(ci: CanvasItem, owner: String) -> void:
	var zone: Rect2 = _zone_rect(owner)
	UIKit.rounded(ci, zone, 16, UIKit.c("log_bg"))
	var player_zone: Rect2 = _zone_rect("player")
	var wrap_w: float = maxf(80.0, zone.size.x - LOG_PAD_X * 2.0)
	var lines: Array = []
	var f: Font = UIKit.font(400)
	var size: int = 12
	for e in logs:
		for ln in UIKit.wrap_text(str(e["text"]), size, f, wrap_w):
			lines.append(str(ln))
	if lines.is_empty():
		return
	var bottom_y: float = player_zone.end.y - LOG_BOTTOM_INSET
	var base: Color = UIKit.c("log_text")
	var col := Color(base.r, base.g, base.b, 0.82)
	# 以最新一行为起点向上排布；每行在所有手牌区使用同一套纵向坐标，保证跨区连续。
	for k in range(lines.size()):
		var y: float = bottom_y - float(k) * LOG_LINE_H + log_anim
		if y < zone.position.y - 4.0 or y > zone.end.y + 4.0:
			continue
		var text_line: String = str(lines[lines.size() - 1 - k])
		UIKit.text(ci, Vector2(zone.position.x + LOG_PAD_X, y), text_line, size, col, f)
	# 标题区域在背景层遮住经过的日志，保证 HUD 标题清晰，同时不遮挡上方卡牌。
	var title: String = _zone_title(owner)
	var title_w: float = UIKit.tw(title, 13, UIKit.font(600))
	UIKit.rounded(ci, Rect2(zone.position.x, zone.position.y, title_w + 58.0, 40.0), 16, UIKit.c("log_bg"))


## HUD 层：框体描边与标题、拖拽层、顶栏、面板、按钮、特效、提示、弹窗。
func _draw_hud(ci: CanvasItem) -> void:
	if state == null:
		return
	hot.clear()
	_draw_zone_chrome(ci, "enemy")
	_draw_zone_chrome(ci, "player")
	_draw_resize_guides(ci)
	_draw_drag_layer(ci)
	_draw_view_reset_buttons(ci)
	_draw_top_bar(ci)
	_draw_status(ci, "enemy")
	_draw_status(ci, "player")
	_draw_inspector(ci)
	_draw_buttons(ci)
	_draw_fx(ci)
	_draw_toast(ci)
	if not overlay_stack.is_empty():
		_draw_overlay(ci)


## 拖拽分栏/分区的细线提示（悬停或拖动时高亮）。
func _draw_resize_guides(ci: CanvasItem) -> void:
	var ze: Rect2 = _zone_rect("enemy")
	var accent: Color = UIKit.c("cyan")
	var active: String = resize_mode if resize_mode != "" else resize_hover
	if active == "left":
		UIKit.line(ci, Vector2(ze.position.x, ZONE_TOP + 10.0), Vector2(ze.position.x, ZONE_BOTTOM - 10.0), UIKit.a(accent, 0.68), 2.0)
	elif active == "right":
		UIKit.line(ci, Vector2(ze.end.x, ZONE_TOP + 10.0), Vector2(ze.end.x, ZONE_BOTTOM - 10.0), UIKit.a(accent, 0.68), 2.0)
	elif active == "h":
		var sy: float = ze.end.y + ZONE_GAP * 0.5
		UIKit.line(ci, Vector2(ze.position.x + 8.0, sy), Vector2(ze.end.x - 8.0, sy), UIKit.a(accent, 0.68), 2.0)


func _zone_border(owner: String) -> Color:
	var enemy: bool = owner == "enemy"
	var accent: Color = UIKit.c("coral") if enemy else UIKit.c("cyan")
	var active_turn: bool = state.active == owner and state.winner == ""
	return UIKit.a(accent, 0.22) if active_turn else Color(1, 1, 1, 0.055)


func _draw_zone_chrome(ci: CanvasItem, owner: String) -> void:
	var enemy: bool = owner == "enemy"
	var zone: Rect2 = _zone_rect(owner)
	var accent: Color = UIKit.c("coral") if enemy else UIKit.c("cyan")
	UIKit.rounded(ci, zone, 16, Color(0, 0, 0, 0), _zone_border(owner), 1)
	UIKit.circle(ci, zone.position + Vector2(25, 21), 3.6, accent)
	var title: String = _zone_title(owner)
	var tf: Font = UIKit.font(600)
	UIKit.circle(ci, zone.position + Vector2(25, 21), 3.6, accent)
	UIKit.text(ci, Vector2(zone.position.x + 37, zone.position.y + 26), title, 13, UIKit.a(accent, 0.95), tf)
	var tip: String = ""
	if state.get_player(owner).is_ai:
		tip = "人机自动行动"
	else:
		tip = "由你操作 · 单击选中 · 双击 / Enter 打出 · 拖拽卡牌交换 / 补参数 · 拖动空白平移视图 · Q / E 旋转"
	UIKit.text_r(ci, zone.end.x - 50, zone.position.y + 25, tip, 11, UIKit.c("muted"))


func _draw_view_reset_buttons(ci: CanvasItem) -> void:
	for owner in OWNERS:
		var zone: Rect2 = _zone_rect(owner)
		var rect := Rect2(zone.end.x - RESET_BTN_SIZE - 12.0, zone.position.y + 10.0, RESET_BTN_SIZE, RESET_BTN_SIZE)
		var key: String = "reset_view_" + owner
		var hovered: bool = hover_btn == key
		var active: bool = _view_offset(owner) != Vector2.ZERO
		var accent: Color = UIKit.c("coral") if owner == "enemy" else UIKit.c("cyan")
		var bg: Color = Color(1, 1, 1, 0.10) if hovered else Color(1, 1, 1, 0.045)
		var border: Color = UIKit.a(accent, 0.5) if hovered else Color(1, 1, 1, 0.10)
		UIKit.rounded(ci, rect, 8, bg, border, 1)
		_draw_home_icon(ci, rect.get_center(), UIKit.mix(accent, Color.WHITE, 0.35) if active else UIKit.c("sub"))
		hot[key] = rect


func _draw_home_icon(ci: CanvasItem, c: Vector2, col: Color) -> void:
	var roof: PackedVector2Array = PackedVector2Array([
		c + Vector2(-7.0, -0.5), c + Vector2(0.0, -7.0), c + Vector2(7.0, -0.5),
	])
	ci.draw_polyline(roof, col, 1.7, true)
	ci.draw_polyline(PackedVector2Array([
		c + Vector2(-4.8, -1.0), c + Vector2(-4.8, 6.0),
		c + Vector2(4.8, 6.0), c + Vector2(4.8, -1.0),
	]), col, 1.7, true)
	UIKit.line(ci, c + Vector2(0.0, 1.5), c + Vector2(0.0, 6.0), col, 1.5)


# ---------------------------------------------------------------------------
# 顶栏
# ---------------------------------------------------------------------------

func _draw_top_bar(ci: CanvasItem) -> void:
	ci.draw_rect(Rect2(0, 0, W, 56), UIKit.c("topbar"))
	UIKit.line(ci, Vector2(0, 56), Vector2(W, 56), Color(1, 1, 1, 0.06), 1.0)
	# 标志
	UIKit.circle(ci, Vector2(42, 28), 19.0, UIKit.a(UIKit.c("cyan"), 0.12), UIKit.a(UIKit.c("cyan"), 0.35), 1.0)
	UIKit.text_cv(ci, Rect2(22, 8, 40, 40), "λ", 26, UIKit.c("cyan"), UIKit.font(700))
	UIKit.text(ci, Vector2(70, 37), "cards", 23, UIKit.c("text"), UIKit.font(700))
	UIKit.line(ci, Vector2(146, 17), Vector2(146, 39), Color(1, 1, 1, 0.14), 1.0)
	UIKit.text(ci, Vector2(158, 29), "函数式卡牌对战", 13, UIKit.c("sub"), UIKit.font(600))
	UIKit.text(ci, Vector2(158, 43), "LAMBDA CARDS", 8, UIKit.c("muted"), UIKit.mono(600))

	# 回合指示
	var accent: Color = UIKit.c("cyan")
	var label: String = ""
	if state.winner != "":
		accent = UIKit.c("amber")
		label = "对局结束 · " + ("你赢了" if state.winner == "player" else "对手获胜")
	elif state.active == "player":
		if state.player.is_ai:
			accent = UIKit.c("amber")
			label = "第 %d 回合 · 调用者（人机）行动中" % state.round_number
		else:
			accent = UIKit.c("cyan")
			label = "第 %d 回合 · 你的回合" % state.round_number
	else:
		accent = UIKit.c("coral")
		if state.enemy.is_ai:
			label = "第 %d 回合 · 对手行动中" % state.round_number
		else:
			label = "第 %d 回合 · 对手回合（由你操作）" % state.round_number
	var pf: Font = UIKit.font(600)
	var lw: float = UIKit.tw(label, 14, pf)
	var pill_w: float = maxf(250.0, lw + 62.0)
	var pr := Rect2(802.0 - pill_w * 0.5, 11.0, pill_w, 34.0)
	UIKit.rounded(ci, pr, 17, UIKit.a(accent, 0.12), UIKit.a(accent, 0.42), 1)
	var dot_pulse: float = 0.5 + 0.5 * sin(time * 5.0)
	UIKit.circle(ci, Vector2(pr.position.x + 22.0, pr.position.y + 17.0), 4.0 + dot_pulse * 1.0, accent)
	UIKit.circle(ci, Vector2(pr.position.x + 22.0, pr.position.y + 17.0), 8.0 + dot_pulse * 3.0, UIKit.a(accent, 0.16))
	UIKit.text_cv(ci, Rect2(pr.position.x + 34.0, pr.position.y, pill_w - 40.0, 34.0), label, 14, UIKit.mix(accent, Color.WHITE, 0.55), pf)
	# 回合小信息：牌堆合计
	var deck_info: String = "对手牌堆 %d  ·  你的牌堆 %d" % [state.enemy.deck.size(), state.player.deck.size()]
	UIKit.text_r(ci, 1318.0, 33.0, deck_info, 11, UIKit.c("muted"), UIKit.font(400))

	# 当前规则模式指示（不可点击）：取模模式紫色高亮，有限模式青色。
	var mode_col: Color = UIKit.c("violet") if state.is_modulo() else UIKit.c("cyan")
	var mode_label: String = "规则 · 取模" if state.is_modulo() else "规则 · 有限模式"
	UIKit.rounded(ci, MODE_INDICATOR, 11, UIKit.a(mode_col, 0.12), UIKit.a(mode_col, 0.36), 1)
	UIKit.text_cv(ci, MODE_INDICATOR, mode_label, 12, UIKit.mix(mode_col, Color.WHITE, 0.35), UIKit.font(600))
	_btn(ci, "rules", BTN_RULES, "规则", "ghost", true, "", 12)
	_btn(ci, "codex", BTN_CODEX, "图鉴", "ghost", true, "", 12)
	_btn(ci, "restart", BTN_RESTART, "重开", "ghost", true, "", 12)


func _btn(ci: CanvasItem, key: String, rect: Rect2, label: String, style: String, enabled: bool, sub: String = "", font_size: int = 15) -> void:
	_btn_face(ci, rect, label, style, enabled, sub, font_size, enabled and hover_btn == key)
	if enabled:
		hot[key] = rect


func _ov_btn(ci: CanvasItem, key: String, rect: Rect2, label: String, style: String, font_size: int = 14, sub: String = "") -> void:
	_btn_face(ci, rect, label, style, true, sub, font_size, hover_btn == key)
	hot_over[key] = rect


func _btn_face(ci: CanvasItem, rect: Rect2, label: String, style: String, enabled: bool, sub: String, font_size: int, hovered: bool) -> void:
	var bg: Color = Color(1, 1, 1, 0.055)
	var fg: Color = UIKit.c("text")
	var border: Color = Color(1, 1, 1, 0.12)
	match style:
		"primary":
			bg = UIKit.c("cyan")
			fg = Color("#04121f")
			border = UIKit.a(Color.WHITE, 0.35)
		"amber":
			bg = UIKit.c("amber")
			fg = Color("#1d1300")
			border = UIKit.a(Color.WHITE, 0.35)
		"violet":
			bg = UIKit.c("violet")
			fg = Color("#100a24")
			border = UIKit.a(Color.WHITE, 0.35)
		"danger":
			bg = UIKit.c("coral")
			fg = Color("#2a0710")
			border = UIKit.a(Color.WHITE, 0.35)
		_:
			pass
	if not enabled:
		bg = Color(1, 1, 1, 0.035)
		fg = UIKit.a(UIKit.c("muted"), 0.7)
		border = Color(1, 1, 1, 0.06)
	elif hovered:
		if style == "ghost":
			bg = Color(1, 1, 1, 0.10)
			border = UIKit.a(UIKit.c("cyan"), 0.45)
			fg = Color.WHITE
		else:
			border = UIKit.a(Color.WHITE, 0.6)
	UIKit.rounded(ci, rect, 11, bg, border, 1)
	var bf: Font = UIKit.font(700 if font_size >= 14 else 600)
	if sub != "":
		var sub_w: float = UIKit.tw(sub, 10, UIKit.mono(600)) + 14.0
		UIKit.text_cv(ci, Rect2(rect.position.x, rect.position.y, rect.size.x - sub_w, rect.size.y), label, font_size, fg, bf)
		UIKit.text_r(ci, rect.end.x - 11.0, rect.position.y + rect.size.y * 0.5 + 3.5, sub, 10, UIKit.a(fg, 0.62), UIKit.mono(600))
	else:
		UIKit.text_cv(ci, rect, label, font_size, fg, bf)


# ---------------------------------------------------------------------------
# 左侧：状态面板与日志
# ---------------------------------------------------------------------------

func _draw_status(ci: CanvasItem, owner: String) -> void:
	var enemy: bool = owner == "enemy"
	var p: PlayerState = state.get_player(owner)
	var base: Rect2 = _status_panel_rect(owner)
	var hot_key: String = "char_" + owner
	hot[hot_key] = base
	var hovered: bool = overlay_stack.is_empty() and hover_btn == hot_key
	var accent: Color = UIKit.c("coral") if enemy else UIKit.c("cyan")
	var sh: float = float(shake.get(owner, 0.0))
	var ox: float = sin(time * 62.0) * 5.0 * sh
	var rect := Rect2(base.position.x + ox, base.position.y, base.size.x, base.size.y)
	var flash: float = clampf(float(hit_flash.get(owner, 0.0)), 0.0, 1.0)
	var border: Color = UIKit.mix(Color(1, 1, 1, 0.08), UIKit.a(UIKit.c("coral"), 0.95), flash)
	if state.active == owner and state.winner == "":
		border = UIKit.mix(border, UIKit.a(accent, 0.55), 0.8)
	if hovered:
		border = UIKit.mix(border, UIKit.a(accent, 0.95), 0.9)
	UIKit.rounded(ci, rect, 16, UIKit.c("panel_bg_status"), border, 2 if hovered else 1)
	if flash > 0.02:
		UIKit.rounded(ci, rect, 16, UIKit.a(UIKit.c("coral"), 0.17 * flash))
	if hovered:
		UIKit.rounded(ci, rect, 16, UIKit.a(accent, 0.06))
	var x: float = rect.position.x + 14.0
	var y: float = rect.position.y
	var rx: float = rect.end.x - 13.0
	# 名字
	UIKit.text(ci, Vector2(x, y + 28), p.display_name, 18, UIKit.c("text"), UIKit.font(700))
	var tag: String = "人机" if p.is_ai else "玩家"
	var tag_w: float = UIKit.tw(tag, 10, UIKit.font(600)) + 14.0
	UIKit.pill(ci, Vector2(rx - tag_w, y + 10), tag, 10, accent, UIKit.font(600), 0.18, 7, 19)
	if state.is_modulo():
		var mod_w: float = UIKit.tw("取模", 10, UIKit.font(600)) + 14.0
		UIKit.pill(ci, Vector2(rx - tag_w - 6.0 - mod_w, y + 10), "取模", 10, UIKit.c("violet"), UIKit.font(600), 0.2, 7, 19)

	# 护甲徽章
	if p.block > 0:
		var block_s: String = "▣ 护甲 %d" % p.block
		UIKit.pill(ci, Vector2(x, y + 38), block_s, 11, UIKit.c("teal"), UIKit.font(600), 0.2, 7, 19)
	else:
		UIKit.pill(ci, Vector2(x, y + 38), "▣ 无护甲", 11, UIKit.a(UIKit.c("muted"), 0.85), UIKit.font(600), 0.07, 7, 19)

	# 生命数值
	var hp_ratio: float = float(p.hp) / float(maxi(1, p.max_hp))
	var hp_col: Color = UIKit.c("green")
	if hp_ratio <= 0.25:
		hp_col = UIKit.c("coral")
	elif hp_ratio <= 0.5:
		hp_col = UIKit.c("amber")
	var max_s: String = "/ %d" % p.max_hp
	var max_w: float = UIKit.tw(max_s, 12, UIKit.mono(600))
	UIKit.text_r(ci, rx, y + 70, max_s, 12, UIKit.c("muted"), UIKit.mono(600))
	UIKit.text_r(ci, rx - max_w - 5.0, y + 74, str(p.hp), 25, hp_col, UIKit.font(700))
	UIKit.text(ci, Vector2(rx - max_w - 60.0, y + 56), "生命", 10, UIKit.c("muted"), UIKit.font(600))
	# 生命条
	var bar_w: float = maxf(60.0, rect.size.x - 28.0)
	var bar_r := Rect2(x, y + 80, bar_w, 11)
	UIKit.bar(ci, bar_r, hp_ratio, hp_col, Color(1, 1, 1, 0.07), Color(1, 1, 1, 0.06))
	if p.block > 0:
		var br: float = clampf(float(p.block) / 20.0, 0.0, 1.0)
		UIKit.bar(ci, Rect2(x, y + 94, bar_w, 4), br, UIKit.c("teal"), Color(1, 1, 1, 0.05))

	# 体力（上限可调，菱形随上限数量自动缩放间距与大小）
	UIKit.text(ci, Vector2(x, y + 116), "体力", 11, UIKit.c("sub"), UIKit.font(600))
	var cnt_s: String = "%d / %d" % [p.stamina, p.max_stamina]
	var cnt_w: float = UIKit.tw(cnt_s, 11, UIKit.mono(600))
	var dia_start: float = x + 38.0
	var count: int = maxi(0, p.max_stamina)
	var dia_step: float = 14.5
	var dia_r: float = 5.2
	if count > 1:
		var span_avail: float = (rx - cnt_w - 12.0) - dia_start
		dia_step = clampf(span_avail / float(count - 1), 3.0, 14.5)
		dia_r = clampf(dia_step * 0.44, 1.7, 5.2)
	for i in range(count):
		var center := Vector2(dia_start + float(i) * dia_step, y + 111.0)
		if i < p.stamina:
			UIKit.diamond(ci, center, dia_r, UIKit.c("amber"))
		else:
			UIKit.diamond(ci, center, maxf(1.2, dia_r - 0.2), Color(1, 1, 1, 0.04), UIKit.a(UIKit.c("muted"), 0.65), 1.0)
	UIKit.text_r(ci, rx, y + 116, cnt_s, 11, UIKit.c("amber"), UIKit.mono(600))

	UIKit.line(ci, Vector2(x, y + 131), Vector2(rx, y + 131), Color(1, 1, 1, 0.07), 1.0)
	# 牌堆信息（悬停时提示可点击调整角色）
	if hovered:
		UIKit.text(ci, Vector2(x, y + 151), "点击调整：类型 / 血量 / 体力", 10, UIKit.mix(accent, Color.WHITE, 0.25), UIKit.font(600))
	else:
		var info: String = "牌堆 %d  ·  弃牌 %d  ·  手牌 %d/%d" % [p.deck.size(), p.discard.size(), p.tree_count, GameState.MAX_HAND]
		UIKit.text(ci, Vector2(x, y + 151), info, 11, UIKit.c("sub"), UIKit.font(400))


func _draw_toast(ci: CanvasItem) -> void:
	if time > toast_until or toast_text == "":
		return
	var fade: float = clampf((toast_until - time) / 0.35, 0.0, 1.0)
	var appear: float = clampf((time - toast_at) / 0.16, 0.0, 1.0)
	var f: Font = UIKit.font(600)
	var w: float = maxf(180.0, UIKit.tw(toast_text, 14, f) + 44.0)
	var rect := Rect2(802.0 - w * 0.5, 64.0 - (1.0 - appear) * 8.0, w, 36.0)
	UIKit.rounded(ci, rect, 18, UIKit.a(UIKit.c("toast_bg"), fade), UIKit.a(toast_color, 0.6 * fade), 1)
	UIKit.text_cv(ci, rect, toast_text, 14, UIKit.a(toast_color, fade), f)

## 当前选中且属于「手动行动方」的牌；不是该方回合或未选中时返回 null。
func _selected_active_node() -> TreeNode:
	var who: String = _human_turn_owner()
	if who == "" or selected_owner != who:
		return null
	return _resolve(who, selected_uid)


func _draw_buttons(ci: CanvasItem) -> void:
	var who: String = _human_turn_owner()
	var node: TreeNode = _selected_active_node() if not busy else null
	var play_ok: bool = false
	var rot_r_ok: bool = false
	var rot_l_ok: bool = false
	var ready: bool = not busy and state.winner == "" and who != "" and node != null
	if ready:
		play_ok = bool(state.can_play_node(who, node)["ok"])
		rot_r_ok = bool(state.can_rotate(who, node, "right")["ok"])
		rot_l_ok = bool(state.can_rotate(who, node, "left")["ok"])
	_btn(ci, "play", _btn_play_rect(), "打出卡牌", "primary", play_ok, "Enter", 16)
	_btn(ci, "rot_right", _btn_rot_rect(true), "↻ 右旋", "ghost", rot_r_ok, "Q", 14)
	_btn(ci, "rot_left", _btn_rot_rect(false), "↺ 左旋", "ghost", rot_l_ok, "E", 14)
	if state.winner != "":
		_btn(ci, "end_turn", _btn_end_rect(), "对局已结束", "ghost", false, "", 16)
	elif busy or _is_ai(state.active):
		var wait_label: String = "对手行动中…" if state.active == "enemy" else "调用者行动中…"
		_btn(ci, "end_turn", _btn_end_rect(), wait_label, "ghost", false, "", 16)
	else:
		_btn(ci, "end_turn", _btn_end_rect(), "结束回合", "amber", true, "Space", 17)


# ---------------------------------------------------------------------------
# 右侧：卡牌检视
# ---------------------------------------------------------------------------

func _inspect_target() -> Dictionary:
	if dragging and not press.is_empty():
		return {"owner": str(press["owner"]), "uid": int(press["uid"])}
	if selected_owner != "" and _resolve(selected_owner, selected_uid) != null:
		return {"owner": selected_owner, "uid": selected_uid}
	if hover_owner != "" and _resolve(hover_owner, hover_uid) != null:
		return {"owner": hover_owner, "uid": hover_uid}
	return {}


func _ops_lines(ops: Array) -> Array:
	var out: Array = []
	for op in ops:
		var t: String = str(op.get("type", ""))
		var amt: int = int(op.get("amount", 0))
		match t:
			"damage":
				out.append({"text": "造成 %d 点伤害" % amt, "color": UIKit.c("coral")})
			"block":
				out.append({"text": "获得 %d 点护甲" % amt, "color": UIKit.c("teal")})
			"heal":
				out.append({"text": "回复 %d 点生命" % amt, "color": UIKit.c("green")})
			"draw":
				out.append({"text": "抽 %d 张牌" % amt, "color": UIKit.c("cyan")})
			"stamina":
				out.append({"text": "回复 %d 点体力" % amt, "color": UIKit.c("amber")})
	return out


func _ops_summary(ops: Array) -> String:
	var dmg: int = 0
	var blk: int = 0
	var heal: int = 0
	var draw_n: int = 0
	var stam: int = 0
	for op in ops:
		var amt: int = int(op.get("amount", 0))
		match str(op.get("type", "")):
			"damage":
				dmg += amt
			"block":
				blk += amt
			"heal":
				heal += amt
			"draw":
				draw_n += amt
			"stamina":
				stam += amt
	var parts: Array = []
	if dmg > 0:
		parts.append("伤 %d" % dmg)
	if blk > 0:
		parts.append("甲 %d" % blk)
	if heal > 0:
		parts.append("疗 %d" % heal)
	if draw_n > 0:
		parts.append("抽 %d" % draw_n)
	if stam > 0:
		parts.append("体 +%d" % stam)
	return " ".join(parts)


func _draw_inspector(ci: CanvasItem) -> void:
	var rect: Rect2 = _inspect_rect()
	UIKit.rounded(ci, rect, 16, UIKit.c("panel_bg_soft"), Color(1, 1, 1, 0.07), 1)
	var x: float = rect.position.x + 14.0
	var rx: float = rect.end.x - 14.0
	var inner_w: float = rect.size.x - 28.0
	UIKit.text(ci, Vector2(x, rect.position.y + 25), "卡牌检视", 13, UIKit.c("text"), UIKit.font(600))
	UIKit.text_r(ci, rx, rect.position.y + 24, "INSPECT", 8, UIKit.c("muted"), UIKit.mono(600))
	UIKit.line(ci, Vector2(x, rect.position.y + 35), Vector2(rx, rect.position.y + 35), Color(1, 1, 1, 0.07), 1.0)
	var info: Dictionary = _inspect_target()
	if info.is_empty():
		_draw_inspect_hints(ci, rect, x, rx, inner_w)
		return

	var owner: String = str(info["owner"])
	var uid: int = int(info["uid"])
	var node: TreeNode = _resolve(owner, uid)
	if node == null:
		return
	var key: String = _nkey(owner, uid)
	var card_id: String = node.card_id
	var def: Dictionary = CardDB.get_def(card_id)
	var col: Color = CardDB.get_color(card_id)
	var res: Dictionary = previews.get(key, {})
	var ok: bool = bool(res.get("ok", false))
	var interactive_owner: String = _human_turn_owner()
	var is_player: bool = owner == "player"
	var can_p: bool = owner == interactive_owner and not busy and bool(playable.get(key, false))
	_card(ci, Vector2(rect.position.x + rect.size.x * 0.5, rect.position.y + 98.0), card_id, 1.04, {
		"preview": res, "playable": can_p, "glow": false, "uid": uid,
	})

	# 名称行
	var ny: float = rect.position.y + 180.0
	UIKit.text(ci, Vector2(x, ny), str(def.get("name", card_id)), 18, UIKit.c("text"), UIKit.font(700))
	UIKit.text_r(ci, rx, ny - 2.0, str(def.get("en", "")), 9, UIKit.a(col, 0.85), UIKit.mono(600))

	# 名称下方直接显示卡牌描述
	var desc_f: Font = UIKit.font(400)
	var desc_lines: Array = UIKit.wrap_text(str(def.get("desc", "")), 11, desc_f, inner_w)
	var dy: float = ny + 19.0
	var desc_col: Color = UIKit.mix(UIKit.c("sub"), Color.WHITE, 0.10)
	for line in desc_lines:
		UIKit.text(ci, Vector2(x, dy), str(line), 11, desc_col, desc_f)
		dy += 16.0

	# 属性标签行（窄栏自动换行）
	var pill_y: float = dy - 6.0
	var arity: String = CardDB.get_arity(card_id)
	var val_col: Color = UIKit.c("violet") if ok else UIKit.c("coral")
	var val_txt: String = ("数值 %d" % int(res.get("value", 0))) if ok else "未就绪"
	var pill_items: Array = [
		{"text": "费用 %d" % int(def.get("cost", 0)), "color": UIKit.c("amber")},
		{"text": str(ARITY_SHORT.get(arity, "无参数")), "color": col},
		{"text": val_txt, "color": val_col},
	]
	var px: float = x
	var py: float = pill_y
	var pfont: Font = UIKit.font(600)
	for it in pill_items:
		var ps: String = str(it["text"])
		var pw: float = UIKit.tw(ps, 10, pfont) + 14.0
		if px > x and px + pw > rx:
			px = x
			py += 24.0
		UIKit.pill(ci, Vector2(px, py), ps, 10, it["color"], pfont, 0.16, 7, 20)
		px += pw + 5.0

	var div_y: float = py + 30.0
	UIKit.line(ci, Vector2(x, div_y), Vector2(rx, div_y), Color(1, 1, 1, 0.07), 1.0)
	UIKit.text(ci, Vector2(x, div_y + 18.0), "效果预览", 12, UIKit.c("text"), UIKit.font(600))
	UIKit.text_r(ci, rx, div_y + 17.0, "你的手牌" if is_player else "对手手牌", 10, UIKit.a(UIKit.c("cyan") if is_player else UIKit.c("coral"), 0.8), UIKit.font(600))

	var row_y: float = div_y + 28.0
	var max_bottom: float = rect.end.y - 12.0
	if ok:
		var lines: Array = _ops_lines(res.get("ops", []))
		var shown: int = 0
		for ln in lines:
			if row_y + 21.0 > max_bottom:
				break
			var lc: Color = ln["color"]
			UIKit.rounded(ci, Rect2(x, row_y, inner_w, 21.0), 7, UIKit.a(lc, 0.10))
			UIKit.circle(ci, Vector2(x + 10.0, row_y + 10.5), 2.7, lc)
			UIKit.text(ci, Vector2(x + 19.0, row_y + 15.0), str(ln["text"]), 12, UIKit.mix(lc, Color.WHITE, 0.55), UIKit.font(600))
			row_y += 24.0
			shown += 1
		if shown < lines.size() and row_y + 12.0 <= max_bottom:
			UIKit.text(ci, Vector2(x + 19.0, row_y + 10.0), "… 另外 %d 个效果（共 %d 个）" % [lines.size() - shown, lines.size()], 10, UIKit.c("muted"), UIKit.font(400))
			row_y += 16.0
		# 取模模式：在效果预览下方显示这张牌结算后的生命（含护甲、绕回与击破提示）。
		if state.is_modulo():
			var total_raw: int = 0
			var total_heal: int = 0
			for op in res.get("ops", []):
				var op_type: String = str(op.get("type", ""))
				if op_type == "damage":
					total_raw += maxi(0, int(op.get("amount", 0)))
				elif op_type == "heal":
					total_heal += maxi(0, int(op.get("amount", 0)))
			if total_raw > 0:
				var foe_key: String = state.opponent_of(owner)
				var foe: PlayerState = state.get_player(foe_key)
				var dm: Dictionary = GameState.resolve_damage(foe.hp, foe.max_hp, foe.block, total_raw, true)
				var lethal_m: bool = bool(dm["lethal"])
				var hp_to: int = 0 if lethal_m else int(dm["hp_after"])
				var tail: Array = []
				if int(dm["blocked"]) > 0:
					tail.append("护甲挡下 %d" % int(dm["blocked"]))
				if not lethal_m and int(dm["wraps"]) > 0:
					tail.append("绕回 %d 圈" % int(dm["wraps"]))
				tail.append("mod %d" % foe.max_hp)
				var who_lbl: String = "对手生命" if foe_key == "enemy" else "你的生命"
				var pline: String = ("击破！" if lethal_m else "") + "%s %d → %d（%s）" % [who_lbl, foe.hp, hp_to, " · ".join(tail)]
				var pcol: Color = UIKit.c("coral") if lethal_m else UIKit.c("violet")
				var plines: Array = UIKit.wrap_text(pline, 10, UIKit.font(600), maxf(40.0, inner_w - 22.0))
				var pbox_h: float = 7.0 + float(plines.size()) * 14.0
				if row_y + pbox_h <= max_bottom:
					UIKit.rounded(ci, Rect2(x, row_y, inner_w, pbox_h), 7, UIKit.a(pcol, 0.13), UIKit.a(pcol, 0.32), 1)
					UIKit.circle(ci, Vector2(x + 10.0, row_y + 11.0), 2.7, pcol)
					for pi in range(plines.size()):
						UIKit.text(ci, Vector2(x + 19.0, row_y + 14.5 + float(pi) * 14.0), str(plines[pi]), 10, UIKit.mix(pcol, Color.WHITE, 0.55), UIKit.font(600))
					row_y += pbox_h + 4.0
			if total_heal > 0:
				var self_p: PlayerState = state.get_player(owner)
				var hm: Dictionary = GameState.resolve_heal(self_p.hp, self_p.max_hp, total_heal, true)
				var hp_to_h: int = int(hm["hp_after"])
				var tail_h: Array = []
				if int(hm["wraps"]) > 0:
					tail_h.append("绕回 %d 圈" % int(hm["wraps"]))
				tail_h.append("mod %d" % self_p.max_hp)
				var self_lbl: String = "你的生命" if owner == "player" else "对手生命"
				var hline: String = "%s %d → %d（%s）" % [self_lbl, self_p.hp, hp_to_h, " · ".join(tail_h)]
				var hcol: Color = UIKit.c("violet") if int(hm["wraps"]) > 0 else UIKit.c("green")
				var hlines: Array = UIKit.wrap_text(hline, 10, UIKit.font(600), maxf(40.0, inner_w - 22.0))
				var hbox_h: float = 7.0 + float(hlines.size()) * 14.0
				if row_y + hbox_h <= max_bottom:
					UIKit.rounded(ci, Rect2(x, row_y, inner_w, hbox_h), 7, UIKit.a(hcol, 0.13), UIKit.a(hcol, 0.32), 1)
					UIKit.circle(ci, Vector2(x + 10.0, row_y + 11.0), 2.7, hcol)
					for hi in range(hlines.size()):
						UIKit.text(ci, Vector2(x + 19.0, row_y + 14.5 + float(hi) * 14.0), str(hlines[hi]), 10, UIKit.mix(hcol, Color.WHITE, 0.55), UIKit.font(600))
					row_y += hbox_h + 4.0
	else:
		if row_y + 21.0 <= max_bottom:
			UIKit.rounded(ci, Rect2(x, row_y, inner_w, 21.0), 7, UIKit.a(UIKit.c("coral"), 0.13))
			UIKit.text(ci, Vector2(x + 9.0, row_y + 15.0), "× 无法求值", 12, UIKit.c("coral"), UIKit.font(600))
			row_y += 25.0
		var err_lines: Array = UIKit.wrap_text(str(res.get("error", "未知错误")), 11, UIKit.font(400), maxf(40.0, inner_w - 2.0))
		for i in range(err_lines.size()):
			if row_y + 14.0 > max_bottom:
				break
			UIKit.text(ci, Vector2(x, row_y + 11.0), str(err_lines[i]), 11, UIKit.mix(UIKit.c("coral"), Color.WHITE, 0.35), UIKit.font(400))
			row_y += 16.0

	# 当前为何不能打出
	if owner == interactive_owner and not busy:
		var chk: Dictionary = state.can_play_node(owner, node)
		if not bool(chk["ok"]):
			var why_lines: Array = UIKit.wrap_text("× " + str(chk.get("reason", "")), 11, UIKit.font(600), inner_w)
			row_y += 8.0
			for wl in why_lines:
				if row_y + 14.0 > max_bottom:
					break
				UIKit.text(ci, Vector2(x, row_y + 11.0), str(wl), 11, UIKit.mix(UIKit.c("amber"), Color.WHITE, 0.25), UIKit.font(600))
				row_y += 16.0


## 检视区无卡时显示操作提示（替代原来常驻的提示面板与如何读卡面说明）。
func _draw_inspect_hints(ci: CanvasItem, rect: Rect2, x: float, rx: float, inner_w: float) -> void:
	var body_top: float = rect.position.y + 46.0
	var body_bottom: float = rect.end.y - 28.0
	var row_h: float = 34.0
	var block_h: float = 34.0 + float(HINT_ROWS.size()) * row_h
	var top: float = body_top + maxf(0.0, (body_bottom - body_top - block_h) * 0.5)
	UIKit.text_c(ci, rect.position.x + rect.size.x * 0.5, rect.get_center().y + 36.0, "λ", 140, Color(1, 1, 1, 0.035), UIKit.font(700))
	UIKit.text(ci, Vector2(x, top + 12.0), "操作提示", 12, UIKit.c("text"), UIKit.font(600))
	UIKit.text_r(ci, rx, top + 11.0, "KEYS", 8, UIKit.c("muted"), UIKit.mono(600))
	UIKit.line(ci, Vector2(x, top + 22.0), Vector2(rx, top + 22.0), Color(1, 1, 1, 0.07), 1.0)
	var key_w: float = clampf(inner_w * 0.46, 70.0, 88.0)
	var desc_f: Font = UIKit.font(400)
	var row_y: float = top + 34.0
	for row in HINT_ROWS:
		var key_s: String = str(row[0])
		var desc_s: String = str(row[1])
		UIKit.rounded(ci, Rect2(x, row_y, key_w, 22.0), 7, Color(1, 1, 1, 0.055), Color(1, 1, 1, 0.08), 1)
		UIKit.text_cv(ci, Rect2(x, row_y, key_w, 22.0), key_s, 11, UIKit.mix(UIKit.c("text"), UIKit.c("cyan"), 0.18), UIKit.font(600))
		var desc_x: float = x + key_w + 9.0
		var dsize: int = 11
		if UIKit.tw(desc_s, dsize, desc_f) > rx - desc_x:
			dsize = 10
		UIKit.text(ci, Vector2(desc_x, row_y + 15.5), desc_s, dsize, UIKit.c("sub"), desc_f)
		row_y += row_h
	UIKit.text_c(ci, rect.position.x + rect.size.x * 0.5, rect.end.y - 14.0, "点击或悬停一张卡牌查看实时求值预览", 10, UIKit.c("muted"), desc_f)

# ---------------------------------------------------------------------------
# 手牌树绘制
# ---------------------------------------------------------------------------

func _can_player_drag() -> bool:
	return DRAG_ENABLED and state != null and not busy and state.winner == "" and overlay_stack.is_empty() and _human_turn_owner() != ""


## 手牌树中所有空着的参数槽位（拖拽时显示为可落点）。
## 若传入拖拽中的牌，则排除它自己及它子树内部的槽位（整棵子树一起移动，不能形成环）。
func _drag_slot_candidates(drag_uid: int, owner: String = "player") -> Array:
	var out: Array = []
	if state == null:
		return out
	var p: PlayerState = state.get_player(owner)
	var drag_node: TreeNode = p.find_node(drag_uid) if drag_uid >= 0 else null
	if drag_node != null and drag_node == p.hand_root:
		return out
	for node in p.all_nodes():
		if node.uid == drag_uid:
			continue
		if drag_node != null and p.subtree_contains(drag_node, node):
			continue
		var arity: String = CardDB.get_arity(node.card_id)
		if arity == CardDB.ARITY_NONE:
			continue
		if arity == CardDB.ARITY_BOTH:
			if node.left == null:
				out.append(_make_drag_slot(node, "left", "left", owner))
			if node.right == null:
				out.append(_make_drag_slot(node, "right", "right", owner))
		elif node.left == null and node.right == null:
			# 一元牌只有一个参数，不区分左右；规则层用 left 槽位承载。
			out.append(_make_drag_slot(node, "left", "any", owner))
	return out


func _make_drag_slot(parent: TreeNode, side: String, kind: String, owner: String = "player") -> Dictionary:
	var v: Dictionary = _vis_of(owner, parent.uid)
	var sc: float = clampf(float(v.get("scale", 1.0)), 0.5, 1.0)
	var pos: Vector2 = v.get("pos", Vector2(-9999, -9999))
	var center: Vector2 = pos
	if kind == "any":
		center = pos + Vector2(0.0, CARD_HH * sc + 28.0)
	elif side == "left":
		center = pos + Vector2(-CARD_HW * 0.82 * sc, CARD_HH * sc + 26.0)
	else:
		center = pos + Vector2(CARD_HW * 0.82 * sc, CARD_HH * sc + 26.0)
	var label: String = "参数"
	if kind == "left":
		label = "左参数"
	elif kind == "right":
		label = "右参数"
	return {
		"parent_uid": parent.uid,
		"side": side,
		"kind": kind,
		"pos": center,
		"label": label,
	}


## 当前鼠标位置对应的拖拽落点：优先判定缺参数槽位，其次判定可交换的卡牌。
func _drag_target_at(pos: Vector2) -> Dictionary:
	if press.is_empty():
		return {}
	var owner: String = str(press.get("owner", ""))
	if owner == "":
		return {}
	var drag_uid: int = int(press.get("uid", -1))
	var best_slot: Dictionary = {}
	var best_dist: float = INF
	for slot in _drag_slot_candidates(drag_uid, owner):
		var d: float = pos.distance_to(slot["pos"])
		if d <= DRAG_SLOT_HIT_RADIUS and d < best_dist:
			best_dist = d
			best_slot = {
				"kind": "attach",
				"parent_uid": int(slot["parent_uid"]),
				"side": str(slot["side"]),
				"slot_kind": str(slot["kind"]),
				"label": str(slot["label"]),
				"pos": slot["pos"],
			}
	var hit: Dictionary = _node_at(pos)
	var card_hit: bool = not hit.is_empty() and str(hit["owner"]) == owner and _is_valid_swap_target(drag_uid, int(hit["uid"]), owner)
	# 槽位标记与幽灵牌可能压在别的卡牌上：离槽位中心很近时优先补参数，否则卡牌优先交换。
	if not best_slot.is_empty() and best_dist <= 18.0:
		return best_slot
	if card_hit:
		return {"kind": "swap", "uid": int(hit["uid"])}
	if not best_slot.is_empty():
		return best_slot
	return {}


func _is_valid_swap_target(drag_uid: int, target_uid: int, owner: String = "player") -> bool:
	if state == null or drag_uid == target_uid:
		return false
	var p: PlayerState = state.get_player(owner)
	var a: TreeNode = p.find_node(drag_uid)
	var b: TreeNode = p.find_node(target_uid)
	if a == null or b == null:
		return false
	if a == p.hand_root or b == p.hand_root:
		return false
	if p.subtree_contains(a, b) or p.subtree_contains(b, a):
		return false
	return true


func _draw_tree(ci: CanvasItem, owner: String) -> void:
	var lmap: Dictionary = layouts[owner]
	if lmap.is_empty():
		return
	var p: PlayerState = state.get_player(owner)
	var sel_uid: int = selected_uid if selected_owner == owner else -1
	var hov_uid: int = hover_uid if hover_owner == owner else -1
	var sel_node: TreeNode = p.find_node(sel_uid) if sel_uid >= 0 else null
	var press_owner: String = str(press.get("owner", "")) if not press.is_empty() else ""
	var drag_uid: int = int(press.get("uid", -1)) if DRAG_ENABLED and dragging and press_owner == owner else -1
	var drag_target: Dictionary = {}
	if DRAG_ENABLED and dragging and press_owner == owner and press_owner != "":
		drag_target = _drag_target_at(mouse_pos)
	var drop_target: int = int(drag_target["uid"]) if str(drag_target.get("kind", "")) == "swap" else -1

	# ---- 连线 ----
	for uid in lmap.keys():
		var e: Dictionary = lmap[uid]
		var puid: int = int(e["parent"])
		if puid < 0:
			continue
		var pn: TreeNode = p.find_node(puid)
		var cn: TreeNode = p.find_node(uid)
		if pn == null or cn == null:
			continue
		var pv: Dictionary = _vis_of(owner, puid)
		var cv: Dictionary = _vis_of(owner, uid)
		if pv.is_empty() or cv.is_empty():
			continue
		var pp: Vector2 = pv["pos"]
		var cp: Vector2 = cv["pos"]
		var ps: float = float(pv["scale"])
		var cs: float = float(cv["scale"])
		if cs <= 0.02 or ps <= 0.02:
			continue
		var side: String = str(e["side"])
		var sx: float = CARD_HW * 0.46 * ps
		var start := pp + Vector2(sx if side == "right" else -sx, CARD_HH * ps - 3.0)
		var end := cp + Vector2(0.0, -CARD_HH * cs + 1.0)
		var span: float = absf(end.y - start.y)
		var bend: float = clampf(span * 0.5 + 6.0, 16.0, 56.0)
		var c1: Vector2 = start + Vector2(0.0, bend)
		var c2: Vector2 = end - Vector2(0.0, bend)
		var port_col: Color = UIKit.c("amber") if side == "left" else UIKit.c("cyan")
		var is_sel_edge: bool = sel_node != null and pn == sel_node
		var is_hov_edge: bool = hov_uid >= 0 and pn.uid == hov_uid
		var col: Color = UIKit.a(port_col, 0.26)
		var w: float = 1.8
		if is_sel_edge:
			col = UIKit.a(port_col, 0.95)
			w = 3.0
		elif is_hov_edge:
			col = UIKit.a(port_col, 0.52)
			w = 2.2
		if hov_uid == cn.uid:
			col = UIKit.mix(col, Color.WHITE, 0.35)
		var ghost_edge: bool = uid == drag_uid or puid == drag_uid
		if ghost_edge:
			col = UIKit.a(col, 0.4)
		var pts: PackedVector2Array = UIKit.bezier_points(start, c1, c2, end, 18)
		if is_sel_edge and not ghost_edge:
			ci.draw_polyline(pts, UIKit.a(port_col, 0.15), 10.0, true)
		ci.draw_polyline(pts, col, w, true)
		UIKit.circle(ci, start, 3.4, UIKit.mix(col, Color.WHITE, 0.3))
		UIKit.circle(ci, end, 2.6, col)
		if (is_sel_edge or is_hov_edge) and not ghost_edge:
			var lab: String = "L" if side == "left" else "R"
			var p_arity: String = CardDB.get_arity(pn.card_id)
			if (p_arity == CardDB.ARITY_LEFT or p_arity == CardDB.ARITY_RIGHT) and ((pn.left == null) != (pn.right == null)):
				lab = "参"
			var lx: float = start.x + (-11.0 if side == "left" else 11.0)
			UIKit.text_c(ci, lx, start.y + 15.0, lab, 11, UIKit.a(port_col, 0.95), UIKit.mono(700))

	# ---- 卡牌（浅层先画，深层在上）----
	var order: Array = lmap.keys()
	order.sort_custom(func(a, b): return int(lmap[a]["depth"]) < int(lmap[b]["depth"]))
	for uid in order:
		var node: TreeNode = p.find_node(uid)
		if node == null:
			continue
		var v: Dictionary = _vis_of(owner, uid)
		var sc: float = float(v["scale"])
		if sc <= 0.02:
			continue
		var vpos: Vector2 = v["pos"]
		if uid == drag_uid and dragging:
			UIKit.dashed_rounded(ci, Rect2(vpos - Vector2(CARD_HW * sc, CARD_HH * sc), Vector2(CARD_W * sc, CARD_H * sc)), 12.0, UIKit.a(UIKit.c("cyan"), 0.42), 1.6, 6.0)
			continue
		var key: String = _nkey(owner, uid)
		var res: Dictionary = previews.get(key, {})
		var is_playable: bool = owner == _human_turn_owner() and bool(playable.get(key, false)) and not busy and state.winner == ""
		_card(ci, vpos, node.card_id, sc, {
			"owner": owner, "uid": uid, "preview": res, "playable": is_playable,
			"selected": uid == sel_uid, "hovered": uid == hov_uid and not dragging,
			"target": uid == drop_target, "glow": true,
		})

	# 选中节点的缺失参数提示
	if sel_node != null and not (dragging and drag_uid == sel_uid):
		_draw_missing_ports(ci, owner, sel_node)

	# 拖拽时标出所有可补参数的槽位
	if DRAG_ENABLED and dragging and press_owner == owner and drag_uid >= 0:
		_draw_drag_slots(ci, drag_uid, owner)


func _draw_drag_slots(ci: CanvasItem, drag_uid: int, owner: String = "player") -> void:
	var target: Dictionary = _drag_target_at(mouse_pos)
	var owner_state: PlayerState = state.get_player(owner)
	var enough: bool = owner_state.stamina >= GameState.DRAG_COST
	var hit_slot: bool = str(target.get("kind", "")) == "attach"
	for slot in _drag_slot_candidates(drag_uid, owner):
		var parent: TreeNode = owner_state.find_node(int(slot["parent_uid"]))
		if parent == null:
			continue
		var kind: String = str(slot["kind"])
		var side: String = str(slot["side"])
		var center: Vector2 = slot["pos"]
		var hovered: bool = hit_slot and int(target["parent_uid"]) == parent.uid and str(target["side"]) == side
		var col: Color = UIKit.c("amber") if kind != "right" else UIKit.c("cyan")
		if hovered:
			col = UIKit.c("amber") if enough else UIKit.c("coral")
		var v: Dictionary = _vis_of(owner, parent.uid)
		var sc: float = clampf(float(v.get("scale", 1.0)), 0.5, 1.0)
		var ppos: Vector2 = v.get("pos", center)
		var start: Vector2 = ppos + Vector2(0.0, CARD_HH * sc - 2.0)
		ci.draw_dashed_line(start, center, UIKit.a(col, 0.78 if hovered else 0.34), 2.0, 5.0, true, true)
		var r: float = DRAG_SLOT_DRAW_RADIUS
		if hovered:
			UIKit.circle(ci, center, r + 7.0, UIKit.a(col, 0.14))
		UIKit.circle(ci, center, r, UIKit.a(col, 0.30 if hovered else 0.10), UIKit.a(col, 0.95 if hovered else 0.55), 2.0 if hovered else 1.5)
		UIKit.line(ci, center + Vector2(-5.0, 0.0), center + Vector2(5.0, 0.0), UIKit.a(col, 0.95 if hovered else 0.72), 2.0)
		UIKit.line(ci, center + Vector2(0.0, -5.0), center + Vector2(0.0, 5.0), UIKit.a(col, 0.95 if hovered else 0.72), 2.0)


func _draw_missing_ports(ci: CanvasItem, owner: String, node: TreeNode) -> void:
	var v: Dictionary = _vis_of(owner, node.uid)
	if v.is_empty():
		return
	var pos: Vector2 = v["pos"]
	var sc: float = float(v["scale"])
	var arity: String = CardDB.get_arity(node.card_id)
	if arity == CardDB.ARITY_BOTH:
		if node.left == null:
			_missing_stub(ci, pos, sc, "left")
		if node.right == null:
			_missing_stub(ci, pos, sc, "right")
	elif arity == CardDB.ARITY_LEFT or arity == CardDB.ARITY_RIGHT:
		if node.left == null and node.right == null:
			_missing_stub(ci, pos, sc, "any")


func _missing_stub(ci: CanvasItem, pos: Vector2, sc: float, side: String) -> void:
	if side == "any":
		var col_any: Color = UIKit.c("amber")
		var start_any := pos + Vector2(0.0, CARD_HH * sc - 4.0)
		var end_any := start_any + Vector2(0.0, 28.0)
		ci.draw_dashed_line(start_any, end_any, UIKit.a(col_any, 0.9), 2.2, 5.0, true, true)
		UIKit.circle(ci, end_any, 8.0, UIKit.a(col_any, 0.18))
		UIKit.circle(ci, end_any, 4.0, UIKit.a(col_any, 0.95))
		UIKit.text_c(ci, end_any.x, end_any.y + 20.0, "缺参数", 11, UIKit.a(UIKit.mix(col_any, Color.WHITE, 0.3), 0.97), UIKit.font(600))
		return
	var left: bool = side == "left"
	var col: Color = UIKit.c("amber") if left else UIKit.c("cyan")
	var dir: float = -1.0 if left else 1.0
	var start := pos + Vector2(dir * CARD_HW * 0.46 * sc, CARD_HH * sc - 4.0)
	var end := start + Vector2(dir * 30.0, 28.0)
	ci.draw_dashed_line(start, end, UIKit.a(col, 0.9), 2.2, 5.0, true, true)
	UIKit.circle(ci, end, 8.0, UIKit.a(col, 0.18))
	UIKit.circle(ci, end, 4.0, UIKit.a(col, 0.95))
	var txt: String = "缺左参数" if left else "缺右参数"
	var tc: Color = UIKit.a(UIKit.mix(col, Color.WHITE, 0.3), 0.97)
	if left:
		UIKit.text_r(ci, end.x - 2.0, end.y + 20.0, txt, 11, tc, UIKit.font(600))
	else:
		UIKit.text(ci, Vector2(end.x + 2.0, end.y + 20.0), txt, 11, tc, UIKit.font(600))


func _draw_drag_layer(ci: CanvasItem) -> void:
	if not DRAG_ENABLED or not dragging or press.is_empty():
		return
	var uid: int = int(press["uid"])
	var owner: String = str(press["owner"])
	var node: TreeNode = _resolve(owner, uid)
	if node == null:
		return
	var v: Dictionary = _vis_of(owner, uid)
	var offset: Vector2 = press["offset"]
	var pos: Vector2 = mouse_pos - offset
	var key: String = _nkey(owner, uid)
	var target: Dictionary = _drag_target_at(mouse_pos)
	var has_target: bool = not target.is_empty()
	var owner_state: PlayerState = state.get_player(owner)
	var enough: bool = owner_state.stamina >= GameState.DRAG_COST
	var from: Vector2 = v["pos"] if not v.is_empty() else pos
	var link_col: Color = UIKit.c("amber")
	ci.draw_dashed_line(from, pos, UIKit.a(link_col, 0.5 if has_target else 0.35), 1.6, 7.0, true, false)
	_card(ci, pos, node.card_id, 1.08, {
		"owner": owner, "uid": uid, "preview": previews.get(key, {}),
		"playable": false, "glow": false, "selected": has_target and str(target.get("kind", "")) == "swap",
	})
	if not has_target or owner == "":
		return
	var label: String = ""
	if str(target["kind"]) == "swap":
		if enough:
			var hit_node: TreeNode = owner_state.find_node(int(target["uid"]))
			var other_name: String = CardDB.card_name(hit_node.card_id) if hit_node != null else "卡牌"
			label = "松开与「%s」交换 · 体力 -%d" % [other_name, GameState.DRAG_COST]
		else:
			label = "体力不足（拖拽需要 %d）" % GameState.DRAG_COST
	elif str(target["kind"]) == "attach":
		# 目标槽位在拖拽卡牌下层，这里在幽灵牌上方再画一次高亮环。
		var tpos: Vector2 = target["pos"]
		var tcol: Color = UIKit.c("amber") if enough else UIKit.c("coral")
		UIKit.circle(ci, tpos, 23.0, UIKit.a(tcol, 0.20))
		UIKit.circle(ci, tpos, 18.0, UIKit.a(tcol, 0.26), UIKit.a(tcol, 0.98), 2.6)
		UIKit.line(ci, tpos + Vector2(-6.0, 0.0), tpos + Vector2(6.0, 0.0), UIKit.a(tcol, 0.98), 2.4)
		UIKit.line(ci, tpos + Vector2(0.0, -6.0), tpos + Vector2(0.0, 6.0), UIKit.a(tcol, 0.98), 2.4)
		if enough:
			label = "松开补为%s · 体力 -%d" % [str(target["label"]), GameState.DRAG_COST]
		else:
			label = "体力不足（拖拽需要 %d）" % GameState.DRAG_COST
	if label == "":
		return
	var lcol: Color = UIKit.c("amber") if enough else UIKit.c("coral")
	var pw: float = UIKit.tw(label, 11, UIKit.font(600)) + 24.0
	var px: float = clampf(mouse_pos.x - pw * 0.5, 8.0, W - pw - 8.0)
	var zone: Rect2 = _zone_rect(owner)
	var py: float = mouse_pos.y + 78.0
	if py + 24.0 > zone.end.y - 8.0:
		py = mouse_pos.y - 104.0
	py = clampf(py, zone.position.y + 44.0, zone.end.y - 34.0)
	UIKit.pill(ci, Vector2(px, py), label, 11, lcol, UIKit.font(600), 0.26, 11, 24)


# ---------------------------------------------------------------------------
# 卡面绘制
# ---------------------------------------------------------------------------

func _card(ci: CanvasItem, center: Vector2, card_id: String, scale: float, o: Dictionary) -> void:
	if scale <= 0.01:
		return
	var alpha: float = float(o.get("alpha", 1.0))
	if alpha <= 0.01:
		return
	var col: Color = CardDB.get_color(card_id)
	var def: Dictionary = CardDB.get_def(card_id)
	var res: Dictionary = o.get("preview", {})
	var ok: bool = bool(res.get("ok", false))
	var selected: bool = bool(o.get("selected", false))
	var hovered: bool = bool(o.get("hovered", false))
	var playable_card: bool = bool(o.get("playable", false))
	var target: bool = bool(o.get("target", false))
	var glow: bool = bool(o.get("glow", true))
	var uid: int = int(o.get("uid", 0))
	var rot: float = float(o.get("rot", 0.0))
	var lift: float = -4.0 if selected else (-2.0 if (hovered or target) else 0.0)

	# 阴影
	ci.draw_set_transform(center, rot, Vector2(scale, scale))
	UIKit.rounded(ci, Rect2(-CARD_HW, -CARD_HH + 5.0, CARD_W, CARD_H), 12, Color(0, 0, 0, 0.34 * alpha))
	# 卡身（带抬升）
	ci.draw_set_transform(center + Vector2(0.0, lift * scale), rot, Vector2(scale, scale))
	var r := Rect2(-CARD_HW, -CARD_HH, CARD_W, CARD_H)
	if selected or target:
		var gc: Color = UIKit.c("amber") if target else UIKit.mix(col, Color.WHITE, 0.3)
		UIKit.rounded(ci, r.grow(5.0), 15, UIKit.a(gc, 0.20 * alpha))
		UIKit.rounded(ci, r.grow(2.5), 13, UIKit.a(gc, 0.28 * alpha))
	elif playable_card and glow:
		var pulse: float = 0.5 + 0.5 * sin(time * 3.4 + float(uid) * 0.69)
		UIKit.rounded(ci, r.grow(3.0), 14, UIKit.a(col, (0.07 + 0.11 * pulse) * alpha))
	var fill: Color = UIKit.mix(UIKit.c("card"), col, 0.10)
	fill = Color(fill.r, fill.g, fill.b, 0.97 * alpha)
	var bw: int = 2
	var bc: Color = UIKit.a(col, 0.72)
	if selected:
		bc = UIKit.mix(col, Color.WHITE, 0.55)
		bw = 3
	elif target:
		bc = UIKit.c("amber")
		bw = 3
	elif hovered:
		bc = UIKit.mix(col, Color.WHITE, 0.3)
	elif not ok:
		bc = UIKit.a(UIKit.c("muted"), 0.75)
	UIKit.rounded(ci, r, 12, fill, UIKit.a(bc, alpha), bw)
	UIKit.rounded(ci, Rect2(-CARD_HW + 12.0, -CARD_HH + 5.5, CARD_W - 24.0, 2.5), 1, UIKit.a(col, 0.55 * alpha))

	# 费用圆章
	var cc := Vector2(-33.0, -45.0)
	UIKit.circle(ci, cc, 11.5, UIKit.a(col, alpha))
	UIKit.text_cv(ci, Rect2(cc.x - 12.0, cc.y - 12.0, 24.0, 24.0), str(int(def.get("cost", 0))), 13, UIKit.a(UIKit.c("cost_ink"), alpha), UIKit.mono(700))

	# 端口 · 数值 徽章
	var val_s: String = str(int(res.get("value", 0))) if ok else "?"
	var chip_s: String = "%s · %s" % [CardDB.ports_text(card_id), val_s]
	var cf: Font = UIKit.mono(700)
	var cw: float = UIKit.tw(chip_s, 10, cf) + 14.0
	var chip_r := Rect2(40.0 - cw, -52.0, cw, 18.0)
	var chip_col: Color = col if ok else UIKit.c("amber")
	UIKit.rounded(ci, chip_r, 9, UIKit.a(chip_col, 0.16 * alpha), UIKit.a(chip_col, 0.4 * alpha), 1)
	UIKit.text_cv(ci, chip_r, chip_s, 10, UIKit.a(UIKit.mix(chip_col, Color.WHITE, 0.35), alpha), cf)

	# 符号与名称
	UIKit.text_cv(ci, Rect2(-CARD_HW + 10.0, -44.0, CARD_W - 20.0, 34.0), str(def.get("glyph", "?")), 31, UIKit.a(UIKit.mix(col, Color.WHITE, 0.28), alpha), UIKit.font(700))
	UIKit.text_c(ci, 0.0, 13.0, str(def.get("name", card_id)), 16, UIKit.a(UIKit.c("text"), alpha), UIKit.font(700))
	UIKit.text_c(ci, 0.0, 25.0, str(def.get("en", "")), 8, UIKit.a(UIKit.c("sub"), 0.78 * alpha), UIKit.mono(600))

	# 底部预览色带
	var band := Rect2(-40.0, 32.0, 80.0, 20.0)
	var summary: String = ""
	var bcol: Color = col
	if ok:
		summary = _ops_summary(res.get("ops", []))
		if summary == "":
			summary = "无效果"
		UIKit.rounded(ci, band, 10, UIKit.a(bcol, 0.18 * alpha), UIKit.a(bcol, 0.36 * alpha), 1)
		var bf: Font = UIKit.font(600)
		var bsize: int = 11
		if UIKit.tw(summary, 11, bf) > 72.0:
			bsize = 9
		UIKit.text_cv(ci, band, summary, bsize, UIKit.a(UIKit.c("band_text"), alpha), bf)
	else:
		bcol = UIKit.c("coral")
		summary = str(res.get("short_error", "未就绪"))
		if summary == "":
			summary = "未就绪"
		UIKit.rounded(ci, band, 10, UIKit.a(bcol, 0.15 * alpha), UIKit.a(bcol, 0.4 * alpha), 1)
		UIKit.text_cv(ci, band, summary, 11, UIKit.a(UIKit.mix(bcol, Color.WHITE, 0.35), alpha), UIKit.font(600))

	# 可打出指示点（右下角）
	if playable_card:
		var pulse2: float = 0.5 + 0.5 * sin(time * 5.0 + float(uid) * 0.5)
		UIKit.circle(ci, Vector2(42.5, 55.0), 7.0 + pulse2 * 2.2, UIKit.a(col, 0.16 * alpha))
		UIKit.circle(ci, Vector2(42.5, 55.0), 3.6, UIKit.a(UIKit.mix(col, Color.WHITE, 0.45), alpha))

	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ---------------------------------------------------------------------------
# 动效：幽灵牌、光环、火花、飘字
# ---------------------------------------------------------------------------

func _draw_fx(ci: CanvasItem) -> void:
	for g in ghosts:
		var k: float = clampf(float(g["t"]) / float(g["dur"]), 0.0, 1.0)
		var e: float = k * k * (3.0 - 2.0 * k)
		var from: Vector2 = g["from"]
		var to: Vector2 = g["to"]
		var pos: Vector2 = from.lerp(to, e) + Vector2(0.0, -sin(e * PI) * 38.0)
		var sc: float = lerpf(0.92, 0.26, e)
		var al: float = clampf((1.0 - k) / 0.3, 0.0, 1.0)
		_card(ci, pos, str(g["card_id"]), sc, {"preview": g["preview"], "alpha": al, "playable": false, "glow": false, "rot": sin(k * PI) * 0.28})

	for key in node_flash.keys():
		if not vis.has(key):
			continue
		var kf: float = clampf(1.0 - float(node_flash[key]) / 0.45, 0.0, 1.0)
		var owner_s: String = str(key).get_slice(":", 0)
		var uid_n: int = str(key).get_slice(":", 1).to_int()
		var nd: TreeNode = _resolve(owner_s, uid_n)
		if nd == null:
			continue
		var v: Dictionary = _vis_of(owner_s, uid_n)
		var col: Color = UIKit.mix(CardDB.get_color(nd.card_id), Color.WHITE, 0.2)
		var pos: Vector2 = v["pos"]
		var sc: float = float(v["scale"])
		var grow: float = lerpf(2.0, 22.0, 1.0 - pow(1.0 - kf, 2.0))
		var rad: float = maxf(CARD_HW, CARD_HH) * sc * 1.02 + grow
		ci.draw_arc(pos, rad, 0.0, TAU, 44, UIKit.a(col, 0.55 * (1.0 - kf)), 5.0 * (1.0 - kf) + 1.0, true)
		ci.draw_arc(pos, rad, 0.0, TAU, 44, UIKit.a(col, 0.9 * (1.0 - kf)), 2.2, true)

	for rg in rings:
		var k: float = clampf(float(rg["t"]) / float(rg["dur"]), 0.0, 1.0)
		var e: float = 1.0 - pow(1.0 - k, 2.0)
		var rad: float = lerpf(float(rg["r0"]), float(rg["r1"]), e)
		var col: Color = rg["color"]
		ci.draw_arc(rg["pos"], rad, 0.0, TAU, 40, UIKit.a(col, 0.45 * (1.0 - k)), 6.0 * (1.0 - k) + 1.0, true)
		ci.draw_arc(rg["pos"], rad, 0.0, TAU, 40, UIKit.a(col, 0.9 * (1.0 - k)), 2.0, true)

	for sp in sparks:
		var k: float = clampf(float(sp["t"]) / float(sp["dur"]), 0.0, 1.0)
		var col: Color = sp["color"]
		UIKit.circle(ci, sp["pos"], maxf(0.5, float(sp["size"]) * (1.0 - k)), UIKit.a(col, 1.0 - k))

	for fl in floats:
		var k: float = clampf(float(fl["t"]) / float(fl["dur"]), 0.0, 1.0)
		var e: float = 1.0 - pow(1.0 - k, 3.0)
		var pos: Vector2 = (fl["pos"] as Vector2) + Vector2(0.0, -46.0 * e)
		var al: float = 1.0 - smoothstep(0.62, 1.0, k)
		var pop: float = 1.0 + 0.35 * (1.0 - clampf(k / 0.14, 0.0, 1.0))
		var fsize: int = maxi(10, int(round(float(fl["size"]) * pop)))
		var col: Color = fl["color"]
		UIKit.text_c(ci, pos.x + 1.5, pos.y + 2.0, str(fl["text"]), fsize, UIKit.a(UIKit.c("text_shadow"), 0.55 * al), UIKit.font(700))
		UIKit.text_c(ci, pos.x, pos.y, str(fl["text"]), fsize, UIKit.a(col, al), UIKit.font(700))

# ---------------------------------------------------------------------------
# 命中检测
# ---------------------------------------------------------------------------

func _node_at(pos: Vector2) -> Dictionary:
	if state == null:
		return {}
	for owner in ["player", "enemy"]:
		var lmap: Dictionary = layouts[owner]
		for uid in lmap.keys():
			var v: Dictionary = vis.get(_nkey(owner, uid), {})
			if v.is_empty():
				continue
			var sc: float = float(v["scale"])
			if sc <= 0.3:
				continue
			var center: Vector2 = (v["pos"] as Vector2) + _view_offset(owner)
			var half := Vector2(CARD_HW * sc, CARD_HH * sc)
			if Rect2(center - half, half * 2.0).has_point(pos):
				return {"owner": owner, "uid": int(uid)}
	return {}


func _clear_transient() -> void:
	press = {}
	dragging = false
	view_pan = {}
	resize_mode = ""
	resize_hover = ""
	resize_anchor = {}
	_update_cursor()
	hover_owner = ""
	hover_uid = -1
	hover_btn = ""


func _validate_selection() -> void:
	if selected_owner != "" and _resolve(selected_owner, selected_uid) == null:
		selected_owner = ""
		selected_uid = -1
	if hover_owner != "" and _resolve(hover_owner, hover_uid) == null:
		hover_owner = ""
		hover_uid = -1
	if selected_owner == "" or selected_uid < 0:
		last_click_uid = -1


# ---------------------------------------------------------------------------
# 鼠标与键盘输入
# ---------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if state == null:
		return
	if event is InputEventMouseMotion:
		mouse_pos = event.position
		_on_mouse_move()
		accept_event()
	elif event is InputEventMouseButton:
		mouse_pos = event.position
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_on_press(mouse_pos)
			else:
				_on_release(mouse_pos)
			accept_event()
		elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			_on_right_click()
			accept_event()


func _on_mouse_move() -> void:
	if not overlay_stack.is_empty():
		_update_overlay_hover()
		_update_cursor()
		return
	if resize_mode != "":
		_apply_resize(mouse_pos)
		hover_btn = ""
		hover_owner = ""
		hover_uid = -1
		return
	resize_hover = _resize_hit(mouse_pos)
	_update_cursor()
	if resize_hover != "":
		hover_btn = ""
		hover_owner = ""
		hover_uid = -1
		return
	if not view_pan.is_empty():
		var pan_owner: String = str(view_pan["owner"])
		var pan_start: Vector2 = view_pan["start"]
		var pan_base: Vector2 = view_pan["offset"]
		view_offsets[pan_owner] = pan_base + (mouse_pos - pan_start)
		hover_btn = ""
		hover_owner = ""
		hover_uid = -1
		return
	if DRAG_ENABLED and not press.is_empty():
		var uid: int = int(press["uid"])
		var owner: String = str(press["owner"])
		if owner == _human_turn_owner() and _can_player_drag():
			var start: Vector2 = press["start"]
			if not dragging and mouse_pos.distance_to(start) > 7.0:
				dragging = true
				selected_owner = owner
				selected_uid = uid
				press["uid"] = uid
				_update_cursor()
		if dragging:
			hover_btn = ""
			hover_owner = ""
			hover_uid = -1
			return
	_update_hover_btn(hot)
	_update_cursor()
	if hover_btn != "":
		hover_owner = ""
		hover_uid = -1
		return
	var hit: Dictionary = _node_at(mouse_pos)
	if hit.is_empty():
		hover_owner = ""
		hover_uid = -1
	else:
		hover_owner = str(hit["owner"])
		hover_uid = int(hit["uid"])


func _update_hover_btn(table: Dictionary) -> void:
	hover_btn = ""
	for key in table.keys():
		var r: Rect2 = table[key]
		if r.has_point(mouse_pos):
			hover_btn = str(key)
			return


func _update_overlay_hover() -> void:
	hover_owner = ""
	hover_uid = -1
	_update_hover_btn(hot_over)


func _on_press(pos: Vector2) -> void:
	if not overlay_stack.is_empty():
		for key in hot_over.keys():
			if (hot_over[key] as Rect2).has_point(pos):
				_press_overlay(str(key))
				return
		var top: String = str(overlay_stack.back())
		if not ov_panel.has_point(pos) and (top == "rules" or top == "codex"):
			overlay_stack.pop_back()
		return
	# 手牌区左右边框 / 上下手牌区中线：拖拽调整布局。
	var rmode: String = _resize_hit(pos)
	if rmode != "":
		_begin_resize(rmode, pos)
		return
	# 点击卡牌检视区内部不解除当前卡牌检视。
	if _inspect_rect().has_point(pos):
		press = {}
		dragging = false
		view_pan = {}
		return
	press = {}
	dragging = false
	view_pan = {}
	for key in hot.keys():
		if (hot[key] as Rect2).has_point(pos):
			_on_hot(str(key))
			return
	var hit: Dictionary = _node_at(pos)
	if hit.is_empty():
		selected_owner = ""
		selected_uid = -1
		last_click_uid = -1
		var zone_owner: String = _zone_at(pos)
		if zone_owner != "":
			view_pan = {"owner": zone_owner, "start": pos, "offset": _view_offset(zone_owner)}
		return
	var owner: String = str(hit["owner"])
	var uid: int = int(hit["uid"])
	if owner == _human_turn_owner() and not busy and overlay_stack.is_empty():
		var v: Dictionary = _vis_of(owner, uid)
		var center: Vector2 = v.get("pos", pos)
		press = {"owner": owner, "uid": uid, "start": pos, "offset": pos - center}
	else:
		_click_select(owner, uid)


func _on_release(pos: Vector2) -> void:
	if resize_mode != "":
		resize_mode = ""
		resize_anchor = {}
		resize_hover = _resize_hit(pos)
		_update_cursor()
		return
	if not overlay_stack.is_empty():
		press = {}
		dragging = false
		view_pan = {}
		return
	if not view_pan.is_empty():
		view_pan = {}
		return
	if press.is_empty():
		return
	var uid: int = int(press["uid"])
	var owner: String = str(press["owner"])
	var was_drag: bool = dragging
	var start: Vector2 = press["start"]
	var drag_target: Dictionary = _drag_target_at(pos) if was_drag else {}
	press = {}
	dragging = false
	if was_drag:
		_update_cursor()
		if DRAG_ENABLED and owner == _human_turn_owner() and _can_player_drag():
			var kind: String = str(drag_target.get("kind", ""))
			if kind == "swap":
				var a: TreeNode = _resolve(owner, uid)
				var b: TreeNode = _resolve(owner, int(drag_target["uid"]))
				if a != null and b != null:
					_try_swap(a, b)
			elif kind == "attach":
				var moved: TreeNode = _resolve(owner, uid)
				var parent: TreeNode = _resolve(owner, int(drag_target["parent_uid"]))
				if moved != null and parent != null:
					_try_attach(moved, parent, str(drag_target["side"]), str(drag_target.get("label", "参数")))
		return
	if pos.distance_to(start) > 9.0:
		return
	_click_select(owner, uid)


func _click_select(owner: String, uid: int) -> void:
	var now: float = time
	var is_double: bool = last_click_uid == uid and (now - last_click_time) < 0.38
	selected_owner = owner
	selected_uid = uid
	last_click_time = now
	last_click_uid = uid
	if is_double:
		last_click_uid = -1
		if owner == _human_turn_owner():
			_try_play_selected()


func _on_right_click() -> void:
	if not overlay_stack.is_empty():
		return
	press = {}
	dragging = false
	_update_cursor()
	view_pan = {}
	selected_owner = ""
	selected_uid = -1
	last_click_uid = -1


func _unhandled_key_input(event: InputEvent) -> void:
	if state == null:
		return
	if not (event is InputEventKey):
		return
	if not event.pressed or event.echo:
		return
	var kc: int = event.keycode
	if not overlay_stack.is_empty():
		_key_in_overlay(kc)
		get_viewport().set_input_as_handled()
		return
	match kc:
		KEY_F1:
			_clear_transient()
			overlay_stack.append("rules")
		KEY_F2:
			_clear_transient()
			overlay_stack.append("codex")
		KEY_ESCAPE:
			if dragging or not press.is_empty() or not view_pan.is_empty():
				press = {}
				dragging = false
				_update_cursor()
				view_pan = {}
			elif selected_uid >= 0:
				selected_owner = ""
				selected_uid = -1
				last_click_uid = -1
		KEY_SPACE:
			_end_player_turn()
		KEY_ENTER, KEY_KP_ENTER:
			_try_play_selected()
		KEY_Q:
			_try_rotate_selected("right")
		KEY_E:
			_try_rotate_selected("left")
		_:
			return
	get_viewport().set_input_as_handled()


func _key_in_overlay(kc: int) -> void:
	var top: String = str(overlay_stack.back())
	var accept: bool = kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_SPACE
	if top == "result":
		if kc == KEY_ESCAPE:
			overlay_stack.pop_back()
		elif accept:
			_press_overlay("ov_again")
		elif kc == KEY_F1:
			overlay_stack.append("rules")
		elif kc == KEY_F2:
			overlay_stack.append("codex")
	elif top == "confirm":
		if kc == KEY_ESCAPE:
			overlay_stack.pop_back()
	elif top == "char":
		if kc == KEY_ESCAPE:
			_close_char_editor(false)
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER:
			_close_char_editor(true)
	elif top == "rules" or top == "codex":
		if kc == KEY_ESCAPE or accept:
			overlay_stack.pop_back()
		elif kc == KEY_F1 and top != "rules":
			overlay_stack.append("rules")
		elif kc == KEY_F2 and top != "codex":
			overlay_stack.append("codex")


func _on_hot(key: String) -> void:
	match key:
		"rules":
			_clear_transient()
			overlay_stack.append("rules")
		"codex":
			_clear_transient()
			overlay_stack.append("codex")
		"restart":
			_clear_transient()
			overlay_stack.append("confirm")
		"play":
			_try_play_selected()
		"rot_right":
			_try_rotate_selected("right")
		"rot_left":
			_try_rotate_selected("left")
		"end_turn":
			_end_player_turn()
		"reset_view_enemy", "reset_view_player":
			var owner: String = key.trim_prefix("reset_view_")
			view_offsets[owner] = Vector2.ZERO
			_say("已回到默认视图", UIKit.c("cyan") if owner == "player" else UIKit.c("coral"), 1.0)
		"char_player", "char_enemy":
			_open_char_editor(key.trim_prefix("char_"))


## 立即以指定规则模式重开对局（规则模式只能从「重开」弹窗切换）。
func _restart_with_mode(mode: String) -> void:
	var target: String = GameState.normalize_mode(mode)
	var changed: bool = target != rule_mode
	rule_mode = target
	_start_new_game()
	if rule_mode == GameState.MODE_MODULO:
		if changed:
			_say("已切换到取模模式 · 伤害与治疗按血量上限取模，伤害余数为 0 击破", UIKit.c("violet"), 2.2)
		else:
			_say("已按取模模式重开 · 伤害与治疗按血量上限取模", UIKit.c("violet"), 2.0)
	else:
		if changed:
			_say("已切换到有限模式 · 生命降至 0 落败", UIKit.c("cyan"), 2.0)
		else:
			_say("已按有限模式重开 · 生命降至 0 落败", UIKit.c("cyan"), 2.0)


func _press_overlay(key: String) -> void:
	match key:
		"ov_close":
			if not overlay_stack.is_empty():
				var top: String = str(overlay_stack.back())
				if top == "rules" or top == "codex" or top == "confirm":
					overlay_stack.pop_back()
		"ov_codex":
			overlay_stack.append("codex")
		"ov_rules":
			overlay_stack.append("rules")
		"ov_again":
			_start_new_game()
		"ov_dismiss":
			if not overlay_stack.is_empty():
				overlay_stack.pop_back()
		"ov_cancel":
			if not overlay_stack.is_empty() and str(overlay_stack.back()) == "confirm":
				overlay_stack.pop_back()
		"ov_restart_standard":
			_restart_with_mode(GameState.MODE_STANDARD)
		"ov_restart_modulo":
			_restart_with_mode(GameState.MODE_MODULO)
		"ov_char_cancel":
			_close_char_editor(false)
		"ov_char_apply":
			_close_char_editor(true)
		_:
			if key.begins_with("ov_char_"):
				_char_editor_control(key)


# ---------------------------------------------------------------------------
# 玩家操作
# ---------------------------------------------------------------------------

func _mark_dirty() -> void:
	_flash_cleanup()
	_refresh_logic()


func _flash_cleanup() -> void:
	_validate_selection()


func _flash_node(key: String) -> void:
	node_flash[key] = 0.45


func _actor_prefix(who: String) -> String:
	return "你" if who == "player" else "对手"


func _try_play_selected() -> void:
	if not overlay_stack.is_empty() or busy or state.winner != "":
		return
	var who: String = _human_turn_owner()
	if who == "":
		if _is_ai(state.active):
			_say("当前行动方由人机控制，正在自动行动" if state.active == "player" else "现在是对方（人机）的回合", UIKit.c("amber"))
		else:
			_say("现在是对方的回合", UIKit.c("amber"))
		return
	var node: TreeNode = _selected_active_node()
	if node == null:
		_say("先选中一张你的手牌" if who == "player" else "先选中一张对手手牌", UIKit.c("amber"))
		return
	var key: String = _nkey(who, node.uid)
	var check: Dictionary = state.can_play_node(who, node)
	if not bool(check["ok"]):
		_say(str(check.get("reason", "无法打出")), UIKit.c("coral"))
		_flash_node(key)
		return
	var uid: int = node.uid
	var card_id: String = node.card_id
	var center: Vector2 = _node_pos(who, uid)
	var prev_res: Dictionary = previews.get(key, state.evaluate_node(node))
	var arg_keys: Array = []
	if node.left != null:
		arg_keys.append(_nkey(who, node.left.uid))
	if node.right != null:
		arg_keys.append(_nkey(who, node.right.uid))
	var res: Dictionary = state.play_card(who, node)
	if not bool(res["ok"]):
		_say(str(res.get("reason", "无法打出")), UIKit.c("coral"))
		return
	if selected_owner == who and selected_uid == uid:
		selected_owner = ""
		selected_uid = -1
		last_click_uid = -1
	press = {}
	dragging = false
	_emit_play_fx(who, card_id, center, arg_keys, res, prev_res)
	_log_play(who, card_id, res)
	_mark_dirty()
	if state.winner != "":
		_on_game_end()


func _try_rotate_selected(dir: String) -> void:
	if not overlay_stack.is_empty() or busy or state.winner != "":
		return
	var who: String = _human_turn_owner()
	if who == "":
		if _is_ai(state.active):
			_say("当前行动方由人机控制，正在自动行动" if state.active == "player" else "现在是对方（人机）的回合", UIKit.c("amber"))
		else:
			_say("现在是对方的回合", UIKit.c("amber"))
		return
	var node: TreeNode = _selected_active_node()
	if node == null:
		_say("先选中一张你的手牌" if who == "player" else "先选中一张对手手牌", UIKit.c("amber"))
		return
	var key: String = _nkey(who, node.uid)
	var check: Dictionary = state.can_rotate(who, node, dir)
	if not bool(check["ok"]):
		_say(str(check.get("reason", "无法旋转")), UIKit.c("coral"))
		return
	var uid: int = node.uid
	var pivot: TreeNode = node.left if dir == "right" else node.right
	var pivot_uid: int = pivot.uid if pivot != null else -1
	var center: Vector2 = _node_pos(who, uid)
	var dir_cn: String = "右旋" if dir == "right" else "左旋"
	var node_name: String = CardDB.card_name(node.card_id)
	var pivot_name: String = CardDB.card_name(pivot.card_id) if pivot != null else ""
	var res: Dictionary = state.rotate(who, node, dir)
	if not bool(res["ok"]):
		_say(str(res.get("reason", "旋转失败")), UIKit.c("coral"))
		return
	_flash_node(key)
	if pivot_uid >= 0:
		_flash_node(_nkey(who, pivot_uid))
	var col: Color = UIKit.c("amber") if dir == "right" else UIKit.c("cyan")
	rings.append({"pos": center, "color": col, "r0": 26.0, "r1": 96.0, "t": 0.0, "dur": 0.42})
	_push_float("体力 -1", center + Vector2(0.0, -74.0), UIKit.c("amber"), 14, 0.85)
	var accent: Color = UIKit.c("cyan") if who == "player" else UIKit.c("coral")
	_log("%s%s「%s」：%s 上升为根，「%s」下移 · 体力 -1。" % [_actor_prefix(who), dir_cn, node_name, pivot_name, node_name], accent)
	_say("%s「%s」完成 · 体力 -1" % [dir_cn, node_name], UIKit.c("amber"), 1.4)
	_mark_dirty()


func _try_swap(a: TreeNode, b: TreeNode) -> void:
	if not overlay_stack.is_empty() or busy or state.winner != "":
		return
	var who: String = _human_turn_owner()
	if who == "":
		if _is_ai(state.active):
			_say("当前行动方由人机控制，正在自动行动" if state.active == "player" else "现在是对方（人机）的回合", UIKit.c("amber"))
		else:
			_say("现在是对方的回合", UIKit.c("amber"))
		return
	var ua: int = a.uid
	var ub: int = b.uid
	var na: String = CardDB.card_name(a.card_id)
	var nb: String = CardDB.card_name(b.card_id)
	var check: Dictionary = state.can_swap(who, a, b)
	if not bool(check["ok"]):
		_say(str(check.get("reason", "无法交换")), UIKit.c("coral"))
		return
	var pos_a: Vector2 = _node_pos(who, ua)
	var pos_b: Vector2 = _node_pos(who, ub)
	var mid: Vector2 = pos_a.lerp(pos_b, 0.5)
	var res: Dictionary = state.swap_cards(who, a, b)
	if not bool(res["ok"]):
		_say(str(res.get("reason", "交换失败")), UIKit.c("coral"))
		return
	_flash_node(_nkey(who, ua))
	_flash_node(_nkey(who, ub))
	rings.append({"pos": mid, "color": UIKit.c("amber"), "r0": 24.0, "r1": 112.0, "t": 0.0, "dur": 0.42})
	_push_float("交换 %s ↔ %s（含子树） · 体力 -%d" % [na, nb, GameState.DRAG_COST], mid + Vector2(0.0, -62.0), UIKit.c("amber"), 14, 0.95)
	var accent: Color = UIKit.c("cyan") if who == "player" else UIKit.c("coral")
	_log("%s拖拽交换了两棵子树：「%s」↔「%s」 · 体力 -%d（各自携带全部参数）。" % [_actor_prefix(who), na, nb, GameState.DRAG_COST], accent)
	_say("已交换子树 %s ↔ %s · 体力 -%d" % [na, nb, GameState.DRAG_COST], UIKit.c("amber"), 1.5)
	_mark_dirty()


func _try_attach(node: TreeNode, parent: TreeNode, side: String, label: String) -> void:
	if not overlay_stack.is_empty() or busy or state.winner != "":
		return
	var who: String = _human_turn_owner()
	if who == "":
		if _is_ai(state.active):
			_say("当前行动方由人机控制，正在自动行动" if state.active == "player" else "现在是对方（人机）的回合", UIKit.c("amber"))
		else:
			_say("现在是对方的回合", UIKit.c("amber"))
		return
	var node_uid: int = node.uid
	var parent_uid: int = parent.uid
	var node_name: String = CardDB.card_name(node.card_id)
	var parent_name: String = CardDB.card_name(parent.card_id)
	var check: Dictionary = state.can_attach(who, node, parent, side)
	if not bool(check["ok"]):
		_say(str(check.get("reason", "无法补参数")), UIKit.c("coral"))
		return
	var target_pos: Vector2 = _node_pos(who, parent_uid)
	var res: Dictionary = state.attach_card(who, node, parent, side)
	if not bool(res["ok"]):
		_say(str(res.get("reason", "补参数失败")), UIKit.c("coral"))
		return
	_flash_node(_nkey(who, node_uid))
	_flash_node(_nkey(who, parent_uid))
	rings.append({"pos": target_pos, "color": UIKit.c("amber"), "r0": 24.0, "r1": 112.0, "t": 0.0, "dur": 0.42})
	_push_float("补为%s · 体力 -%d" % [label, GameState.DRAG_COST], target_pos + Vector2(0.0, -66.0), UIKit.c("amber"), 14, 0.95)
	var accent: Color = UIKit.c("cyan") if who == "player" else UIKit.c("coral")
	_log("%s把「%s」连同子树拖到「%s」的%s位 · 体力 -%d（原位置变成缺参数）。" % [_actor_prefix(who), node_name, parent_name, label, GameState.DRAG_COST], accent)
	_say("「%s」补为「%s」的%s · 体力 -%d" % [node_name, parent_name, label, GameState.DRAG_COST], UIKit.c("amber"), 1.6)
	_mark_dirty()


# ---------------------------------------------------------------------------
# 回合流转与 AI 调度（玩家 / 人机可分别设置给任意一方）
# ---------------------------------------------------------------------------

## 结束当前手动方的回合，推进到对手回合；对手若由人机控制会自动行动，否则交还玩家操作。
func _end_player_turn() -> void:
	if busy or state == null or state.winner != "" or overlay_stack.size() > 0:
		return
	var who: String = _human_turn_owner()
	if who == "":
		return
	busy = true
	ai_token += 1
	var tok: int = ai_token
	var ep: int = epoch
	_clear_transient()
	selected_owner = ""
	selected_uid = -1
	var accent: Color = UIKit.c("cyan") if who == "player" else UIKit.c("coral")
	if who == "player":
		_log("你结束了回合。", accent)
	else:
		_log("对手（由你操作）结束了回合。", accent)
	_advance_after_human(ep, tok, who)


func _advance_after_human(ep: int, tok: int, who: String) -> void:
	await _sleep(0.32)
	if ep != epoch or tok != ai_token:
		return
	_advance_turn(ep, tok, who)


func _sleep(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


## 是否还有未播完的瞬时动画（飘字、残影、光环、火花、排队事件、卡面闪烁、震动）。
func _has_pending_fx() -> bool:
	if not fx_queue.is_empty() or not ghosts.is_empty() or not floats.is_empty() or not rings.is_empty() or not sparks.is_empty():
		return true
	if not node_flash.is_empty():
		return true
	for owner in OWNERS:
		if float(shake.get(owner, 0.0)) > 0.001 or float(hit_flash.get(owner, 0.0)) > 0.001:
			return true
	return false


## 等待上一轮 / 上一步的动画播放完；返回 false 表示对局已重开（epoch 变化）。
func _wait_fx_idle(ep: int) -> bool:
	while ep == epoch and _has_pending_fx():
		await get_tree().process_frame
	return ep == epoch


## AI 协程是否仍有效：对局未重开、令牌未被替换、仍是同一方的 AI 回合。
func _ai_alive(ep: int, tok: int, who: String) -> bool:
	if ep != epoch or tok != ai_token or state == null:
		return false
	return state.active == who and state.get_player(who).is_ai


## 推进到下一方回合并开始它：人机方立即进入自动行动循环，玩家方则交还操作。
func _advance_turn(ep: int, tok: int, finished_who: String) -> void:
	if ep != epoch or tok != ai_token or state == null or state.winner != "":
		return
	var next_who: String = state.opponent_of(finished_who)
	var info: Dictionary = state.begin_turn(next_who)
	_log_turn_start(next_who, info)
	_fx_turn_start(next_who, info)
	_mark_dirty()
	if state.get_player(next_who).is_ai:
		_run_ai_turn(ep, tok, next_who, false)
	else:
		busy = false
		if next_who == "player":
			_say("第 %d 回合 · 你的回合" % state.round_number, UIKit.c("cyan"), 1.5)
		else:
			_say("对手回合 · 由你操作", UIKit.c("coral"), 1.5)


## 人机行动循环。begin_first=true 表示调用方尚未执行 begin_turn（目前开局由 new_game 已开始回合，故传入 false）。
func _run_ai_turn(ep: int, tok: int, who: String, begin_first: bool) -> void:
	busy = true
	await _sleep(0.32)
	if not _ai_alive(ep, tok, who):
		return
	if begin_first:
		var info: Dictionary = state.begin_turn(who)
		_log_turn_start(who, info)
		_fx_turn_start(who, info)
		_mark_dirty()
		await _sleep(0.62)
		if not _ai_alive(ep, tok, who):
			return
	var guard: int = 0
	while state.winner == "" and state.active == who and state.get_player(who).is_ai and guard < 32:
		guard += 1
		# 默认使用带爆发估测的最优解模式；改回 MODE_HEURISTIC 即退回纯启发式。
		var ai_mode: String = AIController.MODE_OPTIMAL
		if ai_mode == AIController.MODE_OPTIMAL:
			# 最优解搜索会同步阻塞主线程；先等上一轮 / 上一步的动画播完，避免动画定格或特效排队堆积。
			if not await _wait_fx_idle(ep):
				return
			if not _ai_alive(ep, tok, who):
				return
		var act: Dictionary = AIController.plan_next(state, who, 2, ai_mode)
		var at: String = str(act.get("type", "end"))
		if at == "end":
			break
		await _sleep(0.2 if ai_mode == AIController.MODE_OPTIMAL else (0.5 if at == "play" else 0.36))
		if not _ai_alive(ep, tok, who):
			return
		if state.winner != "" or state.active != who:
			break
		_apply_ai_action(who, act)
		if state.winner != "":
			break
		await _sleep(0.05 if ai_mode == AIController.MODE_OPTIMAL else 0.26)
		if not _ai_alive(ep, tok, who):
			return
	if not _ai_alive(ep, tok, who):
		return
	if state.winner != "":
		_on_game_end()
		return
	await _sleep(0.45)
	if ep != epoch or tok != ai_token:
		return
	_advance_turn(ep, tok, who)


func _apply_ai_action(who: String, act: Dictionary) -> void:
	var p: PlayerState = state.get_player(who)
	var actor: String = _actor_prefix(who)
	var accent: Color = UIKit.c("cyan") if who == "player" else UIKit.c("coral")
	var at: String = str(act.get("type", ""))
	if at == "play":
		var node: TreeNode = act["node"]
		if node == null or not p.contains_node(node):
			return
		var uid: int = node.uid
		var card_id: String = node.card_id
		var center: Vector2 = _node_pos(who, uid)
		var key: String = _nkey(who, uid)
		var prev_res: Dictionary = previews.get(key, state.evaluate_node(node))
		var arg_keys: Array = []
		if node.left != null:
			arg_keys.append(_nkey(who, node.left.uid))
		if node.right != null:
			arg_keys.append(_nkey(who, node.right.uid))
		var res: Dictionary = state.play_card(who, node)
		if not bool(res["ok"]):
			_log("%s行动失败：%s" % [actor, str(res.get("reason", ""))], UIKit.c("muted"))
			return
		_emit_play_fx(who, card_id, center, arg_keys, res, prev_res)
		_log_play(who, card_id, res)
		_mark_dirty()
	elif at == "rotate":
		var node2: TreeNode = act["node"]
		var dir: String = str(act["dir"])
		if node2 == null or not p.contains_node(node2):
			return
		var uid2: int = node2.uid
		var center2: Vector2 = _node_pos(who, uid2)
		var pivot: TreeNode = node2.left if dir == "right" else node2.right
		var pivot_uid: int = pivot.uid if pivot != null else -1
		var nm: String = CardDB.card_name(node2.card_id)
		var dir_cn: String = "右旋" if dir == "right" else "左旋"
		var res2: Dictionary = state.rotate(who, node2, dir)
		if not bool(res2["ok"]):
			return
		_flash_node(_nkey(who, uid2))
		if pivot_uid >= 0:
			_flash_node(_nkey(who, pivot_uid))
		rings.append({"pos": center2, "color": UIKit.c("amber") if dir == "right" else UIKit.c("cyan"), "r0": 24.0, "r1": 92.0, "t": 0.0, "dur": 0.42})
		_push_float("体力 -1", center2 + Vector2(0.0, -70.0), UIKit.c("amber"), 13, 0.8)
		_log("%s%s手牌：以「%s」为中心%s（消耗 1 体力）。" % [actor, dir_cn, nm, dir_cn], accent)
		_mark_dirty()
	elif at == "swap":
		var a: TreeNode = act["a"]
		var b: TreeNode = act["b"]
		if a == null or b == null or not p.contains_node(a) or not p.contains_node(b):
			return
		var na: String = CardDB.card_name(a.card_id)
		var nb: String = CardDB.card_name(b.card_id)
		var mid: Vector2 = _node_pos(who, a.uid).lerp(_node_pos(who, b.uid), 0.5)
		var res3: Dictionary = state.swap_cards(who, a, b)
		if not bool(res3["ok"]):
			return
		_flash_node(_nkey(who, a.uid))
		_flash_node(_nkey(who, b.uid))
		rings.append({"pos": mid, "color": UIKit.c("amber"), "r0": 26.0, "r1": 112.0, "t": 0.0, "dur": 0.42})
		_push_float("交换 %s ↔ %s（含子树） · 体力 -%d" % [na, nb, GameState.DRAG_COST], mid + Vector2(0.0, -58.0), UIKit.c("amber"), 13, 0.95)
		_log("%s拖拽交换了两棵子树：「%s」↔「%s」（消耗 %d 体力）。" % [actor, na, nb, GameState.DRAG_COST], accent)
		_mark_dirty()
	elif at == "attach":
		var moved: TreeNode = act["node"]
		var parent: TreeNode = act["parent"]
		var side: String = str(act.get("side", "left"))
		if moved == null or parent == null or not p.contains_node(moved) or not p.contains_node(parent):
			return
		var moved_uid: int = moved.uid
		var parent_uid: int = parent.uid
		var moved_name: String = CardDB.card_name(moved.card_id)
		var parent_name: String = CardDB.card_name(parent.card_id)
		var slot_label: String = "左参数" if side == "left" else "右参数"
		if CardDB.get_arity(parent.card_id) != CardDB.ARITY_BOTH:
			slot_label = "参数"
		var target_pos: Vector2 = _node_pos(who, parent_uid)
		var res4: Dictionary = state.attach_card(who, moved, parent, side)
		if not bool(res4["ok"]):
			return
		_flash_node(_nkey(who, moved_uid))
		_flash_node(_nkey(who, parent_uid))
		rings.append({"pos": target_pos, "color": UIKit.c("amber"), "r0": 26.0, "r1": 112.0, "t": 0.0, "dur": 0.42})
		_push_float("补为%s · 体力 -%d" % [slot_label, GameState.DRAG_COST], target_pos + Vector2(0.0, -62.0), UIKit.c("amber"), 13, 0.95)
		_log("%s把「%s」连同子树拖到「%s」的%s位（消耗 %d 体力）。" % [actor, moved_name, parent_name, slot_label, GameState.DRAG_COST], accent)
		_mark_dirty()


func _on_game_end() -> void:
	busy = false
	_clear_transient()
	_validate_selection()
	dirty = true
	_refresh_logic()
	var ep: int = epoch
	if state.winner == "player":
		_log("对手生命归零，你赢得了对局！", UIKit.c("green"))
		_say("胜利！", UIKit.c("green"), 1.3)
	else:
		_log("你的生命归零，对手获胜。", UIKit.c("coral"))
		_say("败北……", UIKit.c("coral"), 1.3)
	_show_result_later(ep)


func _show_result_later(ep: int) -> void:
	await _sleep(1.0)
	if ep != epoch or state.winner == "":
		return
	if not overlay_stack.has("result"):
		overlay_stack.append("result")


func _log_turn_start(who: String, info: Dictionary) -> void:
	var subject: String = "你" if who == "player" else "对手"
	var accent: Color = UIKit.c("player") if who == "player" else UIKit.c("enemy")
	if who == "player":
		_log("—— 第 %d 回合 · 你的回合 ——" % state.round_number, accent)
	else:
		_log("—— 对手回合 ——", accent)
	var drawn: Array = info.get("drawn", [])
	var names: Array = []
	for c in drawn:
		names.append(CardDB.card_name(str(c)))
	if drawn.is_empty():
		_log("%s没有抽到新牌（手牌已满或牌堆耗尽）。" % subject, UIKit.c("sub"))
	else:
		_log("%s抽到：%s。" % [subject, "、".join(names)], UIKit.c("sub"))
	_log("%s护甲清零，体力回满至 %d。" % [subject, state.get_player(who).max_stamina], UIKit.c("muted"))


func _fx_turn_start(who: String, info: Dictionary) -> void:
	var accent: Color = UIKit.c("cyan") if who == "player" else UIKit.c("coral")
	var anchor: Vector2 = _anchor(who)
	var drawn: Array = info.get("drawn", [])
	if not drawn.is_empty():
		_push_float("回合开始 · 抽 %d 张" % drawn.size(), anchor + Vector2(0.0, -8.0), accent, 15, 1.15)
		rings.append({"pos": anchor + Vector2(20.0, 0.0), "color": accent, "r0": 12.0, "r1": 52.0, "t": 0.0, "dur": 0.5})


# ---------------------------------------------------------------------------
# 出牌日志与特效队列
# ---------------------------------------------------------------------------

func _log_play(who: String, card_id: String, res: Dictionary) -> void:
	var subject: String = "你" if who == "player" else "对手"
	var accent: Color = UIKit.c("player") if who == "player" else UIKit.c("enemy")
	var summary: String = _ops_summary(res.get("ops", []))
	if summary == "":
		summary = "无效果"
	_log("%s打出「%s」→ %s。" % [subject, CardDB.card_name(card_id), summary], accent)
	for ev in res["events"]:
		var et: String = str(ev["type"])
		match et:
			"damage":
				var tgt: String = "对手" if str(ev["target"]) == "enemy" else "你"
				var loss: int = int(ev["hp_loss"])
				var blocked: int = int(ev["blocked"])
				if bool(ev.get("modulo", false)):
					var old_hp: int = int(ev.get("old_hp", 0))
					var new_hp: int = int(ev["target_hp"])
					var mod_hp: int = int(ev.get("max_hp", 1))
					var eff: int = int(ev.get("effective", 0))
					var wraps: int = int(ev.get("wraps", 0))
					var blk_s: String = "护甲挡下 %d，" % blocked if blocked > 0 else ""
					if bool(ev.get("lethal", false)):
						_log("%s受到 %d 点伤害（%s对上限 %d 取模，生命 %d ≡ 0），击中归零点，击破！" % [tgt, eff, blk_s, mod_hp, old_hp], UIKit.c("coral"))
					elif wraps > 0:
						_log("%s受到 %d 点伤害（%s溢出伤害按上限 %d 取模，绕回 %d 圈），生命 %d → %d。" % [tgt, eff, blk_s, mod_hp, wraps, old_hp, new_hp], UIKit.c("violet"))
					elif eff > 0:
						_log("%s受到 %d 点伤害（%s生命 %d → %d，对上限 %d 取模）。" % [tgt, eff, blk_s, old_hp, new_hp, mod_hp], UIKit.c("coral"))
					elif blocked > 0:
						_log("%s的护甲挡下了全部 %d 点伤害。" % [tgt, blocked], UIKit.c("teal"))
				elif loss > 0 and blocked > 0:
					_log("%s受到 %d 点伤害（护甲挡下 %d，生命降至 %d）。" % [tgt, loss, blocked, int(ev["target_hp"])], UIKit.c("coral"))
				elif loss > 0:
					_log("%s受到 %d 点伤害（生命降至 %d）。" % [tgt, loss, int(ev["target_hp"])], UIKit.c("coral"))
				elif blocked > 0:
					_log("%s的护甲挡下了全部 %d 点伤害。" % [tgt, blocked], UIKit.c("teal"))
			"block":
				_log("%s获得 %d 点护甲（当前 %d）。" % [subject, int(ev["amount"]), int(ev["block"])], UIKit.c("teal"))
			"heal":
				var healed: int = int(ev["amount"])
				if bool(ev.get("modulo", false)):
					var old_hp_h: int = int(ev.get("old_hp", 0))
					var new_hp_h: int = int(ev["hp"])
					var mod_h: int = int(ev.get("max_hp", 1))
					var raw_h: int = int(ev.get("raw", 0))
					var wraps_h: int = int(ev.get("wraps", 0))
					if wraps_h > 0:
						_log("%s回复 %d 点生命（溢出治疗按上限 %d 取模，绕回 %d 圈），生命 %d → %d。" % [subject, raw_h, mod_h, wraps_h, old_hp_h, new_hp_h], UIKit.c("violet"))
					elif raw_h > 0:
						_log("%s回复 %d 点生命（生命 %d → %d，对上限 %d 取模）。" % [subject, raw_h, old_hp_h, new_hp_h, mod_h], UIKit.c("green"))
					else:
						_log("%s没有恢复生命。" % subject, UIKit.c("muted"))
				elif healed > 0:
					_log("%s回复 %d 点生命（当前 %d）。" % [subject, healed, int(ev["hp"])], UIKit.c("green"))
				else:
					_log("%s的生命已满，治疗没有生效。" % subject, UIKit.c("muted"))
			"draw":
				var cards: Array = ev["cards"]
				if cards.is_empty():
					_log("%s没有抽到牌（手牌已满或牌堆耗尽）。" % subject, UIKit.c("muted"))
				else:
					var cn: Array = []
					for c in cards:
						cn.append(CardDB.card_name(str(c)))
					_log("%s抽到：%s。" % [subject, "、".join(cn)], UIKit.c("cyan"))
			"stamina":
				var gain: int = int(ev["amount"])
				if gain > 0:
					_log("%s回复 %d 点体力（当前 %d）。" % [subject, gain, int(ev["stamina"])], UIKit.c("amber"))
				else:
					_log("%s的体力已满。" % subject, UIKit.c("muted"))
func _emit_play_fx(who: String, card_id: String, from_pos: Vector2, arg_keys: Array, res: Dictionary, preview_res: Dictionary) -> void:
	var col: Color = CardDB.get_color(card_id)
	var to: Vector2 = _anchor(who) + Vector2(0.0, -8.0)
	ghosts.append({"card_id": card_id, "from": from_pos, "to": to, "t": 0.0, "dur": 0.62, "preview": preview_res})
	rings.append({"pos": from_pos, "color": col, "r0": 20.0, "r1": 98.0, "t": 0.0, "dur": 0.46})
	for k in arg_keys:
		_flash_node(str(k))
	var idx: int = 0
	for ev in res["events"]:
		var et: String = str(ev["type"])
		match et:
			"damage":
				fx_queue.append({
					"kind": "damage", "delay": 0.1 + 0.13 * float(idx),
					"target": str(ev["target"]), "raw": int(ev["raw"]),
					"blocked": int(ev["blocked"]), "hp_loss": int(ev["hp_loss"]),
					"modulo": bool(ev.get("modulo", false)), "lethal": bool(ev.get("lethal", false)),
					"old_hp": int(ev.get("old_hp", 0)), "wraps": int(ev.get("wraps", 0)),
					"max_hp": int(ev.get("max_hp", 0)),
				})
				idx += 1
			"block":
				fx_queue.append({"kind": "block", "delay": 0.1 + 0.13 * float(idx), "who": str(ev["who"]), "amount": int(ev["amount"])})
				idx += 1
			"heal":
				fx_queue.append({
					"kind": "heal", "delay": 0.1 + 0.13 * float(idx), "who": str(ev["who"]), "amount": int(ev["amount"]),
					"raw": int(ev.get("raw", 0)), "old_hp": int(ev.get("old_hp", 0)), "max_hp": int(ev.get("max_hp", 0)),
					"wraps": int(ev.get("wraps", 0)), "modulo": bool(ev.get("modulo", false)),
				})
				idx += 1
			"draw":
				fx_queue.append({"kind": "draw", "delay": 0.1 + 0.13 * float(idx), "who": str(ev["who"]), "cards": ev["cards"]})
				idx += 1
			"stamina":
				fx_queue.append({"kind": "stamina", "delay": 0.1 + 0.13 * float(idx), "who": str(ev["who"]), "amount": int(ev["amount"])})
				idx += 1


func _push_float(text: String, pos: Vector2, color: Color, size: int = 16, dur: float = 0.95) -> void:
	floats.append({
		"text": text,
		"pos": pos + Vector2(randf_range(-10.0, 10.0), randf_range(-4.0, 4.0)),
		"color": color, "t": 0.0, "dur": dur, "size": size,
	})


func _spawn_sparks(pos: Vector2, color: Color, count: int) -> void:
	for i in range(count):
		var ang: float = randf_range(0.0, TAU)
		var speed: float = randf_range(90.0, 330.0)
		sparks.append({
			"pos": pos + Vector2(randf_range(-6.0, 6.0), randf_range(-6.0, 6.0)),
			"vel": Vector2(cos(ang), sin(ang) * 0.8 - 0.35) * speed,
			"color": color, "t": 0.0, "dur": randf_range(0.36, 0.66),
			"size": randf_range(1.8, 4.0),
		})


func _fire_fx(fx: Dictionary) -> void:
	var kind: String = str(fx.get("kind", ""))
	match kind:
		"damage":
			var target: String = str(fx["target"])
			var raw: int = int(fx["raw"])
			var blocked: int = int(fx["blocked"])
			var loss: int = int(fx["hp_loss"])
			var anchor: Vector2 = _anchor(target)
			var is_mod: bool = bool(fx.get("modulo", false))
			var old_hp_m: int = int(fx.get("old_hp", 0))
			var new_hp_m: int = old_hp_m - loss
			if is_mod and bool(fx.get("lethal", false)):
				shake[target] = 1.0
				hit_flash[target] = 1.0
				_spawn_sparks(anchor + Vector2(20.0, 0.0), UIKit.c("amber"), 24)
				rings.append({"pos": anchor + Vector2(20.0, 0.0), "color": UIKit.c("amber"), "r0": 14.0, "r1": 72.0, "t": 0.0, "dur": 0.55})
				_push_float("击破！%d → 0" % old_hp_m, anchor + Vector2(10.0, -8.0), UIKit.c("amber"), 26, 1.15)
			elif is_mod and loss < 0:
				# 溢出伤害绕回成生命：目标没有掉血，显示取模后的生命变化。
				shake[target] = 0.35
				hit_flash[target] = 0.5
				_spawn_sparks(anchor + Vector2(20.0, 0.0), UIKit.c("violet"), 12)
				_push_float("取模绕回 +%d" % -loss, anchor + Vector2(6.0, -8.0), UIKit.c("violet"), 23, 1.05)
				_push_float("%d → %d · mod %d" % [old_hp_m, new_hp_m, int(fx.get("max_hp", 0))], anchor + Vector2(6.0, -36.0), UIKit.c("violet"), 13, 1.05)
			elif loss > 0:
				shake[target] = 1.0
				hit_flash[target] = 1.0
				_spawn_sparks(anchor + Vector2(20.0, 0.0), UIKit.c("coral"), 16)
				_push_float("-%d" % loss, anchor + Vector2(20.0, -8.0), UIKit.c("coral"), 28, 1.0)
			if blocked > 0:
				_spawn_sparks(anchor + Vector2(20.0, 0.0), UIKit.c("teal"), 8)
				_push_float("▣ 挡下 %d" % blocked, anchor + Vector2(-26.0, -32.0), UIKit.c("teal"), 16, 0.95)
			if raw > 0 and loss == 0 and blocked == 0:
				pass
		"block":
			var who: String = str(fx["who"])
			var anchor2: Vector2 = _anchor(who)
			var amt: int = int(fx["amount"])
			if amt > 0:
				_push_float("+%d ▣ 护甲" % amt, anchor2 + Vector2(-16.0, -10.0), UIKit.c("teal"), 18, 0.95)
				rings.append({"pos": anchor2 + Vector2(20.0, 0.0), "color": UIKit.c("teal"), "r0": 10.0, "r1": 46.0, "t": 0.0, "dur": 0.42})
		"heal":
			var who2: String = str(fx["who"])
			var anchor3: Vector2 = _anchor(who2)
			var amt2: int = int(fx["amount"])
			var is_mod_h: bool = bool(fx.get("modulo", false))
			var old_hp_h2: int = int(fx.get("old_hp", 0))
			var new_hp_h2: int = old_hp_h2 + amt2
			var wraps_h2: int = int(fx.get("wraps", 0))
			if is_mod_h and wraps_h2 > 0:
				_spawn_sparks(anchor3 + Vector2(20.0, 0.0), UIKit.c("violet"), 12)
				_push_float("治疗取模绕回", anchor3 + Vector2(-10.0, -10.0), UIKit.c("violet"), 20, 1.0)
				_push_float("%d → %d · mod %d" % [old_hp_h2, new_hp_h2, int(fx.get("max_hp", 0))], anchor3 + Vector2(-10.0, -36.0), UIKit.c("violet"), 13, 1.05)
			elif amt2 > 0:
				_spawn_sparks(anchor3 + Vector2(20.0, 0.0), UIKit.c("green"), 10)
				_push_float("+%d 生命" % amt2, anchor3 + Vector2(-10.0, -10.0), UIKit.c("green"), 20, 1.0)
			elif is_mod_h:
				_push_float("没有恢复生命", anchor3 + Vector2(-10.0, -10.0), UIKit.c("muted"), 13, 0.85)
			else:
				_push_float("生命已满", anchor3 + Vector2(-10.0, -10.0), UIKit.c("muted"), 13, 0.85)
		"draw":
			var who3: String = str(fx["who"])
			var cards: Array = fx["cards"]
			var anchor4: Vector2 = _anchor(who3)
			if cards.is_empty():
				_push_float("没有可抽的牌", anchor4 + Vector2(0.0, -28.0), UIKit.c("muted"), 13, 0.9)
			else:
				var names: Array = []
				for c in cards:
					names.append(CardDB.card_name(str(c)))
				_push_float("抽到 " + "、".join(names), anchor4 + Vector2(0.0, -34.0), UIKit.c("cyan"), 14, 1.15)
		"stamina":
			var who4: String = str(fx["who"])
			var amt3: int = int(fx["amount"])
			var anchor5: Vector2 = _anchor(who4)
			if amt3 > 0:
				_push_float("+%d 体力" % amt3, anchor5 + Vector2(30.0, 30.0), UIKit.c("amber"), 15, 0.9)
			else:
				_push_float("体力已满", anchor5 + Vector2(30.0, 30.0), UIKit.c("muted"), 12, 0.8)

# ---------------------------------------------------------------------------
# 弹窗
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# 角色调整弹窗（点击左侧角色面板打开；应用后立即继续当前对局）
# ---------------------------------------------------------------------------

func _open_char_editor(owner: String) -> void:
	if state == null or not overlay_stack.is_empty():
		return
	if owner != "player" and owner != "enemy":
		return
	var p: PlayerState = state.get_player(owner)
	char_owner = owner
	var hp_range: Vector2i = GameState.hp_bounds(rule_mode)
	char_draft = {"is_ai": p.is_ai, "max_hp": clampi(p.max_hp, hp_range.x, hp_range.y), "max_stamina": p.max_stamina}
	_clear_transient()
	selected_owner = ""
	selected_uid = -1
	last_click_uid = -1
	# 暂停正在进行的 AI 回合 / 结束回合延迟；关闭弹窗后按最新设定继续。
	ai_token += 1
	busy = true
	overlay_stack.append("char")
	_mark_dirty()


func _char_editor_control(key: String) -> void:
	if char_draft.is_empty() or overlay_stack.is_empty() or str(overlay_stack.back()) != "char":
		return
	# 取模模式血量上限为 2–99（模数至少为 2），有限模式为 1–99。
	var hp_range: Vector2i = GameState.hp_bounds(rule_mode)
	match key:
		"ov_char_type_player":
			char_draft["is_ai"] = false
		"ov_char_type_ai":
			char_draft["is_ai"] = true
		"ov_char_hp_dec5":
			char_draft["max_hp"] = clampi(int(char_draft["max_hp"]) - 5, hp_range.x, hp_range.y)
		"ov_char_hp_dec1":
			char_draft["max_hp"] = clampi(int(char_draft["max_hp"]) - 1, hp_range.x, hp_range.y)
		"ov_char_hp_inc1":
			char_draft["max_hp"] = clampi(int(char_draft["max_hp"]) + 1, hp_range.x, hp_range.y)
		"ov_char_hp_inc5":
			char_draft["max_hp"] = clampi(int(char_draft["max_hp"]) + 5, hp_range.x, hp_range.y)
		"ov_char_stam_dec5":
			char_draft["max_stamina"] = clampi(int(char_draft["max_stamina"]) - 5, GameState.MIN_MAX_STAMINA, GameState.MAX_MAX_STAMINA)
		"ov_char_stam_dec1":
			char_draft["max_stamina"] = clampi(int(char_draft["max_stamina"]) - 1, GameState.MIN_MAX_STAMINA, GameState.MAX_MAX_STAMINA)
		"ov_char_stam_inc1":
			char_draft["max_stamina"] = clampi(int(char_draft["max_stamina"]) + 1, GameState.MIN_MAX_STAMINA, GameState.MAX_MAX_STAMINA)
		"ov_char_stam_inc5":
			char_draft["max_stamina"] = clampi(int(char_draft["max_stamina"]) + 5, GameState.MIN_MAX_STAMINA, GameState.MAX_MAX_STAMINA)


func _close_char_editor(apply: bool) -> void:
	if overlay_stack.is_empty() or str(overlay_stack.back()) != "char":
		return
	overlay_stack.pop_back()
	var owner: String = char_owner
	var draft: Dictionary = char_draft.duplicate()
	char_owner = ""
	char_draft = {}
	if apply and state != null and not draft.is_empty():
		_apply_char_draft(owner, draft)
	_resume_char_game()


func _apply_char_draft(owner: String, draft: Dictionary) -> void:
	var p: PlayerState = state.get_player(owner)
	var changed: bool = false
	if bool(draft.get("is_ai", p.is_ai)) != p.is_ai:
		changed = state.set_ai(owner, bool(draft["is_ai"])) or changed
	if state.set_max_hp(owner, int(draft.get("max_hp", p.max_hp))):
		changed = true
	if state.set_max_stamina(owner, int(draft.get("max_stamina", p.max_stamina))):
		changed = true
	if not changed:
		_log("角色设定未改变。", UIKit.c("muted"))
		return
	if char_setup.is_empty():
		char_setup = GameState.default_setup()
	for w in OWNERS:
		char_setup[w] = state.player_setup(w)
	AIController.reset_optimal_plan()
	var accent: Color = UIKit.c("cyan") if owner == "player" else UIKit.c("coral")
	_log("角色调整：%s 设为%s · 血量上限 %d（当前生命 %d） · 体力上限 %d（当前体力 %d）。" % [
		p.display_name, "人机" if p.is_ai else "玩家（手动）", p.max_hp, p.hp, p.max_stamina, p.stamina,
	], accent)
	_say("已应用 %s 的新设定 · 继续当前对局" % p.display_name, accent, 1.6)


## 关闭弹窗后按当前设定继续：行动方是人机就重新驱动 AI 循环，否则立即交还手动操作。
func _resume_char_game() -> void:
	_mark_dirty()
	if state == null:
		busy = false
		return
	if state.winner != "" or state.active == "":
		busy = false
		return
	if _is_ai(state.active):
		ai_token += 1
		busy = true
		_run_ai_turn(epoch, ai_token, state.active, false)
		return
	busy = false
	if state.active == "player":
		_say("继续当前对局 · 你的回合", UIKit.c("cyan"), 1.4)
	else:
		_say("继续当前对局 · 对手回合（由你操作）", UIKit.c("coral"), 1.4)


func _ov_step_btn(ci: CanvasItem, key: String, rect: Rect2, label: String, enabled: bool) -> void:
	_btn_face(ci, rect, label, "ghost", enabled, "", 13, enabled and hover_btn == key)
	if enabled:
		hot_over[key] = rect


func _draw_char_editor(ci: CanvasItem) -> void:
	if char_draft.is_empty() or char_owner == "":
		return
	var p: PlayerState = state.get_player(char_owner)
	var accent: Color = UIKit.c("cyan") if char_owner == "player" else UIKit.c("coral")
	var panel := Rect2(480.0, 160.0, 640.0, 580.0)
	ov_panel = panel
	UIKit.rounded(ci, panel, 20, UIKit.c("overlay_panel"), UIKit.a(accent, 0.42), 1)
	var px: float = panel.position.x
	var py: float = panel.position.y
	var rx: float = panel.end.x

	# 标题与角色身份
	UIKit.text(ci, Vector2(px + 32.0, py + 46.0), "调整角色", 24, UIKit.c("text"), UIKit.font(700))
	UIKit.text(ci, Vector2(px + 34.0, py + 66.0), "CHARACTER SETUP", 9, UIKit.c("muted"), UIKit.mono(600))
	UIKit.text_r(ci, rx - 32.0, py + 44.0, p.display_name, 21, UIKit.mix(accent, Color.WHITE, 0.35), UIKit.font(700))
	UIKit.text_r(ci, rx - 32.0, py + 64.0, p.en_name, 9, UIKit.a(accent, 0.85), UIKit.mono(600))
	UIKit.line(ci, Vector2(px + 32.0, py + 86.0), Vector2(rx - 32.0, py + 86.0), Color(1, 1, 1, 0.08), 1.0)

	var cx: float = px + 32.0
	var cw: float = panel.size.x - 64.0
	var draft_ai: bool = bool(char_draft.get("is_ai", p.is_ai))
	var hp_range: Vector2i = GameState.hp_bounds(rule_mode)
	var draft_hp: int = clampi(int(char_draft.get("max_hp", p.max_hp)), hp_range.x, hp_range.y)
	var draft_stam: int = clampi(int(char_draft.get("max_stamina", p.max_stamina)), GameState.MIN_MAX_STAMINA, GameState.MAX_MAX_STAMINA)

	# 1. 控制类型
	var row1 := Rect2(cx, py + 100.0, cw, 88.0)
	UIKit.rounded(ci, row1, 14, UIKit.c("cell"), Color(1, 1, 1, 0.06), 1)
	UIKit.text(ci, Vector2(cx + 18.0, row1.position.y + 33.0), "控制类型", 15, UIKit.c("text"), UIKit.font(700))
	UIKit.text(ci, Vector2(cx + 18.0, row1.position.y + 55.0), "玩家 = 由人手动操作；人机 = 自动行动", 10, UIKit.c("muted"), UIKit.font(400))
	var type_y: float = row1.position.y + 22.0
	var type_w: float = 150.0
	var btn_ai := Rect2(row1.end.x - 18.0 - type_w, type_y, type_w, 44.0)
	var btn_player := Rect2(btn_ai.position.x - 10.0 - type_w, type_y, type_w, 44.0)
	_ov_btn(ci, "ov_char_type_player", btn_player, "玩家操作", "primary" if not draft_ai else "ghost", 14)
	_ov_btn(ci, "ov_char_type_ai", btn_ai, "人机自动", "primary" if draft_ai else "ghost", 14)

	# 2. 血量上限
	var row2 := Rect2(cx, py + 200.0, cw, 116.0)
	UIKit.rounded(ci, row2, 14, UIKit.c("cell"), Color(1, 1, 1, 0.06), 1)
	var new_hp: int = clampi(p.hp + (draft_hp - p.max_hp), 1, draft_hp)
	UIKit.text(ci, Vector2(cx + 18.0, row2.position.y + 32.0), "血量上限", 15, UIKit.c("text"), UIKit.font(700))
	if rule_mode == GameState.MODE_MODULO:
		UIKit.pill(ci, Vector2(cx + 96.0, row2.position.y + 17.0), "取模模数 · 至少 2", 10, UIKit.c("violet"), UIKit.font(600), 0.16, 7, 19)
	UIKit.text(ci, Vector2(cx + 18.0, row2.position.y + 52.0), "范围 %d–%d · 按上限差值同步当前生命" % [hp_range.x, hp_range.y], 10, UIKit.c("muted"), UIKit.font(400))
	UIKit.text(ci, Vector2(cx + 18.0, row2.position.y + 80.0), "调整后生命：%d / %d" % [new_hp, draft_hp], 12, UIKit.c("green"), UIKit.font(600))
	UIKit.bar(ci, Rect2(cx + 18.0, row2.position.y + 92.0, 270.0, 6.0), float(new_hp) / float(maxi(1, draft_hp)), UIKit.c("green"), Color(1, 1, 1, 0.07))
	UIKit.text_r(ci, cx + 362.0, row2.position.y + 66.0, str(draft_hp), 30, UIKit.c("green"), UIKit.font(700))
	UIKit.text_r(ci, cx + 362.0, row2.position.y + 30.0, "上限", 10, UIKit.c("muted"), UIKit.font(600))
	var by2: float = row2.position.y + 39.0
	_ov_step_btn(ci, "ov_char_hp_dec5", Rect2(cx + 378.0, by2, 40.0, 38.0), "-5", draft_hp > hp_range.x)
	_ov_step_btn(ci, "ov_char_hp_dec1", Rect2(cx + 423.0, by2, 40.0, 38.0), "-1", draft_hp > hp_range.x)
	_ov_step_btn(ci, "ov_char_hp_inc1", Rect2(cx + 468.0, by2, 40.0, 38.0), "+1", draft_hp < hp_range.y)
	_ov_step_btn(ci, "ov_char_hp_inc5", Rect2(cx + 513.0, by2, 40.0, 38.0), "+5", draft_hp < hp_range.y)

	# 3. 体力上限
	var row3 := Rect2(cx, py + 328.0, cw, 116.0)
	UIKit.rounded(ci, row3, 14, UIKit.c("cell"), Color(1, 1, 1, 0.06), 1)
	var new_stam: int = clampi(p.stamina + (draft_stam - p.max_stamina), 0, draft_stam)
	UIKit.text(ci, Vector2(cx + 18.0, row3.position.y + 32.0), "体力上限", 15, UIKit.c("text"), UIKit.font(700))
	UIKit.text(ci, Vector2(cx + 18.0, row3.position.y + 52.0), "范围 %d–%d · 按上限差值同步当前体力" % [GameState.MIN_MAX_STAMINA, GameState.MAX_MAX_STAMINA], 10, UIKit.c("muted"), UIKit.font(400))
	UIKit.text(ci, Vector2(cx + 18.0, row3.position.y + 80.0), "调整后体力：%d / %d" % [new_stam, draft_stam], 12, UIKit.c("amber"), UIKit.font(600))
	UIKit.bar(ci, Rect2(cx + 18.0, row3.position.y + 92.0, 270.0, 6.0), float(new_stam) / float(maxi(1, draft_stam)), UIKit.c("amber"), Color(1, 1, 1, 0.07))
	UIKit.text_r(ci, cx + 362.0, row3.position.y + 66.0, str(draft_stam), 30, UIKit.c("amber"), UIKit.font(700))
	UIKit.text_r(ci, cx + 362.0, row3.position.y + 30.0, "上限", 10, UIKit.c("muted"), UIKit.font(600))
	var by3: float = row3.position.y + 39.0
	_ov_step_btn(ci, "ov_char_stam_dec5", Rect2(cx + 378.0, by3, 40.0, 38.0), "-5", draft_stam > GameState.MIN_MAX_STAMINA)
	_ov_step_btn(ci, "ov_char_stam_dec1", Rect2(cx + 423.0, by3, 40.0, 38.0), "-1", draft_stam > GameState.MIN_MAX_STAMINA)
	_ov_step_btn(ci, "ov_char_stam_inc1", Rect2(cx + 468.0, by3, 40.0, 38.0), "+1", draft_stam < GameState.MAX_MAX_STAMINA)
	_ov_step_btn(ci, "ov_char_stam_inc5", Rect2(cx + 513.0, by3, 40.0, 38.0), "+5", draft_stam < GameState.MAX_MAX_STAMINA)

	# 说明与底部按钮
	UIKit.text(ci, Vector2(px + 32.0, py + 478.0), "完成后立即继续当前对局（不会重开），设定会沿用到下一局。", 11, UIKit.c("sub"), UIKit.font(400))
	var hp_note: String = "（取模模式：模数 ≥ 2）" if rule_mode == GameState.MODE_MODULO else "（有限模式）"
	UIKit.text(ci, Vector2(px + 32.0, py + 496.0), "血量上限 %d–%d%s  ·  体力上限 %d–%d  ·  也可随时再次点击角色面板修改。" % [
		hp_range.x, hp_range.y, hp_note, GameState.MIN_MAX_STAMINA, GameState.MAX_MAX_STAMINA,
	], 11, UIKit.c("muted"), UIKit.font(400))
	var btn_h: float = 44.0
	var btn_y: float = panel.end.y - 66.0
	var apply_r := Rect2(rx - 32.0 - 200.0, btn_y, 200.0, btn_h)
	var cancel_r := Rect2(apply_r.position.x - 12.0 - 130.0, btn_y, 130.0, btn_h)
	_ov_btn(ci, "ov_char_cancel", cancel_r, "取消", "ghost", 14, "Esc")
	_ov_btn(ci, "ov_char_apply", apply_r, "完成并继续", "primary", 15, "Enter")


func _draw_overlay(ci: CanvasItem) -> void:
	hot_over.clear()
	var top: String = str(overlay_stack.back())
	ci.draw_rect(Rect2(0.0, 0.0, W, H), UIKit.c("scrim"))
	match top:
		"rules":
			_draw_rules(ci)
		"codex":
			_draw_codex(ci)
		"result":
			_draw_result(ci)
		"confirm":
			_draw_confirm(ci)
		"char":
			_draw_char_editor(ci)


func _draw_rules(ci: CanvasItem) -> void:
	var panel := Rect2(250.0, 60.0, 1100.0, 780.0)
	ov_panel = panel
	UIKit.rounded(ci, panel, 20, UIKit.c("overlay_panel"), UIKit.a(UIKit.c("cyan"), 0.32), 1)
	UIKit.text(ci, Vector2(panel.position.x + 36.0, panel.position.y + 50.0), "规则说明", 26, UIKit.c("text"), UIKit.font(700))
	UIKit.text(ci, Vector2(panel.position.x + 166.0, panel.position.y + 48.0), "HOW TO PLAY", 10, UIKit.c("muted"), UIKit.mono(600))
	UIKit.text_r(ci, panel.end.x - 64.0, panel.position.y + 46.0, "λ-cards", 13, UIKit.a(UIKit.c("cyan"), 0.8), UIKit.mono(700))
	UIKit.line(ci, Vector2(panel.position.x + 36.0, panel.position.y + 68.0), Vector2(panel.end.x - 36.0, panel.position.y + 68.0), Color(1, 1, 1, 0.08), 1.0)
	var sections: Array = [
		["01", "手牌是一棵表达式树", "每张手牌都是树上的一个节点。左侧分支是左参数 L，右侧分支是右参数 R；只有一个参数时不再区分左右。整棵树就是你的手牌表达式。", UIKit.c("cyan")],
		["02", "打出一张牌", "只消耗打出的这张牌本身。它的参数（以及参数嵌套的参数）会被触发，但参数牌不会消失；打出的牌进入弃牌堆。", UIKit.c("cyan")],
		["03", "参数的三种形态", "原子牌不需要参数；一元牌只需要一个参数（左右皆可）；二元牌同时需要左参数与右参数。缺少必需参数或参数无效时，牌面与检视面板会显示原因，且无法打出。", UIKit.c("amber")],
		["04", "旋转与拖拽", "↻ 右旋让左参数上升为根，↺ 左旋让右参数上升为根；每次旋转消耗 1 点体力，保持中序遍历顺序不变。拖拽卡牌消耗 4 点体力：拖到另一张牌上是两棵子树带着全部参数互换位置；拖到缺参数槽位则整棵子树移过去成为新参数，原位置变为空位。根节点和会拖进自己子树的操作不可用。", UIKit.c("amber")],
		["05", "回合与资源", "双方默认生命 30、体力上限 12，可随时点击左侧角色面板，调整控制类型（玩家 / 人机）、血量上限（有限模式 1–99，取模模式 2–99）与体力上限（1–20）；完成后立即继续当前对局，不会重开。先手起手 6 张、后手起手 8 张，双方首回合不抽牌；此后每回合开始护甲清零、体力回满至体力上限并抽 2 张牌。手牌上限 9 张；牌堆抽空时，弃牌堆会重新洗回牌堆。", UIKit.c("violet")],
		["06", "消耗与补牌", "打出的牌移除后，左右参数按中序合并，保留其余所有牌；新牌按层序填入最靠左的空位。", UIKit.c("violet")],
		["07", "取模模式 · 伤害与治疗取模（默认）", "默认规则。按目标血量上限取模：每张牌的伤害先合并（如双重等组合产生的多段伤害），扣掉目标护甲后一次性取模。余数为 0 即击破，否则余数成为新生命（1..上限）；溢出伤害会绕回生命，例如 30 血受 33 伤 → 27 血。可连续绕多圈后命中 0。治疗也按自身血量上限取模回绕，余数为 0 视为满血，例如 28 血回复 4 → 2 血。", UIKit.c("coral")],
		["08", "切换模式", "规则模式只能在顶栏「重开」弹窗中切换：选择「有限模式」或「取模模式」会立即重新开始对局。有限模式血量上限 1–99，取模模式血量上限 2–99（模数至少为 2）。默认 30 血时，累计有效伤害恰为 30 的倍数即可击破；血量上限越高，绕回前能承受的伤害越多。", UIKit.c("green")],
	]
	var sx0: float = panel.position.x + 34.0
	var sx1: float = panel.position.x + 34.0 + 524.0
	var y0: float = panel.position.y + 90.0
	for i in range(sections.size()):
		var sec: Array = sections[i]
		var col_i: int = i % 2
		var row_i: int = i / 2
		var bx: float = sx0 if col_i == 0 else sx1
		var by: float = y0 + float(row_i) * 150.0
		var scol: Color = sec[3]
		UIKit.rounded(ci, Rect2(bx, by, 36.0, 24.0), 8, UIKit.a(scol, 0.16), UIKit.a(scol, 0.4), 1)
		UIKit.text_cv(ci, Rect2(bx, by, 36.0, 24.0), str(sec[0]), 11, UIKit.mix(scol, Color.WHITE, 0.3), UIKit.mono(700))
		UIKit.text(ci, Vector2(bx + 46.0, by + 18.0), str(sec[1]), 16, UIKit.c("text"), UIKit.font(700))
		var dl: Array = UIKit.wrap_text(str(sec[2]), 13, UIKit.font(400), 480.0)
		var dy: float = by + 46.0
		for line in dl:
			UIKit.text(ci, Vector2(bx, dy), str(line), 13, UIKit.mix(UIKit.c("sub"), Color.WHITE, 0.12), UIKit.font(400))
			dy += 20.0
	UIKit.text(ci, Vector2(panel.position.x + 36.0, panel.end.y - 38.0), "提示：F1 随时打开本页 · Esc / Enter 关闭", 11, UIKit.c("muted"), UIKit.font(400))
	_ov_btn(ci, "ov_codex", Rect2(panel.end.x - 36.0 - 150.0 - 10.0 - 160.0, panel.end.y - 64.0, 160.0, 42.0), "查看卡牌图鉴", "ghost", 13)
	_ov_btn(ci, "ov_close", Rect2(panel.end.x - 36.0 - 150.0, panel.end.y - 64.0, 150.0, 42.0), "开始理解", "primary", 15)


func _draw_codex(ci: CanvasItem) -> void:
	var panel := Rect2(100.0, 56.0, 1400.0, 788.0)
	ov_panel = panel
	UIKit.rounded(ci, panel, 20, UIKit.c("overlay_panel"), UIKit.a(UIKit.c("violet"), 0.34), 1)
	UIKit.text(ci, Vector2(panel.position.x + 32.0, panel.position.y + 45.0), "卡牌图鉴", 26, UIKit.c("text"), UIKit.font(700))
	UIKit.text(ci, Vector2(panel.position.x + 166.0, panel.position.y + 43.0), "CODEX · 12 TYPES · 30-CARD DECK", 10, UIKit.c("muted"), UIKit.mono(600))
	UIKit.text_r(ci, panel.end.x - 64.0, panel.position.y + 42.0, "右侧 ×N = 该牌在 30 张牌组中的数量", 11, UIKit.c("sub"), UIKit.font(400))
	UIKit.line(ci, Vector2(panel.position.x + 32.0, panel.position.y + 64.0), Vector2(panel.end.x - 32.0, panel.position.y + 64.0), Color(1, 1, 1, 0.08), 1.0)
	var cell_w: float = 324.0
	var cell_h: float = 200.0
	var gap: float = 14.0
	var gx: float = panel.position.x + 31.0
	var gy: float = panel.position.y + 82.0
	for i in range(CardDB.CARD_ORDER.size()):
		var cid: String = str(CardDB.CARD_ORDER[i])
		var def: Dictionary = CardDB.get_def(cid)
		var col: Color = CardDB.get_color(cid)
		var cx: float = gx + float(i % 4) * (cell_w + gap)
		var cy: float = gy + float(i / 4) * (cell_h + gap)
		var cell := Rect2(cx, cy, cell_w, cell_h)
		UIKit.rounded(ci, cell, 14, UIKit.c("cell"), UIKit.a(col, 0.26), 1)
		# 符号块
		var icon := Rect2(cx + 14.0, cy + 14.0, 58.0, 58.0)
		UIKit.rounded(ci, icon, 14, UIKit.a(col, 0.14), UIKit.a(col, 0.42), 1)
		UIKit.text_cv(ci, icon, str(def.get("glyph", "?")), 30, UIKit.mix(col, Color.WHITE, 0.28), UIKit.font(700))
		# 费用
		UIKit.circle(ci, Vector2(cx + 69.0, cy + 18.0), 10.5, col)
		_cost_badge(ci, cx + 69.0, cy + 18.0, int(def.get("cost", 0)), col)
		# 名称
		UIKit.text(ci, Vector2(cx + 84.0, cy + 37.0), str(def.get("name", cid)), 18, UIKit.c("text"), UIKit.font(700))
		UIKit.text(ci, Vector2(cx + 84.0, cy + 52.0), str(def.get("en", "")), 9, UIKit.a(col, 0.85), UIKit.mono(600))
		# 数量
		UIKit.text_r(ci, cx + cell_w - 14.0, cy + 35.0, "×%d" % int(CardDB.DECK_RECIPE.get(cid, 0)), 18, UIKit.mix(col, Color.WHITE, 0.3), UIKit.mono(700))
		UIKit.text_r(ci, cx + cell_w - 14.0, cy + 50.0, "张 / 牌组", 9, UIKit.c("muted"), UIKit.font(400))
		# 属性标签
		var chips_y: float = cy + 80.0
		var w1: float = UIKit.pill(ci, Vector2(cx + 14.0, chips_y), "费用 %d" % int(def.get("cost", 0)), 10, UIKit.c("amber"), UIKit.font(600), 0.14, 7, 20)
		var arity_lab: String = str(CardDB.ARITY_LABEL.get(CardDB.get_arity(cid), "无参数"))
		var w2: float = UIKit.pill(ci, Vector2(cx + 14.0 + w1 + 5.0, chips_y), arity_lab, 10, col, UIKit.font(600), 0.14, 7, 20)
		UIKit.pill(ci, Vector2(cx + 14.0 + w1 + w2 + 10.0, chips_y), str(def.get("hint", "")), 10, UIKit.c("violet"), UIKit.font(600), 0.14, 7, 20)
		# 描述
		var dl: Array = UIKit.wrap_text(str(def.get("desc", "")), 12, UIKit.font(400), cell_w - 28.0)
		var dy: float = cy + 114.0
		for li in range(mini(dl.size(), 4)):
			UIKit.text(ci, Vector2(cx + 14.0, dy), str(dl[li]), 12, UIKit.mix(UIKit.c("sub"), Color.WHITE, 0.12), UIKit.font(400))
			dy += 18.0
	UIKit.text(ci, Vector2(panel.position.x + 32.0, panel.end.y - 36.0), "提示：F2 随时打开图鉴 · Esc / Enter 关闭", 11, UIKit.c("muted"), UIKit.font(400))
	_ov_btn(ci, "ov_rules", Rect2(panel.end.x - 32.0 - 120.0 - 12.0 - 130.0, panel.end.y - 62.0, 130.0, 40.0), "规则说明", "ghost", 13)
	_ov_btn(ci, "ov_close", Rect2(panel.end.x - 32.0 - 120.0, panel.end.y - 62.0, 120.0, 40.0), "关闭", "primary", 14)


func _cost_badge(ci: CanvasItem, cx: float, cy: float, cost: int, _col: Color) -> void:
	UIKit.text_cv(ci, Rect2(cx - 11.0, cy - 11.0, 22.0, 22.0), str(cost), 12, UIKit.c("cost_ink"), UIKit.mono(700))


func _draw_result(ci: CanvasItem) -> void:
	var panel := Rect2(520.0, 226.0, 560.0, 448.0)
	ov_panel = panel
	var won: bool = state.winner == "player"
	var accent: Color = UIKit.c("cyan") if won else UIKit.c("coral")
	UIKit.rounded(ci, panel, 22, UIKit.c("overlay_panel"), UIKit.a(accent, 0.48), 1)
	UIKit.rounded(ci, Rect2(panel.position.x + 30.0, panel.position.y + 28.0, 6.0, 90.0), 3, accent)
	UIKit.text(ci, Vector2(panel.position.x + 56.0, panel.position.y + 64.0), "胜利" if won else "败北", 40, UIKit.mix(accent, Color.WHITE, 0.35), UIKit.font(700))
	UIKit.text(ci, Vector2(panel.position.x + 58.0, panel.position.y + 96.0), "VICTORY · 你证明了定理" if won else "DEFEAT · 你的项未能归约", 12, UIKit.a(accent, 0.88), UIKit.font(600))
	UIKit.text_c(ci, panel.end.x - 96.0, panel.position.y + 122.0, "λ" if won else "¬", 82, UIKit.a(accent, 0.2), UIKit.font(700))
	UIKit.line(ci, Vector2(panel.position.x + 30.0, panel.position.y + 142.0), Vector2(panel.end.x - 30.0, panel.position.y + 142.0), Color(1, 1, 1, 0.08), 1.0)
	var stats: Array = [
		["回合数", "%d" % state.round_number],
		["你造成的伤害", "%d" % int(state.total_damage.get("player", 0))],
		["对手造成的伤害", "%d" % int(state.total_damage.get("enemy", 0))],
		["你打出的牌", "%d 张" % int(state.cards_played.get("player", 0))],
		["对手打出的牌", "%d 张" % int(state.cards_played.get("enemy", 0))],
		["剩余生命", "你 %d  ·  对手 %d" % [state.player.hp, state.enemy.hp]],
	]
	var sw: float = 238.0
	var sh: float = 54.0
	var sg: float = 14.0
	var sx: float = panel.position.x + 30.0
	var sy: float = panel.position.y + 160.0
	for i in range(stats.size()):
		var bx: float = sx + float(i % 2) * (sw + sg)
		var by: float = sy + float(i / 2) * (sh + 12.0)
		UIKit.rounded(ci, Rect2(bx, by, sw, sh), 12, Color(1, 1, 1, 0.04), Color(1, 1, 1, 0.07), 1)
		UIKit.text(ci, Vector2(bx + 14.0, by + 20.0), str(stats[i][0]), 11, UIKit.c("muted"), UIKit.font(400))
		UIKit.text(ci, Vector2(bx + 14.0, by + 43.0), str(stats[i][1]), 18, UIKit.c("text"), UIKit.font(700))
	_ov_btn(ci, "ov_again", Rect2(panel.position.x + 44.0, panel.end.y - 72.0, 226.0, 46.0), "再来一局", "primary", 16, "Enter")
	_ov_btn(ci, "ov_dismiss", Rect2(panel.position.x + 290.0, panel.end.y - 72.0, 226.0, 46.0), "查看棋盘", "ghost", 15, "Esc")


func _draw_confirm(ci: CanvasItem) -> void:
	var panel := Rect2(500.0, 258.0, 600.0, 384.0)
	ov_panel = panel
	UIKit.rounded(ci, panel, 20, UIKit.c("overlay_panel"), UIKit.a(UIKit.c("amber"), 0.42), 1)
	UIKit.circle(ci, Vector2(panel.position.x + 50.0, panel.position.y + 54.0), 21.0, UIKit.a(UIKit.c("amber"), 0.15))
	UIKit.text_cv(ci, Rect2(panel.position.x + 29.0, panel.position.y + 33.0, 42.0, 42.0), "!", 22, UIKit.c("amber"), UIKit.font(700))
	UIKit.text(ci, Vector2(panel.position.x + 86.0, panel.position.y + 52.0), "重新开始对局", 21, UIKit.c("text"), UIKit.font(700))
	UIKit.text(ci, Vector2(panel.position.x + 86.0, panel.position.y + 78.0), "选择规则模式并立即重开，当前对局进度将丢失。", 13, UIKit.c("sub"), UIKit.font(400))
	UIKit.line(ci, Vector2(panel.position.x + 30.0, panel.position.y + 102.0), Vector2(panel.end.x - 30.0, panel.position.y + 102.0), Color(1, 1, 1, 0.08), 1.0)
	var note: String = "对手正在行动，重开会立即中止 AI 回合。" if (busy or state.active == "enemy") and state.winner == "" else "点击任一模式立即重开；Esc 或下方按钮取消。"
	UIKit.text(ci, Vector2(panel.position.x + 32.0, panel.position.y + 126.0), note, 12, UIKit.c("muted"), UIKit.font(400))
	var card_y: float = panel.position.y + 146.0
	var card_w: float = 254.0
	var card_h: float = 132.0
	var std_rect := Rect2(panel.position.x + 34.0, card_y, card_w, card_h)
	var mod_rect := Rect2(panel.position.x + 34.0 + card_w + 24.0, card_y, card_w, card_h)
	_ov_restart_card(ci, "ov_restart_standard", std_rect, "有限模式", "生命降至 0 落败\n血量上限 1–99", UIKit.c("cyan"), rule_mode == GameState.MODE_STANDARD)
	_ov_restart_card(ci, "ov_restart_modulo", mod_rect, "取模模式", "伤害/治疗按上限取模\n伤害余数 0 击破 · 上限 2–99", UIKit.c("violet"), rule_mode == GameState.MODE_MODULO)
	var cancel_r := Rect2(panel.position.x + 34.0, panel.end.y - 66.0, 180.0, 42.0)
	_ov_btn(ci, "ov_cancel", cancel_r, "继续对局", "ghost", 14, "Esc")
	UIKit.text_r(ci, panel.end.x - 34.0, panel.end.y - 40.0, "默认规则：取模模式", 11, UIKit.c("muted"), UIKit.font(400))


func _ov_restart_card(ci: CanvasItem, key: String, rect: Rect2, title: String, desc: String, accent: Color, current: bool) -> void:
	var hovered: bool = hover_btn == key
	var bg: Color = UIKit.a(accent, 0.16 if current else 0.07)
	if hovered:
		bg = UIKit.a(accent, 0.24)
	var border: Color = UIKit.a(accent, 0.85 if (hovered or current) else 0.34)
	UIKit.rounded(ci, rect, 14, bg, border, 2 if (hovered or current) else 1)
	UIKit.text(ci, Vector2(rect.position.x + 16.0, rect.position.y + 32.0), title, 18, UIKit.mix(accent, Color.WHITE, 0.35), UIKit.font(700))
	if current:
		UIKit.pill(ci, Vector2(rect.end.x - 62.0, rect.position.y + 14.0), "当前", 10, accent, UIKit.font(600), 0.2, 7, 19)
	var dy: float = rect.position.y + 60.0
	var lines: Array = desc.split("\n")
	for ln in lines:
		UIKit.text(ci, Vector2(rect.position.x + 16.0, dy), str(ln), 11, UIKit.c("sub"), UIKit.font(400))
		dy += 19.0
	UIKit.text(ci, Vector2(rect.position.x + 16.0, rect.end.y - 16.0), "立即重开", 11, UIKit.mix(accent, Color.WHITE, 0.2), UIKit.font(600))
	hot_over[key] = rect
