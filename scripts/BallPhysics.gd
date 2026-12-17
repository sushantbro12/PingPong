class_name BallPhysics
extends RefCounted

const GRAVITY: float = -9.81
const BALL_RADIUS: float = 0.02
const TABLE_RESTITUTION: float = 0.86
const AIR_DRAG: float = 0.072
const MAGNUS_SIDE: float = 0.82
const MAGNUS_TOP: float = 0.44

var pos: Vector3 = Vector3(0.0, 0.35, 0.2)
var vel: Vector3 = Vector3.ZERO
var spin: Vector2 = Vector2.ZERO # x = sidespin (curves X), y = topspin (+) / backspin (-)
var active: bool = false
var is_smash: bool = false
var is_spin_shot: bool = false
var is_serve: bool = false
var shot_type: String = "normal" # "normal", "smash", "curve", "topspin", "backspin", "serve"
var last_hitter: String = "" # "player" or "ai"
var bounced_on_target_side: bool = false
var bounces_player_side: int = 0
var bounces_ai_side: int = 0

# Trail points: Array of { "pos": Vector3, "age": float, "smash": bool, "spin": bool, "type": String }
var trail: Array[Dictionary] = []

signal bounced_table(world_pos: Vector3, on_ai_side: bool)
signal hit_net(world_pos: Vector3, clipped_top: bool)
signal out_of_bounds(reason: String)

func reset_to(new_pos: Vector3) -> void:
	pos = new_pos
	vel = Vector3.ZERO
	spin = Vector2.ZERO
	active = false
	is_smash = false
	is_spin_shot = false
	is_serve = false
	shot_type = "normal"
	last_hitter = ""
	bounced_on_target_side = false
	bounces_player_side = 0
	bounces_ai_side = 0
	trail.clear()

func launch(start_pos: Vector3, start_vel: Vector3, start_spin: Vector2, hitter: String, smash: bool = false, spin_shot: bool = false, serve: bool = false, p_shot_type: String = "") -> void:
	pos = start_pos
	vel = start_vel
	spin = start_spin
	last_hitter = hitter
	is_smash = smash
	is_spin_shot = spin_shot
	is_serve = serve
	if not p_shot_type.is_empty():
		shot_type = p_shot_type
	elif smash:
		shot_type = "smash"
	elif spin_shot:
		shot_type = "curve"
	elif serve:
		shot_type = "serve"
	else:
		shot_type = "normal"
	bounced_on_target_side = false
	bounces_player_side = 0
	bounces_ai_side = 0
	active = true

func step(dt: float) -> void:
	# Age trail
	var max_age := 0.30 if (is_smash or is_spin_shot or shot_type in ["curve", "topspin", "backspin"]) else 0.19
	for i in range(trail.size() - 1, -1, -1):
		trail[i]["age"] += dt
		if trail[i]["age"] > max_age:
			trail.remove_at(i)

	if not active:
		return

	trail.append({
		"pos": pos,
		"age": 0.0,
		"smash": is_smash,
		"spin": is_spin_shot,
		"type": shot_type
	})
	if trail.size() > 34:
		trail.remove_at(0)

	const SUBSTEPS := 4
	var sub_dt := dt / float(SUBSTEPS)
	for _s in range(SUBSTEPS):
		if not active:
			break
		_substep(sub_dt)

static func _step_air_vel(v: Vector3, s: Vector2, dt: float) -> Vector3:
	var speed := v.length()
	if speed > 0.001:
		v -= v * (AIR_DRAG * speed * dt)
	v.y += GRAVITY * dt
	v.x += s.x * MAGNUS_SIDE * v.z * dt
	v.y -= s.y * MAGNUS_TOP * absf(v.z) * dt
	return v

static func solve_arc_velocity(start: Vector3, target: Vector3, flight_time: float, spin_vec: Vector2, min_net_clearance: float) -> Vector3:
	## Solves launch velocity from `start` to `target` accounting for air drag, lateral Magnus curve,
	## vertical topspin/backspin Magnus lift, and guaranteed net clearance when `min_net_clearance > 0`.
	var net_z := TableProjection.NET_Z
	var crosses_net := (start.z - net_z) * (target.z - net_z) < 0.0 and absf(target.z - start.z) > 0.01
	var t := maxf(flight_time, 0.22 if crosses_net else 0.08)
	var est_vz := absf(target.z - start.z) / t
	var g_eff := clampf(GRAVITY - spin_vec.y * MAGNUS_TOP * est_vz, -19.0, -3.5)

	if crosses_net and min_net_clearance > -0.05:
		var alpha := (net_z - start.z) / (target.z - start.z)
		var y_linear := (1.0 - alpha) * start.y + alpha * target.y
		var min_y_net := TableProjection.NET_HEIGHT + min_net_clearance
		if y_linear < min_y_net:
			var needed_lift := min_y_net - y_linear
			var denom := 0.5 * absf(g_eff) * alpha * (1.0 - alpha)
			if denom > 0.001:
				var t_min := sqrt(needed_lift / denom)
				t = maxf(t, t_min)

	var drag_boost := 1.0 + 0.45 * AIR_DRAG * (target - start).length()
	var vz := ((target.z - start.z) / t) * drag_boost
	var vx := ((target.x - start.x) / t) * drag_boost - 0.5 * spin_vec.x * MAGNUS_SIDE * vz * t
	var vy := (target.y - start.y - 0.5 * g_eff * t * t) / t
	var vel_guess := Vector3(vx, vy, vz)

	const SIM_STEPS := 64
	for iter in range(8):
		var p := start
		var v := vel_guess
		var sub_dt := t / float(SIM_STEPS)
		var net_y := -999.0
		for _i in range(SIM_STEPS):
			var prev_p := p
			v = _step_air_vel(v, spin_vec, sub_dt)
			p += v * sub_dt
			if crosses_net and ((prev_p.z < net_z and p.z >= net_z) or (prev_p.z > net_z and p.z <= net_z)):
				var a := (net_z - prev_p.z) / (p.z - prev_p.z) if absf(p.z - prev_p.z) > 0.00001 else 0.5
				net_y = lerpf(prev_p.y, p.y, a)

		if crosses_net and min_net_clearance > 0.0 and net_y > -900.0 and net_y < TableProjection.NET_HEIGHT + min_net_clearance and iter < 3:
			t += clampf((TableProjection.NET_HEIGHT + min_net_clearance - net_y) * 0.5, 0.008, 0.045)
			vz = ((target.z - start.z) / t) * drag_boost
			vx = ((target.x - start.x) / t) * drag_boost - 0.5 * spin_vec.x * MAGNUS_SIDE * vz * t
			g_eff = clampf(GRAVITY - spin_vec.y * MAGNUS_TOP * absf(vz), -19.0, -3.5)
			vy = (target.y - start.y - 0.5 * g_eff * t * t) / t
			vel_guess = Vector3(vx, vy, vz)
			continue

		var err := target - p
		vel_guess += (err / t) * 1.0

	return vel_guess

static func _apply_table_bounce(v: Vector3, s: Vector2) -> Array:
	var dir_z := signf(v.z) if absf(v.z) > 0.001 else 1.0
	# Topspin bounces slightly lower and kicks forward; backspin pops higher and checks speed
	var spin_rest := clampf(TABLE_RESTITUTION - s.y * 0.025, 0.74, 0.94)
	v.y = maxf(absf(v.y) * spin_rest, 0.42)
	var new_vz := v.z + s.y * 0.38 * dir_z
	if signf(new_vz) != dir_z or absf(new_vz) < 0.45:
		new_vz = dir_z * 0.45
	v.z = new_vz
	v.x += s.x * 0.24 * dir_z
	s *= 0.65
	return [v, s]

static func solve_serve_velocity(start: Vector3, own_bounce_z: float, target_far_x: float, target_far_z: float, time_to_bounce: float, spin_vec: Vector2) -> Vector3:
	## Solves a legal two-bounce serve velocity accounting for air drag, Magnus spin, and table bounce kicks.
	var t1 := clampf(time_to_bounce, 0.115, 0.175)
	var mid_x := lerpf(start.x, target_far_x, 0.25)
	var bounce1_target := Vector3(mid_x, BALL_RADIUS, own_bounce_z)
	var v_guess := solve_arc_velocity(start, bounce1_target, t1, spin_vec, -1.0)
	var total_t_est := t1 + 0.42
	v_guess.x = (target_far_x - start.x) / total_t_est - 0.5 * spin_vec.x * MAGNUS_SIDE * v_guess.z * total_t_est

	# Refine t1 (so own_bounce_z stays exact) and vx over the simulated 2-bounce flight
	for _iter in range(5):
		var arc_v := solve_arc_velocity(start, bounce1_target, t1, spin_vec, -1.0)
		v_guess.y = arc_v.y
		v_guess.z = arc_v.z

		var p := start
		var v := v_guess
		var s := spin_vec
		var bounced_own := false
		var landed_far := false
		var dt := 1.0 / 120.0
		for _step in range(140):
			var prev_p := p
			v = _step_air_vel(v, s, dt)
			p += v * dt
			if prev_p.y > BALL_RADIUS and p.y <= BALL_RADIUS and v.y < 0.0:
				p.y = BALL_RADIUS
				if not bounced_own:
					bounced_own = true
					var bounced := _apply_table_bounce(v, s)
					v = bounced[0]
					s = bounced[1]
				else:
					landed_far = true
					var elapsed := float(_step + 1) * dt
					var err_x := target_far_x - p.x
					var err_z := target_far_z - p.z
					v_guess.x += (err_x / maxf(elapsed, 0.25)) * 0.85
					# Shorter t1 produces higher vz and slightly farther far_z landing
					t1 = clampf(t1 - err_z * 0.018, 0.115, 0.175)
					break
		if not landed_far:
			break

	return v_guess

func _substep(dt: float) -> void:
	var prev_pos := pos

	vel = _step_air_vel(vel, spin, dt)
	pos += vel * dt

	# Check net collision (crossing NET_Z)
	var net_z := TableProjection.NET_Z
	var crossed_net := (prev_pos.z < net_z and pos.z >= net_z) or (prev_pos.z > net_z and pos.z <= net_z)
	if crossed_net:
		# Interpolate exact crossing height and x at NET_Z
		var alpha := (net_z - prev_pos.z) / (pos.z - prev_pos.z) if absf(pos.z - prev_pos.z) > 0.00001 else 0.5
		var cross_x := lerpf(prev_pos.x, pos.x, alpha)
		var cross_y := lerpf(prev_pos.y, pos.y, alpha)
		var max_net_w := TableProjection.TABLE_HALF_W + TableProjection.NET_OVERHANG
		if absf(cross_x) <= max_net_w and cross_y < TableProjection.NET_HEIGHT + BALL_RADIUS * 0.65 and cross_y > -0.05:
			if cross_y >= TableProjection.NET_HEIGHT - 0.014:
				# Net cord clip!
				vel.z *= 0.72
				vel.y = maxf(vel.y * 0.6, 0.95)
				pos.y = TableProjection.NET_HEIGHT + BALL_RADIUS + 0.005
				hit_net.emit(Vector3(cross_x, cross_y, net_z), true)
			else:
				# Hit net squarely
				vel.z = -vel.z * 0.25
				vel.x *= 0.45
				vel.y = absf(vel.y) * 0.3 + 0.2
				pos.z = net_z - signf(vel.z) * 0.02
				is_smash = false
				hit_net.emit(Vector3(cross_x, cross_y, net_z), false)

	# Check table bounce
	if prev_pos.y > BALL_RADIUS and pos.y <= BALL_RADIUS and vel.y < 0.0:
		var on_table_x := absf(pos.x) <= TableProjection.TABLE_HALF_W + 0.02
		var on_table_z := pos.z >= -0.02 and pos.z <= TableProjection.TABLE_LENGTH + 0.02
		if on_table_x and on_table_z:
			pos.y = BALL_RADIUS
			var bounced := _apply_table_bounce(vel, spin)
			vel = bounced[0]
			spin = bounced[1]
			is_smash = false

			var on_ai_side := pos.z >= TableProjection.NET_Z
			if on_ai_side:
				bounces_ai_side += 1
			else:
				bounces_player_side += 1

			if last_hitter == "player" and on_ai_side:
				bounced_on_target_side = true
			elif last_hitter == "ai" and not on_ai_side:
				bounced_on_target_side = true

			bounced_table.emit(pos, on_ai_side)

	# Check out of bounds / floor
	if pos.y < -0.52 or pos.z < -1.40 or pos.z > 4.20 or absf(pos.x) > 2.35:
		active = false
		out_of_bounds.emit("oob")
