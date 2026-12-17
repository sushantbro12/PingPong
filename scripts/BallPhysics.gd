class_name BallPhysics
extends RefCounted

const GRAVITY: float = -9.81
const BALL_RADIUS: float = 0.02
const TABLE_RESTITUTION: float = 0.88
const MAGNUS_FACTOR: float = 0.35

var pos: Vector3 = Vector3(0.0, 0.35, 0.2)
var vel: Vector3 = Vector3.ZERO
var spin: Vector2 = Vector2.ZERO # x = sidespin (curves X), y = topspin kick on bounce
var active: bool = false
var is_smash: bool = false
var is_spin_shot: bool = false
var is_serve: bool = false
var last_hitter: String = "" # "player" or "ai"
var bounced_on_target_side: bool = false
var bounces_player_side: int = 0
var bounces_ai_side: int = 0

# Trail points: Array of { "pos": Vector3, "age": float, "smash": bool, "spin": bool }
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
	last_hitter = ""
	bounced_on_target_side = false
	bounces_player_side = 0
	bounces_ai_side = 0
	trail.clear()

func launch(start_pos: Vector3, start_vel: Vector3, start_spin: Vector2, hitter: String, smash: bool = false, spin_shot: bool = false, serve: bool = false) -> void:
	pos = start_pos
	vel = start_vel
	spin = start_spin
	last_hitter = hitter
	is_smash = smash
	is_spin_shot = spin_shot
	is_serve = serve
	bounced_on_target_side = false
	bounces_player_side = 0
	bounces_ai_side = 0
	active = true

func step(dt: float) -> void:
	# Age trail
	for i in range(trail.size() - 1, -1, -1):
		trail[i]["age"] += dt
		if trail[i]["age"] > (0.28 if is_smash or is_spin_shot else 0.18):
			trail.remove_at(i)

	if not active:
		return

	trail.append({
		"pos": pos,
		"age": 0.0,
		"smash": is_smash,
		"spin": is_spin_shot
	})
	if trail.size() > 28:
		trail.remove_at(0)

	const SUBSTEPS := 4
	var sub_dt := dt / float(SUBSTEPS)
	for _s in range(SUBSTEPS):
		if not active:
			break
		_substep(sub_dt)

func _substep(dt: float) -> void:
	var prev_pos := pos

	# Gravity + Magnus curve (clean deterministic parabola)
	vel.y += GRAVITY * dt
	vel.x += spin.x * MAGNUS_FACTOR * vel.z * dt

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
			vel.y = absf(vel.y) * TABLE_RESTITUTION
			# Spin kick on bounce (directed along shot travel Z so mirrored seats match)
			var dir_z := signf(vel.z) if absf(vel.z) > 0.001 else 1.0
			vel.z += spin.y * 0.14 * dir_z
			vel.x += spin.x * 0.12 * dir_z
			spin *= 0.6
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

func step_fixed(duration: float, max_step: float = 1.0 / 120.0) -> void:
	## Advance simulation across `duration` seconds using deterministic small steps.
	var remaining := maxf(duration, 0.0)
	while remaining > 0.0001 and active:
		var dt := minf(remaining, max_step)
		step(dt)
		remaining -= dt
