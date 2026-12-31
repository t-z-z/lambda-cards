class_name CardDB
extends RefCounted
## 卡牌图鉴与求值规则。
## 每张牌被求值后返回一个 Result 字典：
##   ok: bool            是否求值成功（必需参数齐全且合法）
##   value: int          作为参数时的“数值”
##   ops: Array[Dictionary]  依次执行的效果原子
##   error: String       完整错误信息
##   short_error: String 卡面使用的短错误信息
##
## 效果原子类型：damage / block / heal / draw / stamina。

const ATOM := "atom"
const UNARY := "unary"
const BINARY := "binary"

const ARITY_NONE := "none"
const ARITY_LEFT := "left"
const ARITY_RIGHT := "right"
const ARITY_BOTH := "both"

const FAMILY_LABEL := {
	ATOM: "原子",
	UNARY: "一元",
	BINARY: "二元",
}

const ARITY_LABEL := {
	ARITY_NONE: "无参数",
	ARITY_LEFT: "单参数",
	ARITY_RIGHT: "单参数",
	ARITY_BOTH: "左右参数 L · R",
}

## 图鉴顺序同时也是图鉴界面的展示顺序。
const CARD_ORDER := [
	"pulse", "aegis", "ember", "mend",
	"blade", "ward", "twice", "echo",
	"compose", "burst", "siphon", "mul",
]

const DECK_RECIPE := {
	"pulse": 4,
	"aegis": 4,
	"ember": 3,
	"mend": 2,
	"blade": 3,
	"ward": 2,
	"twice": 2,
	"echo": 2,
	"compose": 2,
	"burst": 2,
	"siphon": 2,
	"mul": 2,
}

const CARDS := {
	"pulse": {
		"name": "脉冲", "en": "PULSE", "glyph": "λ",
		"family": ATOM, "arity": ARITY_NONE, "cost": 1,
		"color": "#38bdf8",
		"desc": "造成 3 点伤害。\n最基础的闭包：不需要任何参数，自己就能求值。",
		"hint": "数值 3",
	},
	"aegis": {
		"name": "壁垒", "en": "AEGIS", "glyph": "▣",
		"family": ATOM, "arity": ARITY_NONE, "cost": 1,
		"color": "#2dd4bf",
		"desc": "获得 5 点护甲。\n护甲优先抵挡伤害，并在自己的回合开始时清零。",
		"hint": "数值 5",
	},
	"ember": {
		"name": "余烬", "en": "EMBER", "glyph": "✦",
		"family": ATOM, "arity": ARITY_NONE, "cost": 0,
		"color": "#fbbf24",
		"desc": "抽 1 张牌，并回复 1 点体力。\n零费用的小火花，可以点燃连锁。",
		"hint": "数值 2",
	},
	"mend": {
		"name": "愈合", "en": "MEND", "glyph": "✚",
		"family": ATOM, "arity": ARITY_NONE, "cost": 1,
		"color": "#fb7185",
		"desc": "回复 4 点生命。\n有限模式不超过生命上限；取模模式超出上限会按上限回绕。",
		"hint": "数值 4",
	},
	"blade": {
		"name": "法刃", "en": "BLADE", "glyph": "†",
		"family": UNARY, "arity": ARITY_LEFT, "cost": 2,
		"color": "#fb923c",
		"desc": "不触发参数。\n造成「参数数值 × 2」点伤害。\n只看参数的数值，不关心它原本的效果。",
		"hint": "参数值 × 2",
	},
	"ward": {
		"name": "镜盾", "en": "WARD", "glyph": "◈",
		"family": UNARY, "arity": ARITY_LEFT, "cost": 1,
		"color": "#a3e635",
		"desc": "不触发参数。\n获得「参数数值 × 2」点护甲。\n把参数的数值折射成防御。",
		"hint": "参数值 × 2",
	},
	"twice": {
		"name": "双重", "en": "TWICE", "glyph": "↻",
		"family": UNARY, "arity": ARITY_LEFT, "cost": 2,
		"color": "#e879f9",
		"desc": "将参数触发 2 次。\n数值变为参数的 2 倍。\n例：双重(脉冲) → 造成 6 点伤害。",
		"hint": "参数值 × 2",
	},
	"echo": {
		"name": "回响", "en": "ECHO", "glyph": "≈",
		"family": UNARY, "arity": ARITY_RIGHT, "cost": 1,
		"color": "#818cf8",
		"desc": "触发参数，并使其伤害、护甲、治疗各 +2。\n数值为最终所有效果之和。\n抽牌与体力效果不受影响。",
		"hint": "参数值 + 2",
	},
	"mul": {
		"name": "乘法", "en": "MUL", "glyph": "×",
		"family": BINARY, "arity": ARITY_BOTH, "cost": 2,
		"color": "#f43f5e",
		"desc": "左右参数相同类型的效果数值相乘，只保留共有类型。\n没有共有类型则无效果（数值 0）。\n例：乘法(脉冲, 脉冲) → 造成 9 点伤害。",
		"hint": "同类数值相乘",
	},
	"compose": {
		"name": "组合", "en": "COMPOSE", "glyph": "∘",
		"family": BINARY, "arity": ARITY_BOTH, "cost": 1,
		"color": "#c084fc",
		"desc": "先触发右参数，再触发左参数。\n数值：左值 + 右值。\n把两个闭包串成一条管道。",
		"hint": "左值 + 右值",
	},
	"burst": {
		"name": "共振", "en": "BURST", "glyph": "※",
		"family": BINARY, "arity": ARITY_BOTH, "cost": 2,
		"color": "#facc15",
		"desc": "触发左参数 1 次、右参数 2 次。\n数值：左值 + 右值 × 2。\n左右两侧的节奏并不对称。",
		"hint": "左 + 右 × 2",
	},
	"siphon": {
		"name": "提炼", "en": "SIPHON", "glyph": "∫",
		"family": BINARY, "arity": ARITY_BOTH, "cost": 1,
		"color": "#34d399",
		"desc": "不触发左、右参数原有的连锁。\n造成「左值」点伤害，获得「右值」点护甲。\n数值：左值 + 右值。",
		"hint": "左值 + 右值",
	},
}

## Godot 编辑器配色下，把原卡牌色映射到 Godot 语法高亮 / 状态色（保留原色相家族）。
const GODOT_COLOR_REMAP := {
	"#38bdf8": "#57b3ff", # function_color
	"#2dd4bf": "#42ffc2", # base_type_color
	"#fbbf24": "#ffeda1", # string_color
	"#fb7185": "#ff7085", # keyword_color
	"#fb923c": "#ffb373", # annotation_color
	"#a3e635": "#b8c47d", # node_path_color
	"#e879f9": "#ff8ccc", # control_flow_keyword_color
	"#818cf8": "#a3a3f5", # global_function_color
	"#f43f5e": "#ff786b", # error_color
	"#c084fc": "#ad75c4", # folded_code_region_color
	"#facc15": "#fae345", # executing_line_color
	"#34d399": "#73f280", # success_color
}

static var _color_cache: Dictionary = {}


static func has_card(card_id: String) -> bool:
	return CARDS.has(card_id)


static func get_def(card_id: String) -> Dictionary:
	return CARDS.get(card_id, {})


static func get_color(card_id: String) -> Color:
	if not _color_cache.has(card_id):
		var def: Dictionary = CARDS.get(card_id, {})
		var hex: String = str(def.get("color", "#94a3b8")).to_lower()
		if UIKit.ACTIVE_PALETTE == "godot":
			hex = str(GODOT_COLOR_REMAP.get(hex, hex))
		_color_cache[card_id] = Color(hex)
	return _color_cache[card_id]


static func get_cost(card_id: String) -> int:
	return int(CARDS.get(card_id, {}).get("cost", 0))


static func card_name(card_id: String) -> String:
	return str(CARDS.get(card_id, {}).get("name", card_id))


static func get_arity(card_id: String) -> String:
	return str(CARDS.get(card_id, {}).get("arity", ARITY_NONE))


static func get_family(card_id: String) -> String:
	return str(CARDS.get(card_id, {}).get("family", ATOM))


static func ports_text(card_id: String) -> String:
	match get_arity(card_id):
		ARITY_LEFT, ARITY_RIGHT:
			return "参数"
		ARITY_BOTH:
			return "左右参数"
		_:
			return "·"


static func make_deck() -> Array:
	var out: Array = []
	for card_id in DECK_RECIPE.keys():
		for _i in range(int(DECK_RECIPE[card_id])):
			out.append(card_id)
	return out


## 卡牌的数值就是它最终所有效果数值之和。
## 多效果参数（例如同时有伤害和护甲）必须把各部分效果相加，不能依赖卡牌自带的手写数值。
static func _sum_ops(ops: Array) -> int:
	var total: int = 0
	for op in ops:
		total += int(op.get("amount", 0))
	return total


static func _ok(ops: Array) -> Dictionary:
	return {"ok": true, "value": _sum_ops(ops), "ops": ops, "error": "", "short_error": ""}


static func _err(error: String, short_error: String) -> Dictionary:
	return {"ok": false, "value": 0, "ops": [], "error": error, "short_error": short_error}


## 回响：仅给伤害 / 护甲 / 治疗各 +add_amount 一次，抽牌与体力保持不变。
## 同一种效果即使由参数内部拆成多个原子（例如双重），也只加一次。
static func _add_numeric_ops(ops: Array, add_amount: int) -> Array:
	var out: Array = []
	var added_kinds: Dictionary = {}
	for op in ops:
		var copy: Dictionary = op.duplicate(true)
		var kind: String = str(copy.get("type", ""))
		if kind == "damage" or kind == "block" or kind == "heal":
			if add_amount != 0 and not added_kinds.has(kind):
				copy["amount"] = int(copy.get("amount", 0)) + add_amount
				added_kinds[kind] = true
		out.append(copy)
	return out


## 乘法：按效果类型汇总左右子树，共有类型的数值相乘；
## 只在一侧出现的类型直接丢弃（相当于乘以 0，不产生效果）。
static func _mul_ops(left_ops: Array, right_ops: Array) -> Array:
	var left_totals: Dictionary = {}
	var right_totals: Dictionary = {}
	for op in left_ops:
		var lt: String = str(op.get("type", ""))
		left_totals[lt] = int(left_totals.get(lt, 0)) + int(op.get("amount", 0))
	for op in right_ops:
		var rt: String = str(op.get("type", ""))
		right_totals[rt] = int(right_totals.get(rt, 0)) + int(op.get("amount", 0))
	var out: Array = []
	for kind in ["damage", "block", "heal", "draw", "stamina"]:
		if left_totals.has(kind) and right_totals.has(kind):
			var amount: int = int(left_totals[kind]) * int(right_totals[kind])
			if amount != 0:
				out.append({"type": kind, "amount": amount})
	return out


static func _concat_ops(a: Array, b: Array) -> Array:
	var out: Array = []
	out.append_array(a.duplicate(true))
	out.append_array(b.duplicate(true))
	return out


## 纯函数求值：不修改任何游戏状态。
static func eval(card_id: String, left: Dictionary = {}, right: Dictionary = {}, has_left: bool = false, has_right: bool = false) -> Dictionary:
	if not CARDS.has(card_id):
		return _err("未知卡牌", "未知卡牌")
	var def: Dictionary = CARDS[card_id]
	var arity: String = str(def["arity"])

	if arity == ARITY_LEFT or arity == ARITY_RIGHT:
		# 一元牌只需要一个参数：左右不再区分，统一优先取左子节点，
		# 左子节点为空时再取右子节点。避免同一种单参数牌因元数据里的
		# LEFT / RIGHT 标记不同而在存在两个结构子节点时算出不同结果。
		var arg: Dictionary = {}
		var has_arg: bool = false
		if has_left:
			arg = left
			has_arg = true
		elif has_right:
			arg = right
			has_arg = true
		if not has_arg:
			return _err("缺少参数", "缺参数")
		if not bool(arg.get("ok", false)):
			return _err("参数无效：" + str(arg.get("error", "无法求值")), "参无效")
		left = arg
		right = arg
	elif arity == ARITY_BOTH:
		if not has_left:
			return _err("缺少左参数", "缺左参数")
		if not bool(left.get("ok", false)):
			return _err("左参数无效：" + str(left.get("error", "无法求值")), "左参无效")
		if not has_right:
			return _err("缺少右参数", "缺右参数")
		if not bool(right.get("ok", false)):
			return _err("右参数无效：" + str(right.get("error", "无法求值")), "右参无效")

	match card_id:
		"pulse":
			return _ok([{"type": "damage", "amount": 3}])
		"aegis":
			return _ok([{"type": "block", "amount": 5}])
		"ember":
			return _ok([{"type": "draw", "amount": 1}, {"type": "stamina", "amount": 1}])
		"mend":
			return _ok([{"type": "heal", "amount": 4}])
		"blade":
			var blade_value: int = int(left["value"]) * 2
			return _ok([{"type": "damage", "amount": blade_value}])
		"ward":
			var ward_value: int = int(left["value"]) * 2
			return _ok([{"type": "block", "amount": ward_value}])
		"twice":
			return _ok(_concat_ops(left["ops"], left["ops"]))
		"echo":
			return _ok(_add_numeric_ops(right["ops"], 2))
		"mul":
			return _ok(_mul_ops(left["ops"], right["ops"]))
		"compose":
			return _ok(_concat_ops(right["ops"], left["ops"]))
		"burst":
			var burst_ops: Array = _concat_ops(left["ops"], right["ops"])
			burst_ops.append_array(right["ops"].duplicate(true))
			return _ok(burst_ops)
		"siphon":
			return _ok([
				{"type": "damage", "amount": int(left["value"])},
				{"type": "block", "amount": int(right["value"])},
			])

	return _err("未知卡牌", "未知卡牌")
