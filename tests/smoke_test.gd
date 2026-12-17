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

	# 3. Verify curve, topspin, backspin, and two-bounce serve physics
	var curve_ball := BallPhysics.new()
	var curve_start := Vector3(-0.3, 0.28, 0.0)
	var curve_target := Vector3(0.55, BallPhysics.BALL_RADIUS, 2.2)
	var curve_vel := BallPhysics.solve_arc_velocity(curve_start, curve_target, 0.46, Vector2(3.4, 0.5), 0.055)
	var curve_res := {"landed": Vector3.ZERO, "net_fault": false}
	curve_ball.bounced_table.connect(func(wp: Vector3, _ai: bool) -> void:
		if curve_res["landed"] == Vector3.ZERO:
			curve_res["landed"] = wp
	)
	curve_ball.hit_net.connect(func(_wp: Vector3, clipped: bool) -> void:
		if not clipped:
			curve_res["net_fault"] = true
	)
	curve_ball.launch(curve_start, curve_vel, Vector2(3.4, 0.5), "player", false, true, false, "curve")
	var max_curve_dev := 0.0
	for _i in range(120):
		curve_ball.step(1.0 / 120.0)
		if curve_res["landed"] == Vector3.ZERO and curve_ball.active:
			var frac := clampf((curve_ball.pos.z - curve_start.z) / (curve_target.z - curve_start.z), 0.0, 1.0)
			max_curve_dev = maxf(max_curve_dev, absf(curve_ball.pos.x - lerpf(curve_start.x, curve_target.x, frac)))
	if curve_res["net_fault"] or max_curve_dev < 0.22:
		_fail("Curve shot bend too weak or hit net (dev=%.3f)" % max_curve_dev)
		return
	if Vector2(curve_res["landed"].x - curve_target.x, curve_res["landed"].z - curve_target.z).length() > 0.12:
		_fail("Curve shot missed target by too much: %s" % str(curve_res["landed"]))
		return

	# Topspin vs Backspin post-bounce Z kick contrast
	var top_ball := BallPhysics.new()
	var top_vz := {"v": 0.0}
	top_ball.bounced_table.connect(func(_wp: Vector3, _ai: bool) -> void:
		if top_vz["v"] == 0.0:
			top_vz["v"] = top_ball.vel.z
	)
	top_ball.launch(Vector3(0.0, 0.25, 0.0), BallPhysics.solve_arc_velocity(Vector3(0.0, 0.25, 0.0), Vector3(0.0, BallPhysics.BALL_RADIUS, 2.4), 0.37, Vector2(0.0, 2.5), 0.046), Vector2(0.0, 2.5), "player")
	for _i in range(120):
		top_ball.step(1.0 / 120.0)

	var back_ball := BallPhysics.new()
	var back_vz := {"v": 0.0}
	back_ball.bounced_table.connect(func(_wp: Vector3, _ai: bool) -> void:
		if back_vz["v"] == 0.0:
			back_vz["v"] = back_ball.vel.z
	)
	back_ball.launch(Vector3(0.0, 0.25, 0.0), BallPhysics.solve_arc_velocity(Vector3(0.0, 0.25, 0.0), Vector3(0.0, BallPhysics.BALL_RADIUS, 1.7), 0.52, Vector2(0.0, -2.4), 0.056), Vector2(0.0, -2.4), "player")
	for _i in range(120):
		back_ball.step(1.0 / 120.0)

	if float(top_vz["v"]) <= float(back_vz["v"]) + 3.0:
		_fail("Topspin post-bounce speed (%.2f) should exceed backspin (%.2f)" % [float(top_vz["v"]), float(back_vz["v"])])
		return

	# Legal two-bounce curve serve check
	var srv_ball := BallPhysics.new()
	var srv_bounces: Array[bool] = []
	var srv_fault := {"v": false}
	srv_ball.bounced_table.connect(func(_wp: Vector3, on_ai: bool) -> void:
		srv_bounces.append(on_ai)
	)
	srv_ball.hit_net.connect(func(_wp: Vector3, clipped: bool) -> void:
		if not clipped:
			srv_fault["v"] = true
	)
	srv_ball.launch(Vector3(-0.2, 0.28, 0.02), BallPhysics.solve_serve_velocity(Vector3(-0.2, 0.28, 0.02), 0.54, 0.42, 2.05, 0.142, Vector2(2.4, 0.0)), Vector2(2.4, 0.0), "player", false, true, true, "curve")
	for _i in range(160):
		srv_ball.step(1.0 / 120.0)
		if srv_bounces.size() >= 2:
			break
	if srv_fault["v"] or srv_bounces.size() < 2 or srv_bounces[0] != false or srv_bounces[1] != true:
		_fail("Curve serve failed legal 2-bounce validation: %s" % str(srv_bounces))
		return

	# 4. Verify all 10 Arcade Tour stages, sceneries, boosts, and stage progression
	if ArcadeLevels.LEVELS.size() != 10:
		_fail("Expected 10 Arcade Tour levels, got %d" % ArcadeLevels.LEVELS.size())
		return
	var seen_sceneries := {}
	var prev_speed := 0.0
	for lvl in range(1, 11):
		var st := ArcadeLevels.get_level(lvl)
		var sc_id := str(st["scenery"]["id"])
		if seen_sceneries.has(sc_id):
			_fail("Duplicate scenery '%s' at level %d" % [sc_id, lvl])
			return
		seen_sceneries[sc_id] = true
		var spd := float(st["ai"]["max_speed"])
		if spd <= prev_speed:
			_fail("AI speed did not scale up at level %d (%.2f <= %.2f)" % [lvl, spd, prev_speed])
			return
		prev_speed = spd

	var gs := root.get_node("GameState")
	var prev_mode: int = gs.game_mode
	var prev_lvl: int = gs.arcade_level
	var prev_unlocked: int = gs.arcade_unlocked_level
	var prev_wins: int = gs.total_wins

	gs.game_mode = gs.GameMode.ARCADE_TOUR
	var tour_menu := menu_scene.instantiate()
	root.add_child(tour_menu)
	await process_frame
	tour_menu.queue_free()
	await process_frame

	for lvl in range(1, 11):
		gs.arcade_level = lvl
		var tour_arena := arena_scene.instantiate()
		root.add_child(tour_arena)
		await process_frame
		tour_arena._perform_player_serve()
		tour_arena._physics_process(1.0 / 60.0)
		tour_arena._physics_process(1.0 / 60.0)
		tour_arena.renderer.notification(CanvasItem.NOTIFICATION_DRAW)
		if tour_arena.ai_name_lbl.text != str(ArcadeLevels.get_level(lvl)["name"]):
			_fail("Arcade Tour level %d did not update AI name" % lvl)
			return
		if lvl == 1:
			tour_arena.player_score = 4
			tour_arena.ai_score = 1
			tour_arena.phase = tour_arena.Phase.PLAYING
			tour_arena._award_point("player", "POINT!")
			if tour_arena.phase != tour_arena.Phase.MATCH_OVER or gs.arcade_unlocked_level < 2:
				_fail("Winning Arcade Tour stage 1 did not finish match & unlock stage 2")
				return
			tour_arena._on_play_again_button_pressed()
			if gs.arcade_level != 2:
				_fail("Play Again after clearing stage 1 did not advance to stage 2")
				return
		tour_arena.queue_free()
		await process_frame

	# 5. Verify gesture gating: horizontal swipe curves in swipe direction without smashing; stationary click does not smash
	gs.game_mode = gs.GameMode.CLASSIC
	var g_arena := arena_scene.instantiate()
	root.add_child(g_arena)
	await process_frame
	g_arena.phase = g_arena.Phase.PLAYING
	g_arena.ball.reset_to(Vector3(0.0, 0.26, 0.0))
	g_arena.ball.last_hitter = "ai"
	g_arena.ball.vel = Vector3(0.0, -0.4, -4.0)
	g_arena.ball.bounced_on_target_side = true
	g_arena.ball.active = true
	g_arena.swing_timer = 0.15
	g_arena.renderer.player_paddle_pos = Vector3(0.0, 0.26, -0.05)
	g_arena.renderer.player_paddle_vel = Vector2(0.1, 0.1)
	g_arena._check_player_hit()
	if g_arena.ball.is_smash:
		_fail("Stationary click should drive, not smash")
		return

	g_arena.ball.reset_to(Vector3(0.0, 0.26, 0.0))
	g_arena.ball.last_hitter = "ai"
	g_arena.ball.vel = Vector3(0.0, -0.4, -4.0)
	g_arena.ball.bounced_on_target_side = true
	g_arena.ball.active = true
	g_arena.swing_timer = 0.0
	g_arena.renderer.player_paddle_pos = Vector3(0.0, 0.26, -0.05)
	g_arena.renderer.player_paddle_vel = Vector2(4.2, 0.2)
	g_arena._check_player_hit()
	if g_arena.ball.is_smash or g_arena.ball.shot_type != "curve" or g_arena.ball.spin.x <= 1.5:
		_fail("Horizontal swipe should curve right without smashing (type=%s spin=%s)" % [g_arena.ball.shot_type, str(g_arena.ball.spin)])
		return

	g_arena.ball.reset_to(Vector3(0.0, 0.26, 0.0))
	g_arena.ball.last_hitter = "ai"
	g_arena.ball.vel = Vector3(0.0, -0.4, -4.0)
	g_arena.ball.bounced_on_target_side = true
	g_arena.ball.active = true
	g_arena.swing_timer = 0.0
	g_arena.renderer.player_paddle_pos = Vector3(0.0, 0.26, -0.05)
	g_arena.renderer.player_paddle_vel = Vector2(0.6, 3.6)
	g_arena._check_player_hit()
	if not g_arena.ball.is_smash:
		_fail("High ball with fast upward swipe should trigger smash")
		return
	g_arena.queue_free()
	await process_frame

	gs.game_mode = prev_mode
	gs.arcade_level = prev_lvl
	gs.arcade_unlocked_level = prev_unlocked
	gs.total_wins = prev_wins
	gs.save_stats()

	print("ALL SMOKE & PHYSICS TESTS PASSED (rally=%d, curve_dev=%.2fm, arcade_levels=10)" % [max_r, max_curve_dev])
	quit(0)
