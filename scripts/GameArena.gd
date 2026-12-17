extends Node2D

enum Phase { WAIT_SERVE, PLAYING, POINT_OVER, MATCH_OVER }

@onready var renderer: ArenaRenderer = $ArenaRenderer
@onready var player_name_lbl: Label = $HUD/TopBar/PlayerBox/NameLabel
@onready var ai_name_lbl: Label = $HUD/TopBar/AIBox/NameLabel
@onready var player_score_lbl: Label = $HUD/TopBar/PlayerBox/ScoreLabel
@onready var ai_score_lbl: Label = $HUD/TopBar/AIBox/ScoreLabel
@onready var player_serve_dot: ColorRect = $HUD/TopBar/PlayerBox/ServeDot
@onready var ai_serve_dot: ColorRect = $HUD/TopBar/AIBox/ServeDot
@onready var mode_badge_lbl: Label = $HUD/TopBar/CenterBox/ModeBadge
@onready var rally_lbl: Label = $HUD/TopBar/CenterBox/RallyLabel
@onready var prompt_lbl: Label = $HUD/PromptLabel
@onready var status_banner: Label = $HUD/StatusBanner
@onready var net_notice_lbl: Label = $HUD/NetNoticeLabel
@onready var pause_overlay: Control = $HUD/PauseOverlay
@onready var pause_title_lbl: Label = $HUD/PauseOverlay/Panel/VBox/Title
@onready var pause_restart_btn: Button = $HUD/PauseOverlay/Panel/VBox/RestartBtn
@onready var pause_menu_btn: Button = $HUD/PauseOverlay/Panel/VBox/MenuBtn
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
var arcade_lives: int = 3
var arcade_points: int = 0
var current_rally: int = 0
var max_rally: int = 0
var smashes_hit: int = 0
var server: String = "player" # "player" or "ai"
var total_points_played: int = 0
var phase_timer: float = 0.0
var shake_amount: float = 0.0
var net_faulted: bool = false

# Player paddle tracking
var prev_paddle_xy: Vector2 = Vector2.ZERO
var paddle_vel_smooth: Vector2 = Vector2.ZERO

# AI state
var ai_target_xy: Vector2 = Vector2(0.0, 0.28)
var ai_reaction_timer: float = 0.0
var ai_error_offset: Vector2 = Vector2.ZERO
var ai_prev_xy: Vector2 = Vector2(0.0, 0.28)

# Online state
var _shot_seq: int = 0
var _miss_sent_for_seq: int = -1
var _remote_shot_seq: int = 0
var _awaiting_remote_shot: bool = false
var _remote_paddle_target: Vector3 = Vector3(0.0, 0.28, 2.84)
var _remote_paddle_vel_target: Vector2 = Vector2.ZERO
var _opponent_left_room: bool = false
var _rematch_voted: bool = false
var _online_signals_connected: bool = false
var _net_notice_timer: float = 0.0

func _is_online() -> bool:
	return GameState.game_mode == GameState.GameMode.ONLINE_1V1

func _ready() -> void:
	ball = BallPhysics.new()
	ball.bounced_table.connect(_on_ball_bounced_table)
	ball.hit_net.connect(_on_ball_hit_net)
	ball.out_of_bounds.connect(_on_ball_oob)
	renderer.ball = ball

	pause_overlay.visible = false
	match_over_overlay.visible = false
	status_banner.visible = false
	net_notice_lbl.visible = false
	_update_sound_button()

	if _is_online():
		_connect_online_signals()

	_start_new_match()

func _exit_tree() -> void:
	_disconnect_online_signals()

func _connect_online_signals() -> void:
	if _online_signals_connected:
		return
	_online_signals_connected = true
	NetworkManager.opponent_pose_received.connect(_on_online_opp_pose)
	NetworkManager.shot_received.connect(_on_online_shot_received)
	NetworkManager.point_over_received.connect(_on_online_point_over)
	NetworkManager.match_over_received.connect(_on_online_match_over)
	NetworkManager.opponent_disconnected.connect(_on_online_opp_disconnected)
	NetworkManager.opponent_reconnected.connect(_on_online_opp_reconnected)
	NetworkManager.opponent_left.connect(_on_online_opp_left)
	NetworkManager.rematch_status_received.connect(_on_online_rematch_status)
	NetworkManager.rematch_started.connect(_on_online_rematch_started)
	NetworkManager.ping_updated.connect(_on_online_ping_updated)
	NetworkManager.match_started.connect(_on_online_match_reconnected)
	NetworkManager.error_received.connect(_on_online_error)
	NetworkManager.connection_closed.connect(_on_online_connection_closed)

func _disconnect_online_signals() -> void:
	if not _online_signals_connected:
		return
	_online_signals_connected = false
	if NetworkManager.opponent_pose_received.is_connected(_on_online_opp_pose):
		NetworkManager.opponent_pose_received.disconnect(_on_online_opp_pose)
	if NetworkManager.shot_received.is_connected(_on_online_shot_received):
		NetworkManager.shot_received.disconnect(_on_online_shot_received)
	if NetworkManager.point_over_received.is_connected(_on_online_point_over):
		NetworkManager.point_over_received.disconnect(_on_online_point_over)
	if NetworkManager.match_over_received.is_connected(_on_online_match_over):
		NetworkManager.match_over_received.disconnect(_on_online_match_over)
	if NetworkManager.opponent_disconnected.is_connected(_on_online_opp_disconnected):
		NetworkManager.opponent_disconnected.disconnect(_on_online_opp_disconnected)
	if NetworkManager.opponent_reconnected.is_connected(_on_online_opp_reconnected):
		NetworkManager.opponent_reconnected.disconnect(_on_online_opp_reconnected)
	if NetworkManager.opponent_left.is_connected(_on_online_opp_left):
		NetworkManager.opponent_left.disconnect(_on_online_opp_left)
	if NetworkManager.rematch_status_received.is_connected(_on_online_rematch_status):
		NetworkManager.rematch_status_received.disconnect(_on_online_rematch_status)
	if NetworkManager.rematch_started.is_connected(_on_online_rematch_started):
		NetworkManager.rematch_started.disconnect(_on_online_rematch_started)
	if NetworkManager.ping_updated.is_connected(_on_online_ping_updated):
		NetworkManager.ping_updated.disconnect(_on_online_ping_updated)
	if NetworkManager.match_started.is_connected(_on_online_match_reconnected):
		NetworkManager.match_started.disconnect(_on_online_match_reconnected)
	if NetworkManager.error_received.is_connected(_on_online_error):
		NetworkManager.error_received.disconnect(_on_online_error)
	if NetworkManager.connection_closed.is_connected(_on_online_connection_closed):
		NetworkManager.connection_closed.disconnect(_on_online_connection_closed)

func _start_new_match() -> void:
	player_score = 0
	ai_score = 0
	arcade_lives = 3
	arcade_points = 0
	current_rally = 0
	max_rally = 0
	smashes_hit = 0
	total_points_played = 0
	server = "player"
	paused = false
	_shot_seq = 0
	_miss_sent_for_seq = -1
	_remote_shot_seq = 0
	_awaiting_remote_shot = false
	_opponent_left_room = false
	_rematch_voted = false
	_remote_paddle_target = Vector3(0.0, 0.28, 2.84)
	_remote_paddle_vel_target = Vector2.ZERO

	pause_overlay.visible = false
	match_over_overlay.visible = false
	status_banner.visible = false
	net_notice_lbl.visible = false

	if _is_online():
		var my_seat := NetworkManager.local_seat
		player_score = NetworkManager.initial_scores[my_seat]
		ai_score = NetworkManager.initial_scores[1 - my_seat]
		server = "player" if NetworkManager.initial_server_seat == my_seat else "ai"
		player_name_lbl.text = GameState.nickname
		ai_name_lbl.text = NetworkManager.opponent_name
		renderer.opponent_paddle_theme = GameState.get_paddle_theme_by_idx(NetworkManager.opponent_paddle_idx)
		renderer.arcade_target_active = false
		mode_badge_lbl.text = "ONLINE 1V1  •  %dms" % NetworkManager.ping_ms
		pause_title_lbl.text = "MATCH MENU"
		pause_restart_btn.visible = false
		pause_menu_btn.text = "FORFEIT & LEAVE"
		play_again_btn.text = "REMATCH"
		play_again_btn.disabled = false
	elif GameState.game_mode == GameState.GameMode.ARCADE_RALLY:
		player_name_lbl.text = "YOU"
		ai_name_lbl.text = "OPPONENT"
		renderer.opponent_paddle_theme = {}
		mode_badge_lbl.text = "ARCADE RALLY  •  LIVES: 3"
		renderer.arcade_target_active = true
		pause_title_lbl.text = "PAUSED"
		pause_restart_btn.visible = true
		pause_menu_btn.text = "MAIN MENU"
		play_again_btn.text = "PLAY AGAIN"
		play_again_btn.disabled = false
		_randomize_arcade_target()
	else:
		player_name_lbl.text = "YOU"
		ai_name_lbl.text = "OPPONENT"
		renderer.opponent_paddle_theme = {}
		mode_badge_lbl.text = "CLASSIC TO 11  •  " + GameState.get_difficulty_name()
		renderer.arcade_target_active = false
		pause_title_lbl.text = "PAUSED"
		pause_restart_btn.visible = true
		pause_menu_btn.text = "MAIN MENU"
		play_again_btn.text = "PLAY AGAIN"
		play_again_btn.disabled = false

	_update_hud()
	_setup_serve()

func _randomize_arcade_target() -> void:
	renderer.arcade_target_pos = Vector3(
		randf_range(-0.48, 0.48),
		0.004,
		randf_range(1.75, 2.45)
	)

func _setup_serve() -> void:
	phase = Phase.WAIT_SERVE
	current_rally = 0
	net_faulted = false
	_awaiting_remote_shot = false
	phase_timer = 0.85 if (server == "ai" and not _is_online()) else 0.0
	ball.reset_to(Vector3(0.0, 0.28, 0.06 if server == "player" else 2.68))
	if not _is_online():
		renderer.ai_paddle_pos = Vector3(0.0, 0.28, 2.84)
	ai_target_xy = Vector2(0.0, 0.28)
	_update_hud()

	if server == "player":
		prompt_lbl.text = "CLICK OR PRESS SPACE TO SERVE"
		prompt_lbl.visible = true
	else:
		prompt_lbl.text = ("WAITING FOR %s TO SERVE..." % NetworkManager.opponent_name.to_upper()) if _is_online() else "OPPONENT SERVING..."
		prompt_lbl.visible = true

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if phase != Phase.MATCH_OVER:
			_toggle_pause()
		return

	if paused or phase == Phase.MATCH_OVER:
		return

	if phase == Phase.WAIT_SERVE and server == "player":
		var is_serve_press := event.is_action_pressed("ui_accept")
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			is_serve_press = true
		if is_serve_press:
			_perform_player_serve()

func _process(delta: float) -> void:
	if paused and not _is_online():
		return

	if not paused:
		_update_player_paddle(delta)
	_update_shake(delta)

	if _is_online():
		_update_remote_paddle_interp(delta)
		if phase != Phase.MATCH_OVER:
			NetworkManager.send_pose(renderer.player_paddle_pos, renderer.player_paddle_vel)
		if _net_notice_timer > 0.0:
			_net_notice_timer -= delta
			if _net_notice_timer <= 0.0:
				net_notice_lbl.visible = false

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
			if not _is_online():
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
	if (paused and not _is_online()) or phase != Phase.PLAYING:
		return

	ball.step(delta)
	_check_player_hit()
	if _is_online():
		if ball.active and ball.last_hitter == "player" and ball.bounced_on_target_side and ball.pos.z > 2.95 and _awaiting_remote_shot:
			# Wait cleanly near opponent's paddle plane for incoming shot_relay or server point_over
			ball.pos.z = 2.95
			ball.active = false
	else:
		_update_ai(delta)
		_check_ai_hit()

func _update_player_paddle(dt: float) -> void:
	var mouse_pos := get_viewport().get_mouse_position()
	var world_pt := TableProjection.screen_to_plane_z(mouse_pos, -0.05)
	var target_x := clampf(world_pt.x, -1.05, 1.05)
	var target_y := clampf(world_pt.y, 0.08, 0.72)

	var new_xy := Vector2(target_x, target_y)
	if dt > 0.0001:
		var inst_vel := (new_xy - prev_paddle_xy) / dt
		if inst_vel.length() > 14.0:
			inst_vel = inst_vel.normalized() * 14.0
		paddle_vel_smooth = paddle_vel_smooth.lerp(inst_vel, clampf(dt * 18.0, 0.0, 1.0))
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

func _perform_player_serve() -> void:
	prompt_lbl.visible = false
	phase = Phase.PLAYING
	current_rally = 1
	net_faulted = false
	_update_hud()

	var start := Vector3(clampf(renderer.player_paddle_pos.x, -0.56, 0.56), 0.28, 0.02)
	var final_x := randf_range(-0.46, 0.46)
	var vel := _compute_serve_vel(start, 0.55, final_x, 0.145)
	ball.launch(start, vel, Vector2.ZERO, "player", false, false, true)
	renderer.player_swing_flash = 0.85
	renderer.add_sparks(start, Color(0.8, 0.95, 1.0), 8, 180.0)
	AudioManager.play("paddle_hit", 0.98, 1.06)
	if _is_online():
		_shot_seq += 1
		_awaiting_remote_shot = true
		NetworkManager.send_pose(renderer.player_paddle_pos, renderer.player_paddle_vel, true)
		NetworkManager.send_shot(_shot_seq, start, vel, Vector2.ZERO, false, false, true)
	else:
		_reset_ai_reaction()

func _perform_ai_serve() -> void:
	prompt_lbl.visible = false
	phase = Phase.PLAYING
	current_rally = 1
	net_faulted = false
	_update_hud()

	var start := Vector3(randf_range(-0.38, 0.38), 0.28, 2.72)
	renderer.ai_paddle_pos = start + Vector3(0, 0, 0.12)
	var final_x := randf_range(-0.42, 0.42)
	var vel := _compute_serve_vel(start, 2.19, final_x, 0.145)
	ball.launch(start, vel, Vector2.ZERO, "ai", false, false, true)
	renderer.ai_swing_flash = 0.85
	AudioManager.play("paddle_hit", 0.94, 1.02)

func _compute_serve_vel(start: Vector3, bounce_z: float, final_target_x: float, time_to_bounce: float) -> Vector3:
	var t1 := maxf(time_to_bounce, 0.1)
	var g := BallPhysics.GRAVITY
	var vz := (bounce_z - start.z) / t1
	var vy0 := (BallPhysics.BALL_RADIUS - start.y - 0.5 * g * t1 * t1) / t1
	var vy_in := vy0 + g * t1
	var vy_out := absf(vy_in) * BallPhysics.TABLE_RESTITUTION
	var t2 := (2.0 * vy_out) / absf(g)
	var total_t := t1 + t2
	var vx := (final_target_x - start.x) / total_t
	return Vector3(vx, vy0, vz)

func _check_player_hit() -> void:
	if not ball.active or ball.last_hitter == "player" or ball.vel.z >= 0.0:
		return
	if not ball.bounced_on_target_side:
		return
	if ball.pos.z < -0.36 or ball.pos.z > 0.32:
		return

	var world_dist := Vector2(
		ball.pos.x - renderer.player_paddle_pos.x,
		ball.pos.y - renderer.player_paddle_pos.y
	).length()
	var ball_screen := TableProjection.project_point(ball.pos)
	var paddle_screen := TableProjection.project_point(renderer.player_paddle_pos)
	var screen_dist := ball_screen.distance_to(paddle_screen)

	if world_dist <= 0.21 or screen_dist <= 82.0:
		var pvel := renderer.player_paddle_vel
		var swing_speed := pvel.length()
		var is_smash := swing_speed > 4.2 and ball.pos.y > 0.15
		var is_spin := absf(pvel.x) > 2.4 and not is_smash

		var aim_x := clampf(
			renderer.player_paddle_pos.x * 0.40 + pvel.x * 0.14 + (ball.pos.x - renderer.player_paddle_pos.x) * 1.4,
			-0.66,
			0.66
		)
		var aim_z := randf_range(1.88, 2.50)
		var flight := randf_range(0.42, 0.50)
		var min_clearance := 0.065
		var spin_vec := Vector2.ZERO

		if is_smash:
			flight = randf_range(0.29, 0.34)
			aim_z = randf_range(2.05, 2.58)
			min_clearance = 0.032
			smashes_hit += 1
			shake_amount = 7.5
			renderer.add_popup(ball.pos, "SMASH!", Color("#ff9f1c"))
			renderer.add_sparks(ball.pos, Color("#ff6b1a"), 18, 360.0)
			AudioManager.play("smash", 0.95, 1.08, 1.5)
		elif is_spin:
			spin_vec.x = clampf(-pvel.x * 0.35, -1.5, 1.5)
			spin_vec.y = 0.5
			renderer.add_popup(ball.pos, "CURVE!", Color("#38bdf8"))
			renderer.add_sparks(ball.pos, Color("#38bdf8"), 12, 240.0)
			AudioManager.play("paddle_hit", 1.08, 1.18)
		else:
			renderer.add_sparks(ball.pos, Color("#f8fafc"), 8, 190.0)
			AudioManager.play("paddle_hit", 0.95, 1.05)

		var target := Vector3(aim_x, BallPhysics.BALL_RADIUS, aim_z)
		var launch_pos := ball.pos
		var vel := _compute_arc_vel(launch_pos, target, flight, spin_vec, min_clearance)
		ball.launch(launch_pos, vel, spin_vec, "player", is_smash, is_spin, false)
		renderer.player_swing_flash = 1.0
		current_rally += 1
		max_rally = maxi(max_rally, current_rally)
		if GameState.game_mode == GameState.GameMode.ARCADE_RALLY:
			arcade_points += (2 if is_smash else 1)
		_update_hud()
		if _is_online():
			_shot_seq += 1
			_awaiting_remote_shot = true
			NetworkManager.send_pose(renderer.player_paddle_pos, renderer.player_paddle_vel, true)
			NetworkManager.send_shot(_shot_seq, launch_pos, vel, spin_vec, is_smash, is_spin, false)
		else:
			_reset_ai_reaction()

func _reset_ai_reaction() -> void:
	var diff := GameState.difficulty
	if GameState.game_mode == GameState.GameMode.ARCADE_RALLY:
		ai_reaction_timer = maxf(0.03, 0.14 - current_rally * 0.004)
		var err := maxf(0.02, 0.10 - current_rally * 0.003)
		ai_error_offset = Vector2(randf_range(-err, err), randf_range(-err * 0.5, err * 0.5))
		return

	match diff:
		GameState.Difficulty.ROOKIE:
			ai_reaction_timer = 0.16
			ai_error_offset = Vector2(randf_range(-0.14, 0.14), randf_range(-0.07, 0.07))
		GameState.Difficulty.PRO:
			ai_reaction_timer = 0.08
			ai_error_offset = Vector2(randf_range(-0.06, 0.06), randf_range(-0.04, 0.04))
		GameState.Difficulty.LEGEND:
			ai_reaction_timer = 0.02
			ai_error_offset = Vector2(randf_range(-0.02, 0.02), randf_range(-0.015, 0.015))

func _update_ai(dt: float) -> void:
	var speed := 3.5
	if GameState.game_mode == GameState.GameMode.ARCADE_RALLY:
		speed = minf(5.8, 3.0 + current_rally * 0.12)
	else:
		match GameState.difficulty:
			GameState.Difficulty.ROOKIE: speed = 2.2
			GameState.Difficulty.PRO: speed = 3.6
			GameState.Difficulty.LEGEND: speed = 5.5

	if ball.active and ball.vel.z > 0.0:
		if ai_reaction_timer > 0.0:
			ai_reaction_timer -= dt
		else:
			var time_to_ai := clampf((2.82 - ball.pos.z) / maxf(ball.vel.z, 0.5), 0.0, 0.8)
			var pred_x := ball.pos.x + ball.vel.x * time_to_ai + ai_error_offset.x
			var pred_y := clampf(ball.pos.y + 0.05 + ai_error_offset.y, 0.14, 0.58)
			ai_target_xy = Vector2(clampf(pred_x, -0.95, 0.95), pred_y)
	else:
		ai_target_xy = Vector2(0.0, 0.28)

	var cur_xy := Vector2(renderer.ai_paddle_pos.x, renderer.ai_paddle_pos.y)
	var next_xy := cur_xy.move_toward(ai_target_xy, speed * dt)
	if dt > 0.0001:
		renderer.ai_paddle_vel = (next_xy - ai_prev_xy) / dt
	ai_prev_xy = next_xy
	renderer.ai_paddle_pos = Vector3(next_xy.x, next_xy.y, 2.84)

func _check_ai_hit() -> void:
	if not ball.active or ball.last_hitter == "ai" or ball.vel.z <= 0.0:
		return
	if ball.pos.z < 2.60 or ball.pos.z > 3.02:
		return
	if not ball.bounced_on_target_side:
		return

	var dist := Vector2(
		ball.pos.x - renderer.ai_paddle_pos.x,
		ball.pos.y - renderer.ai_paddle_pos.y
	).length()

	if dist <= 0.18:
		var smash_chance := 0.15
		if GameState.difficulty == GameState.Difficulty.ROOKIE:
			smash_chance = 0.02
		elif GameState.difficulty == GameState.Difficulty.LEGEND:
			smash_chance = 0.35

		var ai_smash := (randf() < smash_chance) and ball.pos.y > 0.22
		var aim_x := randf_range(-0.58, 0.58)
		var aim_z := randf_range(0.42, 0.95)
		var flight := randf_range(0.46, 0.56)
		var min_clearance := 0.075
		var spin_vec := Vector2.ZERO

		if ai_smash:
			flight = randf_range(0.32, 0.38)
			min_clearance = 0.038
			renderer.add_sparks(ball.pos, Color("#ff6b1a"), 12, 260.0)
			AudioManager.play("smash", 0.9, 1.02, -1.0)
		else:
			if GameState.difficulty != GameState.Difficulty.ROOKIE and randf() < 0.22:
				spin_vec.x = randf_range(-1.0, 1.0)
			renderer.add_sparks(ball.pos, Color("#60a5fa"), 8, 180.0)
			AudioManager.play("paddle_hit", 0.9, 1.0)

		var target := Vector3(aim_x, BallPhysics.BALL_RADIUS, aim_z)
		var vel := _compute_arc_vel(ball.pos, target, flight, spin_vec, min_clearance)
		ball.launch(ball.pos, vel, spin_vec, "ai", ai_smash, absf(spin_vec.x) > 0.5, false)
		renderer.ai_swing_flash = 1.0
		current_rally += 1
		max_rally = maxi(max_rally, current_rally)
		_update_hud()

func _compute_arc_vel(start: Vector3, target: Vector3, flight_time: float, spin_vec: Vector2, min_net_clearance: float) -> Vector3:
	var t := maxf(flight_time, 0.22)
	var g := BallPhysics.GRAVITY

	# Closed-form minimum time t_min so the parabola clears NET_HEIGHT + min_net_clearance at z = NET_Z
	if (start.z - TableProjection.NET_Z) * (target.z - TableProjection.NET_Z) < 0.0 and absf(target.z - start.z) > 0.01:
		var alpha := (TableProjection.NET_Z - start.z) / (target.z - start.z)
		var y_linear := (1.0 - alpha) * start.y + alpha * target.y
		var min_y_net := TableProjection.NET_HEIGHT + min_net_clearance
		if y_linear < min_y_net:
			var needed_lift := min_y_net - y_linear
			var denom := 0.5 * absf(g) * alpha * (1.0 - alpha)
			if denom > 0.001:
				var t_min := sqrt(needed_lift / denom)
				t = maxf(t, t_min)

	var vz := (target.z - start.z) / t
	var vx := (target.x - start.x) / t - 0.5 * spin_vec.x * BallPhysics.MAGNUS_FACTOR * vz * t
	var vy := (target.y - start.y - 0.5 * g * t * t) / t
	return Vector3(vx, vy, vz)

func _on_ball_bounced_table(world_pos: Vector3, on_ai_side: bool) -> void:
	AudioManager.play("table_bounce", 0.94, 1.06)
	renderer.add_ripple(world_pos)

	if _is_online():
		if ball.last_hitter == "player":
			if not on_ai_side:
				if ball.is_serve and ball.bounces_player_side == 1 and not net_faulted:
					return
				ball.active = false
			elif ball.bounces_ai_side >= 2:
				ball.active = false
		elif ball.last_hitter == "ai":
			if on_ai_side:
				if ball.is_serve and ball.bounces_ai_side == 1 and not net_faulted:
					return
				ball.active = false
			elif ball.bounces_player_side >= 2:
				ball.active = false
				_send_online_miss("DOUBLE_BOUNCE")
		return

	# Arcade bonus ring check
	if GameState.game_mode == GameState.GameMode.ARCADE_RALLY and on_ai_side and ball.last_hitter == "player":
		var d := Vector2(world_pos.x - renderer.arcade_target_pos.x, world_pos.z - renderer.arcade_target_pos.z).length()
		if d <= renderer.arcade_target_radius:
			arcade_points += 3
			renderer.add_popup(world_pos, "+3 TARGET!", Color("#fde047"))
			renderer.add_sparks(world_pos, Color("#fde047"), 14, 240.0)
			_randomize_arcade_target()
			_update_hud()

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
	if _is_online():
		if ball.last_hitter == "ai" and ball.bounced_on_target_side:
			_send_online_miss("MISSED")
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

	if GameState.game_mode == GameState.GameMode.ARCADE_RALLY:
		if winner == "player":
			arcade_points += 2
			AudioManager.play("score_win")
			status_banner.text = reason_text + " +2"
			status_banner.modulate = Color("#4ade80")
		else:
			arcade_lives -= 1
			AudioManager.play("score_lose")
			status_banner.text = reason_text + " (-1 LIFE)"
			status_banner.modulate = Color("#f87171")
			mode_badge_lbl.text = "ARCADE RALLY  •  LIVES: %d" % arcade_lives
		status_banner.visible = true
		_update_hud()
		if arcade_lives <= 0:
			_finish_match(false)
		return

	if winner == "player":
		player_score += 1
		AudioManager.play("score_win")
		status_banner.text = reason_text
		status_banner.modulate = Color("#4ade80")
	else:
		ai_score += 1
		AudioManager.play("score_lose")
		status_banner.text = reason_text
		status_banner.modulate = Color("#f87171")

	status_banner.visible = true
	total_points_played += 1

	# Alternate serve every 2 points, or every 1 point at deuce (10-10+)
	if player_score >= 10 and ai_score >= 10:
		server = "ai" if server == "player" else "player"
	elif total_points_played % 2 == 0:
		server = "ai" if server == "player" else "player"

	_update_hud()

	if (player_score >= 11 or ai_score >= 11) and absf(player_score - ai_score) >= 2:
		_finish_match(player_score > ai_score)

func _finish_match(player_won: bool) -> void:
	phase = Phase.MATCH_OVER
	status_banner.visible = false
	prompt_lbl.visible = false
	match_over_overlay.visible = true

	if GameState.game_mode == GameState.GameMode.ARCADE_RALLY:
		if arcade_points > GameState.best_arcade_rally:
			GameState.best_arcade_rally = arcade_points
			GameState.save_stats()
			match_title_lbl.text = "NEW HIGH SCORE!"
			match_title_lbl.modulate = Color("#fde047")
			AudioManager.play("match_win")
		else:
			match_title_lbl.text = "ARCADE RUN OVER"
			match_title_lbl.modulate = Color("#38bdf8")
		match_stats_lbl.text = "Arcade Score: %d\nBest Score: %d\nMax Rally: %d\nSmashes Hit: %d" % [
			arcade_points, GameState.best_arcade_rally, max_rally, smashes_hit
		]
	else:
		if player_won:
			GameState.total_wins += 1
			GameState.save_stats()
			match_title_lbl.text = "YOU WIN!"
			match_title_lbl.modulate = Color("#4ade80")
			AudioManager.play("match_win")
		else:
			match_title_lbl.text = "DEFEAT"
			match_title_lbl.modulate = Color("#f87171")
		match_stats_lbl.text = "Final Score: %d - %d\nDifficulty: %s\nMax Rally: %d\nSmashes Hit: %d" % [
			player_score, ai_score, GameState.get_difficulty_name(), max_rally, smashes_hit
		]

func _update_hud() -> void:
	if GameState.game_mode == GameState.GameMode.ARCADE_RALLY:
		player_score_lbl.text = str(arcade_points)
		ai_score_lbl.text = "♥".repeat(maxi(0, arcade_lives))
	else:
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
	if _is_online():
		if _opponent_left_room or _rematch_voted:
			return
		_rematch_voted = true
		play_again_btn.disabled = true
		play_again_btn.text = "WAITING FOR OPPONENT..."
		NetworkManager.send_rematch_vote(true)
		return
	_start_new_match()

func _on_menu_button_pressed() -> void:
	AudioManager.play("ui_click")
	if _is_online():
		NetworkManager.leave_match()
	get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")

# --- Online Multiplayer Handlers ---

func _update_remote_paddle_interp(dt: float) -> void:
	var alpha := clampf(dt * 24.0, 0.0, 1.0)
	renderer.ai_paddle_pos = renderer.ai_paddle_pos.lerp(_remote_paddle_target, alpha)
	renderer.ai_paddle_vel = renderer.ai_paddle_vel.lerp(_remote_paddle_vel_target, alpha)

func _on_online_opp_pose(local_pos: Vector3, local_vel: Vector2) -> void:
	_remote_paddle_target = Vector3(local_pos.x, local_pos.y, 2.84)
	_remote_paddle_vel_target = local_vel

func _on_online_shot_received(shot: Dictionary) -> void:
	if phase == Phase.MATCH_OVER:
		return
	_awaiting_remote_shot = false
	_remote_shot_seq = int(shot.get("seq", _remote_shot_seq + 1))
	_miss_sent_for_seq = -1
	phase = Phase.PLAYING
	prompt_lbl.visible = false
	status_banner.visible = false
	net_faulted = false

	var s_pos: Vector3 = shot["pos"]
	var s_vel: Vector3 = shot["vel"]
	var s_spin: Vector2 = shot["spin"]
	var is_smash := bool(shot.get("is_smash", false))
	var is_spin := bool(shot.get("is_spin", false))
	var is_serve := bool(shot.get("is_serve", false))

	renderer.ai_paddle_pos = Vector3(s_pos.x, s_pos.y, 2.84)
	_remote_paddle_target = renderer.ai_paddle_pos
	renderer.ai_swing_flash = 1.0

	if is_smash:
		shake_amount = 4.5
		renderer.add_sparks(s_pos, Color("#ff6b1a"), 14, 280.0)
		renderer.add_popup(s_pos, "SMASH!", Color("#ff9f1c"))
		AudioManager.play("smash", 0.92, 1.04, -0.5)
	elif is_spin:
		renderer.add_sparks(s_pos, Color("#38bdf8"), 10, 220.0)
		AudioManager.play("paddle_hit", 1.04, 1.14)
	else:
		renderer.add_sparks(s_pos, Color("#60a5fa"), 8, 180.0)
		AudioManager.play("paddle_hit", 0.92, 1.02)

	ball.launch(s_pos, s_vel, s_spin, "ai", is_smash, is_spin, is_serve)
	current_rally = int(shot.get("rally", current_rally + 1))
	max_rally = maxi(max_rally, current_rally)
	_update_hud()

	# Fast-forward deterministic trajectory by measured transit time
	var transit_sec := clampf(float(shot.get("transit_ms", 40)) / 1000.0, 0.0, 0.16)
	if transit_sec > 0.001 and ball.active:
		ball.step_fixed(transit_sec)

func _send_online_miss(reason: String) -> void:
	if _miss_sent_for_seq == _remote_shot_seq:
		return
	_miss_sent_for_seq = _remote_shot_seq
	NetworkManager.send_miss_report(_remote_shot_seq, reason)

func _on_online_point_over(info: Dictionary) -> void:
	if phase == Phase.MATCH_OVER:
		return
	_awaiting_remote_shot = false
	ball.active = false
	phase = Phase.POINT_OVER
	phase_timer = 1.15
	prompt_lbl.visible = false

	var my_seat := NetworkManager.local_seat
	var winner_seat := int(info.get("winner_seat", 0))
	var won := (winner_seat == my_seat)
	player_score = int(info.get("p0_score", 0) if my_seat == 0 else info.get("p1_score", 0))
	ai_score = int(info.get("p1_score", 0) if my_seat == 0 else info.get("p0_score", 0))
	server = "player" if int(info.get("next_server_seat", 0)) == my_seat else "ai"

	var code := str(info.get("code", "POINT"))
	status_banner.text = _format_online_point_banner(code, won)
	status_banner.modulate = Color("#4ade80") if won else Color("#f87171")
	status_banner.visible = true
	AudioManager.play("score_win" if won else "score_lose")
	_update_hud()

func _format_online_point_banner(code: String, won: bool) -> String:
	match code:
		"ACE":
			return "ACE!" if won else "ACED!"
		"WINNER":
			return "WINNER!" if won else "MISSED!"
		"DOUBLE_BOUNCE":
			return "POINT!" if won else "DOUBLE BOUNCE"
		"NET_FAULT":
			return "OPPONENT NET!" if won else "NET FAULT!"
		"FAULT":
			return "OPPONENT FAULT!" if won else "FAULT!"
		"NET":
			return "OPPONENT NET!" if won else "NET!"
		"OUT":
			return "OPPONENT OUT!" if won else "OUT!"
		"MISSED":
			return "WINNER!" if won else "MISSED!"
	return "POINT!" if won else "POINT LOST"

func _on_online_match_over(info: Dictionary) -> void:
	_awaiting_remote_shot = false
	ball.active = false
	phase = Phase.MATCH_OVER
	paused = false
	pause_overlay.visible = false
	status_banner.visible = false
	prompt_lbl.visible = false
	net_notice_lbl.visible = false
	match_over_overlay.visible = true

	var my_seat := NetworkManager.local_seat
	var won := (int(info.get("winner_seat", 0)) == my_seat)
	player_score = int(info.get("p0_score", 0) if my_seat == 0 else info.get("p1_score", 0))
	ai_score = int(info.get("p1_score", 0) if my_seat == 0 else info.get("p0_score", 0))
	_update_hud()

	GameState.online_matches += 1
	if won:
		GameState.online_wins += 1
		AudioManager.play("match_win")
	GameState.save_stats()

	var code := str(info.get("code", ""))
	if won:
		match_title_lbl.text = "OPPONENT FORFEITED!" if code == "FORFEIT" else "YOU WIN!"
		match_title_lbl.modulate = Color("#4ade80")
	else:
		match_title_lbl.text = "DEFEAT"
		match_title_lbl.modulate = Color("#f87171")

	match_stats_lbl.text = "Final Score: %d - %d\nOpponent: %s\nMax Rally: %d\nSmashes Hit: %d" % [
		player_score, ai_score, NetworkManager.opponent_name, max_rally, smashes_hit
	]

	_rematch_voted = false
	if _opponent_left_room or code == "FORFEIT":
		play_again_btn.disabled = true
		play_again_btn.text = "OPPONENT LEFT"
	else:
		play_again_btn.disabled = false
		play_again_btn.text = "REMATCH"

func _on_online_opp_disconnected(grace_sec: int) -> void:
	_net_notice_timer = 0.0
	net_notice_lbl.text = "%s DISCONNECTED — WAITING %ds FOR RECONNECT..." % [NetworkManager.opponent_name.to_upper(), grace_sec]
	net_notice_lbl.modulate = Color("#fde047")
	net_notice_lbl.visible = true

func _on_online_opp_reconnected() -> void:
	_net_notice_timer = 2.5
	net_notice_lbl.text = "%s RECONNECTED!" % NetworkManager.opponent_name.to_upper()
	net_notice_lbl.modulate = Color("#4ade80")
	net_notice_lbl.visible = true

func _on_online_opp_left() -> void:
	_opponent_left_room = true
	if phase == Phase.MATCH_OVER:
		play_again_btn.disabled = true
		play_again_btn.text = "OPPONENT LEFT"

func _on_online_rematch_status(p0_ready: bool, p1_ready: bool) -> void:
	var my_seat := NetworkManager.local_seat
	var opp_ready := p1_ready if my_seat == 0 else p0_ready
	if opp_ready and not _rematch_voted:
		play_again_btn.text = "REMATCH (OPP READY!)"

func _on_online_rematch_started(new_server_seat: int) -> void:
	NetworkManager.initial_scores.assign([0, 0])
	NetworkManager.initial_server_seat = new_server_seat
	_start_new_match()

func _on_online_ping_updated(ms: int) -> void:
	if _is_online():
		mode_badge_lbl.text = "ONLINE 1V1  •  %dms" % ms

func _on_online_match_reconnected(_info: Dictionary) -> void:
	net_notice_lbl.visible = false
	_start_new_match()

func _on_online_error(code: String, msg: String) -> void:
	if code == "RECONNECTING":
		net_notice_lbl.text = msg
		net_notice_lbl.modulate = Color("#fde047")
		net_notice_lbl.visible = true

func _on_online_connection_closed(reason: String) -> void:
	if phase == Phase.MATCH_OVER:
		_opponent_left_room = true
		play_again_btn.disabled = true
		play_again_btn.text = "DISCONNECTED"
		return
	phase = Phase.MATCH_OVER
	paused = false
	pause_overlay.visible = false
	prompt_lbl.visible = false
	status_banner.visible = false
	net_notice_lbl.visible = false
	match_over_overlay.visible = true
	match_title_lbl.text = "CONNECTION LOST"
	match_title_lbl.modulate = Color("#f87171")
	match_stats_lbl.text = reason + "\nFinal Score: %d - %d" % [player_score, ai_score]
	play_again_btn.disabled = true
	play_again_btn.text = "OFFLINE"
