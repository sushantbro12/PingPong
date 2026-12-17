class_name MatchRoom
extends RefCounted

## Server-side authoritative 1v1 match room and BallPhysics referee.

enum RoomPhase { WAITING, WAIT_SERVE, PLAYING, POINT_OVER, MATCH_OVER }

const SEAT_HITTERS := ["player", "ai"]
const POINT_PAUSE_SEC := 1.15
const HISTORY_KEEP_SEC := 0.55

var room_code: String = ""
var is_direct_host: bool = false
var phase: RoomPhase = RoomPhase.WAITING

# Seat entries: { "client_id": int, "name": String, "paddle_idx": int, "connected": bool, "disconnect_timer": float, "token": String }
var seats: Array[Dictionary] = [{}, {}]
var scores: Array[int] = [0, 0]
var server_seat: int = 0
var last_hitter_seat: int = -1
var total_points: int = 0
var rally: int = 0
var max_rally: int = 0
var shot_seq: int = 0

var ball: BallPhysics
var net_faulted: bool = false
var phase_timer: float = 0.0
var pending_miss_timer: float = 0.0
var pending_miss_winner: int = -1
var pending_miss_code: String = ""
var rematch_votes: Array[bool] = [false, false]

# Recent ball trajectory snapshots for RTT-aware hit validation: { "t": float, "pos": Vector3, "bounced": bool }
var _history: Array[Dictionary] = []
var _sim_time: float = 0.0

signal send_to_seat(seat: int, msg: Dictionary)
signal broadcast(msg: Dictionary)
signal room_finished(room_code: String)

func _init(code: String, direct: bool = false) -> void:
	room_code = code
	is_direct_host = direct
	ball = BallPhysics.new()
	ball.bounced_table.connect(_on_ball_bounced_table)
	ball.hit_net.connect(_on_ball_hit_net)
	ball.out_of_bounds.connect(_on_ball_oob)

func seat_count() -> int:
	var c := 0
	for s in seats:
		if not s.is_empty():
			c += 1
	return c

func is_full() -> bool:
	return not seats[0].is_empty() and not seats[1].is_empty()

func find_seat_by_client(client_id: int) -> int:
	for i in range(2):
		if not seats[i].is_empty() and int(seats[i]["client_id"]) == client_id:
			return i
	return -1

func find_seat_by_token(token: String) -> int:
	if token.is_empty():
		return -1
	for i in range(2):
		if not seats[i].is_empty() and str(seats[i].get("token", "")) == token:
			return i
	return -1

func add_player(client_id: int, player_name: String, paddle_idx: int, token: String) -> int:
	for i in range(2):
		if seats[i].is_empty():
			seats[i] = {
				"client_id": client_id,
				"name": NetProtocol.sanitize_name(player_name),
				"paddle_idx": clampi(paddle_idx, 0, 3),
				"connected": true,
				"disconnect_timer": 0.0,
				"token": token
			}
			return i
	return -1

func start_match() -> void:
	scores = [0, 0]
	total_points = 0
	rally = 0
	max_rally = 0
	shot_seq = 0
	last_hitter_seat = -1
	server_seat = randi() % 2
	rematch_votes = [false, false]
	_reset_for_serve()

	for i in range(2):
		var opp := seats[1 - i]
		send_to_seat.emit(i, {
			"t": NetProtocol.S_MATCH_START,
			"room_code": room_code,
			"seat": i,
			"server_seat": server_seat,
			"opp_name": str(opp.get("name", "Opponent")),
			"opp_paddle_idx": int(opp.get("paddle_idx", 0)),
			"p0_score": 0,
			"p1_score": 0
		})

func _reset_for_serve() -> void:
	phase = RoomPhase.WAIT_SERVE
	rally = 0
	last_hitter_seat = -1
	net_faulted = false
	pending_miss_timer = 0.0
	pending_miss_winner = -1
	pending_miss_code = ""
	_history.clear()
	ball.reset_to(Vector3(0.0, 0.28, 0.06 if server_seat == 0 else 2.68))

func tick(dt: float) -> void:
	_sim_time += dt

	# Check disconnect grace timers
	for i in range(2):
		if not seats[i].is_empty() and not bool(seats[i]["connected"]):
			seats[i]["disconnect_timer"] = float(seats[i]["disconnect_timer"]) - dt
			if float(seats[i]["disconnect_timer"]) <= 0.0:
				if phase != RoomPhase.MATCH_OVER and phase != RoomPhase.WAITING:
					_finish_match(1 - i, "FORFEIT")
				else:
					room_finished.emit(room_code)
				return

	if phase == RoomPhase.POINT_OVER:
		phase_timer -= dt
		if phase_timer <= 0.0:
			_reset_for_serve()
		return

	if phase != RoomPhase.PLAYING:
		return

	ball.step(dt)
	_record_history()

	if pending_miss_timer > 0.0:
		pending_miss_timer -= dt
		if pending_miss_timer <= 0.0:
			var w := pending_miss_winner
			var c := pending_miss_code
			pending_miss_winner = -1
			pending_miss_code = ""
			if w >= 0:
				_award_point(w, c)

func _record_history() -> void:
	_history.append({
		"t": _sim_time,
		"pos": ball.pos,
		"bounced": ball.bounced_on_target_side
	})
	while _history.size() > 0 and (_sim_time - float(_history[0]["t"])) > HISTORY_KEEP_SEC:
		_history.remove_at(0)

func handle_pose(seat: int, msg: Dictionary) -> void:
	if seat < 0 or seat > 1 or phase == RoomPhase.WAITING:
		return
	var x := clampf(float(msg.get("x", 0.0)), -1.15, 1.15)
	var y := clampf(float(msg.get("y", 0.25)), 0.05, 0.85)
	var vx := clampf(float(msg.get("vx", 0.0)), -16.0, 16.0)
	var vy := clampf(float(msg.get("vy", 0.0)), -16.0, 16.0)
	send_to_seat.emit(1 - seat, {
		"t": NetProtocol.S_OPP_POSE,
		"x": x,
		"y": y,
		"vx": vx,
		"vy": vy
	})

func handle_shot(seat: int, msg: Dictionary, rtt_hitter_ms: int, rtt_receiver_ms: int) -> void:
	if seat < 0 or seat > 1:
		return
	var is_serve := bool(msg.get("serve", false))
	var pos := NetProtocol.vec3_from_dict(msg, "px", "py", "pz")
	var vel := NetProtocol.vec3_from_dict(msg, "vx", "vy", "vz")
	var spin := Vector2(
		clampf(float(msg.get("sx", 0.0)), -NetProtocol.MAX_SPIN_X, NetProtocol.MAX_SPIN_X),
		clampf(float(msg.get("sy", 0.0)), -NetProtocol.MAX_SPIN_Y, NetProtocol.MAX_SPIN_Y)
	)
	var is_smash := bool(msg.get("smash", false))
	var is_spin := bool(msg.get("spin", false))

	if vel.length() > NetProtocol.MAX_BALL_SPEED:
		vel = vel.normalized() * NetProtocol.MAX_BALL_SPEED

	# Direction check: Seat 0 hits +Z, Seat 1 hits -Z
	if seat == 0 and vel.z <= 0.25:
		return
	if seat == 1 and vel.z >= -0.25:
		return

	if phase == RoomPhase.WAIT_SERVE:
		if seat != server_seat or not is_serve:
			return
		pos.x = clampf(pos.x, -0.75, 0.75)
		pos.y = clampf(pos.y, 0.08, 0.75)
		pos.z = clampf(pos.z, -0.35, 0.35) if seat == 0 else clampf(pos.z, 2.39, 3.09)
	elif phase == RoomPhase.PLAYING:
		if is_serve or last_hitter_seat == seat:
			return
		# Validate hitter zone & recent trajectory
		if seat == 0:
			if pos.z < -0.55 or pos.z > 0.50:
				return
		else:
			if pos.z < 2.24 or pos.z > 3.29:
				return
		if absf(pos.x) > 1.35 or pos.y < 0.02 or pos.y > 0.98:
			return

		var valid_near := false
		if ball.bounced_on_target_side and ball.pos.distance_to(pos) <= 0.65:
			valid_near = true
		else:
			for h in _history:
				if bool(h["bounced"]) and (h["pos"] as Vector3).distance_to(pos) <= 0.65:
					valid_near = true
					break
		if not valid_near:
			return
	else:
		return

	# Shot accepted!
	pending_miss_timer = 0.0
	pending_miss_winner = -1
	pending_miss_code = ""
	net_faulted = false
	phase = RoomPhase.PLAYING
	last_hitter_seat = seat
	rally += 1
	max_rally = maxi(max_rally, rally)
	shot_seq += 1

	ball.launch(pos, vel, spin, SEAT_HITTERS[seat], is_smash, is_spin, is_serve)
	_history.clear()
	_record_history()

	var transit_ms := clampi(int(round((rtt_hitter_ms + rtt_receiver_ms) * 0.5)), 0, 180)
	send_to_seat.emit(1 - seat, {
		"t": NetProtocol.S_SHOT_RELAY,
		"hitter_seat": seat,
		"seq": shot_seq,
		"px": pos.x,
		"py": pos.y,
		"pz": pos.z,
		"vx": vel.x,
		"vy": vel.y,
		"vz": vel.z,
		"sx": spin.x,
		"sy": spin.y,
		"smash": is_smash,
		"spin": is_spin,
		"serve": is_serve,
		"transit_ms": transit_ms,
		"rally": rally
	})

	# Fast-forward server physics by hitter's one-way latency so server aligns with real wall time
	var hitter_one_way := clampf(float(rtt_hitter_ms) * 0.0005, 0.0, 0.12)
	if hitter_one_way > 0.001 and phase == RoomPhase.PLAYING:
		ball.step_fixed(hitter_one_way)
		_record_history()

func handle_miss_report(seat: int, msg: Dictionary) -> void:
	if phase != RoomPhase.PLAYING:
		return
	if seat < 0 or seat > 1 or seat == last_hitter_seat or last_hitter_seat < 0:
		return
	var reason := str(msg.get("reason", "MISSED"))
	if reason not in ["DOUBLE_BOUNCE", "MISSED", "OUT", "NET"]:
		reason = "MISSED"
	pending_miss_timer = 0.0
	_award_point(last_hitter_seat, reason)

func handle_forfeit(seat: int) -> void:
	if seat < 0 or seat > 1 or phase == RoomPhase.MATCH_OVER:
		return
	_finish_match(1 - seat, "FORFEIT")

func handle_rematch_vote(seat: int, accept: bool) -> void:
	if seat < 0 or seat > 1 or phase != RoomPhase.MATCH_OVER:
		return
	rematch_votes[seat] = accept
	broadcast.emit({
		"t": NetProtocol.S_REMATCH_STATUS,
		"p0_ready": rematch_votes[0],
		"p1_ready": rematch_votes[1]
	})
	if rematch_votes[0] and rematch_votes[1]:
		scores = [0, 0]
		total_points = 0
		rally = 0
		max_rally = 0
		shot_seq = 0
		last_hitter_seat = -1
		server_seat = randi() % 2
		rematch_votes = [false, false]
		_reset_for_serve()
		broadcast.emit({
			"t": NetProtocol.S_REMATCH_START,
			"server_seat": server_seat
		})

func mark_disconnected(seat: int) -> void:
	if seat < 0 or seat > 1 or seats[seat].is_empty():
		return
	seats[seat]["connected"] = false
	seats[seat]["disconnect_timer"] = NetProtocol.DISCONNECT_GRACE_SEC
	var other := 1 - seat
	if not seats[other].is_empty() and bool(seats[other]["connected"]):
		if phase == RoomPhase.MATCH_OVER:
			send_to_seat.emit(other, {"t": NetProtocol.S_OPP_LEFT})
		else:
			send_to_seat.emit(other, {
				"t": NetProtocol.S_OPP_DISCONNECTED,
				"grace_sec": int(NetProtocol.DISCONNECT_GRACE_SEC)
			})

func mark_reconnected(seat: int, new_client_id: int) -> void:
	if seat < 0 or seat > 1 or seats[seat].is_empty():
		return
	seats[seat]["client_id"] = new_client_id
	seats[seat]["connected"] = true
	seats[seat]["disconnect_timer"] = 0.0
	var other := 1 - seat
	var opp := seats[other]
	send_to_seat.emit(seat, {
		"t": NetProtocol.S_MATCH_START,
		"room_code": room_code,
		"seat": seat,
		"server_seat": server_seat,
		"opp_name": str(opp.get("name", "Opponent")),
		"opp_paddle_idx": int(opp.get("paddle_idx", 0)),
		"p0_score": scores[0],
		"p1_score": scores[1],
		"reconnected": true
	})
	if not opp.is_empty() and bool(opp["connected"]):
		send_to_seat.emit(other, {"t": NetProtocol.S_OPP_RECONNECTED})

func _on_ball_hit_net(_world_pos: Vector3, clipped_top: bool) -> void:
	if not clipped_top:
		net_faulted = true

func _on_ball_bounced_table(_world_pos: Vector3, on_ai_side: bool) -> void:
	if phase != RoomPhase.PLAYING:
		return
	if ball.last_hitter == "player":
		if not on_ai_side:
			if ball.is_serve and ball.bounces_player_side == 1 and not net_faulted:
				return
			ball.active = false
			_award_point(1, "NET_FAULT" if net_faulted else "FAULT")
			return
		if ball.bounces_ai_side >= 2:
			ball.active = false
			_schedule_pending_miss(0, "ACE" if rally <= 2 else "DOUBLE_BOUNCE")
	elif ball.last_hitter == "ai":
		if on_ai_side:
			if ball.is_serve and ball.bounces_ai_side == 1 and not net_faulted:
				return
			ball.active = false
			_award_point(0, "NET_FAULT" if net_faulted else "FAULT")
			return
		if ball.bounces_player_side >= 2:
			ball.active = false
			_schedule_pending_miss(1, "ACE" if rally <= 2 else "DOUBLE_BOUNCE")

func _on_ball_oob(_reason: String) -> void:
	if phase != RoomPhase.PLAYING:
		return
	if last_hitter_seat < 0:
		return
	if ball.bounced_on_target_side:
		_schedule_pending_miss(last_hitter_seat, "WINNER")
	else:
		_award_point(1 - last_hitter_seat, "NET" if net_faulted else "OUT")

func _schedule_pending_miss(winner: int, code: String) -> void:
	if pending_miss_winner >= 0:
		return
	pending_miss_winner = winner
	pending_miss_code = code
	pending_miss_timer = 0.24 # Grace window for receiver's in-flight return packet

func _award_point(winner: int, code: String) -> void:
	if phase != RoomPhase.PLAYING:
		return
	pending_miss_timer = 0.0
	pending_miss_winner = -1
	pending_miss_code = ""
	ball.active = false

	scores[winner] += 1
	total_points += 1

	# Classic alternating serve every 2 points, or every 1 at deuce (10-10+)
	if scores[0] >= 10 and scores[1] >= 10:
		server_seat = 1 - server_seat
	elif total_points % 2 == 0:
		server_seat = 1 - server_seat

	broadcast.emit({
		"t": NetProtocol.S_POINT_OVER,
		"winner_seat": winner,
		"code": code,
		"p0_score": scores[0],
		"p1_score": scores[1],
		"next_server_seat": server_seat,
		"total_points": total_points
	})

	if (scores[0] >= 11 or scores[1] >= 11) and absf(scores[0] - scores[1]) >= 2:
		_finish_match(0 if scores[0] > scores[1] else 1, code)
	else:
		phase = RoomPhase.POINT_OVER
		phase_timer = POINT_PAUSE_SEC

func _finish_match(winner: int, code: String) -> void:
	phase = RoomPhase.MATCH_OVER
	ball.active = false
	rematch_votes = [false, false]
	broadcast.emit({
		"t": NetProtocol.S_MATCH_OVER,
		"winner_seat": winner,
		"p0_score": scores[0],
		"p1_score": scores[1],
		"code": code
	})
