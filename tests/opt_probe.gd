extends SceneTree

const Optimal = preload("res://scripts/ai_optimal.gd")

func _mk_player(key: String, hand: Array) -> PlayerState:
	var p := PlayerState.new()
	p.key = key
	p.max_hp = 30
	p.hp = 30
	p.max_stamina = GameState.MAX_STAMINA
	p.stamina = GameState.MAX_STAMINA
	p.deck = []
	p.discard = []
	for c in hand:
		p.add_node_bfs(TreeNode.new(1000 + p.tree_count + 50, c))
	return p

func _initialize() -> void:
	var s := GameState.new()
	s.player = _mk_player("player", ["pulse"])
	s.enemy = _mk_player("enemy", ["pulse", "twice", "pulse"])
	s.active = "enemy"
	s.round_number = 1
	var t0: int = Time.get_ticks_msec()
	var res: Dictionary = Optimal.plan_turn(s, "enemy")
	print("small state: ms=", Time.get_ticks_msec() - t0, " stats=", Optimal.last_stats, " plan=", res["plan"])

	var total_ms: int = 0
	var total_states: int = 0
	var aborted: int = 0
	var max_states: int = 0
	var max_ms: int = 0
	var plans: int = 0
	for g in range(30):
		var gs := GameState.new()
		gs.new_game(1000 + g)
		gs.begin_turn("enemy")
		var t1: int = Time.get_ticks_msec()
		var r: Dictionary = Optimal.plan_turn(gs, "enemy")
		var dt: int = Time.get_ticks_msec() - t1
		var st: int = int(Optimal.last_stats.get("states", 0))
		total_ms += dt
		total_states += st
		plans += int(Optimal.last_stats.get("plan_len", 0))
		if bool(Optimal.last_stats.get("aborted", false)):
			aborted += 1
		if st > max_states:
			max_states = st
		if dt > max_ms:
			max_ms = dt
		print("seed=%d ms=%d states=%d win=%s plan_len=%d aborted=%s" % [
			1000 + g, dt, st, str(Optimal.last_stats.get("win", false)),
			int(Optimal.last_stats.get("plan_len", 0)), str(Optimal.last_stats.get("aborted", false)),
		])
	print("SUMMARY games=30 avg_ms=%.1f max_ms=%d avg_states=%.0f max_states=%d aborted=%d total_plan_actions=%d" % [
		float(total_ms) / 30.0, max_ms, float(total_states) / 30.0, max_states, aborted, plans,
	])
	quit(0)
