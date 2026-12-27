extends SceneTree
const Optimal = preload("res://scripts/ai_optimal.gd")
func _initialize() -> void:
	var gs := GameState.new()
	gs.new_game(1013)
	gs.begin_turn("enemy")
	var st = Optimal._from_game(gs, "enemy")
	var actions: Array = Optimal._gen_actions(st)
	var counts := {"play":0,"rotate":0,"swap":0,"attach":0}
	for a in actions:
		counts[str(a["type"])] += 1
	print("root actions=", actions.size(), " counts=", counts, " nodes=", st.tree_count)
	print("tree key=", Optimal._state_key(st))
	quit(0)
