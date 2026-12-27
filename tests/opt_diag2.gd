extends SceneTree
const Optimal = preload("res://scripts/ai_optimal.gd")
func _initialize() -> void:
	for seed in [1013, 1020, 1028]:
		var s := GameState.new()
		s.new_game(seed)
		s.begin_turn("enemy")
		Optimal._build_upper_bound(s.enemy)
		var n: int = Optimal._ub_cards.size()
		var full: int = (1 << n) - 1
		var vals: Array = []
		for st in range(13):
			vals.append(Optimal._ub_seq_by_stamina[st][full])
		print("seed ", seed, " ub_by_s=", vals)
	quit(0)
