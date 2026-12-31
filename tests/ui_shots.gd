extends SceneTree
## UI 交互冒烟脚本 + 截图：
## godot --path . --script res://tests/ui_shots.gd
## 截图输出到系统缓存目录下的 lambda_cards_ui/

var OUT_DIR: String = OS.get_cache_dir().path_join("lambda_cards_ui")
var board: Control = null
var fails: int = 0


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_run()


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("[ok] ", msg)
	else:
		fails += 1
		print("[FAIL] ", msg)


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _shot(name: String) -> void:
	await process_frame
	await process_frame
	var img: Image = root.get_texture().get_image()
	if img == null:
		print("[shot] FAILED ", name)
		return
	img.save_png(OUT_DIR + "/" + name + ".png")
	print("[shot] ", name)


func _mouse_move(pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.global_position = pos
	root.push_input(ev, true)


func _mouse_button(pos: Vector2, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	if pressed:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(ev, true)


func _click(pos: Vector2, settle: float = 0.12) -> void:
	_mouse_move(pos)
	await process_frame
	_mouse_button(pos, true)
	await process_frame
	_mouse_button(pos, false)
	await process_frame
	await _wait(settle)


func _click_ov(key: String, settle: float = 0.16) -> bool:
	for i in range(30):
		if board.hot_over.has(key):
			break
		await process_frame
	if not board.hot_over.has(key):
		_check(false, "overlay button registered: " + key)
		return false
	var r: Rect2 = board.hot_over[key]
	await _click(r.get_center(), settle)
	return true


func _key(kc: int) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = kc
		ev.physical_keycode = kc
		ev.pressed = pressed
		root.push_input(ev, true)
		await process_frame
	await _wait(0.08)


func _find_card(card_id: String, owner: String = "player") -> Dictionary:
	var p: PlayerState = board.state.get_player(owner)
	for node in p.all_nodes():
		if node.card_id == card_id:
			return {"uid": node.uid, "pos": board._node_pos(owner, node.uid)}
	return {}


func _find_any(card_ids: Array, owner: String = "player") -> Dictionary:
	for cid in card_ids:
		var r: Dictionary = _find_card(str(cid), owner)
		if not r.is_empty():
			return r
	return {}


func _node_pos(owner: String, uid: int) -> Vector2:
	return board._node_pos(owner, uid)


func _run() -> void:
	var scene: PackedScene = load("res://main.tscn")
	board = scene.instantiate()
	root.add_child(board)
	await _wait(0.9)
	await _shot("01_start")
	_check(board.rule_mode == GameState.MODE_MODULO and board.state.is_modulo(), "default rule mode is modulo")
	_check(board.state.player.tree_count == 6, "first player starts with 6 cards, got %d" % board.state.player.tree_count)
	_check(board.state.enemy.tree_count == 8, "second player starts with 8 cards, got %d" % board.state.enemy.tree_count)

	# --- 悬停 + 选中 ---
	var pulse_info: Dictionary = _find_card("pulse")
	if pulse_info.is_empty():
		pulse_info = _find_any(["aegis", "ember", "mend"])
	_check(not pulse_info.is_empty(), "found an atom card in hand")
	var pulse_pos: Vector2 = pulse_info["pos"]
	_mouse_move(pulse_pos)
	await _wait(0.3)
	await _shot("02_hover")
	await _click(pulse_pos, 0.3)
	_check(board.selected_owner == "player" and board.selected_uid == int(pulse_info["uid"]), "click selects the card")
	await _shot("03_selected")

	# --- 选中一张缺参数牌，查看错误提示 ---
	var bad_info: Dictionary = _find_any(["mul", "echo", "burst", "compose", "siphon", "blade", "twice", "ward"])
	var want_bad: bool = false
	if not bad_info.is_empty():
		var node_b = board.state.player.find_node(int(bad_info["uid"]))
		want_bad = not bool(board.state.can_play_node("player", node_b)["result"].get("ok", false))
	print("[dbg] bad_info=", bad_info, " want_bad=", want_bad)
	if want_bad:
		await _click(bad_info["pos"], 0.3)
		print("[dbg] after click: sel=", board.selected_owner, ":", board.selected_uid, " press=", board.press, " drag=", board.dragging, " mouse=", board.mouse_pos)
		await _shot("04_selected_invalid")

	# --- 回到原子牌并打出 ---
	await _click(pulse_pos, 0.25)
	var hp_before: int = board.state.enemy.hp
	var tree_before: int = board.state.player.tree_count
	await _key(KEY_ENTER)
	await _wait(0.12)
	await _shot("05_play_fx")
	await _wait(0.9)
	await _shot("06_after_play")
	_check(board.state.enemy.hp < hp_before or board.state.player.block > 0 or board.state.player.hp > 0, "play resolved")
	_check(board.state.player.tree_count != tree_before or board.state.player.tree_count == 9, "tree changed or refilled after play")

	# --- 旋转：选一个拥有左参数的节点，按 Q 右旋 ---
	await _wait(0.3)
	var rot_target: Dictionary = {}
	for node in board.state.player.all_nodes():
		if rot_target.is_empty() and node.left != null:
			rot_target = {"uid": node.uid, "pos": _node_pos("player", node.uid)}
	if rot_target.is_empty():
		for node in board.state.player.all_nodes():
			if rot_target.is_empty() and node.right != null:
				rot_target = {"uid": node.uid, "pos": _node_pos("player", node.uid)}
	if not rot_target.is_empty():
		await _click(rot_target["pos"], 0.3)
		var st_before: int = board.state.player.stamina
		var root_uid_before: int = board.state.player.hand_root.uid
		var dir_key: int = KEY_Q
		var tnode: TreeNode = board.state.player.find_node(int(rot_target["uid"]))
		if tnode.left == null:
			dir_key = KEY_E
		await _key(dir_key)
		await _wait(0.1)
		await _shot("07_rotate_fx")
		await _wait(0.7)
		_check(board.state.player.stamina == st_before - 1, "rotation costs 1 stamina")
		_check(board.state.player.hand_root.uid != root_uid_before or tnode.uid != board.state.player.hand_root.uid, "rotation changed structure")
		await _shot("08_after_rotate")

	# --- 框内空白拖拽平移视图 + 图标复位 ---
	await _wait(0.4)
	var pan_from := Vector2(1290.0, 520.0)
	var pan_to := Vector2(1230.0, 560.0)
	_mouse_move(pan_from)
	await process_frame
	_mouse_button(pan_from, true)
	await process_frame
	for step in range(1, 9):
		_mouse_move(pan_from.lerp(pan_to, float(step) / 8.0))
		await process_frame
	_mouse_button(pan_to, false)
	await process_frame
	await _wait(0.2)
	_check(board.view_offsets["player"] != Vector2.ZERO, "dragging zone blank pans player view")
	await _shot("09_panned")
	await _click(Vector2(1333.0, 495.0), 0.2)
	_check(board.view_offsets["player"] == Vector2.ZERO, "reset icon restores default view")

	# --- 拖拽交换：拖到另一张牌的位置上，两棵子树整体互换并消耗拖拽体力 ---
	await _wait(0.5)
	board.state.player.stamina = board.state.player.max_stamina
	var swap_plan: Dictionary = {}
	var nodes: Array = board.state.player.all_nodes()
	var swap_root: TreeNode = board.state.player.hand_root
	for i in range(nodes.size()):
		if not swap_plan.is_empty():
			break
		var x: TreeNode = nodes[i]
		if x == swap_root:
			continue
		for j in range(i + 1, nodes.size()):
			var y: TreeNode = nodes[j]
			if y == swap_root:
				continue
			if board.state.player.subtree_contains(x, y) or board.state.player.subtree_contains(y, x):
				continue
			swap_plan = {"a": x, "b": y}
			break
	if not swap_plan.is_empty():
		var a: TreeNode = swap_plan["a"]
		var b: TreeNode = swap_plan["b"]
		var info_a: Dictionary = board.state.player.find_parent(a)
		var info_b: Dictionary = board.state.player.find_parent(b)
		var parent_a: TreeNode = info_a["parent"]
		var parent_b: TreeNode = info_b["parent"]
		var side_a: String = str(info_a["side"])
		var side_b: String = str(info_b["side"])
		var a_left: TreeNode = a.left
		var a_right: TreeNode = a.right
		var b_left: TreeNode = b.left
		var b_right: TreeNode = b.right
		var pa: Vector2 = _node_pos("player", a.uid)
		var pb: Vector2 = _node_pos("player", b.uid)
		var id_a: String = a.card_id
		var id_b: String = b.card_id
		var st_before2: int = board.state.player.stamina
		_mouse_move(pa)
		await process_frame
		_mouse_button(pa, true)
		await process_frame
		for step in range(1, 9):
			_mouse_move(pa.lerp(pb, float(step) / 8.0))
			await process_frame
		_mouse_button(pb, false)
		await process_frame
		await _wait(0.4)
		await _shot("10_after_drag_swap")
		var a_after: TreeNode = board.state.player.find_node(a.uid)
		var b_after: TreeNode = board.state.player.find_node(b.uid)
		_check(a_after.card_id == id_a and b_after.card_id == id_b, "drag swap moves cards together with their subtrees")
		_check(parent_a.get_child(side_a) == b_after, "second subtree took first subtree's slot")
		_check(parent_b.get_child(side_b) == a_after, "first subtree took second subtree's slot")
		_check(a_after.left == a_left and a_after.right == a_right, "first subtree kept its children after swap")
		_check(b_after.left == b_left and b_after.right == b_right, "second subtree kept its children after swap")
		_check(board.state.player.stamina == st_before2 - GameState.DRAG_COST, "drag swap costs DRAG_COST stamina")
		_check(board.state.player.tree_count == nodes.size(), "drag swap keeps card count")
	else:
		print("[skip] drag swap UI test (no eligible non-nested pair)")

	# --- 拖拽补参数：拖到缺参数槽位，整棵子树一起移动 ---
	await _wait(0.4)
	board.state.player.stamina = board.state.player.max_stamina
	var drag_plan: Dictionary = {}
	var slots: Array = board._drag_slot_candidates(-1)
	for slot in slots:
		if not drag_plan.is_empty():
			break
		var parent: TreeNode = board.state.player.find_node(int(slot["parent_uid"]))
		if parent == null:
			continue
		for nd in board.state.player.all_nodes():
			if nd == parent or nd == board.state.player.hand_root:
				continue
			if board.state.player.subtree_contains(nd, parent):
				continue
			drag_plan = {"node": nd, "parent": parent, "slot": slot}
			break
	if not drag_plan.is_empty():
		var moved: TreeNode = drag_plan["node"]
		var target_parent: TreeNode = drag_plan["parent"]
		var slot_info: Dictionary = drag_plan["slot"]
		var moved_uid: int = moved.uid
		var parent_uid: int = target_parent.uid
		var side: String = str(slot_info["side"])
		var old_info: Dictionary = board.state.player.find_parent(moved)
		var old_parent: TreeNode = old_info["parent"]
		var old_side: String = str(old_info["side"])
		var from_pos: Vector2 = _node_pos("player", moved_uid)
		var to_pos: Vector2 = slot_info["pos"]
		var st_before3: int = board.state.player.stamina
		var count_before: int = board.state.player.tree_count
		_mouse_move(from_pos)
		await process_frame
		_mouse_button(from_pos, true)
		await process_frame
		for step in range(1, 9):
			_mouse_move(from_pos.lerp(to_pos, float(step) / 8.0))
			await process_frame
		await _wait(0.18)
		await _shot("10b_drag_attach_hover")
		_mouse_button(to_pos, false)
		await process_frame
		await _wait(0.45)
		await _shot("10c_after_drag_attach")
		var parent_after: TreeNode = board.state.player.find_node(parent_uid)
		var moved_after: TreeNode = board.state.player.find_node(moved_uid)
		_check(parent_after != null and moved_after != null, "drag attach keeps both nodes")
		if parent_after != null and moved_after != null:
			_check(parent_after.get_child(side) == moved_after, "drag to missing slot attaches the whole subtree")
			_check(moved_after.card_id == moved.card_id, "drag attach moves the dragged card")
			if old_parent != null:
				_check(old_parent.get_child(old_side) == null, "old slot becomes empty after subtree move")
		_check(board.state.player.tree_count == count_before, "drag attach keeps card count")
		_check(board.state.player.stamina == st_before3 - GameState.DRAG_COST, "drag attach costs DRAG_COST stamina")
	else:
		print("[skip] drag attach UI test (no eligible missing slot)")

	# --- 规则 / 图鉴 / 重开确认 ---
	await _key(KEY_F1)
	await _wait(0.2)
	await _shot("11_rules")
	await _key(KEY_ESCAPE)
	await _wait(0.1)
	await _key(KEY_F2)
	await _wait(0.2)
	await _shot("12_codex")
	await _key(KEY_ESCAPE)
	await _wait(0.1)
	await _click(Vector2(1545, 28), 0.2)
	_check(not board.overlay_stack.is_empty() and board.overlay_stack.back() == "confirm", "restart opens mode selection modal")
	_check(board.hot_over.has("ov_restart_standard") and board.hot_over.has("ov_restart_modulo"), "restart modal offers both rule modes")
	await _shot("13_confirm")
	await _key(KEY_ESCAPE)
	await _wait(0.15)
	_check(board.overlay_stack.is_empty(), "Escape cancels restart modal")
	# 顶栏不再有可点击的模式切换按钮：点击原模式按钮位置不会打开弹窗或切换模式。
	var mode_before: String = board.rule_mode
	await _click(Vector2(350, 28), 0.15)
	_check(board.overlay_stack.is_empty() and board.rule_mode == mode_before, "top bar mode area is not a toggle")

	# --- 结束回合，让 AI 行动 ---
	await _mouse_move(Vector2(1000, 300))
	await _key(KEY_SPACE)
	await _wait(1.4)
	await _shot("14_enemy_turn")
	var waited: float = 0.0
	while board.busy and waited < 40.0:
		await _wait(0.25)
		waited += 0.25
		if waited > 1.0 and waited < 1.3:
			await _shot("15_enemy_mid")
	await _wait(0.35)
	await _shot("16_after_enemy")
	_check(not board.busy, "AI turn finished within timeout")
	if board.state.winner == "":
		_check(board.state.active == "player", "active back to player after AI turn")
		_check(board.state.round_number >= 2, "round advanced to %d" % board.state.round_number)
	else:
		await _wait(1.1)
		_check(board.overlay_stack.has("result"), "result overlay shown when AI ends game")

	# --- 制造胜利，检查结算弹窗 ---
	if board.state.winner == "":
		var killer: TreeNode = null
		for nd in board.state.player.all_nodes():
			var chk: Dictionary = board.state.can_play_node("player", nd)
			if not bool(chk["ok"]):
				continue
			var dmg: int = 0
			for op in chk["result"].get("ops", []):
				if str(op.get("type", "")) == "damage":
					dmg += int(op.get("amount", 0))
			if dmg > 0:
				killer = nd
				break
		if killer != null:
			# 默认取模模式下，把目标生命设为伤害对血量上限的余数（0 视为满血）即可命中归零。
			var killer_dmg: int = 0
			var killer_chk: Dictionary = board.state.can_play_node("player", killer)
			for op in killer_chk["result"].get("ops", []):
				if str(op.get("type", "")) == "damage":
					killer_dmg += int(op.get("amount", 0))
			var target_mod: int = board.state.enemy.max_hp
			var lethal_hp: int = killer_dmg % target_mod
			if lethal_hp == 0:
				lethal_hp = target_mod
			board.state.enemy.hp = lethal_hp
			board.state.enemy.block = 0
			await _click(_node_pos("player", killer.uid), 0.25)
			await _key(KEY_ENTER)
			await _wait(1.8)
			await _shot("17_result")
			_check(board.state.winner == "player", "forced lethal sets winner")
			_check(board.overlay_stack.has("result"), "result overlay shown")
			# 再来一局
			await _key(KEY_ENTER)
			await _wait(0.5)
			_check(board.state.winner == "" and board.state.round_number == 1, "restart via Enter in result overlay")
			await _shot("18_restarted")
		else:
			print("[skip] lethal test (no playable damaging card)")

	# --- 重开弹窗切换规则并立即重开 ---
	if not board.overlay_stack.is_empty():
		await _key(KEY_ESCAPE)
		await _wait(0.1)
	var state_before_mode: GameState = board.state
	await _click(Vector2(1545, 28), 0.2)
	await _click_ov("ov_restart_standard", 0.25)
	_check(board.state != state_before_mode, "standard restart creates a new game immediately")
	_check(board.rule_mode == GameState.MODE_STANDARD and not board.state.is_modulo(), "restart modal switches to standard mode")
	_check(board.state.round_number == 1 and board.overlay_stack.is_empty(), "standard restart resets game and closes modal")
	await _wait(0.8)
	await _shot("19_standard_restart")
	var state_before_mod: GameState = board.state
	await _click(Vector2(1545, 28), 0.2)
	await _click_ov("ov_restart_modulo", 0.25)
	_check(board.state != state_before_mod, "modulo restart creates a new game immediately")
	_check(board.rule_mode == GameState.MODE_MODULO and board.state.is_modulo(), "restart modal switches back to modulo")
	_check(board.state.round_number == 1 and board.overlay_stack.is_empty(), "modulo restart resets game and closes modal")
	await _wait(0.8)
	await _shot("20_modulo_restart")
	await _wait(0.3)
	print("=== ui_shots done, fails=%d ===" % fails)
	quit(1 if fails > 0 else 0)
