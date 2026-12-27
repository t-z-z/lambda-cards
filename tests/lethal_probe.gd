extends SceneTree
## 打印敌方首回合击杀的典型过程，便于分析数值。

func _initialize() -> void:
	var shown: int = 0
	for g in range(300):
		var s := GameState.new()
		s.new_game(1000 + g)
		s.begin_turn("enemy")
		var before: Array = []
		for n in s.enemy.all_nodes():
			before.append(n.card_id)
		var lines: Array = []
		var guard: int = 0
		var setups_used: int = 0
		while s.winner == "" and guard < 40:
			guard += 1
			var act: Dictionary = AIController.plan_next(s, "enemy", 2 - setups_used)
			var at: String = str(act.get("type", "end"))
			if at == "end":
				break
			if at == "play":
				var nd: TreeNode = act["node"]
				var ev: Dictionary = s.evaluate_node(nd)
				s.play_card("enemy", nd)
				lines.append("play %s(cost %d) → dmg=%d" % [nd.card_id, CardDB.get_cost(nd.card_id), int(ev.get("value", 0))])
			elif at == "rotate":
				setups_used += 1
				s.rotate("enemy", act["node"], str(act["dir"]))
				lines.append("rotate %s %s" % [str(act["node"].card_id), str(act["dir"])])
			elif at == "attach":
				setups_used += 1
				s.attach_card("enemy", act["node"], act["parent"], str(act["side"]))
				lines.append("attach %s -> %s.%s" % [str(act["node"].card_id), str(act["parent"].card_id), str(act["side"])])
			else:
				setups_used += 1
				s.swap_cards("enemy", act["a"], act["b"])
				lines.append("swap %s<->%s" % [str(act["a"].card_id), str(act["b"].card_id)])
		if s.winner == "enemy":
			shown += 1
			print("--- game %d, lethal in %d actions; hand: %s" % [1000 + g, lines.size(), ", ".join(before)])
			print("    ", " | ".join(lines))
			if shown >= 12:
				break
	quit(0)
