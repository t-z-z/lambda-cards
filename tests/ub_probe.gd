extends SceneTree
const Optimal = preload("res://scripts/ai_optimal.gd")
func _initialize() -> void:
	for seed in [1013, 1020, 1028, 1001]:
		var s := GameState.new()
		s.new_game(seed)
		s.begin_turn("enemy")
		Optimal._build_upper_bound(s.enemy)
		var n: int = Optimal._ub_cards.size()
		var full: int = (1 << n) - 1
		print("seed ", seed, " n=", n, " seq_ub=", Optimal._ub_seq_total[full], " over_d_full=", Optimal._ub_over_d[0][full] if n > 0 else 0)
	quit(0)
