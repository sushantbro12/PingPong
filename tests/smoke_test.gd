extends SceneTree

func _init() -> void:
	call_deferred("_run_tests")

func _fail(msg: String) -> void:
	push_error("TEST FAILED: " + msg)
	printerr("TEST FAILED: " + msg)
	quit(1)

func _run_tests() -> void:
	await process_frame

	# 1. Verify MainMenu loads cleanly
	var menu_scene := load("res://scenes/MainMenu.tscn") as PackedScene
	if menu_scene == null:
		_fail("MainMenu.tscn failed to load")
		return
	var menu := menu_scene.instantiate()
	root.add_child(menu)
	await process_frame
	menu.queue_free()
	await process_frame

	# 2. Verify GameArena loads and simulates serves & rallies cleanly
	var arena_scene := load("res://scenes/GameArena.tscn") as PackedScene
	if arena_scene == null:
		_fail("GameArena.tscn failed to load")
		return
	var arena := arena_scene.instantiate()
	root.add_child(arena)
	await process_frame

	# Test Player Serve
	arena._perform_player_serve()
	var bounced_ai := false
	for i in range(120):
		arena._physics_process(1.0 / 60.0)
		if arena.ball.last_hitter == "player" and arena.ball.bounced_on_target_side:
			bounced_ai = true
			break
	if not bounced_ai:
		_fail("Player serve failed to reach AI table")
		return
	if arena.net_faulted:
		_fail("Player serve hit the net")
		return

	# Test AI Return & Rally
	var hits := 0
	for i in range(1200):
		arena._physics_process(1.0 / 60.0)
		if arena.net_faulted:
			_fail("Rally shot hit the net unexpectedly")
			return
		var b: BallPhysics = arena.ball
		if b.active and b.last_hitter == "ai" and b.vel.z < 0.0 and b.bounced_on_target_side and b.pos.z <= 0.25 and b.pos.z >= -0.25:
			arena.renderer.player_paddle_pos = Vector3(b.pos.x, b.pos.y, -0.05)
			arena.renderer.player_paddle_vel = Vector2(0.8, 0.8)
			arena._check_player_hit()
			hits += 1
			if hits >= 6:
				break
	if hits < 6:
		_fail("Expected at least 6 player returns in rally test, got %d" % hits)
		return

	var max_r: int = arena.max_rally
	arena.queue_free()
	await process_frame
	print("ALL SMOKE & PHYSICS TESTS PASSED (rally=%d)" % max_r)
	quit(0)
