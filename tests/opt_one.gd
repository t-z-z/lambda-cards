extends SceneTree
const Optimal = preload("res://scripts/ai_optimal.gd")
func _initialize() -> void:
	var gs := GameState.new()
	gs.new_game(int(OS.get_environment("SEED")))
	gs.begin_turn("enemy")
	var t: int = Time.get_ticks_msec()
	var r: Dictionary = Optimal.plan_turn(gs, "enemy", [], 10000)
	print("ms=", Time.get_ticks_msec() - t, " stats=", Optimal.last_stats, " plan=", r["plan"])
	quit(0)
