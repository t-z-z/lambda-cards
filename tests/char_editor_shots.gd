extends SceneTree
## 角色面板调整交互冒烟 + 截图：
## godot --path . --script res://tests/char_editor_shots.gd
## 截图输出到系统缓存目录下的 lambda_cards_ui/。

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


func _key(kc: int) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = kc
		ev.physical_keycode = kc
		ev.pressed = pressed
		root.push_input(ev, true)
		await process_frame
	await _wait(0.08)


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


func _wait_idle(timeout: float = 45.0) -> bool:
	var waited: float = 0.0
	while board.busy and waited < timeout:
		await _wait(0.2)
		waited += 0.2
	return not board.busy


func _click_panel(owner: String, settle: float = 0.22) -> void:
	await _click(board._status_panel_rect(owner).get_center(), settle)


func _run() -> void:
	var scene: PackedScene = load("res://main.tscn")
	board = scene.instantiate()
	root.add_child(board)
	await _wait(0.9)
	await _shot("char_00_start")
	_check(board.rule_mode == GameState.MODE_MODULO and board.state.is_modulo(), "default rule mode is modulo")
	_check(board.state.player.max_hp == 30 and board.state.player.max_stamina == 12, "default player stats")
	_check(board.state.enemy.max_hp == 30 and board.state.enemy.max_stamina == 12, "default enemy stats")
	_check(board.state.player.is_ai == false and board.state.enemy.is_ai == true, "default controllers")
	_check(board._status_panel_rect("player").size.x > 100.0, "player status panel has clickable rect")

	# --- 取消不生效 ---
	var state0: GameState = board.state
	await _click_panel("enemy")
	_check(not board.overlay_stack.is_empty() and board.overlay_stack.back() == "char", "click enemy panel opens character editor")
	_check(board.char_owner == "enemy", "editor targets enemy")
	await _click_ov("ov_char_hp_inc5")
	_check(int(board.char_draft["max_hp"]) == 35, "draft hp +5 works")
	await _shot("char_01_enemy_editor_draft")
	await _click_ov("ov_char_cancel")
	_check(board.overlay_stack.is_empty(), "cancel closes editor")
	_check(board.state == state0 and board.state.enemy.max_hp == 30, "cancel does not apply changes")
	_check(not board.busy and board.state.active == "player", "cancel resumes player input")
	await _shot("char_02_after_cancel")

	# --- 调整调用者：血量 30→40，体力 12→20 ---
	var tree_before: int = board.state.player.tree_count
	var root_uid: int = board.state.player.hand_root.uid
	var round_before: int = board.state.round_number
	await _click_panel("player")
	_check(board.overlay_stack.back() == "char" and board.char_owner == "player", "click player panel opens player editor")
	await _click_ov("ov_char_hp_inc5")
	await _click_ov("ov_char_hp_inc5")
	await _click_ov("ov_char_stam_inc5")
	await _click_ov("ov_char_stam_inc5")
	_check(int(board.char_draft["max_hp"]) == 40, "draft hp 40")
	_check(int(board.char_draft["max_stamina"]) == 20, "draft stamina clamped to 20")
	await _shot("char_03_player_editor_edited")
	await _click_ov("ov_char_apply")
	_check(board.overlay_stack.is_empty(), "apply closes editor")
	_check(board.state == state0, "apply keeps the current GameState instance (no restart)")
	_check(board.state.player.tree_count == tree_before and board.state.player.hand_root.uid == root_uid, "apply preserves hand tree")
	_check(board.state.round_number == round_before and board.state.active == "player", "apply preserves turn progress")
	_check(board.state.player.max_hp == 40 and board.state.player.hp == 40, "player hp 40 applied")
	_check(board.state.player.max_stamina == 20 and board.state.player.stamina == 20, "player stamina 20 applied")
	_check(not board.busy, "game continues manually after apply")
	_check(int(board.char_setup["player"]["max_hp"]) == 40 and int(board.char_setup["player"]["max_stamina"]) == 20, "player setup persisted")
	await _shot("char_04_player_applied")

	# --- 调整对手：人机→玩家手动，血量 30→25，体力 12→7 ---
	await _click_panel("enemy")
	await _click_ov("ov_char_type_player")
	await _click_ov("ov_char_hp_dec5")
	await _click_ov("ov_char_stam_dec5")
	_check(bool(board.char_draft["is_ai"]) == false, "draft enemy type manual")
	_check(int(board.char_draft["max_hp"]) == 25 and int(board.char_draft["max_stamina"]) == 7, "draft enemy stats 25/7")
	await _shot("char_05_enemy_editor_edited")
	await _click_ov("ov_char_apply")
	_check(board.state == state0, "enemy edit keeps current game")
	_check(board.state.enemy.is_ai == false, "enemy switched to manual")
	_check(board.state.enemy.max_hp == 25 and board.state.enemy.hp == 25, "enemy hp 25 applied")
	_check(board.state.enemy.max_stamina == 7 and board.state.enemy.stamina == 7, "enemy stamina 7 applied")
	_check(board.state.active == "player" and not board.busy, "player still active after editing idle opponent")
	await _shot("char_06_enemy_applied")

	# --- 结束玩家回合：对手现在是手动方，不自动行动 ---
	await _key(KEY_SPACE)
	await _wait(0.9)
	_check(board.state.active == "enemy", "turn passes to enemy")
	_check(not board.busy, "manual enemy turn waits for input")
	_check(board._human_turn_owner() == "enemy", "human turn owner is now enemy")
	_check(board.state.round_number == round_before, "round number not advanced entering enemy turn")
	await _shot("char_07_enemy_manual_turn")
	var enemy_uid: int = -1
	for nd in board.state.enemy.all_nodes():
		if bool(board.state.can_play_node("enemy", nd)["ok"]):
			enemy_uid = nd.uid
			break
	if enemy_uid >= 0:
		await _click(board._node_pos("enemy", enemy_uid), 0.25)
		_check(board.selected_owner == "enemy", "can select enemy card on manual enemy turn")
		await _key(KEY_ENTER)
		await _wait(0.8)
		_check(int(board.state.cards_played.get("enemy", 0)) > 0, "can play enemy card on manual enemy turn")
		await _shot("char_08_enemy_played")
	else:
		print("[skip] enemy had no playable card on manual turn")

	# --- 对手改回人机：当前行动方是人机，应用后立即自动继续 ---
	# 防止测试中 AI 恰好斩杀玩家导致后续交接验证被跳过（不改上限，不影响持久化）。
	board.state.player.hp = 500
	await _click_panel("enemy")
	await _click_ov("ov_char_type_ai")
	await _click_ov("ov_char_apply", 0.03)
	_check(board.state.enemy.is_ai == true, "enemy switched back to AI")
	_check(board.busy, "AI starts immediately when active side becomes AI")
	# 立即再次打开面板，确认 AI 被暂停
	await _click_panel("enemy", 0.05)
	_check(not board.overlay_stack.is_empty() and board.overlay_stack.back() == "char", "panel still clickable while AI turn running")
	var active_at_pause: String = board.state.active
	var round_at_pause: int = board.state.round_number
	await _wait(0.8)
	_check(board.state.active == active_at_pause and board.state.round_number == round_at_pause, "opening editor pauses AI turn")
	await _shot("char_09_editor_pauses_ai")
	await _click_ov("ov_char_cancel")
	_check(board.overlay_stack.is_empty(), "cancel while paused closes editor")
	var ok_idle: bool = await _wait_idle()
	_check(ok_idle, "AI turn finishes after closing editor")
	board.state.player.hp = 40
	if board.state.winner == "":
		_check(board.state.active == "player" and not board.busy, "AI enemy turn returns control to player")
	else:
		_check(not board.busy, "game ended cleanly during AI turn")
	await _shot("char_10_after_enemy_ai")

	# --- 玩家改为 AI：当前玩家回合理应立即自动行动并交还手动对手 ---
	if board.state.winner == "":
		# 先把对手改回手动，便于观察玩家 AI 结束回合后的交接。
		await _click_panel("enemy")
		await _click_ov("ov_char_type_player")
		await _click_ov("ov_char_apply")
		_check(board.state.enemy.is_ai == false, "enemy set to manual before player AI test")
		# 避免玩家 AI 一击结束对局影响交接验证（不改上限，不进入持久化设定）。
		board.state.enemy.hp = 200
		await _click_panel("player")
		await _click_ov("ov_char_type_ai")
		await _click_ov("ov_char_apply", 0.03)
		_check(board.state.player.is_ai == true, "player switched to AI")
		_check(board.busy, "AI starts immediately for active player side")
		var ok2: bool = await _wait_idle(60.0)
		_check(ok2, "player AI turn finishes")
		board.state.enemy.hp = mini(board.state.enemy.hp, 25)
		if board.state.winner == "":
			_check(board.state.active == "enemy" and not board.busy, "player AI hands turn to manual enemy")
			_check(board._human_turn_owner() == "enemy", "manual enemy regains input after player AI")
		else:
			_check(not board.busy, "game ended cleanly during player AI turn")
		await _shot("char_11_after_player_ai")
	else:
		print("[skip] player AI test (game already ended)")

	# --- 重开：角色设定跨局保留，先手 AI 自动开局 ---
	if not board.overlay_stack.is_empty():
		await _key(KEY_ESCAPE)
		await _wait(0.1)
	if not board.overlay_stack.is_empty():
		await _key(KEY_ESCAPE)
		await _wait(0.1)
	await _click(Vector2(1545, 28), 0.2)
	_check(not board.overlay_stack.is_empty() and board.overlay_stack.back() == "confirm", "restart mode modal opens")
	await _click_ov("ov_restart_modulo", 0.15)
	_check(board.state != state0, "restart creates a new GameState")
	_check(board.rule_mode == GameState.MODE_MODULO and board.state.is_modulo(), "restart keeps modulo mode when chosen")
	_check(board.state.player.is_ai == true and board.state.enemy.is_ai == false, "controllers persist across restart")
	_check(board.state.player.max_hp == 40 and board.state.player.max_stamina == 20, "player stats persist across restart")
	_check(board.state.enemy.max_hp == 25 and board.state.enemy.max_stamina == 7, "enemy stats persist across restart")
	_check(board.state.round_number == 1, "restart resets round number")
	var ok3: bool = await _wait_idle(60.0)
	_check(ok3, "AI first player turn on restart finishes")
	if board.state.winner == "":
		_check(board.state.active == "enemy" and not board.busy, "restart: AI first turn hands control to manual enemy")
	else:
		_check(not board.busy, "restart: game ended cleanly")
	await _shot("char_12_restart_persisted")

	await _wait(0.3)
	print("=== char_editor_shots done, fails=%d ===" % fails)
	quit(1 if fails > 0 else 0)
