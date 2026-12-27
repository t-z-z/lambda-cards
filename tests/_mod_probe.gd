extends SceneTree
## 临时探针：取模模式自对弈统计与性能（验证完删除）。

var _uid: int = 5000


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


func _initialize() -> void:
	# 1) 启发式自对弈：不同模数 / 血量
	for cfg in [[30, 30, 16], [2, 2, 16], [3, 3, 16], [4, 4, 16], [5, 5, 16], [7, 7, 16], [10, 10, 16], [17, 17, 16], [30, 17, 16], [99, 99, 8], [30, 2, 16], [2, 30, 16]]:
		var mhp: int = cfg[0]
		var mhe: int = cfg[1]
		var games: int = cfg[2]
		var wins: Dictionary = {"player": 0, "enemy": 0, "none": 0}
		var stuck_n: int = 0
		var total_rounds: int = 0
		var slowest: int = 0
		var t0: int = Time.get_ticks_msec()
		for i in range(games):
			var r: Dictionary = _simulate(5000 + i, mhp, mhe, "", 40)
			var wn: String = str(r["winner"])
			if wn == "player" or wn == "enemy":
				wins[wn] = int(wins[wn]) + 1
			else:
				wins["none"] = int(wins["none"]) + 1
				stuck_n += 1
			total_rounds += int(r["rounds"])
			slowest = maxi(slowest, int(r["slowest_ms"]))
		print("HEUR hp=", mhp, "/", mhe, " wins=", wins, " avg_rounds=", snappedf(float(total_rounds) / float(games), 0.1), " slowest_ms=", slowest, " total_ms=", Time.get_ticks_msec() - t0)
		OS.delay_msec(1)
	# 2) 最优模式自对弈（双方都跑求解器，最坏性能测试）
	for cfg2 in []:
		var mh2: int = cfg2[0]
		var g2: int = cfg2[2]
		var mr: int = cfg2[3]
		for i in range(g2):
			var t1: int = Time.get_ticks_msec()
			var r2: Dictionary = _simulate(7000 + i, mh2, mh2, "opt", mr)
			print("OPT hp=", mh2, " seed=", 7000 + i, " ", r2, " total_ms=", Time.get_ticks_msec() - t1)
			OS.delay_msec(1)
	quit(0)


func _simulate(seed_value: int, max_hp_p: int, max_hp_e: int, mode_override: String, max_rounds: int = 40) -> Dictionary:
	var s := GameState.new()
	var setup: Dictionary = {
		"player": {"is_ai": false, "max_hp": max_hp_p, "max_stamina": 12},
		"enemy": {"is_ai": true, "max_hp": max_hp_e, "max_stamina": 12},
	}
	s.new_game(seed_value, setup, GameState.MODE_MODULO)
	AIController.reset_optimal_plan()
	var turns: int = 0
	var actions_total: int = 0
	var setups: int = 0
	var who: String = "player"
	var slowest: int = 0
	while s.winner == "" and s.round_number <= max_rounds and turns < max_rounds * 2 + 2:
		turns += 1
		var action_count: int = 0
		var mode: String = mode_override if mode_override != "" else AIController.MODE_HEURISTIC
		while s.winner == "" and s.active == who and action_count < 40:
			var ta: int = Time.get_ticks_msec()
			var act: Dictionary = AIController.plan_next(s, who, 2, mode)
			slowest = maxi(slowest, Time.get_ticks_msec() - ta)
			if str(act["type"]) == "end":
				break
			if str(act["type"]) != "play":
				setups += 1
			var res: Dictionary = _apply_ai_action(s, who, act)
			if not bool(res.get("ok", false)):
				print("ILLEGAL seed=", seed_value, " mhp=", max_hp_p, "/", max_hp_e, " act=", act, " res=", res)
				return {"winner": "illegal", "rounds": s.round_number, "stuck": true, "slowest_ms": slowest}
			for key in ["player", "enemy"]:
				var p: PlayerState = s.get_player(key)
				if p.hp < 0 or p.hp > p.max_hp or p.tree_count != _count_nodes(p.hand_root) or (s.winner == "" and p.hp <= 0):
					print("INVARIANT seed=", seed_value, " mhp=", max_hp_p, "/", max_hp_e, " who=", key, " hp=", p.hp, " max=", p.max_hp, " winner=", s.winner)
					return {"winner": "invariant", "rounds": s.round_number, "stuck": true, "slowest_ms": slowest}
			action_count += 1
			actions_total += 1
		if s.winner != "":
			break
		who = s.opponent_of(who)
		s.begin_turn(who)
	var stuck: bool = s.winner == ""
	return {"winner": s.winner, "rounds": s.round_number, "actions": actions_total, "setups": setups, "stuck": stuck, "hp": [s.player.hp, s.enemy.hp], "slowest_ms": slowest}


func _count_nodes(node: TreeNode) -> int:
	if node == null:
		return 0
	return 1 + _count_nodes(node.left) + _count_nodes(node.right)
