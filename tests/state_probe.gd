extends SceneTree
func _initialize() -> void:
	for seed in [1013, 1020, 1028]:
		var s := GameState.new()
		s.new_game(seed)
		s.begin_turn("enemy")
		print("seed ", seed, " hand=", s.enemy.inorder_card_ids(), " st=", s.enemy.stamina)
		var lines: Array = []
		for n in s.enemy.all_nodes():
			lines.append("%s:%s" % [n.card_id, str(s.evaluate_node(n).get("ok", false))])
		print("  ", lines)
	quit(0)
