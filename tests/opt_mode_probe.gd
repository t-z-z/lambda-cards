extends SceneTree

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

func _apply(s: GameState, who: String, act: Dictionary) -> bool:
	match str(act.get("type", "end")):
		"play":
			return bool(s.play_card(who, act["node"]).get("ok", false))
		"rotate":
			return bool(s.rotate(who, act["node"], str(act["dir"])).get("ok", false))
		"swap":
			return bool(s.swap_cards(who, act["a"], act["b"]).get("ok", false))
		"attach":
			return bool(s.attach_card(who, act["node"], act["parent"], str(act["side"])).get("ok", false))
	return true

func _run(state: GameState, who: String, mode: String) -> Array:
	var actions: Array = []
	var guard: int = 0
	while state.winner == "" and state.active == who and guard < 30:
		guard += 1
		var act: Dictionary = AIController.plan_next(state, who, 2, mode)
		if str(act.get("type", "end")) == "end":
			break
		actions.append(act.duplicate(true))
		if not _apply(state, who, act):
			print("ILLEGAL ", act)
			break
	return actions

func _initialize() -> void:
	# 小状态：twice(pulse) 爆发，最优模式可逐步打完
	var s := GameState.new()
	s.player = _mk_player("player", ["pulse"])
	s.enemy = _mk_player("enemy", ["pulse", "twice", "pulse"])
	s.active = "enemy"
	s.round_number = 1
	print("burst? ", AIController._should_try_optimal(s, "enemy"), " bound=", AIController.Optimal.estimate_hand_damage(s, "enemy"))
	var acts: Array = _run(s, "enemy", AIController.MODE_OPTIMAL)
	print("small optimal actions=", acts.size(), " player_hp=", s.player.hp, " types=", acts.map(func(a): return str(a["type"]) + ":" + (str(a["node"].card_id) if a.has("node") else "")))

	# 无爆发手牌：应回退启发式
	var s2 := GameState.new()
	s2.player = _mk_player("player", ["pulse"])
	s2.enemy = _mk_player("enemy", ["pulse", "aegis"])
	s2.active = "enemy"
	print("no burst? should=", AIController._should_try_optimal(s2, "enemy"), " bound=", AIController.Optimal.estimate_hand_damage(s2, "enemy"))
	var acts2: Array = _run(s2, "enemy", AIController.MODE_OPTIMAL)
	print("plain actions=", acts2.size(), " types=", acts2.map(func(a): return str(a["type"]) + ":" + (str(a["node"].card_id) if a.has("node") else "")))

	# 种子 1000：最优模式下敌方首回合
	var s3 := GameState.new()
	s3.new_game(1000)
	s3.begin_turn("enemy")
	print("seed1000 burst=", AIController._should_try_optimal(s3, "enemy"), " bound=", AIController.Optimal.estimate_hand_damage(s3, "enemy"))
	var t0: int = Time.get_ticks_msec()
	var acts3: Array = _run(s3, "enemy", AIController.MODE_OPTIMAL)
	print("seed1000 ms=", Time.get_ticks_msec() - t0, " actions=", acts3.size(), " winner=", s3.winner, " player_hp=", s3.player.hp, " stats=", AIController.Optimal.last_stats)

	# 明显无爆发的随机手牌：不应触发最优搜索
	var s4 := GameState.new()
	s4.player = _mk_player("player", ["pulse"])
	s4.enemy = _mk_player("enemy", ["aegis", "mend", "ward", "aegis"])
	s4.active = "enemy"
	print("defense-only burst=", AIController._should_try_optimal(s4, "enemy"), " bound=", AIController.Optimal.estimate_hand_damage(s4, "enemy"))
	var acts4: Array = _run(s4, "enemy", AIController.MODE_OPTIMAL)
	print("defense-only actions=", acts4.size(), " types=", acts4.map(func(a): return str(a["type"])))
	quit(0)
