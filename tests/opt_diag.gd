extends SceneTree
const Optimal = preload("res://scripts/ai_optimal.gd")
func _initialize() -> void:
	for seed in [1013, 1020, 1028]:
		var s := GameState.new()
		s.new_game(seed)
		s.begin_turn("enemy")
		Optimal._initial_hp = s.player.hp
		Optimal._initial_block = s.player.block
		Optimal._build_upper_bound(s.enemy)
		var g: Dictionary = Optimal._greedy_plan(s, "enemy")
		var n: int = Optimal._ub_cards.size()
		var full: int = (1 << n) - 1
		print("seed ", seed, " hand=", s.enemy.inorder_card_ids(), " st=", s.enemy.stamina, " hp=", s.player.hp, " greedy_score=", g["score"], " greedy_plan=", g["plan"], " ub_full=", Optimal._ub_seq_by_stamina[10][full], " ub_s0=", Optimal._ub_seq_by_stamina[0][full], " ub_s6=", Optimal._ub_seq_by_stamina[6][full])
	quit(0)
