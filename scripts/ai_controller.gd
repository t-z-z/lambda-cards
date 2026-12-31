class_name AIController
extends RefCounted
## 启发式 AI：每一步在“立刻打出一张牌”与“花体力旋转（1）/ 拖拽（4）来解锁更强的牌”之间选择。
## 所有候选动作都只做纯逻辑估算，不会修改真实对局状态。
## 可选“最优解”模式：当前手牌估测有爆发潜力时，对整回合求解并逐步执行完整计划。

const Optimal = preload("res://scripts/ai_optimal.gd")

const WIN_BONUS := 1000.0
const STAMINA_WEIGHT := 0.35
const SETUP_MARGIN := 0.55

const DMG_WEIGHT := 1.0
const BLOCKED_WEIGHT := 0.55
const BLOCK_WEIGHT := 0.62
const HEAL_WEIGHT := 0.85
const DRAW_WEIGHT := 1.1

## 启发式保守策略：手牌不多于该数量时只打高价值牌，留下一些牌为后续最优解爆发做铺垫。
const HEURISTIC_RESERVE_CARDS := 4
const HEURISTIC_HOLD_MIN_VALUE := 4.5

const MODE_HEURISTIC := "heuristic"
const MODE_OPTIMAL := "optimal"
## 当前手牌（不含后续抽牌）的理论伤害上界达到该值或足以斩杀时，才尝试完整最优解搜索。
const OPTIMAL_BURST_DAMAGE := 12
## 取模模式启发式：若伤害上界可能命中归零点（≥ 目标生命 + 护甲），最多用这么久探测精确斩杀线。
const OPTIMAL_PROBE_MS := 300
# 默认保持启发式；可在代码中改为 MODE_OPTIMAL，或调用时传入 mode_override。
static var mode: String = MODE_HEURISTIC

# 最优模式下当前回合的缓存计划（使用节点 uid 表示动作）。
static var _opt_active: bool = false
static var _opt_actions: Array = []
static var _opt_fps: Array = []
static var _opt_cursor: int = 0
# 取模模式启发式本回合已经探测过斩杀线（无论是否命中），避免反复调用求解器。
static var _opt_probe_turn: String = ""


## 返回下一步动作：
##   {"type": "play", "node": TreeNode, "score": float, "lethal": bool}
##   {"type": "rotate", "node": TreeNode, "dir": "left"/"right"}
##   {"type": "swap", "a": TreeNode, "b": TreeNode}
##   {"type": "attach", "node": TreeNode, "parent": TreeNode, "side": "left"/"right"}
##   {"type": "end"}
static func plan_next(state: GameState, who: String = "enemy", setups_left: int = 2, mode_override: String = "") -> Dictionary:
	if state.winner != "" or state.active != who:
		return {"type": "end"}
	var me: PlayerState = state.get_player(who)
	if me.hand_root == null:
		return {"type": "end"}
	var use_mode: String = mode if mode_override == "" else mode_override
	if use_mode == MODE_OPTIMAL:
		var optimal_action: Dictionary = _plan_optimal_next(state, who)
		if not optimal_action.is_empty():
			return optimal_action
	elif state.is_modulo():
		# 取模模式：启发式也先花很小的预算探测“多圈取模后精确归零”的斩杀线；
		# 找到就按求解器计划逐步执行，找不到则保持原有启发式决策。
		var win_action: Dictionary = _plan_modulo_win_probe(state, who)
		if not win_action.is_empty():
			return win_action
	return _plan_heuristic_next(state, who, setups_left)


## 清空最优模式缓存的整回合计划（切换回合/状态不符时也会自动清空）。
static func reset_optimal_plan() -> void:
	_opt_active = false
	_opt_actions = []
	_opt_fps = []
	_opt_cursor = 0
	_opt_probe_turn = ""


static func _plan_heuristic_next(state: GameState, who: String, setups_left: int) -> Dictionary:
	# 1) 当前立刻能打出的最佳卡牌；启发式保守：手牌吃紧时只考虑高价值牌，保留手牌等后续回合凑出最优解爆发。
	var best_play: Dictionary = _best_immediate_play(state, who, true)

	# 2) 若没有直接斩杀，评估“先花体力做一次旋转 / 拖拽”后的最佳出牌
	var best_setup: Dictionary = {}
	if setups_left > 0:
		best_setup = _best_setup(state, who)

	if best_play.is_empty() and best_setup.is_empty():
		return {"type": "end"}
	if best_play.is_empty():
		return best_setup["action"]
	if bool(best_play.get("lethal", false)):
		return _play_action(best_play)
	if not best_setup.is_empty() and float(best_setup["total"]) > float(best_play["total"]) + SETUP_MARGIN:
		return best_setup["action"]
	return _play_action(best_play)


## 保守策略下是否值得打出这次出牌：致命 / 抽牌 / 手牌有富余，或单次收益足够高。
static func _is_worth_playing(me: PlayerState, est: Dictionary) -> bool:
	if bool(est.get("lethal", false)):
		return true
	if int(est.get("draws", 0)) > 0:
		return true
	if me.tree_count > HEURISTIC_RESERVE_CARDS:
		return true
	return float(est.get("value", 0.0)) >= HEURISTIC_HOLD_MIN_VALUE


static func _play_action(best_play: Dictionary) -> Dictionary:
	return {
		"type": "play",
		"node": best_play["node"],
		"score": best_play["total"],
		"lethal": best_play.get("lethal", false),
	}


## 在 state 中为 who 找出收益最高的可直接打出的牌。
## conservative=true 时忽略保守策略下不值得打出的弱牌（保留手牌）。
## 返回 { node, total, lethal, value, draws } 或 {}；total 已包含剩余体力的权重。
static func _best_immediate_play(state: GameState, who: String, conservative: bool = false) -> Dictionary:
	var me: PlayerState = state.get_player(who)
	var best: Dictionary = {}
	var best_total: float = -INF
	for node in me.all_nodes():
		var check: Dictionary = state.can_play_node(who, node)
		if not bool(check["ok"]):
			continue
		var est: Dictionary = estimate_play(state, who, node)
		if conservative and not _is_worth_playing(me, est):
			continue
		if float(est["total"]) > best_total:
			best_total = float(est["total"])
			best = {"node": node, "total": best_total, "lethal": est["lethal"], "value": est["value"], "draws": est.get("draws", 0)}
	return best


## 纯估算：假设在 state 中打出 node 后的收益（不修改 state）。
static func estimate_play(state: GameState, who: String, node: TreeNode) -> Dictionary:
	var me: PlayerState = state.get_player(who)
	var foe_key: String = state.opponent_of(who)
	var foe: PlayerState = state.get_player(foe_key)
	var result: Dictionary = state.evaluate_node(node)
	if not bool(result["ok"]):
		return {"value": -INF, "total": -INF, "lethal": false, "score": -INF, "stamina_left": me.stamina, "draws": 0}

	var cost: int = CardDB.get_cost(node.card_id)
	var stamina_left: int = max(0, me.stamina - cost)
	var score: float = 0.0
	var lethal: bool = false
	var foe_hp: int = foe.hp
	var foe_block: int = foe.block
	var hp_after_removal: int = me.hp
	var slots_after_removal: int = GameState.MAX_HAND - max(0, me.tree_count - 1)
	var cards_in_deck: int = me.deck.size() + me.discard.size() + 1  # +1：打出的牌随后会进入弃牌堆
	var drawn_so_far: int = 0
	var has_more_cards: bool = true
	var modulo: bool = state.is_modulo()
	# 取模模式：一张牌的全部伤害先合并，最后统一结算一次；有限模式保持逐段结算。
	var total_raw_dmg: int = 0
	if modulo:
		for op in result["ops"]:
			if str(op.get("type", "")) == "damage":
				total_raw_dmg += maxi(0, int(op.get("amount", 0)))

	for op in result["ops"]:
		match str(op.get("type", "")):
			"damage":
				if modulo:
					continue
				var raw: int = int(op.get("amount", 0))
				var blocked: int = min(foe_block, raw)
				foe_block -= blocked
				var hp_loss: int = min(foe_hp, raw - blocked)
				foe_hp -= hp_loss
				score += float(hp_loss) * DMG_WEIGHT + float(blocked) * BLOCKED_WEIGHT
				if foe_hp <= 0:
					lethal = true
					score += WIN_BONUS
					break
			"block":
				score += float(int(op.get("amount", 0))) * BLOCK_WEIGHT
			"heal":
				var hr: Dictionary = GameState.resolve_heal(hp_after_removal, me.max_hp, int(op.get("amount", 0)), modulo)
				var healed: int = int(hr["amount"])
				hp_after_removal = int(hr["hp_after"])
				score += float(healed) * HEAL_WEIGHT
			"draw":
				if has_more_cards:
					var want: int = int(op.get("amount", 0))
					var can_draw: int = min(want, max(0, slots_after_removal - drawn_so_far), max(0, cards_in_deck - drawn_so_far))
					drawn_so_far += can_draw
					score += float(can_draw) * DRAW_WEIGHT
			"stamina":
				var gain: int = min(me.max_stamina - stamina_left, int(op.get("amount", 0)))
				stamina_left += gain

	if modulo and total_raw_dmg > 0:
		var dm: Dictionary = GameState.resolve_damage(foe_hp, foe.max_hp, foe_block, total_raw_dmg, true)
		foe_block = int(dm["block_after"])
		foe_hp = int(dm["hp_after"])
		# hp_loss 可能为负（溢出伤害绕回成生命），此时不会被视为收益。
		score += float(int(dm["hp_loss"])) * DMG_WEIGHT + float(int(dm["blocked"])) * BLOCKED_WEIGHT
		if bool(dm["lethal"]):
			lethal = true
			score += WIN_BONUS

	var total: float = score + STAMINA_WEIGHT * float(stamina_left)
	return {"value": score, "total": total, "lethal": lethal, "score": score, "stamina_left": stamina_left, "draws": drawn_so_far}


## 枚举所有一次旋转 / 拖拽（交换或补参数）操作，估算“操作后最佳出牌”的收益，返回最优者。
static func _best_setup(state: GameState, who: String) -> Dictionary:
	var me: PlayerState = state.get_player(who)
	if me.stamina < GameState.ROTATE_COST:
		return {}
	var best: Dictionary = {}
	var best_total: float = -INF

	for node in me.all_nodes():
		if node.left != null:
			var cand_right: Dictionary = _evaluate_setup(state, who, {"type": "rotate", "node": node, "dir": "right"})
			if not cand_right.is_empty() and float(cand_right["total"]) > best_total:
				best_total = float(cand_right["total"])
				best = cand_right
		if node.right != null:
			var cand_left: Dictionary = _evaluate_setup(state, who, {"type": "rotate", "node": node, "dir": "left"})
			if not cand_left.is_empty() and float(cand_left["total"]) > best_total:
				best_total = float(cand_left["total"])
				best = cand_left

	if me.stamina < GameState.DRAG_COST:
		return best
	var nodes: Array = me.all_nodes()
	for i in range(nodes.size()):
		for j in range(i + 1, nodes.size()):
			var a: TreeNode = nodes[i]
			var b: TreeNode = nodes[j]
			# 整棵子树交换：即使根牌相同，只要子树内容不同也可能改变父节点的求值。
			if not bool(state.can_swap(who, a, b)["ok"]):
				continue
			var cand_swap: Dictionary = _evaluate_setup(state, who, {"type": "swap", "a": a, "b": b})
			if not cand_swap.is_empty() and float(cand_swap["total"]) > best_total:
				best_total = float(cand_swap["total"])
				best = cand_swap
	# 拖拽补参数：把一张牌连同其整棵子树移到缺参数槽位。交换与补位都消耗拖拽体力。
	for node in nodes:
		for parent in nodes:
			if parent == node:
				continue
			for side in ["left", "right"]:
				if str(state._missing_slot_kind(parent, side)) == "":
					continue
				if not bool(state.can_attach(who, node, parent, side)["ok"]):
					continue
				var cand_attach: Dictionary = _evaluate_setup(state, who, {"type": "attach", "node": node, "parent": parent, "side": side})
				if not cand_attach.is_empty() and float(cand_attach["total"]) > best_total:
					best_total = float(cand_attach["total"])
					best = cand_attach
	return best


static func _evaluate_setup(state: GameState, who: String, action: Dictionary) -> Dictionary:
	var sim: GameState = state.clone()
	var at: String = str(action["type"])
	if at == "rotate":
		var orig: TreeNode = action["node"]
		var sim_node: TreeNode = sim.get_player(who).find_node(orig.uid)
		var res: Dictionary = sim.rotate(who, sim_node, str(action["dir"]))
		if not bool(res["ok"]):
			return {}
	elif at == "attach":
		var orig_card: TreeNode = action["node"]
		var orig_parent: TreeNode = action["parent"]
		var sim_card: TreeNode = sim.get_player(who).find_node(orig_card.uid)
		var sim_parent: TreeNode = sim.get_player(who).find_node(orig_parent.uid)
		var res_attach: Dictionary = sim.attach_card(who, sim_card, sim_parent, str(action["side"]))
		if not bool(res_attach["ok"]):
			return {}
	else:
		var orig_a: TreeNode = action["a"]
		var orig_b: TreeNode = action["b"]
		var sim_a: TreeNode = sim.get_player(who).find_node(orig_a.uid)
		var sim_b: TreeNode = sim.get_player(who).find_node(orig_b.uid)
		var res_swap: Dictionary = sim.swap_cards(who, sim_a, sim_b)
		if not bool(res_swap["ok"]):
			return {}
	# 操作后必须还能打出一张“值得打”的牌（手牌吃紧时跳过弱牌），否则这次操作没有意义。
	var follow_up: Dictionary = _best_immediate_play(sim, who, true)
	if follow_up.is_empty():
		return {}
	return {
		"action": action,
		"total": float(follow_up["total"]),
		"follow_up_card": str(follow_up["node"].card_id),
		"lethal": bool(follow_up["lethal"]),
	}


# ---------------------------------------------------------------------------
# 最优模式：爆发估测 + 整回合计划缓存执行
# ---------------------------------------------------------------------------

## 当前回合是否值得尝试最优解：只估测“已有的牌”能否打出爆发/斩杀。
static func _should_try_optimal(state: GameState, who: String) -> bool:
	var foe: PlayerState = state.get_player(state.opponent_of(who))
	var need: int = foe.hp + foe.block
	var bound: int = Optimal.estimate_hand_damage(state, who)
	return bound >= need or bound >= OPTIMAL_BURST_DAMAGE


## 返回最优模式的下一步动作；返回 {} 表示交回启发式 AI。
static func _plan_optimal_next(state: GameState, who: String) -> Dictionary:
	var fp: String = _state_fingerprint(state, who)
	if _opt_active and _opt_cursor < _opt_fps.size() and str(_opt_fps[_opt_cursor]) == fp:
		if _opt_cursor >= _opt_actions.size():
			return {"type": "end"}
		var raw: Dictionary = _opt_actions[_opt_cursor]
		var act: Dictionary = _resolve_uid_action(state, who, raw)
		if act.is_empty():
			reset_optimal_plan()
			return {}
		_opt_cursor += 1
		return act
	# 状态变化（新回合或外部改动）：清掉旧计划重新判断。
	reset_optimal_plan()
	if not _should_try_optimal(state, who):
		return {}

	var result: Dictionary = Optimal.plan_turn(state, who)
	var raw_plan: Array = result.get("plan", [])
	if raw_plan.is_empty():
		# 估测有爆发但最优搜索没有可提升动作：直接结束回合。
		_opt_active = true
		_opt_actions = []
		_opt_fps = [fp]
		_opt_cursor = 0
		return {"type": "end"}
	return _cache_optimal_plan(state, who, fp, raw_plan)


## 取模模式下的一次斩杀探测：只有伤害上界足以越过归零点时才调用求解器，且只采纳“确实斩杀”的计划。
static func _plan_modulo_win_probe(state: GameState, who: String) -> Dictionary:
	var fp: String = _state_fingerprint(state, who)
	if _opt_active and _opt_cursor < _opt_fps.size() and str(_opt_fps[_opt_cursor]) == fp:
		if _opt_cursor >= _opt_actions.size():
			reset_optimal_plan()
			return {}
		var raw_act: Dictionary = _opt_actions[_opt_cursor]
		var act: Dictionary = _resolve_uid_action(state, who, raw_act)
		if act.is_empty():
			reset_optimal_plan()
			return {}
		_opt_cursor += 1
		if str(act.get("type", "")) == "play":
			act["lethal"] = true
		return act
	if _opt_active:
		reset_optimal_plan()
	var token: String = _turn_token(state, who)
	if _opt_probe_turn == token:
		return {}
	var foe: PlayerState = state.get_player(state.opponent_of(who))
	# 取模斩杀要求有效伤害 ≡ 当前生命（mod 上限），因此累计伤害至少要达到 生命 + 护甲。
	var need: int = foe.hp + foe.block
	if need <= 0 or Optimal.estimate_hand_damage(state, who) < need:
		return {}
	_opt_probe_turn = token
	var result: Dictionary = Optimal.plan_turn(state, who, [], OPTIMAL_PROBE_MS)
	if not bool(Optimal.last_stats.get("win", false)):
		return {}
	var raw_plan: Array = result.get("plan", [])
	if raw_plan.is_empty():
		return {}
	var first: Dictionary = _cache_optimal_plan(state, who, fp, raw_plan)
	if str(first.get("type", "")) == "play":
		first["lethal"] = true
	return first


## 当前回合标识：用于保证取模启发式的斩杀探测每回合最多一次（每回合双方各行动一次）。
static func _turn_token(state: GameState, who: String) -> String:
	return "%s|%s|%d" % [state.rule_mode, who, state.round_number]


## 在克隆上完整预演一遍最优计划，校验合法并记录每一步之后的状态指纹后开始执行。
static func _cache_optimal_plan(state: GameState, who: String, fp: String, raw_plan: Array) -> Dictionary:
	var sim: GameState = state.clone()
	var valid: Array = []
	var fps: Array = [fp]
	for raw in raw_plan:
		var sim_act: Dictionary = _resolve_uid_action(sim, who, raw)
		if sim_act.is_empty():
			break
		if not _apply_action_to_state(sim, who, sim_act):
			break
		valid.append(raw.duplicate(true))
		fps.append(_state_fingerprint(sim, who))
	if valid.is_empty():
		return {}

	_opt_active = true
	_opt_actions = valid
	_opt_fps = fps
	_opt_cursor = 0
	var first: Dictionary = _resolve_uid_action(state, who, valid[0])
	if first.is_empty():
		reset_optimal_plan()
		return {}
	_opt_cursor = 1
	return first


static func _resolve_uid_action(state: GameState, who: String, raw: Dictionary) -> Dictionary:
	var me: PlayerState = state.get_player(who)
	var at: String = str(raw.get("type", ""))
	match at:
		"play":
			var node: TreeNode = me.find_node(int(raw.get("uid", -1)))
			if node == null:
				return {}
			return {"type": "play", "node": node}
		"rotate":
			var node_r: TreeNode = me.find_node(int(raw.get("uid", -1)))
			if node_r == null:
				return {}
			return {"type": "rotate", "node": node_r, "dir": str(raw.get("dir", "right"))}
		"swap":
			var a: TreeNode = me.find_node(int(raw.get("uid_a", raw.get("uid", -1))))
			var b: TreeNode = me.find_node(int(raw.get("uid_b", -1)))
			if a == null or b == null:
				return {}
			return {"type": "swap", "a": a, "b": b}
		"attach":
			var node_a: TreeNode = me.find_node(int(raw.get("uid", -1)))
			var parent: TreeNode = me.find_node(int(raw.get("parent_uid", -1)))
			if node_a == null or parent == null:
				return {}
			return {
				"type": "attach", "node": node_a, "parent": parent,
				"side": str(raw.get("side", "left")),
			}
	return {}


static func _apply_action_to_state(state: GameState, who: String, act: Dictionary) -> bool:
	match str(act.get("type", "")):
		"play":
			return bool(state.play_card(who, act["node"]).get("ok", false))
		"rotate":
			return bool(state.rotate(who, act["node"], str(act["dir"])).get("ok", false))
		"swap":
			return bool(state.swap_cards(who, act["a"], act["b"]).get("ok", false))
		"attach":
			return bool(state.attach_card(who, act["node"], act["parent"], str(act["side"])).get("ok", false))
	return false


static func _tree_fingerprint(node: TreeNode) -> String:
	if node == null:
		return "."
	return "%d:%s(%s,%s)" % [
		node.uid, node.card_id, _tree_fingerprint(node.left), _tree_fingerprint(node.right),
	]


static func _cards_fingerprint(cards: Array) -> String:
	var out: String = ""
	for c in cards:
		out += str(c) + ","
	return out


static func _state_fingerprint(state: GameState, who: String) -> String:
	var me: PlayerState = state.get_player(who)
	var foe: PlayerState = state.get_player(state.opponent_of(who))
	return "%s|%s|%s|%d|%d|%d,%d,%d,%d|%d,%d|%d|%d|%s|%s|%s|%d|%d|%d|%d" % [
		state.rule_mode, state.active, state.winner, state.round_number, state.uid_counter,
		me.hp, me.block, me.stamina, me.tree_count,
		foe.hp, foe.block, state.rng.seed, state.rng.state,
		_tree_fingerprint(me.hand_root),
		_cards_fingerprint(me.deck), _cards_fingerprint(me.discard),
		me.max_hp, foe.max_hp, me.max_stamina, foe.max_stamina,
	]
