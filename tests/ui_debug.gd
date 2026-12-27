extends SceneTree

var board: Control = null


func _initialize() -> void:
	_run()


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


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


func _dump(tag: String) -> void:
	print("--- ", tag, " sel=", board.selected_owner, ":", board.selected_uid, " press=", board.press, " drag=", board.dragging, " mouse=", board.mouse_pos)
	for owner in ["player", "enemy"]:
		for node in board.state.get_player(owner).all_nodes():
			var l: Dictionary = board.layouts[owner].get(node.uid, {})
			var v: Dictionary = board.vis.get("%s:%d" % [owner, node.uid], {})
			print("  ", owner, " uid=", node.uid, " ", node.card_id, " L=", l.get("pos", "-"), " V=", v.get("pos", "-"))


func _run() -> void:
	var scene: PackedScene = load("res://main.tscn")
	board = scene.instantiate()
	root.add_child(board)
	await _wait(0.9)
	_dump("start")
	var aegis: Dictionary = {}
	for node in board.state.player.all_nodes():
		if node.card_id == "aegis":
			aegis = {"uid": node.uid, "pos": board._node_pos("player", node.uid)}
			break
	print("aegis=", aegis)
	await _click(aegis["pos"], 0.3)
	_dump("after click aegis")
	var bad: Dictionary = {}
	for node in board.state.player.all_nodes():
		if node.card_id == "burst":
			bad = {"uid": node.uid, "pos": board._node_pos("player", node.uid)}
			break
	print("bad=", bad)
	if bad.is_empty():
		bad = {"uid": 0, "pos": Vector2(800, 800)}
	await _click(bad["pos"], 0.3)
	_dump("after click bad")
	await process_frame
	_dump("one more frame")
	quit(0)
