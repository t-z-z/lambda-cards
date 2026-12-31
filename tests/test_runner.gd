extends SceneTree
## 无头测试：gomul --headless --path . --script res://tests/test_runner.gd
## 覆盖求值、树操作、补牌、出牌结算、AI 决策与 AI 自动对局。

var _failures: int = 0
var _checks: int = 0
var _uid: int = 1000


func _initialize() -> void:
	print("=== Lambda Cards engine tests ===")
	_test_card_db()
	_test_eval_basics()
	_test_eval_combinators()
	_test_invalid_and_ignored_ports()
	_test_tree_rotations_preserve_inorder()
	_test_tree_removal_and_bfs()
	_test_play_consumes_and_triggers()
	_test_block_heal_and_caps()
	_test_ember_draw_and_stamina()
	_test_draw_reshuffle_and_cap()
	_test_opening_hand_balance()
	_test_player_setup_editing()
	_test_rule_modes()
	_test_rotate_and_swap_cost()
	_test_ai_finds_setup()
	_test_ai_optimal_mode()
	_test_ai_heuristic_conservative()
	_test_ai_full_games()
	print("=== %d checks, %d failure(s) ===" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


# ---------------------------------------------------------------------------
# 断言辅助
# ---------------------------------------------------------------------------

func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		print("  [FAIL] " + msg)


func _eq(actual, expected, msg: String) -> void:
	_checks += 1
	if actual != expected:
		_failures += 1
		print("  [FAIL] %s  (expected=%s, actual=%s)" % [msg, str(expected), str(actual)])


func _next_node(card_id: String) -> TreeNode:
	_uid += 1
	return TreeNode.new(_uid, card_id)


## 手工构造一个节点（可指定左右参数）。
func _node(card_id: String, left: TreeNode = null, right: TreeNode = null) -> TreeNode:
	var n := _next_node(card_id)
	n.left = left
	n.right = right
	return n


## 通过层序数组构建树（数组按层序填入最靠左空位）。
func _make_tree(card_ids: Array) -> TreeNode:
	var p := PlayerState.new()
	for cid in card_ids:
		p.add_node_bfs(_next_node(cid))
	return p.hand_root


func _make_player(p_key: String, hand: Array = []) -> PlayerState:
	var p := PlayerState.new()
	p.key = p_key
	p.display_name = p_key
	p.max_hp = 30
	p.hp = 30
	p.max_stamina = GameState.MAX_STAMINA
	p.stamina = GameState.MAX_STAMINA
	p.deck = []
	p.discard = []
	if not hand.is_empty():
		p.hand_root = _make_tree(hand)
		p.tree_count = hand.size()
	return p


func _make_state(player_hand: Array, enemy_hand: Array, active: String = "player", mode: String = GameState.MODE_MODULO) -> GameState:
	var s := GameState.new()
	s.rule_mode = mode
	s.player = _make_player("player", player_hand)
	s.enemy = _make_player("enemy", enemy_hand)
	s.active = active
	s.round_number = 1
	s.winner = ""
	s.uid_counter = _uid
	return s


func _count_nodes(node: TreeNode) -> int:
	if node == null:
		return 0
	return 1 + _count_nodes(node.left) + _count_nodes(node.right)


func _sum_ops(ops: Array, kind: String) -> int:
	var total: int = 0
	for op in ops:
		if str(op.get("type", "")) == kind:
			total += int(op.get("amount", 0))
	return total


# ---------------------------------------------------------------------------
# 卡牌图鉴
# ---------------------------------------------------------------------------

func _test_card_db() -> void:
	print("- card db / deck")
	_eq(CardDB.make_deck().size(), 30, "deck has 30 cards")
	_eq(CardDB.CARD_ORDER.size(), 12, "12 card types")
	var deck_total: int = 0
	for cid in CardDB.DECK_RECIPE.keys():
		deck_total += int(CardDB.DECK_RECIPE[cid])
	_eq(deck_total, 30, "deck recipe total is 30")
	for cid in CardDB.CARD_ORDER:
		_check(CardDB.has_card(cid), "card exists: " + cid)
		_check(int(CardDB.DECK_RECIPE.get(cid, 0)) > 0, "card in deck: " + cid)
		var def: Dictionary = CardDB.get_def(cid)
		for field in ["name", "en", "glyph", "family", "arity", "cost", "color", "desc"]:
			_check(def.has(field), "%s has field %s" % [cid, field])
		_check(CardDB.get_family(cid) in [CardDB.ATOM, CardDB.UNARY, CardDB.BINARY], "family valid: " + cid)
		_check(CardDB.get_arity(cid) in [CardDB.ARITY_NONE, CardDB.ARITY_LEFT, CardDB.ARITY_RIGHT, CardDB.ARITY_BOTH], "arity valid: " + cid)


# ---------------------------------------------------------------------------
# 求值
# ---------------------------------------------------------------------------

func _eval_tree(card_ids: Array) -> Dictionary:
	var s := _make_state([], [])
	return s.evaluate_node(_make_tree(card_ids))


func _test_eval_basics() -> void:
	print("- eval: atoms")
	var r: Dictionary = _eval_tree(["pulse"])
	_check(bool(r["ok"]), "pulse ok")
	_eq(int(r["value"]), 3, "pulse value")
	_eq(_sum_ops(r["ops"], "damage"), 3, "pulse damage")

	r = _eval_tree(["aegis"])
	_check(bool(r["ok"]), "aegis ok")
	_eq(int(r["value"]), 5, "aegis value is its block amount")
	_eq(_sum_ops(r["ops"], "block"), 5, "aegis block")

	r = _eval_tree(["ember"])
	_check(bool(r["ok"]), "ember ok")
	_eq(int(r["value"]), 2, "ember value sums draw + stamina")
	_eq(_sum_ops(r["ops"], "draw"), 1, "ember draw")
	_eq(_sum_ops(r["ops"], "stamina"), 1, "ember stamina")

	r = _eval_tree(["mend"])
	_check(bool(r["ok"]), "mend ok")
	_eq(int(r["value"]), 4, "mend value is its heal amount")
	_eq(_sum_ops(r["ops"], "heal"), 4, "mend heal")


func _test_eval_combinators() -> void:
	print("- eval: unary / binary combinators")
	var s_eval := _make_state([], [])

	# twice(pulse) = 6 damage
	var r: Dictionary = s_eval.evaluate_node(_node("twice", _node("pulse")))
	_check(bool(r["ok"]), "twice(pulse) ok")
	_eq(int(r["value"]), 6, "twice(pulse) value")
	_eq(_sum_ops(r["ops"], "damage"), 6, "twice(pulse) damage 6")
	_eq(r["ops"].size(), 2, "twice emits two damage ops")

	# echo(right=pulse) = 5 damage, value 5
	r = s_eval.evaluate_node(_node("echo", null, _node("pulse")))
	_check(bool(r["ok"]), "echo(right=pulse) ok")
	_eq(int(r["value"]), 5, "echo(pulse) value")
	_eq(_sum_ops(r["ops"], "damage"), 5, "echo(pulse) damage 5")

	# mul(L=pulse, R=pulse) -> 3 x 3 = 9 damage
	r = s_eval.evaluate_node(_node("mul", _node("pulse"), _node("pulse")))
	_check(bool(r["ok"]), "mul(pulse, pulse) ok")
	_eq(int(r["value"]), 9, "mul(pulse, pulse) value")
	_eq(_sum_ops(r["ops"], "damage"), 9, "mul(pulse, pulse) damage 9")
	_eq(r["ops"].size(), 1, "mul emits one merged damage op")

	# mul(L=pulse, R=twice(L=pulse)) -> 3 x 6 = 18 damage
	r = s_eval.evaluate_node(_node("mul", _node("pulse"), _node("twice", _node("pulse"))))
	_check(bool(r["ok"]), "mul(pulse, twice(pulse)) ok")
	_eq(int(r["value"]), 18, "mul(pulse, twice(pulse)) value")
	_eq(_sum_ops(r["ops"], "damage"), 18, "mul(pulse, twice(pulse)) damage 18")

	# echo 只放大数值效果，不影响抽牌 / 体力
	r = s_eval.evaluate_node(_node("echo", null, _node("ember")))
	_check(bool(r["ok"]), "echo(ember) ok")
	_eq(int(r["value"]), 2, "echo(ember) value is final effect sum 2")
	_eq(_sum_ops(r["ops"], "draw"), 1, "echo does not change draw count")
	_eq(_sum_ops(r["ops"], "stamina"), 1, "echo does not change stamina")

	# blade(left=pulse) = 6 damage, value 6
	r = s_eval.evaluate_node(_node("blade", _node("pulse")))
	_check(bool(r["ok"]), "blade(pulse) ok")
	_eq(int(r["value"]), 6, "blade(pulse) value")
	_eq(r["ops"].size(), 1, "blade emits single op")
	_eq(_sum_ops(r["ops"], "damage"), 6, "blade(pulse) damage 6")

	# blade(left=aegis) ignores block, damage = aegis value 5 x 2 = 10
	r = s_eval.evaluate_node(_node("blade", _node("aegis")))
	_eq(_sum_ops(r["ops"], "damage"), 10, "blade(aegis) => 10 damage")
	_eq(_sum_ops(r["ops"], "block"), 0, "blade(aegis) does not emit block")

	# blade(left=twice(pulse)): left value 6 -> 12 damage
	r = s_eval.evaluate_node(_node("blade", _node("twice", _node("pulse"))))
	_check(bool(r["ok"]), "blade(twice(pulse)) ok")
	_eq(int(r["value"]), 12, "blade(twice(pulse)) value 12")
	_eq(r["ops"].size(), 1, "blade on combo emits single damage op")

	# ward(left=pulse) = 6 block
	r = s_eval.evaluate_node(_node("ward", _node("pulse")))
	_check(bool(r["ok"]), "ward(pulse) ok")
	_eq(int(r["value"]), 6, "ward(pulse) value")
	_eq(_sum_ops(r["ops"], "block"), 6, "ward(pulse) block 6")

	# compose(L=pulse, R=aegis): right first (block), then left (damage)
	r = s_eval.evaluate_node(_node("compose", _node("pulse"), _node("aegis")))
	_check(bool(r["ok"]), "compose ok")
	_eq(int(r["value"]), 8, "compose value sums left 3 + right 5 = 8")
	_eq(r["ops"].size(), 2, "compose emits 2 ops")
	_eq(str(r["ops"][0]["type"]), "block", "compose triggers right first")
	_eq(str(r["ops"][1]["type"]), "damage", "compose triggers left second")

	# burst(L=pulse, R=echo(right=pulse)): L once, R twice -> 3 + 5 + 5 = 13
	r = s_eval.evaluate_node(_node("burst", _node("pulse"), _node("echo", null, _node("pulse"))))
	_check(bool(r["ok"]), "burst ok")
	_eq(int(r["value"]), 13, "burst value 13")
	_eq(_sum_ops(r["ops"], "damage"), 13, "burst damage 13")
	_eq(r["ops"].size(), 3, "burst emits 3 damage ops")

	# siphon(L=twice(pulse), R=ward(pulse)) -> 6 damage + 6 block, value 12
	r = s_eval.evaluate_node(_node("siphon", _node("twice", _node("pulse")), _node("ward", _node("pulse"))))
	_check(bool(r["ok"]), "siphon ok")
	_eq(int(r["value"]), 12, "siphon value 12")
	_eq(r["ops"].size(), 2, "siphon emits 2 ops")
	_eq(_sum_ops(r["ops"], "damage"), 6, "siphon left value as damage")
	_eq(_sum_ops(r["ops"], "block"), 6, "siphon right value as block")

	# 乘法按同类效果逐项相乘，只保留左右共有的类型：
	# 伤害 3 x 6 = 18，护甲 5 x 5 = 25，数值为 18 + 25 = 43。
	r = s_eval.evaluate_node(_node("mul",
		_node("compose", _node("pulse"), _node("aegis")),
		_node("compose", _node("twice", _node("pulse")), _node("aegis"))))
	_check(bool(r["ok"]), "mul(compose(pulse, aegis), compose(twice(pulse), aegis)) ok")
	_eq(int(r["value"]), 43, "mul multi-effect value sums pointwise products 18 + 25 = 43")
	_eq(_sum_ops(r["ops"], "damage"), 18, "mul damage is 3 * 6 = 18")
	_eq(_sum_ops(r["ops"], "block"), 25, "mul block is 5 * 5 = 25")
	_eq(r["ops"].size(), 2, "mul emits one op per shared effect type")

	# 没有共有类型时仍可求值，但不产生任何效果。
	r = s_eval.evaluate_node(_node("mul", _node("pulse"), _node("aegis")))
	_check(bool(r["ok"]), "mul with no shared effect types is valid")
	_eq(int(r["value"]), 0, "mul with no shared effect types has value 0")
	_eq(r["ops"].size(), 0, "mul with no shared effect types emits no ops")

	# 只保留共有类型：右侧额外的护甲不会出现，共有伤害为 3 x 3 = 9。
	r = s_eval.evaluate_node(_node("mul", _node("pulse"), _node("compose", _node("pulse"), _node("aegis"))))
	_eq(_sum_ops(r["ops"], "damage"), 9, "mul keeps shared damage type")
	_eq(_sum_ops(r["ops"], "block"), 0, "mul drops effect types missing on one side")

	# 典型例子：左 = 伤 3 + 甲 4，右 = 伤 3 + 血 4 -> 只有伤害 3 x 3 = 9。
	r = s_eval.evaluate_node(_node("mul",
		_node("compose", _node("pulse"), _node("ward", _node("ember"))),
		_node("compose", _node("pulse"), _node("mend"))))
	_check(bool(r["ok"]), "mul(damage+block, damage+heal) ok")
	_eq(int(r["value"]), 9, "mul example value is 9")
	_eq(r["ops"].size(), 1, "mul example emits only shared damage op")
	_eq(_sum_ops(r["ops"], "damage"), 9, "mul example damage 3 * 3 = 9")
	_eq(_sum_ops(r["ops"], "block"), 0, "mul example drops block")
	_eq(_sum_ops(r["ops"], "heal"), 0, "mul example drops heal")

	# 抽牌与体力同样逐项相乘：mul(twice(ember), ember) -> 抽 2 x 1、体力 2 x 1。
	r = s_eval.evaluate_node(_node("mul", _node("twice", _node("ember")), _node("ember")))
	_check(bool(r["ok"]), "mul(twice(ember), ember) ok")
	_eq(int(r["value"]), 4, "mul(twice(ember), ember) value 4")
	_eq(_sum_ops(r["ops"], "draw"), 2, "mul multiplies draw effect pointwise")
	_eq(_sum_ops(r["ops"], "stamina"), 2, "mul multiplies stamina effect pointwise")

	# 回响对多效果参数：数值为最终所有效果之和（护甲 5+2、治疗 4+2）
	r = s_eval.evaluate_node(_node("echo", null, _node("compose", _node("aegis"), _node("mend"))))
	_check(bool(r["ok"]), "echo(compose(aegis, mend)) ok")
	_eq(_sum_ops(r["ops"], "block"), 7, "echo raises block by 2")
	_eq(_sum_ops(r["ops"], "heal"), 6, "echo raises heal by 2")
	_eq(int(r["value"]), 13, "echo multi-effect value is final effect sum 13")

	# 参数多效果求和后作为数值：法刃只看参数总数值
	r = s_eval.evaluate_node(_node("blade", _node("compose", _node("pulse"), _node("aegis"))))
	_check(bool(r["ok"]), "blade(compose(pulse, aegis)) ok")
	_eq(int(r["value"]), 16, "blade on multi-effect parameter value (3+5)*2=16")
	_eq(_sum_ops(r["ops"], "damage"), 16, "blade damage matches summed parameter value")

	# 回响对同一种效果类型只加一次：回响(双重(脉冲)) = 伤 6 + 2 = 伤 8
	r = s_eval.evaluate_node(_node("echo", null, _node("twice", _node("pulse"))))
	_check(bool(r["ok"]), "echo(twice(pulse)) ok")
	_eq(int(r["value"]), 8, "echo(twice(pulse)) value 8")
	_eq(_sum_ops(r["ops"], "damage"), 8, "echo(twice(pulse)) damage 8")
	_eq(r["ops"].size(), 2, "echo(twice(pulse)) keeps two damage ops")

	# 多段伤害同样只加一次：回响(共振(脉冲, 脉冲)) = 3+3+3+2 = 11
	r = s_eval.evaluate_node(_node("echo", null, _node("burst", _node("pulse"), _node("pulse"))))
	_check(bool(r["ok"]), "echo(burst(pulse, pulse)) ok")
	_eq(int(r["value"]), 11, "echo(burst) value 11")
	_eq(_sum_ops(r["ops"], "damage"), 11, "echo(burst) damage 11")

	# 5-card combo: twice(L=twice(L=echo(R=echo(R=pulse)))) => 4 x 7 = 28 damage
	var combo_chain: TreeNode = _node("twice", _node("twice", _node("echo", null, _node("echo", null, _node("pulse")))))
	var combo: Dictionary = s_eval.evaluate_node(combo_chain)
	_check(bool(combo["ok"]), "5-card combo ok")
	_eq(int(combo["value"]), 28, "combo value 28")
	_eq(_sum_ops(combo["ops"], "damage"), 28, "combo damage 28 (4 x 7)")
	_eq(combo["ops"].size(), 4, "combo emits 4 ops")


func _test_invalid_and_ignored_ports() -> void:
	print("- eval: single argument / invalid / ignored ports")
	var s_eval := _make_state([], [])
	var r: Dictionary = _eval_tree(["blade"])
	_check(not bool(r["ok"]), "blade without argument fails")
	_eq(str(r["error"]), "缺少参数", "blade error message")

	r = _eval_tree(["echo"])
	_check(not bool(r["ok"]), "echo without argument fails")
	_eq(str(r["error"]), "缺少参数", "echo error message")

	# 只有一个参数时左右不再区分：echo 只有左参数时也可求值
	r = _eval_tree(["echo", "pulse"])
	_check(bool(r["ok"]), "echo with only left child succeeds")
	_eq(int(r["value"]), 5, "echo(left=pulse) value")
	_eq(_sum_ops(r["ops"], "damage"), 5, "echo(left=pulse) damage 5")

	# blade 只有右参数时也可求值
	r = s_eval.evaluate_node(_node("blade", null, _node("pulse")))
	_check(bool(r["ok"]), "blade with only right child succeeds")
	_eq(int(r["value"]), 6, "blade(right=pulse) value")
	_eq(_sum_ops(r["ops"], "damage"), 6, "blade(right=pulse) damage 6")

	# 唯一参数无效时给出不带左右的参数错误
	r = _eval_tree(["echo", "blade"])
	_check(not bool(r["ok"]), "echo with invalid single argument fails")
	_eq(str(r["short_error"]), "参无效", "unary nested error short message")

	r = _eval_tree(["compose", "pulse"])
	_check(not bool(r["ok"]), "compose missing right fails")
	_eq(str(r["error"]), "缺少右参数", "compose error message")

	var root := _node("compose", null, _node("pulse"))
	r = s_eval.evaluate_node(root)
	_check(not bool(r["ok"]), "compose missing left fails")
	_eq(str(r["error"]), "缺少左参数", "compose missing left error message")

	root = _node("compose", _node("blade"), _node("pulse"))
	r = s_eval.evaluate_node(root)
	_check(not bool(r["ok"]), "compose with invalid left fails")
	_eq(str(r["short_error"]), "左参无效", "nested error propagates with short error")

	# 单参数牌统一优先取左子节点：left/right 的 arity 标记不再影响双结构子节点时的取值
	var t := _node("twice", _node("pulse"), _node("blade"))
	r = s_eval.evaluate_node(t)
	_check(bool(r["ok"]), "unary prefers left child when both structural children exist")
	_eq(_sum_ops(r["ops"], "damage"), 6, "twice still deals 6")
	_check(bool(s_eval.evaluate_node(_node("twice", null, _node("pulse")))["ok"]), "twice accepts only right child")
	# 二元牌必须同时拥有左右参数，并按 L / R 分别求值。
	r = _eval_tree(["mul", "pulse"])
	_check(not bool(r["ok"]), "mul with only left child fails")
	_eq(str(r["error"]), "缺少右参数", "mul missing right error message")
	r = s_eval.evaluate_node(_node("mul", null, _node("pulse")))
	_check(not bool(r["ok"]), "mul with only right child fails")
	_eq(str(r["error"]), "缺少左参数", "mul missing left error message")
	r = s_eval.evaluate_node(_node("mul", _node("pulse"), _node("twice", _node("pulse"))))
	_check(bool(r["ok"]), "binary mul evaluates both structural children")
	_eq(_sum_ops(r["ops"], "damage"), 18, "mul uses left 3 and right 6 as 18 damage")

	# 原子牌忽略所有子节点
	var p := _node("pulse", _node("blade"), _node("echo"))
	r = s_eval.evaluate_node(p)
	_check(bool(r["ok"]), "atom ignores invalid children")


# ---------------------------------------------------------------------------
# 树结构
# ---------------------------------------------------------------------------

func _test_tree_rotations_preserve_inorder() -> void:
	print("- tree: rotations preserve inorder / pointers")
	var p := _make_player("player", ["pulse", "aegis", "ember", "mend", "blade", "ward", "twice"])
	var before: Array = p.inorder_card_ids()
	var root: TreeNode = p.hand_root
	var root_uid: int = root.uid
	# 右旋
	_check(p.rotate_right(root), "rotate right at root")
	_eq(p.hand_root.card_id, "aegis", "left child promoted to root after right rotation")
	_eq(p.find_node(root_uid), root, "find_node works after rotation")
	_eq(p.inorder_card_ids(), before, "inorder preserved after right rotation")
	_eq(_count_nodes(p.hand_root), 7, "node count preserved after rotation")
	_eq(p.tree_count, 7, "tree_count preserved")
	# 左旋还原
	_check(p.rotate_left(p.hand_root), "rotate left to restore")
	_eq(p.inorder_card_ids(), before, "inorder preserved after left rotation")
	_eq(p.hand_root, root, "root restored after left+right")
	# 左旋再右旋
	_check(p.rotate_left(p.hand_root), "rotate left at root")
	_eq(p.hand_root.card_id, "ember", "right child promoted to root after left rotation")
	_eq(p.inorder_card_ids(), before, "inorder preserved after left rotation (2)")
	_check(p.rotate_right(p.hand_root), "rotate right to restore (2)")
	_eq(p.hand_root, root, "root restored after right+left")
	# 对所有有参数的节点做旋转并检查不变量
	for n in p.all_nodes():
		if n.left != null:
			var seq: Array = p.inorder_card_ids()
			var left_pivot: TreeNode = n.left
			_check(p.rotate_right(n), "rotate right at " + n.card_id)
			_eq(p.inorder_card_ids(), seq, "inorder preserved at " + n.card_id + " right")
			_check(p.rotate_left(left_pivot), "undo right rotation at " + n.card_id)
			_eq(p.inorder_card_ids(), seq, "inorder preserved after undo")
		if n.right != null:
			var seq2: Array = p.inorder_card_ids()
			var right_pivot: TreeNode = n.right
			_check(p.rotate_left(n), "rotate left at " + n.card_id)
			_eq(p.inorder_card_ids(), seq2, "inorder preserved at " + n.card_id + " left")
			_check(p.rotate_right(right_pivot), "undo left rotation at " + n.card_id)
			_eq(p.inorder_card_ids(), seq2, "inorder preserved after undo (left)")
	_eq(p.inorder_card_ids(), before, "inorder fully restored after loop")
	_eq(p.hand_root, root, "root fully restored after loop")
	_eq(p.tree_count, _count_nodes(p.hand_root), "tree_count == real count")


func _test_tree_removal_and_bfs() -> void:
	print("- tree: merge-delete / BFS insertion / swap")
	var p := _make_player("player", ["twice", "pulse", "aegis", "mend", "blade", "ward", "ember"])
	# 完美 7 节点树：root=twice, L=pulse(L=mend,R=blade), R=aegis(L=ward,R=ember)
	_eq(p.hand_root.card_id, "twice", "bfs root")
	_eq(p.hand_root.left.card_id, "pulse", "bfs root.left")
	_eq(p.hand_root.right.card_id, "aegis", "bfs root.right")
	_eq(p.hand_root.left.left.card_id, "mend", "bfs depth-2 LL")
	_eq(p.hand_root.left.right.card_id, "blade", "bfs depth-2 LR")
	_eq(p.hand_root.right.left.card_id, "ward", "bfs depth-2 RL")
	_eq(p.hand_root.right.right.card_id, "ember", "bfs depth-2 RR")

	# 删除有左右孩子的根：左子上位，右子树挂到左子树最右端；中序保持（去掉被删节点）
	var before: Array = p.inorder_card_ids()
	var old_root: TreeNode = p.hand_root
	_check(p.remove_node(old_root), "remove root with two children")
	_eq(p.tree_count, 6, "tree_count after removal")
	_eq(_count_nodes(p.hand_root), 6, "actual nodes after removal")
	var expected_inorder: Array = before.duplicate()
	expected_inorder.erase("twice")
	_eq(p.inorder_card_ids(), expected_inorder, "inorder after removal == old minus removed")
	_eq(p.hand_root.card_id, "pulse", "left child promoted after removing root")
	# 左子树的最右节点是 LR=blade，因此右子树 aegis 被挂到 blade.right
	_eq(p.hand_root.left.card_id, "mend", "left subtree of promoted node preserved")
	_eq(p.hand_root.right.card_id, "blade", "rightmost node of left subtree is still LR blade")
	_eq(p.hand_root.right.right.card_id, "aegis", "right subtree attached at rightmost of left subtree")
	_eq(p.hand_root.right.right.left.card_id, "ward", "attached right subtree children preserved")
	_eq(p.hand_root.right.right.right.card_id, "ember", "attached right subtree right child preserved")

	# 删除只有一个孩子的节点
	var q := _make_player("player", ["pulse", "aegis", "ember", "mend"])
	# root=pulse L=aegis(L=mend) R=ember
	_check(q.remove_node(q.hand_root.left), "remove node with only left child")
	_eq(q.hand_root.left.card_id, "mend", "only child promoted")
	_eq(q.tree_count, 3, "tree count 3")
	_check(q.remove_node(q.hand_root.right), "remove leaf")
	_eq(q.hand_root.right, null, "leaf removed")
	_eq(q.tree_count, 2, "tree count 2")

	# 层序插入
	var r := _make_player("player", ["pulse", "aegis", "ember", "mend", "blade"])
	# 5 节点：root(pulse), L=aegis(L=mend,R=blade), R=ember
	r.add_node_bfs(_next_node("ward"))
	_eq(r.hand_root.right.left.card_id, "ward", "6th BFS node fills RL")
	r.add_node_bfs(_next_node("twice"))
	_eq(r.hand_root.right.right.card_id, "twice", "7th BFS node fills RR")
	r.add_node_bfs(_next_node("echo"))
	_eq(r.hand_root.left.left.left.card_id, "echo", "8th BFS node fills LLL")
	r.add_node_bfs(_next_node("mul"))
	_eq(r.hand_root.left.left.right.card_id, "mul", "9th BFS node fills LLR")
	_eq(r.tree_count, 9, "BFS insert count reaches 9")

	# 交换子树：两张牌各自携带全部参数互换位置
	var s := _make_player("player", ["compose", "twice", "pulse", "pulse", "aegis"])
	# root=compose；L=twice(L=pulse,R=aegis)；R=pulse
	var s_root: TreeNode = s.hand_root
	var a: TreeNode = s_root.left
	var b: TreeNode = s_root.right
	var a_left: TreeNode = a.left
	var a_right: TreeNode = a.right
	_check(s.swap_cards(a, b), "swap subtrees")
	_eq(s_root.left, b, "second subtree moved to first slot")
	_eq(s_root.right, a, "first subtree moved to second slot")
	_eq(a.left, a_left, "swapped subtree keeps its left child")
	_eq(a.right, a_right, "swapped subtree keeps its right child")
	_eq(b.left, null, "swapped leaf stays a leaf")
	_eq(_count_nodes(s.hand_root), 5, "structure node count preserved by swap")
	_eq(s.tree_count, 5, "tree_count preserved by swap")
	_check(not s.swap_cards(a, a.left), "cannot swap ancestor with descendant")
	_check(not s.swap_cards(s_root, b), "root cannot be swapped")


# ---------------------------------------------------------------------------
# 出牌结算
# ---------------------------------------------------------------------------

func _test_play_consumes_and_triggers() -> void:
	print("- play: consume / trigger / discard / tree cleanup")
	# 有限模式逐段结算伤害，验证两次伤害事件。
	var s := _make_state(["twice", "pulse", "compose", "pulse", "aegis"], ["aegis"], "player", GameState.MODE_STANDARD)
	var root: TreeNode = s.player.hand_root
	# root = twice(L=pulse, R=compose(L=pulse,R=aegis))
	_eq(s.player.tree_count, 5, "player has 5 cards")
	var play: Dictionary = s.play_card("player", root)
	_check(bool(play["ok"]), "play twice(pulse) ok")
	_eq(int(s.enemy.hp), 24, "enemy loses 6 hp from twice(pulse)")
	_eq(s.player.stamina, GameState.MAX_STAMINA - 2, "twice costs 2 stamina")
	_eq(s.player.tree_count, 4, "played card consumed from tree")
	_eq(_count_nodes(s.player.hand_root), 4, "tree node count 4")
	_eq(s.player.discard, ["twice"], "played card goes to discard")
	_eq(s.cards_played["player"], 1, "cards_played incremented")
	# 参数牌 pulse 仍然在手牌树里，且其他节点没有丢失
	# 原树：twice(L=pulse(L=pulse, R=aegis), R=compose)
	# 移除 twice 后左子 pulse 上位；compose 被挂到左子树最右节点（aegis）的右指针。
	_eq(s.player.hand_root.card_id, "pulse", "argument pulse remained and was promoted")
	var rightmost: TreeNode = s.player.hand_root
	while rightmost.right != null:
		rightmost = rightmost.right
	_eq(rightmost.card_id, "compose", "right subtree kept and reattached at rightmost of left subtree")
	_eq(s.player.hand_root.right.card_id, "aegis", "promoted pulse keeps its original right child")
	_eq(s.player.hand_root.right.right.card_id, "compose", "compose attached as right child of rightmost node")
	_eq(s.player.inorder_card_ids(), ["pulse", "pulse", "aegis", "compose"], "inorder preserved after play (minus consumed card)")
	_eq(int(play["events"].size()), 2, "twice produced 2 damage events")
	_eq(int(play["events"][0]["hp_loss"]), 3, "first hit 3")
	_eq(int(play["events"][1]["hp_loss"]), 3, "second hit 3")
	_eq(s.winner, "", "no winner yet")

	# 同一张参数牌没有被消耗：pulse 现在成了根，可以直接打出
	var pulse_node: TreeNode = s.player.hand_root
	var play2: Dictionary = s.play_card("player", pulse_node)
	_check(bool(play2["ok"]), "argument pulse can be played afterwards")
	_eq(int(s.enemy.hp), 21, "pulse deals 3 more")
	_eq(s.player.tree_count, 3, "tree reduced to 3")


func _test_block_heal_and_caps() -> void:
	print("- play: block / heal / lethal")
	# 有限模式逐段结算护甲与伤害，验证两次命中分别扣甲与扣血。
	var s := _make_state(["twice", "pulse"], ["aegis"], "player", GameState.MODE_STANDARD)
	s.enemy.block = 4
	var play: Dictionary = s.play_card("player", s.player.hand_root)
	_check(bool(play["ok"]), "play twice(pulse) into block")
	# 3 blocked, then 1 blocked + 2 hp
	_eq(s.enemy.block, 0, "enemy block consumed")
	_eq(int(s.enemy.hp), 28, "enemy took 2 through block")
	_eq(int(play["events"][0]["blocked"]), 3, "first pulse fully blocked")
	_eq(int(play["events"][0]["hp_loss"]), 0, "first pulse no hp loss")
	_eq(int(play["events"][1]["blocked"]), 1, "second pulse partially blocked")
	_eq(int(play["events"][1]["hp_loss"]), 2, "second pulse 2 hp loss")

	# 有限模式治疗上限
	var s2 := _make_state(["mend"], [], "player", GameState.MODE_STANDARD)
	s2.player.hp = 28
	var heal_play: Dictionary = s2.play_card("player", s2.player.hand_root)
	_check(bool(heal_play["ok"]), "play mend")
	_eq(s2.player.hp, 30, "standard heal capped at max hp")
	_eq(int(heal_play["events"][0]["amount"]), 2, "actual heal amount recorded")

	# 取模模式治疗回绕：超过上限的部分按上限取模，不浪费。
	var s2m := _make_state(["mend"], [])
	s2m.player.hp = 28
	var heal_wrap_play: Dictionary = s2m.play_card("player", s2m.player.hand_root)
	_check(bool(heal_wrap_play["ok"]), "play mend in modulo")
	_eq(s2m.player.hp, 2, "modulo 28 hp + 4 heal wraps to 2")
	_eq(int(heal_wrap_play["events"][0]["amount"]), -26, "modulo heal records net hp change")
	_eq(int(heal_wrap_play["events"][0]["wraps"]), 1, "modulo heal records one wrap")
	_check(bool(heal_wrap_play["events"][0].get("modulo", false)), "modulo heal event flagged")

	# 护甲获得
	var s3 := _make_state(["aegis"], [])
	s3.play_card("player", s3.player.hand_root)
	_eq(s3.player.block, 5, "aegis grants 5 block")

	# 有限模式斩杀与提前停止
	var s4 := _make_state(["twice", "pulse"], [], "player", GameState.MODE_STANDARD)
	s4.enemy.hp = 3
	var lethal: Dictionary = s4.play_card("player", s4.player.hand_root)
	_check(bool(lethal["ok"]), "lethal play ok")
	_eq(s4.winner, "player", "winner set on lethal")
	_eq(s4.enemy.hp, 0, "enemy hp clamped at 0")
	_eq(int(lethal["events"].size()), 1, "remaining ops skipped after lethal")

	# 对手回合 / 已结束对局不能出牌
	var s5 := _make_state(["pulse"], ["pulse"], "enemy")
	_check(not bool(s5.play_card("player", s5.player.hand_root)["ok"]), "cannot play out of turn")
	var s6 := _make_state(["pulse"], ["pulse"])
	s6.winner = "enemy"
	_check(not bool(s6.play_card("player", s6.player.hand_root)["ok"]), "cannot play after game over")


func _test_ember_draw_and_stamina() -> void:
	print("- play: ember draws and restores stamina")
	var s := _make_state(["ember", "pulse"], [])
	s.player.deck = ["mend", "aegis"]  # 牌堆末尾是牌顶：先抽到 aegis
	s.player.stamina = 5
	var play: Dictionary = s.play_card("player", s.player.hand_root)
	_check(bool(play["ok"]), "play ember ok")
	_eq(s.player.stamina, 6, "ember restores 1 stamina")
	_eq(s.player.tree_count, 2, "ember consumed (-1) and drew 1 (+1)")
	_eq(s.player.deck.size(), 1, "one card drawn from deck")
	_eq(s.player.discard, ["ember"], "ember in discard")
	var drawn_event: Dictionary = {}
	var stamina_event: Dictionary = {}
	for ev in play["events"]:
		if ev["type"] == "draw":
			drawn_event = ev
		elif ev["type"] == "stamina":
			stamina_event = ev
	_eq(drawn_event["cards"], ["aegis"], "ember drew aegis")
	_eq(int(stamina_event["amount"]), 1, "stamina event +1")
	_eq(s.player.tree_count, _count_nodes(s.player.hand_root), "tree_count consistent after draw")
	_eq(s.player.hand_root.card_id, "pulse", "pulse root stays")
	_eq(s.player.hand_root.left.card_id, "aegis", "drawn card fills left BFS slot")
	# 体力上限封顶
	var s2 := _make_state(["ember"], [])
	s2.player.stamina = GameState.MAX_STAMINA
	s2.player.deck = ["pulse"]
	var p2: Dictionary = s2.play_card("player", s2.player.hand_root)
	_check(bool(p2["ok"]), "play ember at full stamina")
	_eq(s2.player.stamina, GameState.MAX_STAMINA, "ember does not exceed max stamina")
	_eq(int(p2["events"][1]["amount"]), 0, "wasted stamina recorded as 0")


func _test_draw_reshuffle_and_cap() -> void:
	print("- draw: reshuffle and hand cap")
	var s := _make_state(["pulse", "aegis", "ember", "mend", "blade", "ward", "twice"], [])
	s.player.deck = []
	s.player.discard = ["echo", "mul"]
	var drawn: Array = s.draw_cards(s.player, 3)
	# 洗牌后抽 2 张（弃牌堆共 2 张）；第 3 次无牌可抽
	_eq(drawn.size(), 2, "drew 2 from reshuffled discard")
	_check(drawn.has("echo") and drawn.has("mul"), "drawn cards are the discarded ones")
	_eq(s.player.tree_count, 9, "hand reached 9")
	_eq(s.player.deck.size(), 0, "deck empty after drawing both")
	_eq(s.player.discard.size(), 0, "discard moved to deck")
	var more: Array = s.draw_cards(s.player, 2)
	_eq(more.size(), 0, "cannot draw when hand full")
	_eq(s.player.tree_count, 9, "hand stays at 9")
	# 手牌有空位时才继续补
	var played: Dictionary = s.play_card("player", s.player.hand_root)
	_check(bool(played["ok"]), "play after full hand")
	_eq(s.player.tree_count, 8, "hand now 8")
	s.player.deck = ["pulse"]
	var d2: Array = s.draw_cards(s.player, 2)
	_eq(d2, ["pulse"], "draw fills the freed slot")
	_eq(s.player.tree_count, 9, "hand back to 9")
	_eq(s.player.tree_count, _count_nodes(s.player.hand_root), "tree_count consistent")


func _test_opening_hand_balance() -> void:
	print("- state: opening hand balance")
	var s := GameState.new()
	s.new_game(7)
	_eq(s.player.tree_count, GameState.START_HAND, "first player starts with 6 cards")
	_eq(s.enemy.tree_count, GameState.START_HAND + GameState.DRAW_PER_TURN, "second player starts with 2 extra cards")
	var enemy_turn: Dictionary = s.begin_turn("enemy")
	_eq(enemy_turn["drawn"].size(), 0, "second player's opening turn does not draw again")
	_eq(s.enemy.tree_count, GameState.START_HAND + GameState.DRAW_PER_TURN, "second player's opening hand remains 8")
	s.begin_turn("player")
	_eq(s.player.tree_count, GameState.START_HAND + GameState.DRAW_PER_TURN, "normal draws start after both opening turns")


func _test_player_setup_editing() -> void:
	print("- state: character setup / live editing")
	# 默认设定：调用者手动、柯里化幽灵人机，30 血 / 12 体力。
	var s := GameState.new()
	s.new_game(7)
	_check(not s.player.is_ai and s.enemy.is_ai, "default controllers: player manual, enemy AI")
	_eq(s.player.max_hp, 30, "default player max hp")
	_eq(s.enemy.max_hp, 30, "default enemy max hp")
	_eq(s.player.max_stamina, 12, "default player max stamina")
	_eq(s.enemy.max_stamina, 12, "default enemy max stamina")
	# 自定义 + 越界裁剪
	var setup: Dictionary = {
		"player": {"is_ai": true, "max_hp": 45, "max_stamina": 18},
		"enemy": {"is_ai": false, "max_hp": 999, "max_stamina": 0},
	}
	var s2 := GameState.new()
	s2.new_game(8, setup)
	_check(s2.is_ai("player") and not s2.is_ai("enemy"), "custom setup flips controllers")
	_eq(s2.player.max_hp, 45, "custom player max hp")
	_eq(s2.player.hp, 45, "custom player starts at full hp")
	_eq(s2.player.max_stamina, 18, "custom player max stamina")
	_eq(s2.player.stamina, 18, "custom player turn refills to custom stamina")
	_eq(s2.enemy.max_hp, GameState.MAX_MAX_HP, "setup max hp clamps high")
	_eq(s2.enemy.max_stamina, GameState.MIN_MAX_STAMINA, "setup max stamina clamps low")
	# 控制类型切换
	_eq(s.set_ai("player", true), true, "set_ai changes player to AI")
	_eq(s.set_ai("player", true), false, "set_ai no-op returns false")
	_eq(s.set_ai("enemy", false), true, "set_ai changes enemy to manual")
	_eq(s.set_ai("nobody", true), false, "set_ai rejects invalid side")
	var cp: PlayerState = s.player.clone()
	_check(cp.is_ai, "clone copies is_ai")
	# 血量上限：保持已受伤害差额，且不会因调整致死
	var st := _make_state(["pulse"], ["pulse"])
	st.player.hp = 20
	_eq(st.set_max_hp("player", 40), true, "raise max hp")
	_eq(st.player.max_hp, 40, "max hp raised")
	_eq(st.player.hp, 30, "raise max hp keeps missing 10 hp")
	_eq(st.set_max_hp("player", 25), true, "lower max hp")
	_eq(st.player.hp, 15, "lower max hp keeps missing 10 hp")
	_eq(st.set_max_hp("player", 5), true, "lower max hp below deficit")
	_eq(st.player.hp, 1, "hp never drops below 1 from settings")
	_eq(st.set_max_hp("player", 999), true, "max hp clamps high")
	_eq(st.player.max_hp, GameState.MAX_MAX_HP, "max hp upper bound")
	_eq(st.set_max_hp("player", GameState.MAX_MAX_HP), false, "max hp no-op")
	_eq(st.set_max_hp("player", -9), true, "max hp clamps low")
	_eq(st.player.max_hp, GameState.MIN_MOD_MAX_HP, "max hp lower bound in default modulo mode")
	# 体力上限：同样保持已消耗体力，范围 [0, 上限]
	st.player.stamina = 8
	st.player.max_stamina = 12
	_eq(st.set_max_stamina("player", 20), true, "raise max stamina")
	_eq(st.player.stamina, 16, "raise max stamina keeps spent 4")
	_eq(st.set_max_stamina("player", 5), true, "lower max stamina")
	_eq(st.player.stamina, 1, "lower max stamina preserves spent gap clamped at 0")
	st.player.stamina = 0
	_eq(st.set_max_stamina("player", 10), true, "raise max stamina while empty")
	_eq(st.player.stamina, 5, "empty stamina stays empty and new capacity is added")
	_eq(st.set_max_stamina("player", 99), true, "max stamina clamps high")
	_eq(st.player.max_stamina, GameState.MAX_MAX_STAMINA, "max stamina upper bound")
	_eq(st.set_max_stamina("player", 0), true, "max stamina clamps low")
	_eq(st.player.max_stamina, GameState.MIN_MAX_STAMINA, "max stamina lower bound")
	# 导出与跨局沿用
	var cfg: Dictionary = st.player_setup("player")
	_eq(int(cfg["max_hp"]), GameState.MIN_MOD_MAX_HP, "player_setup exports max hp")
	_eq(int(cfg["max_stamina"]), GameState.MIN_MAX_STAMINA, "player_setup exports max stamina")
	_check(bool(cfg["is_ai"]) == st.player.is_ai, "player_setup exports controller")


func _test_rule_modes() -> void:
	print("- modes: default modulo / standard / damage wrap")
	_eq(GameState.new().rule_mode, GameState.MODE_MODULO, "new GameState defaults to modulo")
	var fresh := GameState.new()
	_check(fresh.is_modulo(), "default state reports modulo mode")
	_eq(GameState.normalize_mode(""), GameState.MODE_MODULO, "unknown mode normalizes to modulo")
	_eq(GameState.normalize_mode(GameState.MODE_STANDARD), GameState.MODE_STANDARD, "standard mode normalizes to standard")
	_eq(GameState.normalize_mode(GameState.MODE_MODULO), GameState.MODE_MODULO, "modulo mode normalizes to modulo")
	_eq(GameState.hp_bounds(), Vector2i(GameState.MIN_MOD_MAX_HP, GameState.MAX_MAX_HP), "default hp bounds are modulo bounds")
	_eq(GameState.hp_bounds(GameState.MODE_STANDARD), Vector2i(GameState.MIN_MAX_HP, GameState.MAX_MAX_HP), "standard hp bounds start at 1")
	var s := GameState.new()
	s.new_game(11)
	_check(s.is_modulo(), "new_game defaults to modulo mode")
	var s_std := GameState.new()
	s_std.new_game(11, {}, GameState.MODE_STANDARD)
	_check(not s_std.is_modulo(), "explicit standard mode is honored")
	var s_low := GameState.new()
	s_low.new_game(12, {"player": {"max_hp": 1}}, GameState.MODE_MODULO)
	_eq(s_low.player.max_hp, 2, "modulo clamps max hp to at least 2")
	_eq(s_std.set_max_hp("player", 1), true, "standard allows lowering max hp to 1")
	_eq(s_std.player.max_hp, 1, "standard permits max hp 1")

	# 默认取模：一张牌的多段伤害合并后只结算一次。
	var mod_state := _make_state(["twice", "pulse"], ["pulse"])
	var play_m: Dictionary = mod_state.play_card("player", mod_state.player.hand_root)
	_check(bool(play_m["ok"]), "modulo play twice(pulse) ok")
	_eq(mod_state.enemy.hp, 24, "modulo 30 - 6 = 24")
	_eq(play_m["events"].size(), 1, "modulo merges all damage ops into one event")
	_check(bool(play_m["events"][0].get("modulo", false)), "modulo damage event flagged")

	# 取模模式下护甲在合并伤害后一次扣除。
	var mod_block := _make_state(["twice", "pulse"], ["pulse"])
	mod_block.enemy.block = 4
	var play_mb: Dictionary = mod_block.play_card("player", mod_block.player.hand_root)
	_eq(mod_block.enemy.block, 0, "modulo block consumed once")
	_eq(mod_block.enemy.hp, 28, "modulo 6 damage vs 4 block leaves 2 hp loss")
	_eq(play_mb["events"].size(), 1, "modulo blocked play emits one damage event")
	_eq(int(play_mb["events"][0]["blocked"]), 4, "modulo event records 4 blocked")
	_eq(int(play_mb["events"][0]["hp_loss"]), 2, "modulo event records 2 hp loss")

	# 溢出伤害绕回生命而非直接击杀。
	var mod_wrap := _make_state(["pulse"], [])
	mod_wrap.enemy.hp = 2
	var play_wrap: Dictionary = mod_wrap.play_card("player", mod_wrap.player.hand_root)
	_eq(mod_wrap.enemy.hp, 29, "modulo 2 hp - 3 damage wraps to 29")
	_eq(mod_wrap.winner, "", "modulo wrap is not lethal")
	_eq(int(play_wrap["events"][0]["wraps"]), 1, "modulo wrap event records one wrap")

	# 余数为 0 时斩杀。
	var mod_kill := _make_state(["pulse"], [])
	mod_kill.enemy.hp = 3
	var play_kill: Dictionary = mod_kill.play_card("player", mod_kill.player.hand_root)
	_eq(mod_kill.enemy.hp, 0, "modulo residue 0 kills and sets hp 0")
	_eq(mod_kill.winner, "player", "modulo residue 0 sets winner")
	_eq(play_kill["events"].size(), 1, "modulo lethal emits one damage event")

	# 有限模式：伤害不绕回，生命最低为 0。
	var std_kill := _make_state(["pulse"], [], "player", GameState.MODE_STANDARD)
	std_kill.enemy.hp = 2
	std_kill.play_card("player", std_kill.player.hand_root)
	_eq(std_kill.enemy.hp, 0, "standard lethal clamps hp to 0")
	_eq(std_kill.winner, "player", "standard lethal sets winner")
	var dmg_wrap: Dictionary = GameState.resolve_damage(30, 30, 0, 33, true)
	_eq(int(dmg_wrap["hp_after"]), 27, "resolve_damage modulo 33 damage on 30 hp -> 27")
	_eq(int(dmg_wrap["wraps"]), 1, "resolve_damage reports one wrap")
	var dmg_std: Dictionary = GameState.resolve_damage(30, 30, 0, 33, false)
	_eq(int(dmg_std["hp_after"]), 0, "resolve_damage standard clamps at 0")

	# 取模模式治疗：溢出回绕，余数为 0 视为满血（上限）。
	var heal_wrap: Dictionary = GameState.resolve_heal(28, 30, 4, true)
	_eq(int(heal_wrap["hp_after"]), 2, "resolve_heal modulo 28 hp + 4 -> 2")
	_eq(int(heal_wrap["wraps"]), 1, "resolve_heal reports one wrap")
	_eq(int(heal_wrap["amount"]), -26, "resolve_heal reports net hp change on wrap")
	var heal_full: Dictionary = GameState.resolve_heal(26, 30, 4, true)
	_eq(int(heal_full["hp_after"]), 30, "resolve_heal modulo residue 0 maps to max hp")
	_eq(int(heal_full["wraps"]), 0, "resolve_heal exact full has no wrap")
	var heal_full_wrap: Dictionary = GameState.resolve_heal(30, 30, 4, true)
	_eq(int(heal_full_wrap["hp_after"]), 4, "resolve_heal modulo full hp + 4 wraps to 4")
	var heal_std: Dictionary = GameState.resolve_heal(28, 30, 4, false)
	_eq(int(heal_std["hp_after"]), 30, "resolve_heal standard caps at max hp")


func _test_rotate_and_swap_cost() -> void:
	print("- actions: rotate / swap cost and validation")
	var s := _make_state(["twice", "pulse", "aegis"], ["pulse"])
	var root: TreeNode = s.player.hand_root
	var left: TreeNode = root.left
	# 右旋 root：left 上升
	var res: Dictionary = s.rotate("player", root, "right")
	_check(bool(res["ok"]), "rotate right ok")
	var max_s: int = GameState.MAX_STAMINA
	_eq(s.player.stamina, max_s - 1, "rotation costs 1 stamina")
	_eq(s.player.hand_root, left, "left child became root")
	_eq(left.right, root, "old root became right child of pivot")
	_eq(root.left, null, "pivot old right (null) moved to old root's left")
	_eq(s.player.tree_count, 3, "rotation does not change card count")
	# 左旋还原
	res = s.rotate("player", left, "left")
	_check(bool(res["ok"]), "rotate left undo ok")
	_eq(s.player.stamina, max_s - 2, "second rotation costs 1 stamina")
	_eq(s.player.hand_root, root, "root restored")
	# 无对应参数 / 体力不足 / 非行动方（用叶子节点 aegis 测试：它没有左右参数）
	var leaf: TreeNode = root.right
	_eq(leaf.card_id, "aegis", "sanity: leaf is aegis")
	_check(not bool(s.rotate("player", leaf, "right")["ok"]), "rotate right requires left child")
	_check(not bool(s.rotate("player", leaf, "left")["ok"]), "rotate left requires right child")
	_check(not bool(s.rotate("enemy", s.enemy.hand_root, "left")["ok"]), "cannot rotate out of turn")
	s.player.stamina = 0
	_check(not bool(s.rotate("player", root, "left")["ok"]), "rotate blocked without stamina")
	s.player.stamina = max_s

	# 拖拽交换：两棵互不包含的子树互换位置（携带全部参数），消耗 DRAG_COST 体力
	var left_node: TreeNode = root.left
	var right_node: TreeNode = root.right
	var swap_res: Dictionary = s.swap_cards("player", left_node, right_node)
	_check(bool(swap_res["ok"]), "swap ok")
	_eq(s.player.stamina, max_s - GameState.DRAG_COST, "drag swap costs DRAG_COST stamina")
	_eq(root.left, right_node, "second subtree moved to left slot")
	_eq(root.right, left_node, "first subtree moved to right slot")
	_eq(left_node.card_id, "pulse", "left node keeps its card")
	_eq(right_node.card_id, "aegis", "right node keeps its card")
	_eq(s.player.tree_count, 3, "swap does not change card count")
	_check(not bool(s.swap_cards("player", root, root.left)["ok"]), "root cannot be swapped")
	s.player.stamina = 0
	_check(not bool(s.swap_cards("player", root.left, root.right)["ok"]), "swap blocked without stamina")
	_eq(s.player.stamina, 0, "blocked swap does not change stamina")

	# 交换时整棵子树一起移动：父节点携带左右孩子换位置
	var sub_state := _make_state(["compose", "twice", "pulse", "pulse", "aegis"], ["pulse"])
	var m_root: TreeNode = sub_state.player.hand_root
	var m_sub: TreeNode = m_root.left
	var m_leaf: TreeNode = m_root.right
	var m_sub_left: TreeNode = m_sub.left
	var m_sub_right: TreeNode = m_sub.right
	_eq(m_sub.card_id, "twice", "sanity: left subtree root is twice")
	_eq(m_leaf.card_id, "pulse", "sanity: right subtree root is pulse leaf")
	var sub_swap: Dictionary = sub_state.swap_cards("player", m_sub, m_leaf)
	_check(bool(sub_swap["ok"]), "swap subtree with leaf ok")
	_eq(m_root.left, m_leaf, "leaf subtree moved into left slot")
	_eq(m_root.right, m_sub, "twice subtree moved into right slot")
	_eq(m_sub.left, m_sub_left, "twice subtree kept its left child")
	_eq(m_sub.right, m_sub_right, "twice subtree kept its right child")
	_eq(sub_state.player.tree_count, 5, "subtree swap keeps card count")
	_eq(_count_nodes(sub_state.player.hand_root), 5, "actual node count unchanged by subtree swap")
	_check(not bool(sub_state.swap_cards("player", m_sub, m_sub_left)["ok"]), "cannot swap a subtree into its own descendant")
	_check(not bool(sub_state.swap_cards("player", m_root, m_leaf)["ok"]), "root cannot swap with a leaf")

	# 拖拽补参数：整棵子树一起移动到缺参数槽位，原位置变为空位
	var tp := _make_player("player", [])
	var n_root := TreeNode.new(9001, "compose")
	var n_sub := TreeNode.new(9002, "twice")
	var n_a := TreeNode.new(9003, "pulse")
	var n_b := TreeNode.new(9004, "aegis")
	n_sub.left = n_a
	n_sub.right = n_b
	n_root.left = n_sub
	tp.hand_root = n_root
	tp.tree_count = 4
	var st := _make_state(["pulse"], ["pulse"])
	st.player = tp
	_check(bool(st.can_attach("player", n_sub, n_root, "right")["ok"]), "attach subtree to missing right slot allowed")
	var attach_res: Dictionary = st.attach_card("player", n_sub, n_root, "right")
	_check(bool(attach_res["ok"]), "attach subtree ok")
	_eq(tp.stamina, max_s - GameState.DRAG_COST, "attach costs DRAG_COST stamina")
	_eq(n_root.left, null, "old position becomes empty after subtree move")
	_eq(n_root.right, n_sub, "moved subtree attached at target slot")
	_eq(n_sub.left, n_a, "moved subtree keeps left child")
	_eq(n_sub.right, n_b, "moved subtree keeps right child")
	_eq(tp.tree_count, 4, "attach keeps node count")
	_eq(_count_nodes(tp.hand_root), 4, "actual node count unchanged after attach")
	_eq(st.can_attach("player", n_b, n_sub, "left")["ok"], false, "child slot already occupied")
	tp.stamina = 0
	_eq(st.can_attach("player", n_sub, n_root, "left")["ok"], false, "attach blocked without stamina")

	# 不能把节点拖进自己的子树；根节点不能直接补到参数位
	var tp2 := _make_player("player", [])
	var c_root := TreeNode.new(9101, "compose")
	var c_sub := TreeNode.new(9102, "twice")
	var c_inner := TreeNode.new(9103, "compose")
	var c_leaf := TreeNode.new(9104, "pulse")
	c_sub.left = c_inner
	c_sub.right = c_leaf
	c_root.left = c_sub
	tp2.hand_root = c_root
	tp2.tree_count = 4
	st.player = tp2
	_check(not bool(st.can_attach("player", c_sub, c_inner, "right")["ok"]), "cannot attach node into its own subtree")
	_check(not bool(st.can_attach("player", c_root, c_inner, "right")["ok"]), "root cannot be attached to a slot")
	# 原子牌不接受参数
	st.player.stamina = max_s
	_check(not bool(st.can_attach("player", c_sub, c_leaf, "left")["ok"]), "atom card does not accept arguments")

	# 一元牌还没有参数时可补任意一侧；已有参数后不再缺
	var tp3 := _make_player("player", [])
	var u_root := TreeNode.new(9201, "compose")
	var u_unary := TreeNode.new(9202, "echo")
	var u_arg := TreeNode.new(9203, "pulse")
	u_root.left = u_unary
	u_root.right = u_arg
	tp3.hand_root = u_root
	tp3.tree_count = 3
	st.player = tp3
	st.player.stamina = max_s
	_check(bool(st.can_attach("player", u_arg, u_unary, "left")["ok"]), "unary card with no argument accepts one")
	var unary_res: Dictionary = st.attach_card("player", u_arg, u_unary, "left")
	_check(bool(unary_res["ok"]), "attach to unary card ok")
	_eq(u_unary.left, u_arg, "unary card got the moved subtree")
	_eq(u_root.right, null, "old sibling slot becomes empty")
	_check(not bool(st.can_attach("player", u_unary, u_unary, "left")["ok"]), "cannot attach card to itself")


# ---------------------------------------------------------------------------
# AI
# ---------------------------------------------------------------------------

func _apply_ai_action(state: GameState, who: String, action: Dictionary) -> Dictionary:
	match str(action.get("type", "")):
		"play":
			return state.play_card(who, action["node"])
		"rotate":
			return state.rotate(who, action["node"], str(action["dir"]))
		"swap":
			return state.swap_cards(who, action["a"], action["b"])
		"attach":
			return state.attach_card(who, action["node"], action["parent"], str(action["side"]))
	return {"ok": true}


func _test_ai_finds_setup() -> void:
	print("- ai: setup via rotation / planning")
	# 根 = pulse，左 = twice，右 = pulse。
	# 直接能打出的只有 pulse(3 伤害)；花 1 体力右旋根节点后，
	# twice 变成根且右参数是 pulse（唯一参数不再区分左右），可以打出 twice(pulse)=6 伤害。
	var s := _make_state(["pulse"], ["pulse", "twice", "pulse"], "enemy")
	s.enemy.stamina = GameState.MAX_STAMINA
	var action: Dictionary = AIController.plan_next(s, "enemy")
	_eq(str(action["type"]), "rotate", "AI chooses rotation setup to unlock twice(pulse)")
	_eq(str(action.get("dir", "")), "right", "AI rotates the pulse root right")

	# 执行并把整个回合跑完
	var setup_res: Dictionary = _apply_ai_action(s, "enemy", action)
	_check(bool(setup_res["ok"]), "AI setup rotation is legal")
	_eq(s.enemy.stamina, GameState.MAX_STAMINA - GameState.ROTATE_COST, "rotation cost applied")
	var saw_twice: bool = false
	var guard: int = 0
	while s.winner == "" and guard < 20:
		guard += 1
		var act: Dictionary = AIController.plan_next(s, "enemy")
		if str(act["type"]) == "end":
			break
		if str(act["type"]) == "play" and str(act["node"].card_id) == "twice":
			saw_twice = true
		var res: Dictionary = _apply_ai_action(s, "enemy", act)
		_check(bool(res["ok"]), "AI action legal: " + str(act["type"]))
	_eq(saw_twice, true, "AI played twice after setting it up")
	_check(s.player.hp < 30, "AI dealt damage to player")
	_eq(s.enemy.tree_count, _count_nodes(s.enemy.hand_root), "AI tree_count invariant")
	_check(s.enemy.stamina >= 0, "AI stamina never negative")

	# 已经就绪的 twice(pulse) 应当直接被选择，而不是做无意义的旋转
	var s2 := _make_state(["pulse"], ["twice", "pulse"], "enemy")
	var act2: Dictionary = AIController.plan_next(s2, "enemy")
	_eq(str(act2["type"]), "play", "AI plays immediate best combo")
	_eq(str(act2["node"].card_id), "twice", "AI picks twice(pulse)")

	# 斩杀优先：玩家只剩 3 血，直接 pulse 即可
	var s3 := _make_state(["pulse"], ["pulse"], "enemy")
	s3.player.hp = 3
	var act3: Dictionary = AIController.plan_next(s3, "enemy")
	_eq(str(act3["type"]), "play", "AI takes lethal immediately")
	_check(bool(act3.get("lethal", false)), "lethal flagged")
	_apply_ai_action(s3, "enemy", act3)
	_eq(s3.winner, "enemy", "AI wins with lethal play")

	# 旋转解锁场景：
	# 根 = aegis，左 = twice，右 = pulse；根右旋会让 twice 成为根，
	# 且 twice 的唯一参数就是原根 aegis（不再区分左右）—— AI 应能找到这次旋转。
	var s4 := _make_state(["pulse"], ["aegis", "twice", "pulse"], "enemy")
	var act4: Dictionary = AIController.plan_next(s4, "enemy")
	_eq(str(act4["type"]), "rotate", "AI can set up via rotation in another shape")
	_eq(str(act4.get("dir", "")), "right", "AI rotates the aegis root right in another shape")

	# 拖拽补参数解锁场景：
	# 根 = compose，左 = pulse，右 = twice（缺参数）。
	# 直接只能打出 pulse(3 伤害)；把 pulse 拖到 twice 的缺参数位后，
	# twice(pulse) 可打出 6 伤害，AI 应选择 attach 而非交换或旋转。
	var s5 := _make_state(["pulse"], ["compose", "pulse", "twice"], "enemy")
	s5.enemy.stamina = GameState.MAX_STAMINA
	var act5: Dictionary = AIController.plan_next(s5, "enemy")
	_eq(str(act5["type"]), "attach", "AI chooses drag attach setup to unlock twice(pulse)")
	_eq(str(act5["node"].card_id), "pulse", "AI attaches pulse")
	_eq(str(act5["parent"].card_id), "twice", "AI attaches pulse to twice")
	_eq(str(act5.get("side", "")), "left", "AI fills twice's missing left slot")
	var res5: Dictionary = _apply_ai_action(s5, "enemy", act5)
	_check(bool(res5["ok"]), "AI attach setup is legal")
	_eq(s5.enemy.stamina, GameState.MAX_STAMINA - GameState.DRAG_COST, "attach cost applied")
	var act5b: Dictionary = AIController.plan_next(s5, "enemy")
	_eq(str(act5b["type"]), "play", "AI plays unlocked card after attach")
	_eq(str(act5b["node"].card_id), "twice", "AI plays twice(pulse) after attach")


func _test_ai_optimal_mode() -> void:
	print("- ai: optimal mode with burst estimate")
	AIController.reset_optimal_plan()
	_eq(AIController.mode, AIController.MODE_HEURISTIC, "default AI mode stays heuristic")

	# 已有手牌估测能爆发（12 伤害上界），最优模式会逐步执行整回合计划。
	var s := _make_state(["pulse"], ["pulse", "twice", "pulse"], "enemy")
	_check(AIController._should_try_optimal(s, "enemy"), "burst estimate triggers optimal search")
	var actions: Array = []
	var guard: int = 0
	while s.winner == "" and guard < 20:
		guard += 1
		var act: Dictionary = AIController.plan_next(s, "enemy", 2, AIController.MODE_OPTIMAL)
		if str(act.get("type", "end")) == "end":
			break
		var res: Dictionary = _apply_ai_action(s, "enemy", act)
		_check(bool(res.get("ok", false)), "optimal action legal: " + str(act.get("type", "")))
		actions.append(act)
	_eq(s.player.hp, 18, "optimal mode deals full burst damage (12)")
	_check(actions.size() >= 2, "optimal mode returns step-by-step plan")

	# 计划执行完后即使手里还有原子牌，也直接结束回合，不回退贪心出牌。
	var s2 := _make_state(["aegis"], ["burst", "pulse", "pulse", "aegis"], "enemy")
	AIController.reset_optimal_plan()
	var left_before: int = s2.enemy.tree_count
	var damage_actions: int = 0
	guard = 0
	while s2.winner == "" and guard < 20:
		guard += 1
		var act2: Dictionary = AIController.plan_next(s2, "enemy", 2, AIController.MODE_OPTIMAL)
		if str(act2.get("type", "end")) == "end":
			break
		var res2: Dictionary = _apply_ai_action(s2, "enemy", act2)
		_check(bool(res2.get("ok", false)), "optimal trailing plan action legal")
		damage_actions += 1
	var end_again: Dictionary = AIController.plan_next(s2, "enemy", 2, AIController.MODE_OPTIMAL)
	_eq(str(end_again.get("type", "")), "end", "optimal plan exhaustion returns end without greedy atom play")
	_check(s2.enemy.tree_count > 0, "optimal plan leaves unused atom in hand")
	_check(s2.enemy.tree_count < left_before, "optimal plan played part of the hand")
	_check(damage_actions >= 1, "optimal plan dealt burst damage")

	# 没有爆发潜力时不做完整最优搜索，交回启发式 AI。
	var s3 := _make_state(["aegis"], ["aegis", "mend", "ward", "aegis"], "enemy")
	_check(not AIController._should_try_optimal(s3, "enemy"), "no burst hand skips optimal search")
	var act3: Dictionary = AIController.plan_next(s3, "enemy", 2, AIController.MODE_OPTIMAL)
	_check(str(act3.get("type", "end")) != "end", "non-burst optimal mode falls back to heuristic")

	# 默认启发式不受最优模式影响：同样的手牌先旋转，而不是最优解的直接出牌。
	AIController.reset_optimal_plan()
	var s4 := _make_state(["pulse"], ["pulse", "twice", "pulse"], "enemy")
	var heur_act: Dictionary = AIController.plan_next(s4, "enemy")
	_eq(str(heur_act.get("type", "")), "rotate", "heuristic mode unchanged by optimal support")
	AIController.reset_optimal_plan()

	# 乘法：mul(L=twice(pulse), R=pulse) = 6 x 3 = 18 伤害，最优搜索与启发式都应支持。
	var sd := _make_state(["pulse"], ["mul", "twice", "pulse", "pulse"], "enemy")
	_check(AIController._should_try_optimal(sd, "enemy"), "mul combo triggers optimal burst estimate")
	var mul_played: bool = false
	guard = 0
	while sd.winner == "" and guard < 20:
		guard += 1
		var actd: Dictionary = AIController.plan_next(sd, "enemy", 2, AIController.MODE_OPTIMAL)
		if str(actd.get("type", "end")) == "end":
			break
		if str(actd.get("type", "")) == "play" and str(actd["node"].card_id) == "mul":
			mul_played = true
		var resd: Dictionary = _apply_ai_action(sd, "enemy", actd)
		_check(bool(resd.get("ok", false)), "mul optimal action legal: " + str(actd.get("type", "")))
	_check(mul_played, "optimal mode plays mul combo")
	_check(sd.player.hp < 30 or sd.winner == "enemy", "mul combo dealt damage to player")
	AIController.reset_optimal_plan()
	var sd_heur := _make_state(["pulse"], ["mul", "twice", "pulse", "pulse"], "enemy")
	var mul_heur_act: Dictionary = AIController.plan_next(sd_heur, "enemy")
	_eq(str(mul_heur_act.get("type", "")), "play", "heuristic mode plays mul combo directly")
	if str(mul_heur_act.get("type", "")) == "play":
		_eq(str(mul_heur_act["node"].card_id), "mul", "heuristic picks mul combo")
	AIController.reset_optimal_plan()


func _test_ai_heuristic_conservative() -> void:
	print("- ai: heuristic keeps reserve cards")
	# 手牌不多且只能打弱牌时，启发式保留手牌不再打光，为后续回合的最优解爆发做铺垫。
	var s := _make_state(["pulse"], ["pulse", "aegis"], "enemy")
	var act: Dictionary = AIController.plan_next(s, "enemy")
	_eq(str(act.get("type", "")), "end", "heuristic holds weak cards when hand is at reserve")
	_eq(s.enemy.tree_count, 2, "holding does not change hand size")

	# 手牌多于储备量时照常打出弱牌削减手牌，直到留下储备张数。
	var s2 := _make_state(["pulse"], ["aegis", "pulse", "aegis", "pulse", "aegis"], "enemy")
	var trim_act: Dictionary = AIController.plan_next(s2, "enemy")
	_eq(str(trim_act.get("type", "")), "play", "heuristic trims surplus hand above reserve")
	if str(trim_act.get("type", "")) == "play":
		_check(bool(_apply_ai_action(s2, "enemy", trim_act).get("ok", false)), "trim play legal")
	_eq(s2.enemy.tree_count, 4, "hand trimmed down to reserve size")
	var hold_after: Dictionary = AIController.plan_next(s2, "enemy")
	_eq(str(hold_after.get("type", "")), "end", "weak cards are held after reaching reserve")

	# 抽牌会补回手牌（不净消耗储备），即使单次数值不高也应打出以寻找组合。
	var s3 := _make_state(["pulse"], ["ember", "aegis"], "enemy")
	var draw_act: Dictionary = AIController.plan_next(s3, "enemy")
	_eq(str(draw_act.get("type", "")), "play", "heuristic still plays draw cards at reserve")
	if str(draw_act.get("type", "")) == "play":
		_eq(str(draw_act["node"].card_id), "ember", "heuristic picks ember over weak aegis")


func _simulate_ai_game(seed_value: int, max_rounds: int = 80) -> Dictionary:
	var s := GameState.new()
	s.new_game(seed_value)
	var turns: int = 0
	var actions_total: int = 0
	var setups: int = 0
	var who: String = "player"
	var stuck: bool = false
	while s.winner == "" and s.round_number <= max_rounds and turns < max_rounds * 2 + 2:
		turns += 1
		var action_count: int = 0
		while s.winner == "" and s.active == who and action_count < 40:
			var act: Dictionary = AIController.plan_next(s, who)
			if str(act["type"]) == "end":
				break
			if str(act["type"]) != "play":
				setups += 1
			var res: Dictionary = _apply_ai_action(s, who, act)
			if not bool(res.get("ok", false)):
				_failures += 1
				print("  [FAIL] AI illegal action seed=%d who=%s action=%s reason=%s" % [seed_value, who, str(act.get("type", "")), str(res.get("reason", ""))])
				return {"winner": "", "rounds": s.round_number, "turns": turns, "actions": actions_total, "setups": setups, "stuck": true}
			action_count += 1
			actions_total += 1
			# 不变量
			for key in ["player", "enemy"]:
				var p: PlayerState = s.get_player(key)
				if p.tree_count != _count_nodes(p.hand_root) or p.stamina < 0 or p.stamina > p.max_stamina or p.hp < 0 or p.hp > p.max_hp or p.block < 0:
					_failures += 1
					print("  [FAIL] invariant broken seed=%d who=%s state=%s" % [seed_value, who, key])
					return {"winner": "", "rounds": s.round_number, "turns": turns, "actions": actions_total, "setups": setups, "stuck": true}
				if p.tree_count > GameState.MAX_HAND:
					_failures += 1
					print("  [FAIL] hand overflow seed=%d" % seed_value)
					return {"winner": "", "rounds": s.round_number, "turns": turns, "actions": actions_total, "setups": setups, "stuck": true}
		if s.winner != "":
			break
		if s.active != who:
			_failures += 1
			print("  [FAIL] active changed unexpectedly")
			return {"winner": "", "rounds": s.round_number, "turns": turns, "actions": actions_total, "setups": setups, "stuck": true}
		who = s.opponent_of(who)
		s.begin_turn(who)
	if s.winner == "":
		stuck = true
	return {"winner": s.winner, "rounds": s.round_number, "turns": turns, "actions": actions_total, "setups": setups, "stuck": stuck, "hp": [s.player.hp, s.enemy.hp]}


func _test_ai_full_games() -> void:
	print("- ai: full self-play games")
	var games: int = 24
	var wins: Dictionary = {"player": 0, "enemy": 0, "none": 0}
	var total_rounds: int = 0
	var total_actions: int = 0
	var total_setups: int = 0
	var stuck_games: int = 0
	for i in range(games):
		var r: Dictionary = _simulate_ai_game(1000 + i)
		var w: String = str(r["winner"])
		if w == "":
			w = "none"
		wins[w] = int(wins.get(w, 0)) + 1
		total_rounds += int(r["rounds"])
		total_actions += int(r["actions"])
		total_setups += int(r["setups"])
		if bool(r.get("stuck", false)):
			stuck_games += 1
			print("    seed %d stuck at round %d, hp=%s" % [1000 + i, int(r["rounds"]), str(r.get("hp", []))])
	print("    self-play: %d games, wins=%s, avg rounds=%.1f, avg actions=%.1f, avg setups=%.1f, stuck=%d" % [
		games, str(wins), float(total_rounds) / float(games), float(total_actions) / float(games), float(total_setups) / float(games), stuck_games,
	])
	_eq(stuck_games, 0, "no AI self-play game got stuck")
	_eq(int(wins["player"]) + int(wins["enemy"]), games, "every self-play game has a winner")
	_check(float(total_rounds) / float(games) < 30.0, "average game length reasonable (< 30 rounds)")
	_check(total_setups > 0, "AI actually uses rotations/swaps across games")
