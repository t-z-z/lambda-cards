extends SceneTree
## 平衡探针：无头模拟若干对局，统计先手/后手胜率、首回合被秒杀率、回合长度。
## 用法：godot --headless --path . --script res://tests/balance_probe.gd

func _initialize() -> void:
	var games: int = 300
	var enemy_t1_kills: int = 0
	var enemy_t1_lethal_avail: int = 0
	var wins_player: int = 0
	var wins_enemy: int = 0
	var rounds_total: int = 0
	var player_pass: bool = true
	for g in range(games):
		var s := GameState.new()
		s.new_game(1000 + g)
		# 检查敌方起手 8 张是否已有首回合直接击杀线（用贪心 AI 试跑一个克隆）
		if _enemy_can_lethal_on_first_turn(s):
			enemy_t1_lethal_avail += 1
		var guard: int = 0
		while s.winner == "" and guard < 400:
			guard += 1
			if s.active == "player":
				if not player_pass:
					_auto_turn(s, "player")
				if s.winner == "":
					if s.round_number == 1 and s.enemy.hp < GameState.MAX_HP and s.player.hp < GameState.MAX_HP:
						pass
					s.begin_turn("enemy")
			else:
				_auto_turn(s, "enemy")
				if s.winner == "":
					s.begin_turn("player")
		if s.winner == "player":
			wins_player += 1
		elif s.winner == "enemy":
			wins_enemy += 1
		if s.winner == "enemy" and s.round_number == 1:
			enemy_t1_kills += 1
		rounds_total += s.round_number
	print("passive player, %d games: enemy win %d (first-turn kill %d), player win %d, avg rounds %.2f" % [games, wins_enemy, enemy_t1_kills, wins_player, float(rounds_total) / float(games)])
	# AI 双方对打
	wins_player = 0
	wins_enemy = 0
	rounds_total = 0
	for g in range(games):
		var s2 := GameState.new()
		s2.new_game(5000 + g)
		var guard2: int = 0
		while s2.winner == "" and guard2 < 400:
			guard2 += 1
			_auto_turn(s2, s2.active)
			if s2.winner == "":
				s2.begin_turn(s2.opponent_of(s2.active))
		if s2.winner == "player":
			wins_player += 1
		elif s2.winner == "enemy":
			wins_enemy += 1
		rounds_total += s2.round_number
	print("ai vs ai, %d games: player win %d, enemy win %d, avg rounds %.2f" % [games, wins_player, wins_enemy, float(rounds_total) / float(games)])
	quit(0)


func _auto_turn(s: GameState, who: String) -> void:
	var guard: int = 0
	var setups_used: int = 0
	while s.winner == "" and s.active == who and guard < 40:
		guard += 1
		var act: Dictionary = AIController.plan_next(s, who, 2 - setups_used)
		match str(act.get("type", "end")):
			"play":
				s.play_card(who, act["node"])
			"rotate":
				setups_used += 1
				s.rotate(who, act["node"], str(act["dir"]))
			"swap":
				setups_used += 1
				s.swap_cards(who, act["a"], act["b"])
			"attach":
				setups_used += 1
				s.attach_card(who, act["node"], act["parent"], str(act["side"]))
			_:
				break


## 用克隆模拟：敌方第一个回合能否直接击杀 30 血、0 护甲的玩家。
func _enemy_can_lethal_on_first_turn(real: GameState) -> bool:
	var s: GameState = real.clone()
	s.active = "enemy"
	s.begin_turn("enemy")
	_auto_turn(s, "enemy")
	return s.winner == "enemy"
