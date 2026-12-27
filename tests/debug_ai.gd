extends SceneTree

func _mk_player(key: String, hand: Array) -> PlayerState:
	var p := PlayerState.new()
	p.key = key
	p.max_hp = 30
	p.hp = 30
	p.max_stamina = GameState.MAX_STAMINA
	p.stamina = GameState.MAX_STAMINA
	p.deck = []
	p.discard = []
	for c in hand:
		p.add_node_bfs(TreeNode.new(1000 + p.tree_count + 50, c))
	return p

func _initialize() -> void:
	var s := GameState.new()
	s.player = _mk_player("player", ["pulse"])
	s.enemy = _mk_player("enemy", ["pulse", "twice", "pulse"])
	s.active = "enemy"
	s.round_number = 1
	print("player hp=", s.player.hp, " block=", s.player.block, " hand=", s.player.tree_count)
	print("enemy stamina=", s.enemy.stamina)
	for n in s.enemy.all_nodes():
		print("  uid=", n.uid, " card=", n.card_id, " left=", n.left.card_id if n.left else "-", " right=", n.right.card_id if n.right else "-")
	var best_play: Dictionary = AIController._best_immediate_play(s, "enemy")
	print("best_play: ", best_play.get("node").card_id, " total=", best_play.get("total"))
	var best_setup: Dictionary = AIController._best_setup(s, "enemy")
	print("best_setup: ", best_setup)
	print("plan: ", AIController.plan_next(s, "enemy"))
	quit(0)
