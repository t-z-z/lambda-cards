extends RefCounted
## 单局（当前回合）最优解求解器。
## 把当前回合看成一个确定性的状态图搜索问题：
##   状态 = 手牌树 + 体力 + 敌方生命/护甲 + 牌堆/弃牌堆（含抽牌与洗牌）
##   动作 = 出牌 / 旋转 / 交换子树 / 补参数
##   目标 = 斩杀优先，其次最大化本回合的有效伤害。
## 搜索使用分支定界 DFS + 支配剪枝 + 伤害上界剪枝；找到斩杀后可立即停止。
##
## 上界：若手牌里没有「余烬」，本回合不会再有抽牌，于是手牌的多重集只会变小。
## 预处理出每个子集、每个根牌能打出的最大伤害，再对所有剩余牌求和（忽略体力/树形限制，
## 因此是合法上界），能够剪掉大量“转来转去但打不出更高伤害”的分支。
##
## 为了速度，求解器内部使用紧凑的树数组状态（不创建 TreeNode / 完整 GameState），
## 只保留影响本回合决策的字段；牌面效果求值与正式规则保持逐条一致。

const WIN_SCORE := 1_000_000_000_000
const HP_WEIGHT := 100_000
const MAX_STATES := 400_000
const MAX_ACTIONS := 64
const MAX_HAND := 9
const MAX_STAMINA := 12
# 有余烬时先跑一个很窄的启发式 beam 搜索，尽早找到斩杀线（不参与非斩杀最优性证明）。
const BEAM_WIDTH := 128
const BEAM_MAX_DEPTH := 24
const BEAM_MAX_EXPANDED := 1500

const C_PULSE := 0
const C_AEGIS := 1
const C_EMBER := 2
const C_MEND := 3
const C_BLADE := 4
const C_WARD := 5
const C_TWICE := 6
const C_ECHO := 7
const C_DOT := 8
const C_COMPOSE := 9
const C_BURST := 10
const C_SIPHON := 11

const CARD_IDS := [
	"pulse", "aegis", "ember", "mend", "blade", "ward",
	"twice", "echo", "dot", "compose", "burst", "siphon",
]
const CARD_CHARS := ["p", "a", "e", "m", "b", "w", "t", "c", "d", "o", "r", "s"]
const CARD_COST := [1, 1, 0, 1, 2, 1, 2, 1, 2, 1, 2, 1]
const CARD_CODE_BY_ID := {
	"pulse": 0, "aegis": 1, "ember": 2, "mend": 3, "blade": 4, "ward": 5,
	"twice": 6, "echo": 7, "dot": 8, "compose": 9, "burst": 10, "siphon": 11,
}
# 0 = 原子，1 = 一元，2 = 二元。
const CARD_KIND := [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2]

const OP_DAMAGE := 0
const OP_BLOCK := 1
const OP_HEAL := 2
const OP_DRAW := 3
const OP_STAMINA := 4

# 内部动作编码（压进一个 int，避免每次生成/应用动作时创建 Dictionary）。
# act = (type << 8) | (i << 4) | j，槽位 0..8 各占 4 bit。
const ACT_PLAY := 0
const ACT_ROT_R := 1
const ACT_ROT_L := 2
const ACT_SWAP := 3
const ACT_ATTACH_L := 4
const ACT_ATTACH_R := 5

static var last_stats: Dictionary = {}


class SState:
	extends RefCounted
	var cards: Array = []
	var uids: Array = []
	var left: Array = []
	var right: Array = []
	var root: int = -1
	var tree_count: int = 0
	var stamina: int = 0
	var foe_hp: int = 0
	var foe_block: int = 0
	var deck: Array = []
	var discard: Array = []
	var deck_code: String = ""
	var discard_code: String = ""
	var rng_seed: int = 0
	var rng_state: int = 0
	var uid_counter: int = 0
	# 手牌中的余烬数量（O(1) 判断是否可能继续抽牌，并用于状态键）。
	var ember_count: int = 0
	# 当前手牌对应的初始手牌子集掩码；-1 表示不适用（初始有余烬或已抽牌）。
	var mask: int = -1
	# 写时复制标记：clone 时共享这些数组，真正修改前再复制，避免每次克隆都复制整副牌。
	var uids_shared: bool = false
	var deck_shared: bool = false
	var discard_shared: bool = false

	func clone() -> SState:
		var c := SState.new()
		c.cards = cards.duplicate()
		c.left = left.duplicate()
		c.right = right.duplicate()
		c.root = root
		c.tree_count = tree_count
		c.stamina = stamina
		c.foe_hp = foe_hp
		c.foe_block = foe_block
		c.deck = deck
		c.discard = discard
		c.deck_code = deck_code
		c.discard_code = discard_code
		c.rng_seed = rng_seed
		c.rng_state = rng_state
		c.uid_counter = uid_counter
		c.ember_count = ember_count
		c.mask = mask
		c.uids = uids
		c.uids_shared = true
		c.deck_shared = true
		c.discard_shared = true
		return c


static var _who: String = "enemy"
static var _initial_hp: int = 0
static var _initial_block: int = 0
# 取模模式：伤害按目标血量上限取模；非斩杀时得分只统计移除的护甲（生命不再单调）。
static var _rule_modulo: bool = false
static var _foe_max_hp: int = 30
static var _seen: Dictionary = {}
static var _path: Array = []
static var _best_plan: Array = []
static var _best_score: int = 0
static var _states: int = 0
static var _aborted: bool = false
static var _stop: bool = false
static var _found_win: bool = false
static var _deadline_ms: int = 0

static var _ub_ready: bool = false
static var _ub_cards: Array = []
static var _ub_over_d: Array = []
static var _ub_seq_by_stamina: Array = []
# 重用的临时栈，避免在热路径上反复分配小数组。
static var _find_stack: Array = []
static var _anc_stack: Array = []
static var _ev_ok: Array = []
static var _ev_v: Array = []
static var _ev_dmg: Array = []
static var _ev_blk: Array = []
static var _ev_heal: Array = []
static var _ev_draw: Array = []
static var _ev_stam: Array = []
static var _ev_order: Array = []
static var _eval_stack: Array = []
static var _last_parent_map: int = 0
static var _anc_masks: Array = []
static var _effects_stack: Array = []
static var _actions_stack: Array = []
static var _gen_play_acts: Array = []
static var _gen_play_prios: Array = []


## 返回当前回合的完整最优动作序列（使用出牌树 uid 表示节点）以及搜索统计。
## plan 中的元素：
##   {"type": "play", "uid": int}
##   {"type": "rotate", "uid": int, "dir": "left"/"right"}
##   {"type": "swap", "uid_a": int, "uid_b": int}
##   {"type": "attach", "uid": int, "parent_uid": int, "side": "left"/"right"}
## initial_plan: 可选的启发式路线（同样 uid 表示）；若它能斩杀可立即采用，否则只作为下界。
static func plan_turn(state: GameState, who: String, initial_plan: Array = [], time_limit_ms: int = 2500) -> Dictionary:
	last_stats = {}
	if state == null or state.winner != "" or state.active != who:
		return {"plan": [], "score": 0, "states": 0, "aborted": false}
	var me: PlayerState = state.get_player(who)
	if me.hand_root == null:
		return {"plan": [], "score": 0, "states": 0, "aborted": false}

	_who = who
	var foe: PlayerState = state.get_player(state.opponent_of(who))
	_initial_hp = foe.hp
	_initial_block = foe.block
	_rule_modulo = state.is_modulo()
	_foe_max_hp = maxi(1, foe.max_hp)
	_seen = {}
	_path = []
	_best_plan = []
	_best_score = 0
	_states = 0
	_aborted = false
	_stop = false
	_found_win = false
	_deadline_ms = Time.get_ticks_msec() + time_limit_ms

	_build_upper_bound(me)
	var root: SState = _from_game(state, who)

	# 初始下界：先贪心打伤害牌，再尝试给定的启发式路线。
	var greedy: Dictionary = _greedy_plan(state, who)
	_best_score = int(greedy["score"])
	_best_plan = greedy["plan"]
	if _best_score >= WIN_SCORE:
		_found_win = true
		_stop = true
	if not initial_plan.is_empty():
		_consider_initial_plan(root, initial_plan)

	# 余烬会带来大量抽牌分支，先做一次小宽度 beam 搜索；一旦找到任意斩杀线即可直接结束，
	# 否则继续完整 DFS 证明最优。无余烬时搜索本身很小，不额外跑 beam。
	if not _stop and _has_ember(root):
		var lethal: Array = _beam_find_lethal(root)
		if not lethal.is_empty():
			_best_score = WIN_SCORE
			_best_plan = lethal
			_found_win = true
			_stop = true

	if not _stop:
		var root_key = _state_key(root)
		_search(root, root_key)

	var plan: Array = _best_plan.duplicate(true)
	last_stats = {
		"score": _best_score, "states": _states, "aborted": _aborted,
		"win": _found_win, "plan_len": plan.size(),
	}
	_ub_ready = false
	_ub_cards = []
	_ub_over_d = []
	_ub_seq_by_stamina = []
	_seen = {}
	_path = []
	return {"plan": plan, "score": _best_score, "states": _states, "aborted": _aborted}


## 快速估算：只算当前手牌（不含后续抽牌）时本回合理论最大伤害上界。
## 用于在调用完整最优搜索前判断这手牌是否具备“爆发”潜力。
static func estimate_hand_damage(state: GameState, who: String) -> int:
	if state == null or state.winner != "" or state.active != who:
		return 0
	var me: PlayerState = state.get_player(who)
	if me.hand_root == null:
		return 0
	_build_upper_bound(me)
	if not _ub_ready:
		return 0
	var n: int = _ub_cards.size()
	var s: int = clampi(me.stamina, 0, MAX_STAMINA)
	return int(_ub_seq_by_stamina[s][(1 << n) - 1])


# ---------------------------------------------------------------------------
# 与 GameState 的状态转换
# ---------------------------------------------------------------------------

static func _from_game(state: GameState, who: String) -> SState:
	var p: PlayerState = state.get_player(who)
	var foe: PlayerState = state.get_player(state.opponent_of(who))
	var st := SState.new()
	st.cards.resize(MAX_HAND)
	st.uids.resize(MAX_HAND)
	st.left.resize(MAX_HAND)
	st.right.resize(MAX_HAND)
	st.cards.fill(-1)
	st.uids.fill(0)
	st.left.fill(-1)
	st.right.fill(-1)
	st.root = -1
	# 节点按 GameState 树结构填入求解器槽位；槽位只是内部编号，uid 保持原值。
	var nodes: Array = p.all_nodes()
	for i in range(nodes.size()):
		var node: TreeNode = nodes[i]
		var code_i: int = int(CARD_CODE_BY_ID.get(node.card_id, 0))
		st.cards[i] = code_i
		if code_i == C_EMBER:
			st.ember_count += 1
		st.uids[i] = node.uid
	# 重新建立 left/right 索引：先收集原节点 -> 槽位映射。
	var slot_of: Dictionary = {}
	for i in range(nodes.size()):
		slot_of[nodes[i]] = i
	for i in range(nodes.size()):
		var node: TreeNode = nodes[i]
		st.left[i] = int(slot_of[node.left]) if node.left != null else -1
		st.right[i] = int(slot_of[node.right]) if node.right != null else -1
	st.root = 0 if nodes.size() > 0 else -1
	st.tree_count = p.tree_count
	st.stamina = p.stamina
	st.foe_hp = foe.hp
	st.foe_block = foe.block
	for card_id in p.deck:
		var dc: int = int(CARD_CODE_BY_ID.get(card_id, 0))
		st.deck.append(dc)
		st.deck_code += CARD_CHARS[dc]
	for card_id in p.discard:
		var cc: int = int(CARD_CODE_BY_ID.get(card_id, 0))
		st.discard.append(cc)
		st.discard_code += CARD_CHARS[cc]
	st.rng_seed = state.rng.seed
	st.rng_state = state.rng.state
	st.uid_counter = state.uid_counter
	# 初始手牌没有余烬时，初始集合掩码就是全集，后续每次出牌清除对应槽位。
	if _ub_ready and nodes.size() == _ub_cards.size():
		var has_ember: bool = false
		for i in range(nodes.size()):
			if int(st.cards[i]) == C_EMBER:
				has_ember = true
				break
		if not has_ember:
			st.mask = (1 << nodes.size()) - 1
	return st


static func _terminal_score(st: SState) -> int:
	if st.foe_hp <= 0:
		return WIN_SCORE
	var block_removed: int = maxi(0, _initial_block - st.foe_block)
	if _rule_modulo:
		# 取模模式下生命会绕回，不能按“已扣生命”衡量进度；只保留单调的破甲进度。
		return block_removed
	var hp_loss: int = maxi(0, _initial_hp - st.foe_hp)
	return hp_loss * HP_WEIGHT + block_removed


static func _has_ember(st: SState) -> bool:
	return st.ember_count > 0


## 把树按先序压进整数：每个节点 6 bit = 4 bit 牌码 + 是否有左/右子节点。
## n 个节点占 6n+1 bit，剩余 bit 用来放敌方生命（7 bit，覆盖 0–99 血上限）和护甲，得到无碰撞的整数状态键。
static func _tree_pack(st: SState) -> int:
	var cards: Array = st.cards
	var left: Array = st.left
	var right: Array = st.right
	# 前导 1 作为哨兵，避免先序编码开头的全 0 节点丢失。
	var code: int = 1
	# 槽位 0..8 用 4 bit 栈项（slot + 1）压进一个 int，栈深最多 9，避免数组读写。
	var stack: int = st.root + 1
	while stack != 0:
		var slot: int = (stack & 15) - 1
		stack >>= 4
		var lslot: int = left[slot]
		var rslot: int = right[slot]
		code = (code << 6) | cards[slot] | (16 if lslot >= 0 else 0) | (32 if rslot >= 0 else 0)
		if rslot >= 0:
			stack = (stack << 4) | (rslot + 1)
		if lslot >= 0:
			stack = (stack << 4) | (lslot + 1)
	return code


static func _state_key(st: SState) -> Variant:
	var pack: int = _tree_pack(st)
	if not _has_ember(st):
		# 没有余烬就不可能再抽牌，牌堆、弃牌堆与随机数状态与本回合后续完全无关。
		# 体力不放进 key：同 key 下更高的体力由 _seen 中的支配检查处理。
		# 总位数不超过 63：pack(6n+1) + 生命(7) + 护甲(block_bits) <= 63。
		var block_bits: int = 55 - 6 * st.tree_count
		if block_bits > 0 and st.foe_block < (1 << block_bits) and st.foe_hp < 128:
			return (((pack << 7) | st.foe_hp) << block_bits) | st.foe_block
		return "%d|%d,%d" % [pack, st.foe_hp, st.foe_block]
	# 有余烬时还要区分牌堆/弃牌堆顺序与洗牌 RNG；用数组键避免昂贵的字符串格式化。
	if st.foe_hp < 128:
		return [(pack << 7) | st.foe_hp, st.foe_block, st.deck_code, st.discard_code, st.rng_state]
	return [pack, st.foe_hp, st.foe_block, st.deck_code, st.discard_code, st.rng_state]


# ---------------------------------------------------------------------------
# 余烬手牌的快速斩杀探测（beam 搜索）
# ---------------------------------------------------------------------------

static func _beam_score(st: SState) -> int:
	var term: int = _terminal_score(st)
	var eff: Array = _eval_all(st)
	var best_play: int = 0
	var total_val: int = 0
	for i in range(MAX_HAND):
		if st.cards[i] < 0:
			continue
		var info: int = int(eff[i])
		if info == 0:
			continue
		var code: int = int(st.cards[i])
		var dmg: int = _effect_dmg(info)
		var draw: int = _effect_draw(info)
		var stam: int = _effect_stam(info)
		total_val += dmg + draw * 5 + stam * 4
		if int(CARD_COST[code]) <= st.stamina:
			var pv: int = dmg * 10 + draw * 12 + stam * 8
			if pv > best_play:
				best_play = pv
	return term * 1000 + best_play * 100 + total_val * 10 + st.stamina * 3 - st.tree_count * 2


static func _beam_find_lethal(root: SState) -> Array:
	# 每项：[state, plan, score]；逐层展开并按启发式分数保留前 BEAM_WIDTH 个状态。
	var beam: Array = [[root, [], 0]]
	var expanded: int = 0
	for _depth in range(BEAM_MAX_DEPTH):
		var next: Array = []
		var seen: Dictionary = {}
		for ent in beam:
			if expanded >= BEAM_MAX_EXPANDED:
				break
			var pst: SState = ent[0]
			var pplan: Array = ent[1]
			expanded += 1
			var eff: Array = _eval_all(pst)
			var pmap: int = _last_parent_map
			var acts: Array = _gen_actions(pst, eff, pmap)
			for act in acts:
				var at: int = int(act) >> 8
				var i: int = (int(act) >> 4) & 15
				var uid_act: Dictionary = _uid_action_int(pst, int(act))
				var child: SState = pst.clone()
				if at == ACT_PLAY:
					_apply_play(child, i, int(eff[i]))
				else:
					_apply_setup(child, int(act), pmap)
				if child.foe_hp <= 0:
					var plan: Array = pplan.duplicate(true)
					plan.append(uid_act)
					return plan
				var ckey = _state_key(child)
				if seen.has(ckey):
					continue
				seen[ckey] = true
				var plan2: Array = pplan.duplicate()
				plan2.append(uid_act)
				next.append([child, plan2, _beam_score(child)])
		if next.is_empty():
			break
		next.sort_custom(func(a, b): return int(a[2]) > int(b[2]))
		if next.size() > BEAM_WIDTH:
			next.resize(BEAM_WIDTH)
		beam = next
	return []


# ---------------------------------------------------------------------------
# 贪心初始解与可选启发式路线
# ---------------------------------------------------------------------------

static func _greedy_plan(state: GameState, who: String) -> Dictionary:
	var sim: GameState = state.clone()
	var plan: Array = []
	var guard: int = 0
	while guard < 40:
		guard += 1
		var me: PlayerState = sim.get_player(who)
		if me.hand_root == null:
			break
		var nodes: Array = me.all_nodes()
		var best_idx: int = -1
		var best_prio: int = -1
		for i in range(nodes.size()):
			var check: Dictionary = sim.can_play_node(who, nodes[i])
			if not bool(check["ok"]):
				continue
			var dmg: int = _damage_ops(check["result"]["ops"])
			if dmg <= 0:
				continue
			var prio: int = dmg
			if _rule_modulo:
				# 取模模式：斩杀最优先；否则按净扣除生命（绕回会变负）加破甲排序，避免贪心主动绕回。
				var foe_g: PlayerState = sim.get_player(sim.opponent_of(who))
				var dv: Dictionary = GameState.resolve_damage(foe_g.hp, foe_g.max_hp, foe_g.block, dmg, true)
				if bool(dv["lethal"]):
					prio = 1_000_000_000 + dmg
				else:
					prio = int(dv["hp_loss"]) * 1000 + int(dv["blocked"])
			if prio > best_prio:
				best_prio = prio
				best_idx = i
		if best_idx < 0:
			break
		var node: TreeNode = nodes[best_idx]
		var uid_act: Dictionary = {"type": "play", "uid": node.uid}
		var res: Dictionary = sim.play_card(who, node)
		if not bool(res.get("ok", false)):
			break
		plan.append(uid_act)
	return {"plan": plan, "score": _terminal_from_state(sim, who)}


static func _terminal_from_state(state: GameState, who: String) -> int:
	var foe: PlayerState = state.get_player(state.opponent_of(who))
	if state.winner == who or foe.hp <= 0:
		return WIN_SCORE
	var block_removed: int = maxi(0, _initial_block - foe.block)
	if _rule_modulo:
		return block_removed
	var hp_loss: int = maxi(0, _initial_hp - foe.hp)
	return hp_loss * HP_WEIGHT + block_removed


## 在求解器状态上回放一条 uid 动作路线；若合法且成绩更好则作为初始下界/直接采用斩杀线。
## 非斩杀路线会裁掉“最后不增加伤害的收尾动作”，避免实际执行时贪心打出剩余原子牌。
static func _consider_initial_plan(root: SState, initial_plan: Array) -> void:
	var sim: SState = root.clone()
	var applied: Array = []
	var prefix_len: int = 0
	var prev_score: int = _terminal_score(sim)
	var end_score: int = prev_score
	for raw in initial_plan:
		var act: Dictionary = raw
		var slot_a: int = _slot_by_uid(sim, int(act.get("uid", act.get("uid_a", -1))))
		var uid_b: int = int(act.get("uid_b", act.get("parent_uid", -1)))
		var slot_b: int = _slot_by_uid(sim, uid_b) if uid_b >= 0 else -1
		var at: String = str(act.get("type", ""))
		if at == "play":
			if slot_a < 0:
				break
			var ev0: Array = _eval_all(sim)
			if int(ev0[slot_a]) == 0:
				break
			var pcode0: int = int(sim.cards[slot_a])
			if sim.stamina < int(CARD_COST[pcode0]):
				break
			_apply_play(sim, slot_a, int(ev0[slot_a]))
		elif at == "rotate":
			if slot_a < 0 or sim.stamina < GameState.ROTATE_COST:
				break
			var dir0: String = str(act.get("dir", ""))
			if dir0 == "right" and int(sim.left[slot_a]) >= 0:
				_apply_setup(sim, (ACT_ROT_R << 8) | (slot_a << 4))
			elif dir0 == "left" and int(sim.right[slot_a]) >= 0:
				_apply_setup(sim, (ACT_ROT_L << 8) | (slot_a << 4))
			else:
				break
		elif at == "swap":
			if slot_a < 0 or slot_b < 0 or sim.stamina < GameState.DRAG_COST or not _can_swap(sim, slot_a, slot_b):
				break
			_apply_setup(sim, (ACT_SWAP << 8) | (slot_a << 4) | slot_b)
		elif at == "attach":
			if slot_a < 0 or slot_b < 0 or slot_a == sim.root or sim.stamina < GameState.DRAG_COST:
				break
			var side_i: int = 0 if str(act.get("side", "left")) == "left" else 1
			if _is_ancestor(sim, slot_a, slot_b) or not _missing_slot(sim, slot_b, side_i):
				break
			_apply_setup(sim, ((ACT_ATTACH_L if side_i == 0 else ACT_ATTACH_R) << 8) | (slot_a << 4) | slot_b)
		else:
			break
		applied.append(raw.duplicate(true))
		var sc: int = _terminal_score(sim)
		if sc > prev_score:
			prev_score = sc
			prefix_len = applied.size()
			end_score = sc
			if sc >= WIN_SCORE:
				break
	# 只保留打到最后一次有效伤害（或斩杀）为止的前缀。
	if prefix_len > 0:
		var prefix: Array = applied.slice(0, prefix_len)
		if end_score > _best_score or (end_score == _best_score and prefix.size() < _best_plan.size()):
			_best_score = end_score
			_best_plan = prefix
			if _best_score >= WIN_SCORE:
				_found_win = true
				_stop = true


static func _slot_by_uid(st: SState, uid: int) -> int:
	if uid < 0:
		return -1
	for i in range(MAX_HAND):
		if st.cards[i] >= 0 and int(st.uids[i]) == uid:
			return i
	return -1


static func _damage_ops(ops: Array) -> int:
	var total: int = 0
	for op in ops:
		if str(op.get("type", "")) == "damage":
			total += int(op.get("amount", 0))
	return total


# ---------------------------------------------------------------------------
# 伤害上界（针对本回合初始手牌的子集 DP）
# ---------------------------------------------------------------------------

static func _build_upper_bound(me: PlayerState) -> void:
	_ub_ready = false
	_ub_cards = []
	_ub_over_d = []
	_ub_seq_by_stamina = []
	var nodes: Array = me.all_nodes()
	var n: int = nodes.size()
	if n <= 0 or n > 10:
		return
	for node in nodes:
		_ub_cards.append(int(CARD_CODE_BY_ID.get(node.card_id, 0)))
	var total_masks: int = 1 << n
	var exact_v: Array = []
	var exact_d: Array = []
	for _i in range(n):
		var v_row: Array = []
		var d_row: Array = []
		v_row.resize(total_masks)
		d_row.resize(total_masks)
		v_row.fill(-1)
		d_row.fill(-1)
		exact_v.append(v_row)
		exact_d.append(d_row)
	var best_v: Array = []
	var best_d: Array = []
	best_v.resize(total_masks)
	best_d.resize(total_masks)
	best_v.fill(-1)
	best_d.fill(-1)

	for mask in range(1, total_masks):
		for i in range(n):
			var bit: int = 1 << i
			if (mask & bit) == 0:
				continue
			var code: int = int(_ub_cards[i])
			var kind: int = int(CARD_KIND[code])
			var rem: int = mask ^ bit
			var ev: int = -1
			var ed: int = -1
			if kind == 0:
				if rem == 0:
					match code:
						C_PULSE:
							ev = 3
							ed = 3
						C_AEGIS:
							ev = 5
							ed = 0
						C_EMBER:
							ev = 2
							ed = 0
						C_MEND:
							ev = 4
							ed = 0
			elif kind == 1:
				if rem != 0 and int(best_v[rem]) >= 0:
					var av: int = int(best_v[rem])
					var ad: int = int(best_d[rem])
					match code:
						C_BLADE:
							ed = av * 2
							ev = ed
						C_WARD:
							ed = 0
							ev = av * 2
						C_TWICE:
							ed = ad * 2
							ev = av * 2
						C_ECHO:
							ed = ad + 2
							ev = av + 6
			else:
				if rem != 0:
					var left_mask: int = (rem - 1) & rem
					while left_mask != 0:
						var right_mask: int = rem ^ left_mask
						if right_mask != 0 and int(best_v[left_mask]) >= 0 and int(best_v[right_mask]) >= 0:
							var lv: int = int(best_v[left_mask])
							var ld: int = int(best_d[left_mask])
							var rv: int = int(best_v[right_mask])
							var rd: int = int(best_d[right_mask])
							var cv: int = -1
							var cd: int = -1
							match code:
								C_COMPOSE:
									cd = ld + rd
									cv = lv + rv
								C_BURST:
									cd = ld + rd * 2
									cv = lv + rv * 2
								C_SIPHON:
									cd = lv
									cv = lv + rv
								C_DOT:
									cd = ld * rd
									cv = lv * rv
							if cv > ev:
								ev = cv
							if cd > ed:
								ed = cd
						left_mask = (left_mask - 1) & rem
			if ev >= 0:
				exact_v[i][mask] = ev
				exact_d[i][mask] = ed
				if ev > int(best_v[mask]):
					best_v[mask] = ev
				if ed > int(best_d[mask]):
					best_d[mask] = ed

	for i in range(n):
		var bit_i: int = 1 << i
		var over: Array = []
		over.resize(total_masks)
		over.fill(-1)
		for mask in range(1, total_masks):
			if (mask & bit_i) != 0:
				over[mask] = int(exact_d[i][mask])
		for b in range(n):
			if b == i:
				continue
			var bit_b: int = 1 << b
			for mask in range(1, total_masks):
				if (mask & bit_i) != 0 and (mask & bit_b) != 0:
					var prev: int = int(over[mask ^ bit_b])
					if prev > int(over[mask]):
						over[mask] = prev
		_ub_over_d.append(over)
	# 不考虑树形限制，但保留“出牌后该牌被消耗”和体力预算的集合 DP：
	# f[s][mask] = 体力 s、手牌为 mask 时还能造成的最大总伤害上界。
	var seq_by_s: Array = []
	for _s in range(MAX_STAMINA + 1):
		var row: Array = []
		row.resize(total_masks)
		row.fill(0)
		seq_by_s.append(row)
	for s in range(MAX_STAMINA + 1):
		for mask in range(1, total_masks):
			var best: int = 0
			for i in range(n):
				var bit: int = 1 << i
				if (mask & bit) == 0:
					continue
				var cost: int = int(CARD_COST[int(_ub_cards[i])])
				if cost > s:
					continue
				var d: int = int(_ub_over_d[i][mask])
				if d < 0:
					continue
				var cand: int = d + int(seq_by_s[s - cost][mask ^ bit])
				if cand > best:
					best = cand
			seq_by_s[s][mask] = best
	_ub_seq_by_stamina = seq_by_s
	_ub_ready = true


## 当前手牌对应初始手牌子集掩码；若有余烬/抽到过额外牌/无法对应则返回 -1。
static func _ub_mask(st: SState) -> int:
	if _has_ember(st) or not _ub_ready or st.tree_count > _ub_cards.size():
		return -1
	var counts: Dictionary = {}
	for i in range(MAX_HAND):
		if st.cards[i] >= 0:
			var code: int = int(st.cards[i])
			counts[code] = int(counts.get(code, 0)) + 1
	var need: Dictionary = counts.duplicate()
	var mask: int = 0
	for i in range(_ub_cards.size()):
		var code: int = int(_ub_cards[i])
		var left_count: int = int(need.get(code, 0))
		if left_count > 0:
			mask |= 1 << i
			if left_count == 1:
				need.erase(code)
			else:
				need[code] = left_count - 1
	if not need.is_empty():
		return -1
	return mask


static func _mask_for(st: SState) -> int:
	if st.mask >= 0:
		return st.mask
	if _has_ember(st):
		return -1
	return _ub_mask(st)


static func _damage_upper_bound(st: SState) -> int:
	var cap: int = st.foe_hp + st.foe_block
	var mask: int = _mask_for(st)
	if mask < 0:
		# 有余烬就可能继续抽牌，牌堆里的牌也可能加入手牌；有限模式保守地退回硬上限。
		return 0x7FFFFFFF if _rule_modulo else cap
	var s: int = clampi(st.stamina, 0, MAX_STAMINA)
	var bound: int = int(_ub_seq_by_stamina[s][mask])
	if _rule_modulo:
		return bound
	return mini(bound, cap)


## 把一次出牌合并后的总伤害 raw_dmg 施加到求解器状态（扣甲，然后按模式扣血或取模）。
static func _apply_damage_to_state(st: SState, raw_dmg: int) -> void:
	if raw_dmg <= 0:
		return
	var blocked: int = mini(st.foe_block, raw_dmg)
	st.foe_block -= blocked
	var effective: int = raw_dmg - blocked
	if effective <= 0:
		return
	if _rule_modulo:
		var mod: int = _foe_max_hp
		var residue: int = ((st.foe_hp - effective) % mod + mod) % mod
		st.foe_hp = 0 if residue == 0 else residue
	else:
		st.foe_hp = maxi(0, st.foe_hp - mini(st.foe_hp, effective))


## 取模模式下单次伤害后的目标生命/护甲（与 _apply_damage_to_state 一致，用于预剪枝）。
## 返回打包值：生命在低 8 位，护甲在 8..19 位。
static func _preview_damage(hp: int, block: int, raw_dmg: int) -> int:
	if raw_dmg <= 0:
		return (hp & 0xFF) | ((block & 0xFFF) << 8)
	var blocked: int = mini(block, raw_dmg)
	var block_after: int = block - blocked
	var effective: int = raw_dmg - blocked
	var hp_after: int = hp
	if effective > 0:
		if _rule_modulo:
			var mod: int = _foe_max_hp
			var residue: int = ((hp - effective) % mod + mod) % mod
			hp_after = 0 if residue == 0 else residue
		else:
			hp_after = maxi(0, hp - mini(hp, effective))
	return (hp_after & 0xFF) | ((block_after & 0xFFF) << 8)


# ---------------------------------------------------------------------------
# 树求值（与 CardDB.eval 一致，但只聚合本回合有意义的量）
# ---------------------------------------------------------------------------
# 每个牌面效果按 (总价值 v / 伤害 / 护甲 / 治疗 / 抽牌 / 回体力) 聚合：
#   val 用于组合子计算（例如 blade / burst / siphon 依赖子节点总价值）；
#   其他字段用于牌局状态转换。block / heal 不影响本回合得分，只需保留总量供 val 计算。
# 一次先序遍历同时建立父节点映射，再按逆先序计算所有节点的聚合效果，无递归与 ops 数组分配。

## 返回长度 MAX_HAND 的数组；每个元素 0 表示该节点不可求值，否则打包：
##   bit0 = 1；bits1..24 伤害；bits25..34 抽牌；bits35..44 回体力；
##   bits45..58 护甲 + 治疗（仅用于动作排序）。
## 同时把父节点映射写入 _last_parent_map，供本帧的动作生成/状态修改使用。
static func _eval_all(st: SState, out = null) -> Array:
	if _ev_ok.is_empty():
		_ev_ok.resize(MAX_HAND)
		_ev_v.resize(MAX_HAND)
		_ev_dmg.resize(MAX_HAND)
		_ev_blk.resize(MAX_HAND)
		_ev_heal.resize(MAX_HAND)
		_ev_draw.resize(MAX_HAND)
		_ev_stam.resize(MAX_HAND)
		_ev_order.resize(MAX_HAND)
		_eval_stack.resize(MAX_HAND)
		_anc_masks.resize(MAX_HAND)
	var cards: Array = st.cards
	var left: Array = st.left
	var right: Array = st.right
	var ev_ok: Array = _ev_ok
	var ev_v: Array = _ev_v
	var ev_dmg: Array = _ev_dmg
	var ev_blk: Array = _ev_blk
	var ev_heal: Array = _ev_heal
	var ev_draw: Array = _ev_draw
	var ev_stam: Array = _ev_stam
	var order: Array = _ev_order
	var stack: Array = _eval_stack
	var pmap: int = 0
	var count: int = 0
	if st.root >= 0:
		var sp: int = 1
		stack[0] = int(st.root)
		while sp > 0:
			sp -= 1
			var entry: int = int(stack[sp])
			var slot: int = entry & 15
			var pinfo: int = (entry >> 4) & 31
			var anc_bits: int = entry >> 9
			order[count] = slot
			count += 1
			pmap |= pinfo << (slot * 5)
			_anc_masks[slot] = anc_bits
			var child_anc: int = anc_bits | (1 << slot)
			var child_base: int = slot + 1
			var lslot: int = int(left[slot])
			var rslot: int = int(right[slot])
			if rslot >= 0:
				stack[sp] = rslot | ((child_base | 16) << 4) | (child_anc << 9)
				sp += 1
			if lslot >= 0:
				stack[sp] = lslot | (child_base << 4) | (child_anc << 9)
				sp += 1
	_last_parent_map = pmap
	if out == null:
		out = []
		out.resize(MAX_HAND)
	out.fill(0)
	for oi in range(count - 1, -1, -1):
		var s: int = int(order[oi])
		var code: int = int(cards[s])
		var kind: int = int(CARD_KIND[code])
		var v: int = 0
		var dmg: int = 0
		var blk: int = 0
		var heal: int = 0
		var draw: int = 0
		var stam: int = 0
		var valid: bool = true
		if kind == 0:
			match code:
				C_PULSE:
					v = 3; dmg = 3
				C_AEGIS:
					v = 5; blk = 5
				C_EMBER:
					v = 2; draw = 1; stam = 1
				C_MEND:
					v = 4; heal = 4
		elif kind == 1:
			var arg: int = int(left[s])
			if arg < 0:
				arg = int(right[s])
			if arg < 0 or int(ev_ok[arg]) != 1:
				valid = false
			else:
				var av: int = int(ev_v[arg])
				var ad: int = int(ev_dmg[arg])
				var ab: int = int(ev_blk[arg])
				var ah: int = int(ev_heal[arg])
				var adr: int = int(ev_draw[arg])
				var ast: int = int(ev_stam[arg])
				match code:
					C_BLADE:
						v = av * 2; dmg = v
					C_WARD:
						v = av * 2; blk = v
					C_TWICE:
						v = av * 2; dmg = ad * 2; blk = ab * 2; heal = ah * 2; draw = adr * 2; stam = ast * 2
					C_ECHO:
						var has_d: int = 1 if ad > 0 else 0
						var has_b: int = 1 if ab > 0 else 0
						var has_h: int = 1 if ah > 0 else 0
						v = av + (has_d + has_b + has_h) * 2
						dmg = ad + has_d * 2
						blk = ab + has_b * 2
						heal = ah + has_h * 2
						draw = adr
						stam = ast
		else:
			var ls: int = int(left[s])
			var rs: int = int(right[s])
			if ls < 0 or rs < 0 or int(ev_ok[ls]) != 1 or int(ev_ok[rs]) != 1:
				valid = false
			elif code == C_COMPOSE:
				v = int(ev_v[ls]) + int(ev_v[rs])
				dmg = int(ev_dmg[ls]) + int(ev_dmg[rs])
				blk = int(ev_blk[ls]) + int(ev_blk[rs])
				heal = int(ev_heal[ls]) + int(ev_heal[rs])
				draw = int(ev_draw[ls]) + int(ev_draw[rs])
				stam = int(ev_stam[ls]) + int(ev_stam[rs])
			elif code == C_BURST:
				v = int(ev_v[ls]) + int(ev_v[rs]) * 2
				dmg = int(ev_dmg[ls]) + int(ev_dmg[rs]) * 2
				blk = int(ev_blk[ls]) + int(ev_blk[rs]) * 2
				heal = int(ev_heal[ls]) + int(ev_heal[rs]) * 2
				draw = int(ev_draw[ls]) + int(ev_draw[rs]) * 2
				stam = int(ev_stam[ls]) + int(ev_stam[rs]) * 2
			elif code == C_DOT:
				dmg = int(ev_dmg[ls]) * int(ev_dmg[rs])
				blk = int(ev_blk[ls]) * int(ev_blk[rs])
				heal = int(ev_heal[ls]) * int(ev_heal[rs])
				draw = int(ev_draw[ls]) * int(ev_draw[rs])
				stam = int(ev_stam[ls]) * int(ev_stam[rs])
				v = dmg + blk + heal + draw + stam
			else:
				v = int(ev_v[ls]) + int(ev_v[rs])
				dmg = int(ev_v[ls])
				blk = int(ev_v[rs])
		if valid:
			ev_ok[s] = 1
			ev_v[s] = v
			ev_dmg[s] = dmg
			ev_blk[s] = blk
			ev_heal[s] = heal
			ev_draw[s] = draw
			ev_stam[s] = stam
			var misc: int = mini(blk + heal, 16383)
			out[s] = 1 | (dmg << 1) | (draw << 25) | (stam << 35) | (misc << 45)
		else:
			ev_ok[s] = 0
	return out


static func _effect_dmg(info: int) -> int:
	return (info >> 1) & 0xFFFFFF


static func _effect_draw(info: int) -> int:
	return (info >> 25) & 0x3FF


static func _effect_stam(info: int) -> int:
	return (info >> 35) & 0x3FF


static func _effect_misc(info: int) -> int:
	return (info >> 45) & 0x3FFF


# ---------------------------------------------------------------------------
# 搜索
# ---------------------------------------------------------------------------

static func _search(st: SState, key, depth: int = 0) -> void:
	if _stop:
		return
	var stamina_now: int = st.stamina
	# 同一手牌树/敌方状态/牌堆下，体力更高的状态严格支配体力更低的状态。
	if _seen.has(key) and int(_seen[key]) >= stamina_now:
		return
	_seen[key] = stamina_now
	_states += 1

	if st.foe_hp <= 0:
		_best_score = WIN_SCORE
		_best_plan = _path.duplicate(true)
		_found_win = true
		_stop = true
		return

	if _states > MAX_STATES or Time.get_ticks_msec() > _deadline_ms:
		_aborted = true
		return

	var term: int = _terminal_score(st)
	if term > _best_score:
		_best_score = term
		_best_plan = _path.duplicate(true)
	if _rule_modulo and _best_score >= WIN_SCORE:
		return
	var cap: int = st.foe_hp + st.foe_block
	var mask: int = _mask_for(st)
	var s_now: int = clampi(st.stamina, 0, MAX_STAMINA)
	var raw_ub: int = int(_ub_seq_by_stamina[s_now][mask]) if mask >= 0 else 0x7FFFFFFF
	if _rule_modulo:
		# 取模模式：生命会绕回，不能按“还能扣多少生命”剪枝；
		# 但斩杀要求未来累计伤害（扣甲后）至少先达到 hp + block，否则不可能命中任何同余值。
		if raw_ub < cap:
			return
	else:
		var ub: int = mini(raw_ub, cap) if mask >= 0 else cap
		if term + ub * HP_WEIGHT <= _best_score:
			return

	while _effects_stack.size() <= depth:
		var eff_buf: Array = []
		eff_buf.resize(MAX_HAND)
		_effects_stack.append(eff_buf)
		_actions_stack.append([])
	var effects: Array = _effects_stack[depth]
	_eval_all(st, effects)
	var parent_map: int = _last_parent_map
	var actions: Array = _actions_stack[depth]
	_gen_actions(st, effects, parent_map, actions)
	var slot_mask: int = st.mask
	for act in actions:
		if _stop or _aborted:
			break
		var at: int = int(act) >> 8
		var i: int = (int(act) >> 4) & 15
		if at != ACT_PLAY and mask >= 0:
			var setup_cost: int = GameState.ROTATE_COST if (at == ACT_ROT_R or at == ACT_ROT_L) else GameState.DRAG_COST
			var next_s: int = clampi(st.stamina - setup_cost, 0, MAX_STAMINA)
			if _rule_modulo:
				if int(_ub_seq_by_stamina[next_s][mask]) < cap:
					continue
			else:
				var ub_after: int = mini(int(_ub_seq_by_stamina[next_s][mask]), cap)
				if term + ub_after * HP_WEIGHT <= _best_score:
					continue
		if at == ACT_PLAY and slot_mask >= 0:
			var pcode: int = int(st.cards[i])
			var pcost: int = int(CARD_COST[pcode])
			var next_s2: int = clampi(st.stamina - pcost, 0, MAX_STAMINA)
			var new_mask: int = slot_mask & ~(1 << i)
			if _rule_modulo:
				var pk: int = _preview_damage(st.foe_hp, st.foe_block, _effect_dmg(int(effects[i])))
				var hp2m: int = pk & 0xFF
				if hp2m > 0:
					var blk2m: int = (pk >> 8) & 0xFFF
					if int(_ub_seq_by_stamina[next_s2][new_mask]) < hp2m + blk2m:
						continue
			else:
				var hp2: int = st.foe_hp
				var blk2: int = st.foe_block
				var raw: int = _effect_dmg(int(effects[i]))
				if raw > 0:
					var blk_used: int = mini(blk2, raw)
					blk2 -= blk_used
					hp2 = maxi(0, hp2 - mini(hp2, raw - blk_used))
				if hp2 > 0:
					var term_after: int = (_initial_hp - hp2) * HP_WEIGHT + (_initial_block - blk2)
					var cap_after: int = hp2 + blk2
					var ub_play: int = mini(int(_ub_seq_by_stamina[next_s2][new_mask]), cap_after)
					if term_after + ub_play * HP_WEIGHT <= _best_score:
						continue
		if at == ACT_PLAY:
			var info_i: int = int(effects[i])
			if _effect_draw(info_i) == 0:
				# 不抽牌时原地施加并记录撤销信息，避免克隆状态。
				var card_code: int = int(st.cards[i])
				var undo_play: int = _apply_play_inplace(st, i, info_i, _parent_info(parent_map, i))
				var child_key_p = _state_key(st)
				if not (_seen.has(child_key_p) and int(_seen[child_key_p]) >= st.stamina):
					_path.append(_uid_action_int(st, int(act)))
					_search(st, child_key_p, depth + 1)
					_path.pop_back()
				_undo_play_inplace(st, i, card_code, undo_play)
			else:
				# 抽牌会改变牌堆/弃牌堆/新节点 uid，沿用克隆路径。
				var child: SState = st.clone()
				_apply_play(child, i, info_i)
				var child_key = _state_key(child)
				if _seen.has(child_key) and int(_seen[child_key]) >= child.stamina:
					continue
				_path.append(_uid_action_int(st, int(act)))
				_search(child, child_key, depth + 1)
				_path.pop_back()
		else:
			# 布置类动作原地修改 + 撤销，避免为每个候选动作克隆整份状态。
			var undo: int = _apply_setup(st, int(act), parent_map)
			var child_key2 = _state_key(st)
			if not (_seen.has(child_key2) and int(_seen[child_key2]) >= st.stamina):
				_path.append(_uid_action_int(st, int(act)))
				_search(st, child_key2, depth + 1)
				_path.pop_back()
			_undo_setup(st, int(act), undo)


static func _gen_actions(st: SState, effects: Array, parent_map: int, out = null) -> Array:
	var actions: Array = out if out != null else []
	actions.clear()
	var min_cost: int = 99
	var play_acts: Array = _gen_play_acts
	var play_prios: Array = _gen_play_prios
	play_acts.clear()
	play_prios.clear()
	for i in range(MAX_HAND):
		if st.cards[i] < 0:
			continue
		var code: int = int(st.cards[i])
		var cost: int = int(CARD_COST[code])
		if cost < min_cost:
			min_cost = cost
		if int(effects[i]) == 0 or st.stamina < cost:
			continue
		var info_i: int = int(effects[i])
		var prio: int = _effect_dmg(info_i) * 10 + _effect_misc(info_i) + _effect_draw(info_i) * 2 + _effect_stam(info_i) * 2
		var pos: int = play_acts.size()
		play_acts.append(i)
		play_prios.append(prio)
		while pos > 0 and int(play_prios[pos - 1]) < prio:
			play_prios[pos] = play_prios[pos - 1]
			play_acts[pos] = play_acts[pos - 1]
			pos -= 1
		play_acts[pos] = i
		play_prios[pos] = prio
	for i in play_acts:
		actions.append((ACT_PLAY << 8) | (int(i) << 4))

	if st.stamina >= GameState.ROTATE_COST and st.stamina - GameState.ROTATE_COST >= min_cost:
		for i in range(MAX_HAND):
			if st.cards[i] < 0:
				continue
			if int(st.left[i]) >= 0:
				actions.append((ACT_ROT_R << 8) | (i << 4))
			if int(st.right[i]) >= 0:
				actions.append((ACT_ROT_L << 8) | (i << 4))

	if st.stamina >= GameState.DRAG_COST and st.stamina - GameState.DRAG_COST >= min_cost:
		for i in range(MAX_HAND):
			if st.cards[i] < 0:
				continue
			for j in range(i + 1, MAX_HAND):
				if st.cards[j] < 0:
					continue
				if i != st.root and j != st.root and ((int(_anc_masks[j]) >> i) & 1) == 0 and ((int(_anc_masks[i]) >> j) & 1) == 0:
					actions.append((ACT_SWAP << 8) | (i << 4) | j)
		for i in range(MAX_HAND):
			if st.cards[i] < 0 or i == st.root:
				continue
			for j in range(MAX_HAND):
				if st.cards[j] < 0 or i == j:
					continue
				if ((int(_anc_masks[j]) >> i) & 1) != 0:
					continue
				if _missing_slot(st, j, 0):
					actions.append((ACT_ATTACH_L << 8) | (i << 4) | j)
				if _missing_slot(st, j, 1):
					actions.append((ACT_ATTACH_R << 8) | (i << 4) | j)
	return actions


## 原地施加旋转 / 交换 / 补参数，返回撤销所需的信息（不分配对象）。
static func _apply_setup(st: SState, act: int, parent_map: int = -1) -> int:
	if parent_map < 0:
		parent_map = _build_parent_map(st)
	var at: int = act >> 8
	var i: int = (act >> 4) & 15
	var j: int = act & 15
	if at == ACT_ROT_R:
		var pivot: int = int(st.left[i])
		var beta: int = int(st.right[pivot])
		var pinfo: int = _parent_info(parent_map, i)
		st.left[i] = beta
		st.right[pivot] = i
		_set_parent_link(st, pinfo, pivot)
		st.stamina -= GameState.ROTATE_COST
		return pinfo | ((beta + 1) << 5) | (pivot << 9)
	if at == ACT_ROT_L:
		var pivot2: int = int(st.right[i])
		var beta2: int = int(st.left[pivot2])
		var pinfo2: int = _parent_info(parent_map, i)
		st.right[i] = beta2
		st.left[pivot2] = i
		_set_parent_link(st, pinfo2, pivot2)
		st.stamina -= GameState.ROTATE_COST
		return pinfo2 | ((beta2 + 1) << 5) | (pivot2 << 9)
	if at == ACT_SWAP:
		var info_i: int = _parent_info(parent_map, i)
		var info_j: int = _parent_info(parent_map, j)
		_do_swap_known(st, i, j, info_i, info_j)
		st.stamina -= GameState.DRAG_COST
		return info_i | (info_j << 5)
	# attach：i 挂到 j 的空缺参数位。
	var side: int = 0 if at == ACT_ATTACH_L else 1
	var old_info: int = _parent_info(parent_map, i)
	var old_p: int = (old_info & 15) - 1
	if (old_info & 16) != 0:
		st.right[old_p] = -1
	else:
		st.left[old_p] = -1
	if side == 0:
		st.left[j] = i
	else:
		st.right[j] = i
	st.stamina -= GameState.DRAG_COST
	return old_info


static func _undo_setup(st: SState, act: int, undo: int) -> void:
	var at: int = act >> 8
	var i: int = (act >> 4) & 15
	var j: int = act & 15
	if at == ACT_ROT_R:
		var pivot: int = undo >> 9
		var beta: int = ((undo >> 5) & 15) - 1
		var pinfo: int = undo & 31
		st.right[pivot] = beta
		st.left[i] = pivot
		_set_parent_link(st, pinfo, i)
		st.stamina += GameState.ROTATE_COST
	elif at == ACT_ROT_L:
		var pivot2: int = undo >> 9
		var beta2: int = ((undo >> 5) & 15) - 1
		var pinfo2: int = undo & 31
		st.left[pivot2] = beta2
		st.right[i] = pivot2
		_set_parent_link(st, pinfo2, i)
		st.stamina += GameState.ROTATE_COST
	elif at == ACT_SWAP:
		var info_i2: int = undo & 31
		var info_j2: int = (undo >> 5) & 31
		_do_swap_known(st, i, j, info_j2, info_i2)
		st.stamina += GameState.DRAG_COST
	else:
		var side: int = 0 if at == ACT_ATTACH_L else 1
		if side == 0:
			st.left[j] = -1
		else:
			st.right[j] = -1
		var old_p: int = (undo & 15) - 1
		if (undo & 16) != 0:
			st.right[old_p] = i
		else:
			st.left[old_p] = i
		st.stamina += GameState.DRAG_COST


static func _set_parent_link(st: SState, pinfo: int, new_slot: int) -> void:
	if pinfo == 0:
		st.root = new_slot
		return
	var p: int = (pinfo & 15) - 1
	if (pinfo & 16) != 0:
		st.right[p] = new_slot
	else:
		st.left[p] = new_slot


static func _apply_play(st: SState, slot: int, info: int) -> void:
	var code: int = int(st.cards[slot])
	st.stamina -= int(CARD_COST[code])
	if st.discard_shared:
		st.discard = st.discard.duplicate()
		st.discard_shared = false
	st.discard.append(code)
	st.discard_code += CARD_CHARS[code]
	if st.mask >= 0:
		st.mask &= ~(1 << slot)
	# 消耗节点：子树合并保留。
	var parent_info: int = _find_parent(st, slot)
	var parent: int = (parent_info & 15) - 1
	var side: int = (parent_info >> 4) & 1
	var merged: int = _merge_subtrees(st, int(st.left[slot]), int(st.right[slot]))
	if parent < 0:
		st.root = merged
	elif side == 0:
		st.left[parent] = merged
	else:
		st.right[parent] = merged
	# 已消耗槽位的 uid 不再被读取（所有查找都检查 cards[i] >= 0），无需为此复制 uids。
	if code == C_EMBER:
		st.ember_count -= 1
	st.cards[slot] = -1
	st.left[slot] = -1
	st.right[slot] = -1
	st.tree_count -= 1

	var raw_dmg: int = _effect_dmg(info)
	if raw_dmg > 0:
		_apply_damage_to_state(st, raw_dmg)
		if st.foe_hp <= 0:
			st.foe_hp = 0
			return
	var draw_n: int = _effect_draw(info)
	if draw_n > 0:
		_draw_cards(st, draw_n)
	var stam_n: int = _effect_stam(info)
	if stam_n > 0:
		st.stamina = mini(MAX_STAMINA, st.stamina + stam_n)


## 原地打出一张不抽牌的牌，返回压缩的撤销信息（供 _undo_play_inplace 使用）。
static func _apply_play_inplace(st: SState, slot: int, info: int, p_info: int) -> int:
	var code: int = int(st.cards[slot])
	var old_stamina: int = st.stamina
	var old_hp: int = st.foe_hp
	var old_block: int = st.foe_block
	var old_mask: int = st.mask
	# 手里没有余烬时本回合不可能再抽牌，弃牌堆对后续状态键与规则都不再相关。
	var discard_added: int = 1 if st.ember_count > 0 else 0
	var old_l: int = int(st.left[slot])
	var old_r: int = int(st.right[slot])
	var tail: int = -1
	var merged: int = -1
	if old_l >= 0 and old_r >= 0:
		tail = old_l
		while int(st.right[tail]) >= 0:
			tail = int(st.right[tail])
		st.right[tail] = old_r
		merged = old_l
	elif old_l >= 0:
		merged = old_l
	else:
		merged = old_r
	st.stamina -= int(CARD_COST[code])
	if discard_added != 0:
		if st.discard_shared:
			st.discard = st.discard.duplicate()
			st.discard_shared = false
		st.discard.append(code)
		st.discard_code += CARD_CHARS[code]
	if st.mask >= 0:
		st.mask &= ~(1 << slot)
	_set_parent_link(st, p_info, merged)
	if code == C_EMBER:
		st.ember_count -= 1
	st.cards[slot] = -1
	st.left[slot] = -1
	st.right[slot] = -1
	st.tree_count -= 1
	var raw_dmg: int = _effect_dmg(info)
	if raw_dmg > 0:
		_apply_damage_to_state(st, raw_dmg)
	if st.foe_hp > 0:
		var stam_n: int = _effect_stam(info)
		if stam_n > 0:
			st.stamina = mini(MAX_STAMINA, st.stamina + stam_n)
	# 撤销信息打包：old_hp 占 7 bit（支持到 127 血上限），old_block 顺延 1 bit。
	return p_info | ((old_l + 1) << 5) | ((old_r + 1) << 9) | ((tail + 1) << 13) | ((old_mask + 1) << 17) | (old_stamina << 27) | (old_hp << 31) | (old_block << 38) | (discard_added << 48)


static func _undo_play_inplace(st: SState, slot: int, code: int, undo: int) -> void:
	var p_info: int = undo & 31
	var old_l: int = ((undo >> 5) & 15) - 1
	var old_r: int = ((undo >> 9) & 15) - 1
	var tail_enc: int = (undo >> 13) & 15
	if tail_enc > 0:
		st.right[tail_enc - 1] = -1
	st.cards[slot] = code
	st.left[slot] = old_l
	st.right[slot] = old_r
	_set_parent_link(st, p_info, slot)
	if ((undo >> 48) & 1) != 0:
		st.discard.pop_back()
		st.discard_code = st.discard_code.substr(0, st.discard_code.length() - 1)
	if code == C_EMBER:
		st.ember_count += 1
	st.tree_count += 1
	st.mask = ((undo >> 17) & 1023) - 1
	st.stamina = (undo >> 27) & 15
	st.foe_hp = (undo >> 31) & 127
	st.foe_block = (undo >> 38) & 1023


static func _draw_cards(st: SState, count: int) -> void:
	st.mask = -1
	for _i in range(count):
		if st.tree_count >= MAX_HAND:
			break
		if st.deck.is_empty():
			if st.discard.is_empty():
				break
			st.deck = st.discard.duplicate()
			st.deck_shared = false
			st.discard = []
			st.discard_shared = false
			st.discard_code = ""
			st.deck_code = ""
			for c in st.deck:
				st.deck_code += CARD_CHARS[int(c)]
			_shuffle_deck(st)
		elif st.deck_shared:
			st.deck = st.deck.duplicate()
			st.deck_shared = false
		st.deck_code = st.deck_code.substr(0, st.deck_code.length() - 1)
		var code: int = int(st.deck.pop_back())
		_add_node_bfs(st, code)


static func _shuffle_deck(st: SState) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = st.rng_seed
	rng.state = st.rng_state
	for i in range(st.deck.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp = st.deck[i]
		st.deck[i] = st.deck[j]
		st.deck[j] = tmp
	st.rng_state = rng.state
	st.deck_code = ""
	for c in st.deck:
		st.deck_code += CARD_CHARS[int(c)]


static func _add_node_bfs(st: SState, code: int) -> void:
	var slot: int = -1
	for i in range(MAX_HAND):
		if st.cards[i] < 0:
			slot = i
			break
	if slot < 0:
		return
	st.cards[slot] = code
	if code == C_EMBER:
		st.ember_count += 1
	if st.uids_shared:
		st.uids = st.uids.duplicate()
		st.uids_shared = false
	st.uids[slot] = st.uid_counter + 1
	st.uid_counter += 1
	st.left[slot] = -1
	st.right[slot] = -1
	st.tree_count += 1
	if st.root < 0:
		st.root = slot
		return
	var queue: Array = [st.root]
	var head: int = 0
	while head < queue.size():
		var cur: int = int(queue[head])
		head += 1
		if int(st.left[cur]) < 0:
			st.left[cur] = slot
			return
		if int(st.right[cur]) < 0:
			st.right[cur] = slot
			return
		queue.append(int(st.left[cur]))
		queue.append(int(st.right[cur]))
	st.root = slot


static func _merge_subtrees(st: SState, left_slot: int, right_slot: int) -> int:
	if left_slot < 0:
		return right_slot
	if right_slot < 0:
		return left_slot
	var tail: int = left_slot
	while int(st.right[tail]) >= 0:
		tail = int(st.right[tail])
	st.right[tail] = right_slot
	return left_slot


## 一次遍历得到所有节点的父节点信息，按槽位每 5 bit 打包：
## (parent_map >> (slot * 5)) & 31；0 表示根节点。
static func _build_parent_map(st: SState) -> int:
	if st.root < 0:
		return 0
	if _find_stack.is_empty():
		_find_stack.resize(MAX_HAND)
	var map: int = 0
	var sp: int = 1
	_find_stack[0] = int(st.root)
	while sp > 0:
		sp -= 1
		var entry: int = int(_find_stack[sp])
		var cur: int = entry & 15
		var pinfo: int = entry >> 4
		map |= pinfo << (cur * 5)
		var child_info0: int = cur + 1
		var lslot: int = int(st.left[cur])
		var rslot: int = int(st.right[cur])
		if rslot >= 0:
			_find_stack[sp] = rslot | ((child_info0 | 16) << 4)
			sp += 1
		if lslot >= 0:
			_find_stack[sp] = lslot | (child_info0 << 4)
			sp += 1
	return map


static func _parent_info(parent_map: int, slot: int) -> int:
	return (parent_map >> (slot * 5)) & 31


static func _is_ancestor_map(parent_map: int, ancestor: int, target: int) -> bool:
	if ancestor < 0 or target < 0:
		return false
	var cur: int = target
	while cur >= 0:
		if cur == ancestor:
			return true
		var info: int = (parent_map >> (cur * 5)) & 31
		if info == 0:
			return false
		cur = (info & 15) - 1
	return false


static func _can_swap_map(st: SState, a: int, b: int, parent_map: int) -> bool:
	if a == b or st.cards[a] < 0 or st.cards[b] < 0:
		return false
	if a == st.root or b == st.root:
		return false
	return not _is_ancestor_map(parent_map, a, b) and not _is_ancestor_map(parent_map, b, a)


static func _do_swap_known(st: SState, a: int, b: int, info_a: int, info_b: int) -> void:
	var pa: int = (info_a & 15) - 1
	var pb: int = (info_b & 15) - 1
	if (info_a & 16) != 0:
		st.right[pa] = b
	else:
		st.left[pa] = b
	if (info_b & 16) != 0:
		st.right[pb] = a
	else:
		st.left[pb] = a


## 返回目标节点的父节点信息：0 表示根节点；否则 (parent + 1) | (side << 4)。
static func _find_parent(st: SState, target: int) -> int:
	if target == st.root or st.root < 0:
		return 0
	if _find_stack.is_empty():
		_find_stack.resize(MAX_HAND)
	var sp: int = 1
	_find_stack[0] = int(st.root)
	while sp > 0:
		sp -= 1
		var entry: int = int(_find_stack[sp])
		var cur: int = entry & 15
		var pinfo: int = entry >> 4
		if cur == target:
			return pinfo
		var lslot: int = int(st.left[cur])
		var rslot: int = int(st.right[cur])
		var child_info0: int = cur + 1
		if rslot >= 0:
			_find_stack[sp] = rslot | ((child_info0 | 16) << 4)
			sp += 1
		if lslot >= 0:
			_find_stack[sp] = lslot | (child_info0 << 4)
			sp += 1
	return 0


static func _is_ancestor(st: SState, ancestor: int, target: int) -> bool:
	if ancestor < 0 or target < 0:
		return false
	if ancestor == target:
		return true
	if _anc_stack.is_empty():
		_anc_stack.resize(MAX_HAND)
	var sp: int = 1
	_anc_stack[0] = ancestor
	while sp > 0:
		sp -= 1
		var cur: int = int(_anc_stack[sp])
		var lslot: int = int(st.left[cur])
		if lslot >= 0:
			if lslot == target:
				return true
			_anc_stack[sp] = lslot
			sp += 1
		var rslot: int = int(st.right[cur])
		if rslot >= 0:
			if rslot == target:
				return true
			_anc_stack[sp] = rslot
			sp += 1
	return false


static func _can_swap(st: SState, a: int, b: int) -> bool:
	if a == b or st.cards[a] < 0 or st.cards[b] < 0:
		return false
	if a == st.root or b == st.root:
		return false
	if _is_ancestor(st, a, b) or _is_ancestor(st, b, a):
		return false
	return true


static func _do_swap(st: SState, a: int, b: int) -> void:
	var info_a: int = _find_parent(st, a)
	var info_b: int = _find_parent(st, b)
	var pa: int = (info_a & 15) - 1
	var pb: int = (info_b & 15) - 1
	if (info_a & 16) != 0:
		st.right[pa] = b
	else:
		st.left[pa] = b
	if (info_b & 16) != 0:
		st.right[pb] = a
	else:
		st.left[pb] = a


static func _missing_slot(st: SState, parent: int, side: int) -> bool:
	var code: int = int(st.cards[parent])
	var kind: int = int(CARD_KIND[code])
	if kind == 0:
		return false
	if kind == 2:
		return (int(st.left[parent]) if side == 0 else int(st.right[parent])) < 0
	return int(st.left[parent]) < 0 and int(st.right[parent]) < 0


static func _uid_action_int(st: SState, act: int) -> Dictionary:
	var at: int = act >> 8
	var i: int = (act >> 4) & 15
	var j: int = act & 15
	if at == ACT_PLAY:
		return {"type": "play", "uid": int(st.uids[i])}
	if at == ACT_ROT_R:
		return {"type": "rotate", "uid": int(st.uids[i]), "dir": "right"}
	if at == ACT_ROT_L:
		return {"type": "rotate", "uid": int(st.uids[i]), "dir": "left"}
	if at == ACT_SWAP:
		return {"type": "swap", "uid_a": int(st.uids[i]), "uid_b": int(st.uids[j])}
	return {
		"type": "attach", "uid": int(st.uids[i]), "parent_uid": int(st.uids[j]),
		"side": "left" if at == ACT_ATTACH_L else "right",
	}
