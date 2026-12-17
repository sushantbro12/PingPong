extends Node2D

enum Phase { WAIT_SERVE, PLAYING, POINT_OVER, MATCH_OVER }

@onready var renderer: ArenaRenderer = $ArenaRenderer
@onready var ai_name_lbl: Label = $HUD/TopBar/AIBox/NameLabel
@onready var player_score_lbl: Label = $HUD/TopBar/PlayerBox/ScoreLabel
@onready var ai_score_lbl: Label = $HUD/TopBar/AIBox/ScoreLabel
@onready var player_serve_dot: ColorRect = $HUD/TopBar/PlayerBox/ServeDot
@onready var ai_serve_dot: ColorRect = $HUD/TopBar/AIBox/ServeDot
@onready var mode_badge_lbl: Label = $HUD/TopBar/CenterBox/ModeBadge
@onready var rally_lbl: Label = $HUD/TopBar/CenterBox/RallyLabel
@onready var prompt_lbl: Label = $HUD/PromptLabel
@onready var status_banner: Label = $HUD/StatusBanner
@onready var pause_overlay: Control = $HUD/PauseOverlay
@onready var match_over_overlay: Control = $HUD/MatchOverOverlay
@onready var match_title_lbl: Label = $HUD/MatchOverOverlay/Panel/VBox/TitleLabel
@onready var match_stats_lbl: Label = $HUD/MatchOverOverlay/Panel/VBox/StatsLabel
@onready var play_again_btn: Button = $HUD/MatchOverOverlay/Panel/VBox/PlayAgainBtn
@onready var sound_btn: Button = $HUD/TopBar/SoundButton

var ball: BallPhysics
var phase: Phase = Phase.WAIT_SERVE
var paused: bool = false

# Scores & rules
var player_score: int = 0
var ai_score: int = 0
var current_rally: int = 0
var max_rally: int = 0
var smashes_hit: int = 0
var server: String = "player" # "player" or "ai"
var total_points_played: int = 0
var phase_timer: float = 0.0
var shake_amount: float = 0.0
var net_faulted: bool = false
var _tour_stage: Dictionary = {}
var _target_win_score: int = 11
var _tour_won_stage: bool = false

# Player paddle tracking
var prev_paddle_xy: Vector2 = Vector2.ZERO
var paddle_vel_smooth: Vector2 = Vector2.ZERO
var _paddle_idle_frames: int = 0
var _has_prev_paddle: bool = false
var swing_timer: float = 0.0
var chop_timer: float = 0.0

# AI state
var ai_target_xy: Vector2 = Vector2(0.0, 0.28)
var ai_target_z: float = 2.84
var ai_reaction_timer: float = 0.0
var ai_error_offset: Vector2 = Vector2.ZERO
var ai_prev_xy: Vector2 = Vector2(0.0, 0.28)
var ai_vel: Vector2 = Vector2.ZERO
var ai_bounce_seen: bool = false

func _ready() -> void:
	ball = BallPhysics.new()
	ball.bounced_table.connect(_on_ball_bounced_table)
	ball.hit_net.connect(_on_ball_hit_net)
	ball.out_of_bounds.connect(_on_ball_oob)
	renderer.ball = ball

	pause_overlay.visible = false
	match_over_overlay.visible = false
	status_banner.visible = false
	_update_sound_button()
	_start_new_match()

func _start_new_match() -> void:
	player_score = 0
	ai_score = 0
	current_rally = 0
	max_rally = 0
	smashes_hit = 0
	total_points_played = 0
	server = "player"
	paused = false

	pause_overlay.visible = false
	match_over_overlay.visible = false
	status_banner.visible = false
	_tour_won_stage = false
	play_again_btn.text = "PLAY AGAIN"

	if GameState.game_mode == GameState.GameMode.ARCADE_TOUR:
		_tour_stage = GameState.get_current_arcade_stage()
		_target_win_score = int(_tour_stage["points_to_win"])
		ai_name_lbl.text = str(_tour_stage["name"])
		mode_badge_lbl.text = "LVL %d/10 • %s (TO %d)" % [int(_tour_stage["level"]), _tour_stage["boost_name"], _target_win_score]
		renderer.stage_theme = _tour_stage
	else:
		_tour_stage = {}
		_target_win_score = 11
		ai_name_lbl.text = "OPPONENT"
		mode_badge_lbl.text = "CLASSIC TO 11  •  " + GameState.get_difficulty_name()
		renderer.stage_theme = {}

	_update_hud()
	_setup_serve()

func _setup_serve() -> void:
	phase = Phase.WAIT_SERVE
	current_rally = 0
	net_faulted = false
	swing_timer = 0.0
	chop_timer = 0.0
	ai_bounce_seen = false
	ai_vel = Vector2.ZERO
	phase_timer = 0.85 if server == "ai" else 0.0
	ball.reset_to(Vector3(0.0, 0.28, 0.06 if server == "player" else 2.68))
	renderer.ai_paddle_pos = Vector3(0.0, 0.28, 2.84)
	renderer.ai_paddle_vel = Vector2.ZERO
	renderer.player_paddle_lunge = 0.0
	ai_target_xy = Vector2(0.0, 0.28)
	ai_target_z = 2.84
	_update_hud()

	if server == "player":
		if GameState.game_mode == GameState.GameMode.ARCADE_TOUR and total_points_played == 0:
			prompt_lbl.text = "LVL %d: VS %s (%s) — CLICK TO SERVE" % [int(_tour_stage["level"]), _tour_stage["name"], _tour_stage["arena_name"]]
		else:
			prompt_lbl.text = "CLICK / SPACE: SERVE  •  SWIPE: SPIN  •  RIGHT CLICK: CHOP SERVE"
		prompt_lbl.visible = true
	else:
		prompt_lbl.text = ("%s SERVING..." % _tour_stage["name"]) if GameState.game_mode == GameState.GameMode.ARCADE_TOUR else "OPPONENT SERVING..."
		prompt_lbl.visible = true

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if phase != Phase.MATCH_OVER:
			_toggle_pause()
		return

	if paused or phase == Phase.MATCH_OVER:
		return

	var is_primary_press := event.is_action_pressed("ui_accept")
	var is_chop_press := false
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			is_primary_press = true
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			is_chop_press = true
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_SHIFT:
		is_chop_press = true

	if phase == Phase.WAIT_SERVE and server == "player":
		if is_primary_press:
			_perform_player_serve(false)
		elif is_chop_press:
			_perform_player_serve(true)
	elif phase == Phase.PLAYING:
		if is_primary_press:
			swing_timer = 0.20
			chop_timer = 0.0
			renderer.player_paddle_lunge = 1.0
		elif is_chop_press:
			chop_timer = 0.24
			swing_timer = 0.0
			renderer.player_paddle_lunge = -0.75

func _process(delta: float) -> void:
	if paused:
		return

	_update_player_paddle(delta)
	_update_shake(delta)
	if swing_timer > 0.0:
		swing_timer = maxf(0.0, swing_timer - delta)
	if chop_timer > 0.0:
		chop_timer = maxf(0.0, chop_timer - delta)
	renderer.player_paddle_lunge = move_toward(renderer.player_paddle_lunge, 0.0, delta * 5.5)

	if phase == Phase.WAIT_SERVE:
		if server == "player":
			ball.pos = Vector3(
				clampf(renderer.player_paddle_pos.x, -0.60, 0.60),
				0.28 + sin(Time.get_ticks_msec() * 0.006) * 0.025,
				0.04
			)
		else:
			ball.pos = Vector3(
				clampf(renderer.ai_paddle_pos.x, -0.60, 0.60),
				0.28 + sin(Time.get_ticks_msec() * 0.006) * 0.025,
				2.70
			)
			phase_timer -= delta
			if phase_timer <= 0.0:
				_perform_ai_serve()
	elif phase == Phase.POINT_OVER:
		phase_timer -= delta
		if phase_timer <= 0.0:
			status_banner.visible = false
			_setup_serve()

	renderer.update_vfx(delta)

func _physics_process(delta: float) -> void:
	if paused or phase != Phase.PLAYING:
		return

	ball.step(delta)
	_check_player_hit()
	_update_ai(delta)
	_check_ai_hit()

func _update_player_paddle(dt: float) -> void:
	var mouse_pos := get_viewport().get_mouse_position()
	var world_pt := TableProjection.screen_to_plane_z(mouse_pos, -0.05)
	var target_x := clampf(world_pt.x, -1.05, 1.05)
	var target_y := clampf(world_pt.y, 0.08, 0.72)

	var new_xy := Vector2(target_x, target_y)
	if not _has_prev_paddle:
		_has_prev_paddle = true
		prev_paddle_xy = new_xy
		paddle_vel_smooth = Vector2.ZERO
		_paddle_idle_frames = 0
	elif dt > 0.0001:
		var inst_vel := (new_xy - prev_paddle_xy) / dt
		if inst_vel.length() > 14.0:
			inst_vel = inst_vel.normalized() * 14.0
		if inst_vel.length() < 0.25:
			_paddle_idle_frames += 1
			# Skip single-frame polling gaps, then decay rapidly when mouse actually stops
			if _paddle_idle_frames >= 2:
				paddle_vel_smooth = paddle_vel_smooth.lerp(Vector2.ZERO, clampf(dt * 32.0, 0.0, 1.0))
		else:
			_paddle_idle_frames = 0
			paddle_vel_smooth = paddle_vel_smooth.lerp(inst_vel, clampf(dt * 28.0, 0.0, 1.0))
	prev_paddle_xy = new_xy

	renderer.player_paddle_pos = Vector3(target_x, target_y, -0.05)
	renderer.player_paddle_vel = paddle_vel_smooth

func _update_shake(dt: float) -> void:
	if shake_amount > 0.0:
		shake_amount = maxf(0.0, shake_amount - dt * 28.0)
		renderer.shake_offset = Vector2(
			randf_range(-shake_amount, shake_amount),
			randf_range(-shake_amount, shake_amount)
		)
	else:
		renderer.shake_offset = Vector2.ZERO

func _perform_player_serve(force_chop: bool = false) -> void:
	prompt_lbl.visible = false
	phase = Phase.PLAYING
	current_rally = 1
	net_faulted = false
	swing_timer = 0.0
	chop_timer = 0.0
	ai_bounce_seen = false
	_update_hud()

	var pvel := renderer.player_paddle_vel
	var start := Vector3(clampf(renderer.player_paddle_pos.x, -0.58, 0.58), 0.28, 0.02)
	var spin_vec := Vector2.ZERO
	if absf(pvel.x) > 0.85:
		spin_vec.x = signf(pvel.x) * clampf((absf(pvel.x) - 0.85) * 0.72, 0.0, 2.8)

	var own_bounce_z := 0.54
	var far_z := 2.02
	var t1 := 0.142
	var s_type := "serve"
	if force_chop or pvel.y < -1.15:
		spin_vec.y = clampf(-1.35 + minf(pvel.y, 0.0) * 0.35, -2.2, -1.1)
		own_bounce_z = 0.48
		far_z = randf_range(1.66, 1.88)
		t1 = 0.156
		s_type = "backspin"
		renderer.player_paddle_lunge = -0.65
		renderer.add_popup(start, "CHOP SERVE!", Color("#c084fc"))
	elif pvel.y > 1.25:
		spin_vec.y = clampf(1.25 + pvel.y * 0.3, 1.1, 2.2)
		own_bounce_z = 0.58
		far_z = randf_range(2.18, 2.46)
		t1 = 0.130
		s_type = "topspin"
		renderer.player_paddle_lunge = 0.9
		renderer.add_popup(start, "TOPSPIN SERVE!", Color("#fbbf24"))
	elif absf(spin_vec.x) >= 1.1:
		s_type = "curve"
		renderer.add_popup(start, "CURVE SERVE!", Color("#38bdf8"))

	var aim_x := clampf(
		start.x * 0.25 + pvel.x * 0.14 + randf_range(-0.05, 0.05),
		-0.56,
		0.56
	)
	var vel := BallPhysics.solve_serve_velocity(start, own_bounce_z, aim_x, far_z, t1, spin_vec)
	ball.launch(start, vel, spin_vec, "player", false, absf(spin_vec.x) >= 1.1, true, s_type)
	renderer.player_swing_flash = 0.85
	renderer.add_sparks(start, Color(0.8, 0.95, 1.0), 8, 180.0)
	AudioManager.play("paddle_hit", 0.98, 1.06)
	_reset_ai_reaction()

func _perform_ai_serve() -> void:
	prompt_lbl.visible = false
	phase = Phase.PLAYING
	current_rally = 1
	net_faulted = false
	_update_hud()

	var profile := _get_ai_profile()
	var start := Vector3(randf_range(-0.42, 0.42), 0.28, 2.72)
	renderer.ai_paddle_pos = start + Vector3(0, 0, 0.12)
	var final_x := randf_range(-0.48, 0.48)
	var far_z := randf_range(0.58, 0.98)
	var own_bounce_z := 2.20
	var t1 := 0.145
	var spin_vec := Vector2.ZERO
	var s_type := "serve"

	var max_s_spin: float = profile["serve_spin"]
	if max_s_spin > 0.1:
		var boost_tag := str(_tour_stage.get("boost_tag", "")) if GameState.game_mode == GameState.GameMode.ARCADE_TOUR else ""
		var roll := randf()
		if boost_tag in ["curve", "phantom"] or (boost_tag != "chop" and boost_tag != "topspin" and roll < 0.38):
			var side_dir := -1.0 if randf() < 0.5 else 1.0
			spin_vec.x = side_dir * randf_range(max_s_spin * 0.65, max_s_spin)
			s_type = "curve"
		elif boost_tag == "topspin" or (boost_tag != "chop" and roll < 0.65):
			spin_vec.y = randf_range(0.9, max_s_spin)
			own_bounce_z = 2.15
			far_z = randf_range(0.42, 0.68)
			t1 = 0.132
			s_type = "topspin"
		elif boost_tag == "chop" or (roll < 0.84 and (GameState.difficulty == GameState.Difficulty.LEGEND or GameState.game_mode == GameState.GameMode.ARCADE_TOUR)):
			spin_vec.y = -randf_range(1.1, 1.7)
			own_bounce_z = 2.28
			far_z = randf_range(0.84, 1.08)
			t1 = 0.156
			s_type = "backspin"

	var vel := BallPhysics.solve_serve_velocity(start, own_bounce_z, final_x, far_z, t1, spin_vec)
	ball.launch(start, vel, spin_vec, "ai", false, absf(spin_vec.x) >= 1.1, true, s_type)
	renderer.ai_swing_flash = 0.85
	AudioManager.play("paddle_hit", 0.94, 1.02)

func _check_player_hit() -> void:
	if not ball.active or ball.last_hitter == "player" or ball.vel.z >= 0.0:
		return
	if not ball.bounced_on_target_side:
		return
	if ball.pos.z < -0.38 or ball.pos.z > 0.36:
		return

	var world_dist := Vector2(
		ball.pos.x - renderer.player_paddle_pos.x,
		ball.pos.y - renderer.player_paddle_pos.y
	).length()
	var ball_screen := TableProjection.project_point(ball.pos)
	var paddle_screen := TableProjection.project_point(renderer.player_paddle_pos)
	var screen_dist := ball_screen.distance_to(paddle_screen)

	var p_boost := str(GameState.get_paddle_theme().get("boost_tag", ""))
	var catch_r := 0.21 if p_boost == "control" else 0.195
	if world_dist <= catch_r or screen_dist <= 78.0:
		var pvel := renderer.player_paddle_vel
		var swing_speed := pvel.length()
		var active_swing := swing_timer > 0.0
		var active_chop := chop_timer > 0.0 or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)

		# Smash requires a high ball (above net) AND deliberate mouse swing (fast upward whip, or click + directed stroke)
		var high_ball := ball.pos.y >= 0.20
		var whip_smash := high_ball and ((pvel.y >= 2.6 and swing_speed >= 3.6) or (pvel.y >= 1.2 and swing_speed >= 5.2))
		var click_smash := active_swing and high_ball and swing_speed >= 2.0 and (pvel.y >= 0.35 or absf(pvel.x) < 3.0)
		var is_smash := (not active_chop) and (whip_smash or click_smash)
		var is_chop := active_chop or (not is_smash and pvel.y <= -1.45 and absf(pvel.x) < 3.0)

		var spin_vec := Vector2.ZERO
		if absf(pvel.x) >= 1.10:
			var side_excess := absf(pvel.x) - 1.00
			var side_mult := 0.55 if active_chop else 0.85
			spin_vec.x = signf(pvel.x) * clampf(side_excess * side_mult * (1.14 if p_boost == "curve" else 1.0), 0.0, 3.8)

		if is_smash:
			spin_vec.y = clampf(0.90 + maxf(pvel.y, 0.0) * 0.22, 0.9, 1.8)
		elif is_chop:
			spin_vec.y = clampf((-1.35 + minf(pvel.y, 0.0) * 0.35) * (1.14 if p_boost == "control" else 1.0), -2.8, -1.2)
		elif pvel.y >= 1.15:
			var top_raw := (pvel.y - 0.45) * 0.82 * (1.15 if p_boost == "topspin" else 1.0)
			spin_vec.y = clampf(top_raw, 0.0, 3.1)
		elif pvel.y <= -0.85:
			spin_vec.y = clampf((pvel.y + 0.55) * 0.55, -2.2, 0.0)

		# Incoming spin interactions: sidespin gently deflects aim unless countered; backspin pulls flat shots lower/shorter
		var incoming_side_deflect := clampf(ball.spin.x * 0.032, -0.10, 0.10)
		var incoming_backspin := maxf(-ball.spin.y, 0.0)

		var aim_x := clampf(
			renderer.player_paddle_pos.x * 0.26 + pvel.x * 0.14 + (ball.pos.x - renderer.player_paddle_pos.x) * 0.55 + incoming_side_deflect,
			-0.66,
			0.66
		)

		var aim_z := 2.12
		var flight := 0.45
		var min_clearance := 0.062
		var shot_type := "normal"
		var is_curve := absf(spin_vec.x) >= 1.15
		var is_topspin := spin_vec.y >= 0.85
		var is_spin := is_curve or is_topspin or is_chop

		if is_smash:
			aim_z = clampf(2.18 + maxf(pvel.y, 0.0) * 0.05 + (0.12 if active_swing else 0.0), 2.02, 2.58)
			flight = clampf(0.32 - (0.025 if active_swing else 0.0) - clampf((ball.pos.y - 0.21) * 0.08, 0.0, 0.03), 0.27, 0.35)
			if p_boost == "smash":
				flight = maxf(0.25, flight * 0.93)
			min_clearance = 0.028
			shot_type = "smash"
			smashes_hit += 1
			shake_amount = 7.5
			renderer.add_popup(ball.pos, "SMASH!", Color("#ff9f1c"))
			renderer.add_sparks(ball.pos, Color("#ff6b1a"), 18, 360.0)
			AudioManager.play("smash", 0.95, 1.08, 1.5)
		elif is_chop:
			aim_z = clampf(1.80 + pvel.y * 0.04 - (0.18 if active_chop else 0.0), 1.54, 1.98)
			flight = randf_range(0.49, 0.57)
			min_clearance = 0.056
			shot_type = "backspin"
			var label_txt := "DROP!" if aim_z < 1.76 else "SLICE!"
			renderer.add_popup(ball.pos, label_txt, Color("#c084fc"))
			renderer.add_sparks(ball.pos, Color("#c084fc"), 12, 210.0)
			AudioManager.play("paddle_hit", 1.05, 1.15)
		elif is_curve:
			aim_z = clampf(2.12 + pvel.y * 0.06 + (0.12 if active_swing else 0.0), 1.88, 2.54)
			flight = clampf(0.46 - (0.035 if active_swing else 0.0) - clampf(absf(spin_vec.x) * 0.010, 0.0, 0.04), 0.39, 0.49)
			min_clearance = 0.055
			shot_type = "curve"
			var curve_txt := "SUPER CURVE!" if absf(spin_vec.x) >= 2.2 else "CURVE!"
			renderer.add_popup(ball.pos, curve_txt, Color("#38bdf8"))
			renderer.add_sparks(ball.pos, Color("#38bdf8"), 14, 250.0)
			AudioManager.play("paddle_hit", 1.08, 1.20)
		elif is_topspin:
			aim_z = clampf(2.24 + spin_vec.y * 0.08 + (0.12 if active_swing else 0.0), 2.02, 2.58)
			flight = clampf(0.42 - spin_vec.y * 0.025 - (0.03 if active_swing else 0.0), 0.34, 0.44)
			min_clearance = 0.046
			shot_type = "topspin"
			renderer.add_popup(ball.pos, "TOPSPIN!", Color("#fbbf24"))
			renderer.add_sparks(ball.pos, Color("#fbbf24"), 12, 240.0)
			AudioManager.play("paddle_hit", 1.02, 1.12)
		else:
			aim_z = clampf(2.08 + pvel.y * 0.06 + (0.18 if active_swing else 0.0), 1.84, 2.50)
			flight = clampf(0.46 - (0.06 if active_swing else 0.0) - clampf(swing_speed * 0.010, 0.0, 0.04), 0.37, 0.49)
			if active_swing:
				renderer.add_popup(ball.pos, "DRIVE!", Color("#e2e8f0"))
			renderer.add_sparks(ball.pos, Color("#f8fafc"), 8, 190.0)
			AudioManager.play("paddle_hit", 0.95, 1.05)

		# Heavy incoming backspin pulls flat, non-lifted returns shorter and lower over the net
		if incoming_backspin > 1.0 and not is_smash and not is_chop and pvel.y < 0.35:
			min_clearance = maxf(0.022, min_clearance - 0.024)
			aim_z = maxf(1.72, aim_z - 0.14)

		var target := Vector3(aim_x, BallPhysics.BALL_RADIUS, aim_z)
		var launch_pos := ball.pos
		var vel := BallPhysics.solve_arc_velocity(launch_pos, target, flight, spin_vec, min_clearance)
		ball.launch(launch_pos, vel, spin_vec, "player", is_smash, is_spin, false, shot_type)
		swing_timer = 0.0
		chop_timer = 0.0
		ai_bounce_seen = false
		renderer.player_swing_flash = 1.0
		current_rally += 1
		max_rally = maxi(max_rally, current_rally)
		_update_hud()
		_reset_ai_reaction()

func _get_ai_profile() -> Dictionary:
	if GameState.game_mode == GameState.GameMode.ARCADE_TOUR:
		if _tour_stage.is_empty():
			_tour_stage = GameState.get_current_arcade_stage()
		return _tour_stage["ai"]

	match GameState.difficulty:
		GameState.Difficulty.ROOKIE:
			return {
				"max_speed": 1.95,
				"accel": 8.0,
				"reaction": 0.18,
				"error_max": 0.17,
				"curve_read": 0.20,
				"hit_radius": 0.148,
				"smash_chance": 0.04,
				"spin_chance": 0.10,
				"smart_aim": 0.10,
				"error_pressure_thresh": 0.32,
				"error_rate": 0.14,
				"lob_rate": 0.32,
				"serve_spin": 0.0,
			}
		GameState.Difficulty.LEGEND:
			return {
				"max_speed": 3.55,
				"accel": 16.0,
				"reaction": 0.085,
				"error_max": 0.048,
				"curve_read": 0.68,
				"hit_radius": 0.155,
				"smash_chance": 0.34,
				"spin_chance": 0.62,
				"smart_aim": 0.78,
				"error_pressure_thresh": 0.54,
				"error_rate": 0.14,
				"lob_rate": 0.28,
				"serve_spin": 1.95,
			}
		_:
			return {
				"max_speed": 2.75,
				"accel": 12.0,
				"reaction": 0.115,
				"error_max": 0.068,
				"curve_read": 0.45,
				"hit_radius": 0.155,
				"smash_chance": 0.16,
				"spin_chance": 0.34,
				"smart_aim": 0.45,
				"error_pressure_thresh": 0.48,
				"error_rate": 0.14,
				"lob_rate": 0.28,
				"serve_spin": 0.95,
			}

func _reset_ai_reaction() -> void:
	var profile := _get_ai_profile()
	ai_reaction_timer = float(profile["reaction"])
	var err: float = profile["error_max"]
	# Scale error up when the incoming shot carries heavy curve or backspin
	var spin_confusion := clampf(absf(ball.spin.x) * 0.015 + maxf(-ball.spin.y, 0.0) * 0.012, 0.0, 0.055)
	var total_err := err + spin_confusion * (1.0 - float(profile["curve_read"]))
	ai_error_offset = Vector2(randf_range(-total_err, total_err), randf_range(-total_err * 0.5, total_err * 0.5))

func _update_ai(dt: float) -> void:
	var profile := _get_ai_profile()
	var max_speed: float = profile["max_speed"]
	var accel: float = profile["accel"]
	var cur_z: float = renderer.ai_paddle_pos.z

	if ball.active and ball.vel.z > 0.0:
		if ai_reaction_timer > 0.0:
			ai_reaction_timer -= dt
		else:
			# Estimate whether this ball is short (will bounce before baseline z=2.74) and step forward in Z to meet it
			var desired_z := 2.84
			if ball.bounced_on_target_side:
				var t_fall := maxf((ball.vel.y + sqrt(maxf(ball.vel.y * ball.vel.y + 2.0 * absf(BallPhysics.GRAVITY) * maxf(ball.pos.y - BallPhysics.BALL_RADIUS, 0.0), 0.0))) / absf(BallPhysics.GRAVITY), 0.08)
				var pred_second_z := ball.pos.z + ball.vel.z * t_fall * 0.88
				if pred_second_z < 2.82:
					desired_z = clampf(pred_second_z - 0.12, 1.85, 2.84)
			elif ball.shot_type == "backspin" or ball.vel.z < 3.8:
				desired_z = 2.38
			ai_target_z = desired_z

			var time_to_ai := clampf((cur_z - ball.pos.z) / maxf(ball.vel.z, 0.6), 0.0, 0.85)
			var curve_read: float = profile["curve_read"]
			var magnus_factor := curve_read if not ball.bounced_on_target_side else lerpf(curve_read, 1.0, 0.6)
			var curve_dx := 0.5 * ball.spin.x * BallPhysics.MAGNUS_SIDE * ball.vel.z * time_to_ai * time_to_ai * magnus_factor
			var pred_x := ball.pos.x + ball.vel.x * time_to_ai + curve_dx + ai_error_offset.x
			var pred_y := clampf(ball.pos.y + ball.vel.y * minf(time_to_ai, 0.14) * 0.4 + 0.04 + ai_error_offset.y, 0.14, 0.60)
			ai_target_xy = Vector2(clampf(pred_x, -0.98, 0.98), pred_y)
	else:
		ai_target_xy = Vector2(0.0, 0.28)
		ai_target_z = 2.84

	var cur_xy := Vector2(renderer.ai_paddle_pos.x, renderer.ai_paddle_pos.y)
	var to_target := ai_target_xy - cur_xy
	var desired_vel := Vector2.ZERO
	if to_target.length() > 0.002:
		var stop_dist := (max_speed * max_speed) / (2.0 * maxf(accel, 0.1))
		var target_spd := max_speed
		if to_target.length() < stop_dist:
			target_spd = max_speed * clampf(to_target.length() / maxf(stop_dist, 0.01), 0.15, 1.0)
		desired_vel = to_target.normalized() * target_spd
	ai_vel = ai_vel.move_toward(desired_vel, accel * dt)
	var next_xy := cur_xy + ai_vel * dt
	# Prevent overshooting very close targets
	if (next_xy - cur_xy).length() > to_target.length() and to_target.length() < 0.04:
		next_xy = ai_target_xy
	var next_z := move_toward(cur_z, ai_target_z, max_speed * 0.72 * dt)
	renderer.ai_paddle_vel = ai_vel
	ai_prev_xy = next_xy
	renderer.ai_paddle_pos = Vector3(next_xy.x, next_xy.y, next_z)

func _check_ai_hit() -> void:
	if not ball.active or ball.last_hitter == "ai" or ball.vel.z <= 0.0:
		return
	if absf(ball.pos.z - renderer.ai_paddle_pos.z) > 0.24:
		return
	if not ball.bounced_on_target_side:
		return

	var profile := _get_ai_profile()
	var hit_radius: float = profile["hit_radius"]
	var dist := Vector2(
		ball.pos.x - renderer.ai_paddle_pos.x,
		ball.pos.y - renderer.ai_paddle_pos.y
	).length()

	if dist <= hit_radius:
		var speed_ratio := clampf(renderer.ai_paddle_vel.length() / maxf(float(profile["max_speed"]), 0.1), 0.0, 1.0)
		var stretch_ratio := clampf(dist / hit_radius, 0.0, 1.0)
		var incoming_spin := clampf(absf(ball.spin.x) * 0.18 + maxf(-ball.spin.y, 0.0) * 0.25, 0.0, 1.0)
		var ball_speed_factor := clampf((ball.vel.length() - 5.2) / 4.2, 0.0, 1.0)
		var pressure := clampf(speed_ratio * 0.40 + stretch_ratio * 0.30 + incoming_spin * 0.20 + ball_speed_factor * 0.18, 0.0, 1.0)

		var pressure_thresh: float = profile["error_pressure_thresh"]
		var is_pressured := pressure >= pressure_thresh
		var do_error := is_pressured and (randf() < float(profile["error_rate"]))
		var do_lob := (not do_error) and is_pressured and (randf() < float(profile["lob_rate"]))

		var smash_chance: float = profile["smash_chance"]
		if is_pressured:
			smash_chance *= 0.25
		var ai_smash := (not do_error) and (not do_lob) and (randf() < smash_chance) and ball.pos.y > 0.21

		# Smart placement biases toward the open half away from player's current paddle X
		var aim_x := randf_range(-0.58, 0.58)
		if not do_error and randf() < float(profile["smart_aim"]):
			var open_sign := -1.0 if renderer.player_paddle_pos.x >= 0.0 else 1.0
			aim_x = open_sign * randf_range(0.32, 0.64)

		var aim_z := randf_range(0.42, 0.96)
		var flight := randf_range(0.45, 0.55)
		var min_clearance := 0.072
		var spin_vec := Vector2.ZERO
		var shot_type := "normal"

		var boost_tag := str(_tour_stage.get("boost_tag", "")) if GameState.game_mode == GameState.GameMode.ARCADE_TOUR else ""
		var high_speed_ai := (GameState.game_mode == GameState.GameMode.CLASSIC and GameState.difficulty == GameState.Difficulty.LEGEND) or (GameState.game_mode == GameState.GameMode.ARCADE_TOUR and int(_tour_stage.get("level", 1)) >= 8)

		if do_error:
			# Pressured mistake: either sail long/wide or clip net on heavy backspin
			if ball.spin.y < -1.0 and randf() < 0.5:
				aim_z = 1.28
				min_clearance = -0.025
				flight = 0.42
			else:
				aim_x = (-1.0 if aim_x < 0.0 else 1.0) * randf_range(0.84, 0.96)
				aim_z = randf_range(-0.18, 0.45)
				flight = 0.46
			renderer.add_sparks(ball.pos, Color("#94a3b8"), 8, 160.0)
			AudioManager.play("paddle_hit", 0.85, 0.95)
		elif do_lob:
			# High defensive lob when stretched, giving the player a smash chance
			aim_x = randf_range(-0.38, 0.38)
			aim_z = randf_range(0.70, 1.05)
			flight = randf_range(0.60, 0.68)
			min_clearance = 0.16
			spin_vec.y = -0.7
			shot_type = "backspin"
			renderer.add_sparks(ball.pos, Color("#c084fc"), 8, 170.0)
			AudioManager.play("paddle_hit", 0.88, 0.98)
		elif ai_smash:
			if boost_tag == "smash":
				flight = randf_range(0.27, 0.32)
			else:
				flight = randf_range(0.28, 0.33) if high_speed_ai else randf_range(0.33, 0.39)
			aim_z = randf_range(0.22, 0.62)
			min_clearance = 0.032
			spin_vec.y = 1.25
			shot_type = "smash"
			renderer.add_sparks(ball.pos, Color("#ff6b1a"), 12, 260.0)
			AudioManager.play("smash", 0.9, 1.02, -1.0)
		else:
			if boost_tag == "lob" and randf() < 0.45:
				flight = randf_range(0.56, 0.64)
				min_clearance = 0.14
				aim_z = randf_range(0.62, 0.96)
			elif randf() < float(profile["spin_chance"]):
				var s_roll := randf()
				var use_curve := s_roll < 0.46
				var use_top := s_roll >= 0.46 and s_roll < 0.78
				if boost_tag in ["curve", "phantom"]:
					use_curve = s_roll < 0.80
					use_top = not use_curve
				elif boost_tag == "chop":
					use_curve = s_roll < 0.15
					use_top = false
				elif boost_tag == "topspin":
					use_curve = s_roll < 0.18
					use_top = not use_curve
				elif boost_tag == "mix":
					use_curve = s_roll < 0.45
					use_top = s_roll >= 0.80

				if use_curve:
					var curve_mag := 3.2 if boost_tag == "phantom" else (2.95 if high_speed_ai else 2.2)
					spin_vec.x = (-1.0 if randf() < 0.5 else 1.0) * randf_range(1.25, curve_mag)
					shot_type = "curve"
				elif use_top:
					var top_max := 2.65 if boost_tag == "topspin" else 2.3
					spin_vec.y = randf_range(1.3, top_max)
					flight = randf_range(0.35, 0.42) if (high_speed_ai or boost_tag == "topspin") else randf_range(0.40, 0.47)
					aim_z = randf_range(0.16, 0.52)
					min_clearance = 0.044
					shot_type = "topspin"
				else:
					var chop_max := 2.25 if boost_tag == "chop" else 1.8
					spin_vec.y = -randf_range(1.2, chop_max)
					flight = randf_range(0.49, 0.56)
					aim_z = randf_range(0.44, 0.78)
					shot_type = "backspin"
			renderer.add_sparks(ball.pos, Color("#60a5fa"), 8, 180.0)
			AudioManager.play("paddle_hit", 0.9, 1.0)

		var target := Vector3(aim_x, BallPhysics.BALL_RADIUS, aim_z)
		var vel := BallPhysics.solve_arc_velocity(ball.pos, target, flight, spin_vec, min_clearance)
		ball.launch(ball.pos, vel, spin_vec, "ai", ai_smash, absf(spin_vec.x) >= 1.1 or absf(spin_vec.y) >= 1.1, false, shot_type)
		renderer.ai_swing_flash = 1.0
		current_rally += 1
		max_rally = maxi(max_rally, current_rally)
		_update_hud()

func _on_ball_bounced_table(world_pos: Vector3, on_ai_side: bool) -> void:
	AudioManager.play("table_bounce", 0.94, 1.06)
	renderer.add_ripple(world_pos)

	# Let AI react briefly to strong curve/backspin bounce kick on its side
	if on_ai_side and ball.last_hitter == "player" and not ai_bounce_seen:
		ai_bounce_seen = true
		if absf(ball.spin.x) >= 1.2 or ball.spin.y <= -1.1:
			var profile := _get_ai_profile()
			ai_reaction_timer = maxf(ai_reaction_timer, float(profile["reaction"]) * 0.75)

	# Check invalid own-side bounces and double-bounce points
	if ball.last_hitter == "player":
		if not on_ai_side:
			if ball.is_serve and ball.bounces_player_side == 1 and not net_faulted:
				return # Valid serve first bounce on own half
			ball.active = false
			_award_point("ai", "NET FAULT!" if net_faulted else "FAULT!")
			return
		if ball.bounces_ai_side >= 2:
			ball.active = false
			_award_point("player", "ACE!" if current_rally <= 2 else "POINT!")
	elif ball.last_hitter == "ai":
		if on_ai_side:
			if ball.is_serve and ball.bounces_ai_side == 1 and not net_faulted:
				return # Valid AI serve first bounce
			ball.active = false
			_award_point("player", "OPPONENT NET!" if net_faulted else "OPPONENT FAULT!")
			return
		if ball.bounces_player_side >= 2:
			ball.active = false
			_award_point("ai", "DOUBLE BOUNCE")

func _on_ball_hit_net(world_pos: Vector3, clipped_top: bool) -> void:
	AudioManager.play("net_hit", 0.92, 1.08)
	renderer.net_ripple = 1.0 if not clipped_top else 0.55
	renderer.net_ripple_x = world_pos.x
	renderer.add_sparks(world_pos, Color("#cbd5e1"), 6, 120.0)
	if not clipped_top:
		net_faulted = true

func _on_ball_oob(_reason: String) -> void:
	if phase != Phase.PLAYING:
		return
	if ball.last_hitter == "player":
		if ball.bounced_on_target_side:
			_award_point("player", "WINNER!")
		else:
			_award_point("ai", "NET!" if net_faulted else "OUT!")
	else:
		if ball.bounced_on_target_side:
			_award_point("ai", "MISSED!")
		else:
			_award_point("player", "OPPONENT NET!" if net_faulted else "OPPONENT OUT!")

func _award_point(winner: String, reason_text: String) -> void:
	if phase != Phase.PLAYING:
		return
	phase = Phase.POINT_OVER
	phase_timer = 1.15
	prompt_lbl.visible = false

	if winner == "player":
		player_score += 1
		status_banner.text = reason_text
		status_banner.modulate = Color("#4ade80")
	else:
		ai_score += 1
		status_banner.text = reason_text
		status_banner.modulate = Color("#f87171")

	status_banner.visible = true
	total_points_played += 1

	# Alternate serve every 2 points, or every 1 point at deuce
	var deuce_at := _target_win_score - 1
	if player_score >= deuce_at and ai_score >= deuce_at:
		server = "ai" if server == "player" else "player"
	elif total_points_played % 2 == 0:
		server = "ai" if server == "player" else "player"

	_update_hud()

	var match_over := (player_score >= _target_win_score or ai_score >= _target_win_score) and absf(player_score - ai_score) >= 2
	if winner == "player":
		if not match_over:
			AudioManager.play("score_win", 0.97, 1.03)
	else:
		AudioManager.play("score_lose", 0.97, 1.03)

	if match_over:
		_finish_match(player_score > ai_score)

func _finish_match(player_won: bool) -> void:
	phase = Phase.MATCH_OVER
	status_banner.visible = false
	prompt_lbl.visible = false
	match_over_overlay.visible = true

	if GameState.game_mode == GameState.GameMode.ARCADE_TOUR:
		var lvl := int(_tour_stage.get("level", GameState.arcade_level))
		if player_won:
			GameState.total_wins += 1
			_tour_won_stage = true
			AudioManager.play("match_win", 0.99, 1.01)
			if lvl < ArcadeLevels.MAX_LEVEL:
				GameState.arcade_unlocked_level = maxi(GameState.arcade_unlocked_level, lvl + 1)
				GameState.save_stats()
				var next_st := ArcadeLevels.get_level(lvl + 1)
				match_title_lbl.text = "STAGE %d CLEARED!" % lvl
				match_title_lbl.modulate = Color("#4ade80")
				match_stats_lbl.text = "Score: %d - %d vs %s\nMax Rally: %d • Smashes: %d\nNext: LVL %d — %s (%s)" % [
					player_score, ai_score, _tour_stage["name"], max_rally, smashes_hit, lvl + 1, next_st["name"], next_st["boost_name"]
				]
				play_again_btn.text = "NEXT STAGE (LVL %d)" % (lvl + 1)
			else:
				GameState.arcade_clears += 1
				GameState.save_stats()
				match_title_lbl.text = "ARCADE CHAMPION!"
				match_title_lbl.modulate = Color("#fde047")
				match_stats_lbl.text = "ALL 10 STAGES CLEARED!\nFinal vs %s: %d - %d\nMax Rally: %d • Smashes: %d" % [
					_tour_stage["name"], player_score, ai_score, max_rally, smashes_hit
				]
				play_again_btn.text = "REPLAY TOUR (LVL 1)"
		else:
			_tour_won_stage = false
			match_title_lbl.text = "DEFEATED BY %s" % _tour_stage["name"]
			match_title_lbl.modulate = Color("#f87171")
			match_stats_lbl.text = "Stage %d/10 (%s)\nScore: %d - %d (First to %d)\nMax Rally: %d • Smashes: %d" % [
				lvl, _tour_stage["arena_name"], player_score, ai_score, _target_win_score, max_rally, smashes_hit
			]
			play_again_btn.text = "RETRY STAGE %d" % lvl
	else:
		if player_won:
			GameState.total_wins += 1
			GameState.save_stats()
			match_title_lbl.text = "YOU WIN!"
			match_title_lbl.modulate = Color("#4ade80")
			AudioManager.play("match_win", 0.99, 1.01)
		else:
			match_title_lbl.text = "DEFEAT"
			match_title_lbl.modulate = Color("#f87171")
		match_stats_lbl.text = "Final Score: %d - %d\nDifficulty: %s\nMax Rally: %d\nSmashes Hit: %d" % [
			player_score, ai_score, GameState.get_difficulty_name(), max_rally, smashes_hit
		]

func _update_hud() -> void:
	player_score_lbl.text = str(player_score)
	ai_score_lbl.text = str(ai_score)
	player_serve_dot.visible = (server == "player")
	ai_serve_dot.visible = (server == "ai")
	rally_lbl.text = "RALLY: %d" % current_rally

func _toggle_pause() -> void:
	paused = not paused
	pause_overlay.visible = paused
	AudioManager.play("ui_click")

func _update_sound_button() -> void:
	sound_btn.text = "SFX: ON" if GameState.sound_enabled else "SFX: OFF"

func _on_sound_button_pressed() -> void:
	GameState.sound_enabled = not GameState.sound_enabled
	GameState.save_stats()
	_update_sound_button()
	AudioManager.play("ui_click")

func _on_resume_button_pressed() -> void:
	_toggle_pause()

func _on_restart_button_pressed() -> void:
	AudioManager.play("ui_click")
	_start_new_match()

func _on_play_again_button_pressed() -> void:
	AudioManager.play("ui_click")
	if GameState.game_mode == GameState.GameMode.ARCADE_TOUR and _tour_won_stage:
		if GameState.arcade_level < ArcadeLevels.MAX_LEVEL:
			GameState.arcade_level += 1
		else:
			GameState.arcade_level = 1
		GameState.save_stats()
	_start_new_match()

func _on_menu_button_pressed() -> void:
	AudioManager.play("ui_click")
	get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")
