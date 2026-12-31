class_name GameState
extends RefCounted
## Lambda Cards 的纯逻辑引擎。
## 不依赖任何界面节点，可以被无头测试、AI 模拟和界面共同调用。
##
## 规则摘要：
##  - 手牌是一棵二叉表达式树：左侧节点 = 左参数，右侧节点 = 右参数；
##    只有一个参数时，它就是该牌唯一的参数，不再区分左右。
##  - 打出一张牌时只消耗这张牌本身，参数牌不消耗。
##  - 抽牌 / 补牌按层序填入最靠左的空位；手牌上限 9 张。
##  - 旋转节点消耗 1 点体力；拖拽卡牌（交换位置或补到缺参数的位置）消耗 4 点体力。
##  - 先手起手 6 张，后手起手 8 张；双方首回合不抽牌，此后每回合开始抽 2 张。
##
## 规则模式：
##  - 取模模式（modulo，默认）：一张牌结算时先合并它的全部伤害，扣除目标护甲后，
##    对目标血量上限取模：新生命 = (旧生命 - 剩余伤害) mod 上限；余数为 0 即斩杀，
##    否则余数就是新生命（落在 1..上限 内）。溢出伤害不会直接杀死目标，而是绕回生命。
##    治疗同样对自身血量上限取模回绕，余数为 0 时视为满血（上限本身）。
##  - 有限模式（standard）：生命降至 0 即落败，治疗不超过生命上限。

const MAX_HP := 30
const MAX_STAMINA := 12
## 左侧角色面板可调整的数值范围。
const MIN_MAX_HP := 1
const MAX_MAX_HP := 99
const MIN_MAX_STAMINA := 1
const MAX_MAX_STAMINA := 20
const MODE_STANDARD := "standard"
const MODE_MODULO := "modulo"
## 取模模式的模数下限：模数为 1 时生命只有 1，任何伤害都会归零，失去取模意义。
const MIN_MOD_MAX_HP := 2
const START_HAND := 6
const DRAW_PER_TURN := 2
const MAX_HAND := 9
const ROTATE_COST := 1
const DRAG_COST := 4
## 兼容旧引用：拖拽交换与拖拽补参使用同一份体力消耗。
const SWAP_COST := DRAG_COST

var player: PlayerState = null
var enemy: PlayerState = null
var active: String = "player"
## 规则模式："standard"（有限模式）或 "modulo"（按血量上限取模，默认）。
var rule_mode: String = MODE_MODULO
## 玩家回合序号，从 1 开始。
var round_number: int = 0
## "" 表示未分胜负；否则为 "player" / "enemy"。
var winner: String = ""
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var uid_counter: int = 0

## 统计信息（只统计真正扣除的生命 / 打出的牌数）。
var total_damage: Dictionary = {"player": 0, "enemy": 0}
var cards_played: Dictionary = {"player": 0, "enemy": 0}


# ---------------------------------------------------------------------------
# 对局初始化与回合
# ---------------------------------------------------------------------------

## 默认角色设定：玩家（调用者，手动）与对手（柯里化幽灵，人机）。
static func default_setup() -> Dictionary:
	return {
		"player": {"is_ai": false, "max_hp": MAX_HP, "max_stamina": MAX_STAMINA},
		"enemy": {"is_ai": true, "max_hp": MAX_HP, "max_stamina": MAX_STAMINA},
	}


## 规范化规则模式名称：未知取值一律回退到默认的取模模式。
static func normalize_mode(mode: String) -> String:
	return MODE_STANDARD if mode == MODE_STANDARD else MODE_MODULO


## 当前模式是否为取模模式。
func is_modulo() -> bool:
	return rule_mode == MODE_MODULO


## 指定模式下允许设置的血量上限范围（取模模式模数至少为 2）。
static func hp_bounds(mode: String = MODE_MODULO) -> Vector2i:
	if mode == MODE_STANDARD:
		return Vector2i(MIN_MAX_HP, MAX_MAX_HP)
	return Vector2i(MIN_MOD_MAX_HP, MAX_MAX_HP)


func new_game(seed_value: int = -1, setup: Dictionary = {}, mode: String = MODE_MODULO) -> void:
	if seed_value >= 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	rule_mode = normalize_mode(mode)
	uid_counter = 0
	winner = ""
	active = "player"
	round_number = 0
	total_damage = {"player": 0, "enemy": 0}
	cards_played = {"player": 0, "enemy": 0}

	player = _make_player("player", "调用者", "CALLER", setup)
	enemy = _make_player("enemy", "柯里化幽灵", "CURRY", setup)
	draw_cards(player, START_HAND)
	draw_cards(enemy, START_HAND + DRAW_PER_TURN)
	begin_turn("player")


func _make_player(p_key: String, p_name: String, p_en: String, setup: Dictionary = {}) -> PlayerState:
	var raw = setup.get(p_key, {}) if setup is Dictionary else {}
	var cfg: Dictionary = raw if raw is Dictionary else {}
	var p := PlayerState.new()
	p.key = p_key
	p.display_name = p_name
	p.en_name = p_en
	p.is_ai = bool(cfg.get("is_ai", p_key == "enemy"))
	var hp_range: Vector2i = hp_bounds(rule_mode)
	p.max_hp = clampi(int(cfg.get("max_hp", MAX_HP)), hp_range.x, hp_range.y)
	p.hp = p.max_hp
	p.block = 0
	p.max_stamina = clampi(int(cfg.get("max_stamina", MAX_STAMINA)), MIN_MAX_STAMINA, MAX_MAX_STAMINA)
	p.stamina = p.max_stamina
	p.deck = CardDB.make_deck()
	_shuffle(p.deck)
	p.discard = []
	p.hand_root = null
	p.tree_count = 0
	return p


func get_player(who: String) -> PlayerState:
	return player if who == "player" else enemy


func is_ai(who: String) -> bool:
	return get_player(who).is_ai


## 修改角色控制类型（false = 玩家手动，true = 人机自动）。返回是否真的发生了变化。
func set_ai(who: String, value: bool) -> bool:
	if who != "player" and who != "enemy":
		return false
	var p: PlayerState = get_player(who)
	if p.is_ai == value:
		return false
	p.is_ai = value
	return true


## 修改血量上限：增加上限时同步补足新增部分（保持已受伤害不变），减少时把当前生命压到新上限内。
func set_max_hp(who: String, value: int) -> bool:
	if who != "player" and who != "enemy":
		return false
	var p: PlayerState = get_player(who)
	var hp_range: Vector2i = hp_bounds(rule_mode)
	var v: int = clampi(value, hp_range.x, hp_range.y)
	if p.max_hp == v:
		return false
	var delta: int = v - p.max_hp
	p.max_hp = v
	p.hp = clampi(p.hp + delta, 1, v)
	return true


## 修改体力上限：同样保持已消耗的体力不变，当前体力始终落在 [0, 上限] 内。
func set_max_stamina(who: String, value: int) -> bool:
	if who != "player" and who != "enemy":
		return false
	var p: PlayerState = get_player(who)
	var v: int = clampi(value, MIN_MAX_STAMINA, MAX_MAX_STAMINA)
	if p.max_stamina == v:
		return false
	var delta: int = v - p.max_stamina
	p.max_stamina = v
	p.stamina = clampi(p.stamina + delta, 0, v)
	return true


## 导出当前角色设定（可用于下一局沿用）。
func player_setup(who: String) -> Dictionary:
	var p: PlayerState = get_player(who)
	return {"is_ai": p.is_ai, "max_hp": p.max_hp, "max_stamina": p.max_stamina}


func opponent_of(who: String) -> String:
	return "enemy" if who == "player" else "player"


func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


func _next_uid() -> int:
	uid_counter += 1
	return uid_counter


## 开始某一方的回合：切换行动方、护甲清零、体力回满、抽牌。
func begin_turn(who: String) -> Dictionary:
	var p: PlayerState = get_player(who)
	var opening_turn: bool = (who == "player" and round_number == 0) or (who == "enemy" and round_number == 1)
	active = who
	p.block = 0
	p.stamina = p.max_stamina
	if who == "enemy" and round_number == 1:
		p.stamina = maxi(0, p.max_stamina - 2)
	if who == "player":
		round_number += 1
	var drawn: Array = [] if opening_turn else draw_cards(p, DRAW_PER_TURN)
	return {"who": who, "drawn": drawn, "round": round_number}


## 抽牌：若牌堆为空则把弃牌堆洗回牌堆；手牌达到上限后不再抽。
## 返回实际抽到的卡牌 id 列表。
func draw_cards(p: PlayerState, count: int) -> Array:
	var drawn: Array = []
	for _i in range(count):
		if p.tree_count >= MAX_HAND:
			break
		if p.deck.is_empty():
			if p.discard.is_empty():
				break
			p.deck = p.discard.duplicate()
			p.discard.clear()
			_shuffle(p.deck)
		var card_id: String = str(p.deck.pop_back())
		var node := TreeNode.new(_next_uid(), card_id)
		p.add_node_bfs(node)
		drawn.append(card_id)
	return drawn


# ---------------------------------------------------------------------------
# 求值与出牌
# ---------------------------------------------------------------------------

## 递归求值以 node 为根的表达式。纯函数，不修改状态。
func evaluate_node(node: TreeNode) -> Dictionary:
	if node == null:
		return {"ok": false, "value": 0, "ops": [], "error": "空节点", "short_error": "空节点"}
	if not CardDB.has_card(node.card_id):
		return {"ok": false, "value": 0, "ops": [], "error": "未知卡牌", "short_error": "未知卡牌"}
	var has_left: bool = node.left != null
	var has_right: bool = node.right != null
	var left_res: Dictionary = evaluate_node(node.left) if has_left else {}
	var right_res: Dictionary = evaluate_node(node.right) if has_right else {}
	return CardDB.eval(node.card_id, left_res, right_res, has_left, has_right)


## 检查某张牌现在能否被打出，同时返回求值结果。
func can_play_node(who: String, node: TreeNode) -> Dictionary:
	if winner != "":
		return {"ok": false, "reason": "对局已经结束", "short": "对局结束", "result": {}}
	if active != who:
		return {"ok": false, "reason": "现在不是你的回合", "short": "等待回合", "result": {}}
	var p: PlayerState = get_player(who)
	if node == null or not p.contains_node(node):
		return {"ok": false, "reason": "这张牌不在手牌树中", "short": "不在手牌", "result": {}}
	var result: Dictionary = evaluate_node(node)
	if not bool(result["ok"]):
		return {"ok": false, "reason": str(result["error"]), "short": str(result["short_error"]), "result": result}
	var cost: int = CardDB.get_cost(node.card_id)
	if p.stamina < cost:
		return {
			"ok": false,
			"reason": "体力不足（需要 %d，当前 %d）" % [cost, p.stamina],
			"short": "体力不足",
			"result": result,
		}
	return {"ok": true, "reason": "", "short": "", "cost": cost, "result": result}


## 结算一次伤害（只读工具，不修改状态）。raw 是伤害牌合并后的总伤害，block 是目标当前护甲。
## 有限模式：伤害先扣护甲，再扣除生命（最低 0，到 0 即斩杀）。
## 取模模式：伤害先扣护甲，再把剩余伤害一次性对 max_hp 取模；
##   余数为 0 即斩杀（hp_after = 0），否则余数就是新生命（1..max_hp-1）。
##   hp_loss = 旧生命 - 新生命，绕回时可能为负；overflow = 超出旧生命的那部分伤害。
static func resolve_damage(hp: int, max_hp: int, block: int, raw: int, modulo: bool) -> Dictionary:
	var raw_safe: int = maxi(0, raw)
	var blocked: int = mini(maxi(0, block), raw_safe)
	var effective: int = raw_safe - blocked
	var block_after: int = maxi(0, block) - blocked
	if effective <= 0:
		return {
			"blocked": blocked, "block_after": block_after, "effective": 0,
			"hp_after": hp, "hp_loss": 0, "overflow": 0, "wraps": 0, "lethal": false,
		}
	if not modulo:
		var hp_after: int = maxi(0, hp - effective)
		return {
			"blocked": blocked, "block_after": block_after, "effective": effective,
			"hp_after": hp_after, "hp_loss": hp - hp_after, "overflow": 0, "wraps": 0,
			"lethal": hp_after <= 0,
		}
	var mod: int = maxi(1, max_hp)
	var residue: int = ((hp - effective) % mod + mod) % mod
	var overflow: int = maxi(0, effective - hp)
	var wraps: int = 0
	if overflow > 0:
		wraps = (overflow + mod - 1) / mod
	if residue == 0:
		return {
			"blocked": blocked, "block_after": block_after, "effective": effective,
			"hp_after": 0, "hp_loss": hp, "overflow": overflow, "wraps": wraps, "lethal": true,
		}
	return {
		"blocked": blocked, "block_after": block_after, "effective": effective,
		"hp_after": residue, "hp_loss": hp - residue, "overflow": overflow, "wraps": wraps,
		"lethal": false,
	}


## 结算一次治疗（只读工具，不修改状态）。raw 是治疗牌合并后的总治疗量。
## 有限模式：治疗不超过生命上限（超出部分浪费）。
## 取模模式：新生命 = (旧生命 + 治疗) mod 上限；余数为 0 时视为满血（上限本身），
##   溢出治疗绕回而非浪费。overflow = 超过上限的治疗量；wraps = 绕回的圈数。
##   amount = 新生命 - 旧生命，绕回时可能为负。
static func resolve_heal(hp: int, max_hp: int, raw: int, modulo: bool) -> Dictionary:
	var mod: int = maxi(1, max_hp)
	var raw_safe: int = maxi(0, raw)
	if raw_safe <= 0:
		return {"hp_after": hp, "amount": 0, "overflow": 0, "wraps": 0}
	if not modulo:
		var hp_after_std: int = mini(mod, hp + raw_safe)
		return {"hp_after": hp_after_std, "amount": hp_after_std - hp, "overflow": 0, "wraps": 0}
	var total: int = hp + raw_safe
	var overflow: int = maxi(0, total - mod)
	var wraps: int = 0
	if overflow > 0:
		wraps = (overflow + mod - 1) / mod
	var residue: int = ((total % mod) + mod) % mod
	var hp_after: int = mod if residue == 0 else residue
	return {"hp_after": hp_after, "amount": hp_after - hp, "overflow": overflow, "wraps": wraps}


## 打出一张牌并立即结算全部效果。
## 返回 { ok, card_id, result, ops, events, winner, stamina_left } 或 { ok:false, reason }。
func play_card(who: String, node: TreeNode) -> Dictionary:
	var check: Dictionary = can_play_node(who, node)
	if not bool(check["ok"]):
		return {"ok": false, "reason": str(check["reason"])}

	var p: PlayerState = get_player(who)
	var foe_key: String = opponent_of(who)
	var foe: PlayerState = get_player(foe_key)
	var card_id: String = node.card_id
	var cost: int = CardDB.get_cost(card_id)
	var result: Dictionary = check["result"]

	# 先扣除体力、消耗打出的牌，再结算效果。
	# 这样效果里的抽牌可以立刻利用空出的树节点，且打出的牌已进入弃牌堆。
	p.stamina -= cost
	p.discard.append(card_id)
	p.remove_node(node)
	cards_played[who] = int(cards_played.get(who, 0)) + 1

	var events: Array = []
	var ops: Array = result["ops"]
	if rule_mode == MODE_MODULO:
		# 取模模式：先把整张牌的全部伤害合并（双重等组合产生的多段伤害等价），
		# 其余效果按原顺序结算，最后把合并后的伤害一次性对目标血量上限取模。
		var total_raw: int = 0
		for op in ops:
			if str(op.get("type", "")) == "damage":
				total_raw += maxi(0, int(op.get("amount", 0)))
		for op in ops:
			match str(op.get("type", "")):
				"block":
					var before_block_m: int = p.block
					p.block += int(op.get("amount", 0))
					events.append({"type": "block", "amount": p.block - before_block_m, "who": who, "block": p.block})
				"heal":
					var raw_heal_m: int = int(op.get("amount", 0))
					var before_hp_m: int = p.hp
					var hm: Dictionary = resolve_heal(p.hp, p.max_hp, raw_heal_m, true)
					p.hp = int(hm["hp_after"])
					events.append({
						"type": "heal", "amount": int(hm["amount"]), "raw": raw_heal_m, "who": who, "hp": p.hp,
						"old_hp": before_hp_m, "overflow": int(hm["overflow"]), "wraps": int(hm["wraps"]),
						"modulo": true, "max_hp": p.max_hp,
					})
				"draw":
					var requested_m: int = int(op.get("amount", 0))
					var drawn_m: Array = draw_cards(p, requested_m)
					events.append({"type": "draw", "cards": drawn_m, "requested": requested_m, "who": who})
				"stamina":
					var before_stamina_m: int = p.stamina
					p.stamina = min(p.max_stamina, p.stamina + int(op.get("amount", 0)))
					events.append({"type": "stamina", "amount": p.stamina - before_stamina_m, "who": who, "stamina": p.stamina})
		if total_raw > 0:
			var old_hp: int = foe.hp
			var dm: Dictionary = resolve_damage(old_hp, foe.max_hp, foe.block, total_raw, true)
			foe.block = int(dm["block_after"])
			foe.hp = int(dm["hp_after"])
			# 统计“实际打掉的生命”：绕回时只计溢出前打掉的部分（最多为旧生命）。
			total_damage[who] = int(total_damage.get(who, 0)) + mini(old_hp, int(dm["effective"]))
			events.append({
				"type": "damage", "raw": total_raw, "blocked": int(dm["blocked"]), "effective": int(dm["effective"]),
				"hp_loss": int(dm["hp_loss"]), "overflow": int(dm["overflow"]), "wraps": int(dm["wraps"]),
				"lethal": bool(dm["lethal"]), "modulo": true, "max_hp": foe.max_hp, "old_hp": old_hp,
				"target": foe_key, "target_hp": foe.hp, "target_block": foe.block,
			})
			if bool(dm["lethal"]):
				winner = who
	else:
		for op in ops:
			if winner != "":
				break
			match str(op.get("type", "")):
				"damage":
					var raw: int = int(op.get("amount", 0))
					var blocked: int = min(foe.block, raw)
					foe.block -= blocked
					var hp_loss: int = min(foe.hp, raw - blocked)
					foe.hp -= hp_loss
					total_damage[who] = int(total_damage.get(who, 0)) + hp_loss
					events.append({
						"type": "damage", "raw": raw, "blocked": blocked, "hp_loss": hp_loss,
						"target": foe_key, "target_hp": foe.hp, "target_block": foe.block,
					})
					if foe.hp <= 0:
						winner = who
				"block":
					var before_block: int = p.block
					p.block += int(op.get("amount", 0))
					events.append({"type": "block", "amount": p.block - before_block, "who": who, "block": p.block})
				"heal":
					var raw_heal: int = int(op.get("amount", 0))
					var before_hp: int = p.hp
					var hs: Dictionary = resolve_heal(p.hp, p.max_hp, raw_heal, false)
					p.hp = int(hs["hp_after"])
					events.append({"type": "heal", "amount": int(hs["amount"]), "raw": raw_heal, "who": who, "hp": p.hp})
				"draw":
					var requested: int = int(op.get("amount", 0))
					var drawn: Array = draw_cards(p, requested)
					events.append({"type": "draw", "cards": drawn, "requested": requested, "who": who})
				"stamina":
					var before_stamina: int = p.stamina
					p.stamina = min(p.max_stamina, p.stamina + int(op.get("amount", 0)))
					events.append({"type": "stamina", "amount": p.stamina - before_stamina, "who": who, "stamina": p.stamina})

	return {
		"ok": true,
		"card_id": card_id,
		"result": result,
		"ops": ops.duplicate(true),
		"events": events,
		"winner": winner,
		"stamina_left": p.stamina,
	}


# ---------------------------------------------------------------------------
# 树操作：旋转与交换（消耗体力）
# ---------------------------------------------------------------------------

func can_rotate(who: String, node: TreeNode, dir: String) -> Dictionary:
	if winner != "":
		return {"ok": false, "reason": "对局已经结束"}
	if active != who:
		return {"ok": false, "reason": "现在不是你的回合"}
	var p: PlayerState = get_player(who)
	if node == null or not p.contains_node(node):
		return {"ok": false, "reason": "节点不在手牌树中"}
	if p.stamina < ROTATE_COST:
		return {"ok": false, "reason": "体力不足（旋转需要 %d 点体力）" % ROTATE_COST}
	if dir == "right" and node.left == null:
		return {"ok": false, "reason": "右旋需要左参数"}
	if dir == "left" and node.right == null:
		return {"ok": false, "reason": "左旋需要右参数"}
	if dir != "left" and dir != "right":
		return {"ok": false, "reason": "未知的旋转方向"}
	return {"ok": true, "reason": ""}


## dir == "right"：右旋（左参数上升）；dir == "left"：左旋（右参数上升）。
func rotate(who: String, node: TreeNode, dir: String) -> Dictionary:
	var check: Dictionary = can_rotate(who, node, dir)
	if not bool(check["ok"]):
		return check
	var p: PlayerState = get_player(who)
	var card_name: String = CardDB.card_name(node.card_id)
	var ok: bool = false
	if dir == "right":
		ok = p.rotate_right(node)
	else:
		ok = p.rotate_left(node)
	if not ok:
		return {"ok": false, "reason": "旋转失败"}
	p.stamina -= ROTATE_COST
	return {"ok": true, "card_id": node.card_id, "card_name": card_name, "dir": dir, "stamina_left": p.stamina}


func can_swap(who: String, a: TreeNode, b: TreeNode) -> Dictionary:
	if winner != "":
		return {"ok": false, "reason": "对局已经结束"}
	if active != who:
		return {"ok": false, "reason": "现在不是你的回合"}
	var p: PlayerState = get_player(who)
	if a == null or b == null or a == b:
		return {"ok": false, "reason": "需要选择两张不同的卡牌"}
	if not p.contains_node(a) or not p.contains_node(b):
		return {"ok": false, "reason": "节点不在手牌树中"}
	if a == p.hand_root or b == p.hand_root:
		return {"ok": false, "reason": "根节点不能直接拖拽交换"}
	if p.subtree_contains(a, b) or p.subtree_contains(b, a):
		return {"ok": false, "reason": "不能与自己的子树交换"}
	if p.stamina < DRAG_COST:
		return {"ok": false, "reason": "体力不足（拖拽需要 %d 点体力）" % DRAG_COST}
	return {"ok": true}


## 交换两棵互不包含的子树（各自携带全部参数互换位置），消耗拖拽体力。
func swap_cards(who: String, a: TreeNode, b: TreeNode) -> Dictionary:
	var check: Dictionary = can_swap(who, a, b)
	if not bool(check["ok"]):
		return check
	var p: PlayerState = get_player(who)
	var name_a: String = CardDB.card_name(a.card_id)
	var name_b: String = CardDB.card_name(b.card_id)
	if not p.swap_subtrees(a, b):
		return {"ok": false, "reason": "交换失败"}
	p.stamina -= DRAG_COST
	return {"ok": true, "name_a": name_a, "name_b": name_b, "stamina_left": p.stamina}


## 目标槽位是否缺参数：原子牌不接受参数；单参数牌只在完全没有任何参数时可补；
## 双参数牌按缺少的 left / right 槽位逐侧判断。
func _missing_slot_kind(node: TreeNode, side: String) -> String:
	if node == null or (side != "left" and side != "right"):
		return ""
	var arity: String = CardDB.get_arity(node.card_id)
	if arity == CardDB.ARITY_NONE:
		return ""
	if arity == CardDB.ARITY_BOTH:
		if node.get_child(side) == null:
			return side
		return ""
	# 一元牌：两个位置都空时缺一个参数；已有一个参数后不再区分左右。
	if node.left == null and node.right == null:
		return "any"
	return ""


func can_attach(who: String, node: TreeNode, parent: TreeNode, side: String) -> Dictionary:
	if winner != "":
		return {"ok": false, "reason": "对局已经结束"}
	if active != who:
		return {"ok": false, "reason": "现在不是你的回合"}
	var p: PlayerState = get_player(who)
	if node == null or parent == null:
		return {"ok": false, "reason": "需要选择卡牌和目标位置"}
	if node == parent:
		return {"ok": false, "reason": "不能把卡牌补到自己身上"}
	if not p.contains_node(node) or not p.contains_node(parent):
		return {"ok": false, "reason": "节点不在手牌树中"}
	if node == p.hand_root or p.subtree_contains(node, parent):
		return {"ok": false, "reason": "不能把卡牌拖进自己的子树"}
	var slot_kind: String = _missing_slot_kind(parent, side)
	if slot_kind == "":
		return {"ok": false, "reason": "这个位置不缺参数"}
	if p.stamina < DRAG_COST:
		return {"ok": false, "reason": "体力不足（拖拽需要 %d 点体力）" % DRAG_COST}
	return {"ok": true, "slot_kind": slot_kind}


## 把 node 及其整棵子树拖到 parent 的缺参数槽位上，成为它的新参数，消耗拖拽体力。
## 原位置变为空子树；根节点和把节点拖进自己子树的操作会被拒绝。
func attach_card(who: String, node: TreeNode, parent: TreeNode, side: String) -> Dictionary:
	var check: Dictionary = can_attach(who, node, parent, side)
	if not bool(check["ok"]):
		return check
	var p: PlayerState = get_player(who)
	var card_id: String = node.card_id
	var card_name: String = CardDB.card_name(node.card_id)
	var parent_card_id: String = parent.card_id
	var parent_name: String = CardDB.card_name(parent.card_id)
	var old_info: Dictionary = p.find_parent(node)
	var old_parent: TreeNode = old_info["parent"]
	var old_parent_name: String = CardDB.card_name(old_parent.card_id) if old_parent != null else ""
	if not p.attach_node(node, parent, side):
		return {"ok": false, "reason": "补参数失败"}
	p.stamina -= DRAG_COST
	return {
		"ok": true,
		"card_id": card_id,
		"card_name": card_name,
		"parent_card_id": parent_card_id,
		"parent_name": parent_name,
		"old_parent_name": old_parent_name,
		"side": side,
		"slot_kind": str(check.get("slot_kind", "")),
		"stamina_left": p.stamina,
	}


# ---------------------------------------------------------------------------
# 克隆（供 AI 搜索使用）
# ---------------------------------------------------------------------------

func clone() -> GameState:
	var copy := GameState.new()
	copy.player = player.clone()
	copy.enemy = enemy.clone()
	copy.active = active
	copy.rule_mode = rule_mode
	copy.round_number = round_number
	copy.winner = winner
	copy.rng.seed = rng.seed
	copy.rng.state = rng.state
	copy.uid_counter = uid_counter
	copy.total_damage = total_damage.duplicate()
	copy.cards_played = cards_played.duplicate()
	return copy
