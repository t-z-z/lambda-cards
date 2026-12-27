extends SceneTree
func _apply(s: GameState, who: String, act: Dictionary) -> void:
	match str(act.get("type", "end")):
		"play": s.play_card(who, act["node"])
		"rotate": s.rotate(who, act["node"], str(act["dir"]))
		"swap": s.swap_cards(who, act["a"], act["b"])
		"attach": s.attach_card(who, act["node"], act["parent"], str(act["side"]))
func _initialize() -> void:
	for g in range(10):
		var s := GameState.new()
		s.new_game(1000 + g)
		s.begin_turn("enemy")
		var guard: int = 0
		while s.winner == "" and guard < 40:
			guard += 1
			var act: Dictionary = AIController.plan_next(s, "enemy")
			if str(act.get("type", "end")) == "end":
				break
			_apply(s, "enemy", act)
		print("seed ", 1000 + g, " heuristic win=", s.winner == "enemy", " player_hp=", s.player.hp, " block=", s.player.block, " actions=", guard)
	quit(0)
