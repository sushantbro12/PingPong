class_name ArenaRenderer
extends Node2D

# References set by GameArena
var ball: BallPhysics
var player_paddle_pos: Vector3 = Vector3(0.0, 0.25, -0.05)
var player_paddle_vel: Vector2 = Vector2.ZERO
var player_swing_flash: float = 0.0
var player_paddle_lunge: float = 0.0

var ai_paddle_pos: Vector3 = Vector3(0.0, 0.25, 2.84)
var ai_paddle_vel: Vector2 = Vector2.ZERO
var ai_swing_flash: float = 0.0

var net_ripple: float = 0.0
var net_ripple_x: float = 0.0
var shake_offset: Vector2 = Vector2.ZERO
var time_elapsed: float = 0.0

# VFX arrays
# ripple: { "pos": Vector3, "age": float, "color": Color }
var ripples: Array[Dictionary] = []
# spark: { "pos": Vector2, "vel": Vector2, "age": float, "life": float, "color": Color, "size": float }
var sparks: Array[Dictionary] = []
# popup: { "pos": Vector2, "text": String, "color": Color, "age": float, "life": float }
var popups: Array[Dictionary] = []

# Optional Arcade target ring on AI table
var arcade_target_active: bool = false
var arcade_target_pos: Vector3 = Vector3(0.0, 0.004, 2.15)
var arcade_target_radius: float = 0.24

var _font: Font

func _ready() -> void:
	_font = ThemeDB.fallback_font

func add_ripple(world_pos: Vector3, color: Color = Color(0.7, 0.92, 1.0, 0.85)) -> void:
	ripples.append({"pos": Vector3(world_pos.x, 0.004, world_pos.z), "age": 0.0, "color": color})

func add_sparks(world_pos: Vector3, color: Color, count: int = 12, speed: float = 260.0) -> void:
	var screen_p := TableProjection.project_point(world_pos)
	for i in range(count):
		var ang := randf() * TAU
		var spd := randf_range(speed * 0.4, speed)
		sparks.append({
			"pos": screen_p,
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"age": 0.0,
			"life": randf_range(0.18, 0.35),
			"color": color,
			"size": randf_range(2.5, 5.5)
		})

func add_popup(world_pos: Vector3, text: String, color: Color) -> void:
	var screen_p := TableProjection.project_point(world_pos) + Vector2(0, -28)
	popups.append({
		"pos": screen_p,
		"text": text,
		"color": color,
		"age": 0.0,
		"life": 0.85
	})

func update_vfx(dt: float) -> void:
	time_elapsed += dt
	net_ripple = maxf(0.0, net_ripple - dt * 3.5)
	player_swing_flash = maxf(0.0, player_swing_flash - dt * 4.0)
	ai_swing_flash = maxf(0.0, ai_swing_flash - dt * 4.0)

	for i in range(ripples.size() - 1, -1, -1):
		ripples[i]["age"] += dt
		if ripples[i]["age"] > 0.45:
			ripples.remove_at(i)

	for i in range(sparks.size() - 1, -1, -1):
		sparks[i]["age"] += dt
		sparks[i]["pos"] += sparks[i]["vel"] * dt
		sparks[i]["vel"] *= (1.0 - 4.5 * dt)
		if sparks[i]["age"] >= sparks[i]["life"]:
			sparks.remove_at(i)

	for i in range(popups.size() - 1, -1, -1):
		popups[i]["age"] += dt
		popups[i]["pos"].y -= 42.0 * dt
		if popups[i]["age"] >= popups[i]["life"]:
			popups.remove_at(i)

	queue_redraw()

func _draw() -> void:
	draw_set_transform(shake_offset, 0.0, Vector2.ONE)
	_draw_stadium()
	_draw_table()
	_draw_ripples()
	if arcade_target_active:
		_draw_arcade_target()
	_draw_ball_shadow()

	var ball_behind_net := ball != null and ball.pos.z > TableProjection.NET_Z
	_draw_ai_paddle()
	if ball_behind_net:
		_draw_ball_and_trail()

	_draw_net()

	if not ball_behind_net and ball != null:
		_draw_ball_and_trail()

	_draw_sparks()
	_draw_player_paddle()
	_draw_popups()

func _draw_stadium() -> void:
	# Deep arena background (oversized to cover any expanded window aspect ratio)
	draw_rect(Rect2(-500, -400, 2600, 1600), Color("#070c18"))

	# Upper stadium atmospheric glow
	draw_circle(Vector2(640, 120), 460, Color(0.08, 0.17, 0.36, 0.35))
	draw_circle(Vector2(640, 260), 320, Color(0.11, 0.27, 0.55, 0.22))

	# Subtle animated arena bokeh lights
	for i in range(10):
		var bx := 110.0 + i * 118.0
		var by := 88.0 + sin(time_elapsed * 0.9 + i * 1.3) * 10.0
		var col := Color(0.25, 0.65, 1.0, 0.10) if i % 2 == 0 else Color(1.0, 0.72, 0.25, 0.08)
		draw_circle(Vector2(bx, by), 22.0 + (i % 3) * 8.0, col)

	# Stadium floor horizon
	var horizon_y := TableProjection.project_point(Vector3(0.0, -0.76, 4.4)).y
	draw_rect(Rect2(-40, horizon_y, 1360, 800 - horizon_y), Color("#0b1324"))

	# Far tournament barrier / LED board
	var bl := TableProjection.project_point(Vector3(-1.85, -0.76, 3.65))
	var br := TableProjection.project_point(Vector3(1.85, -0.76, 3.65))
	var tr := TableProjection.project_point(Vector3(1.85, -0.18, 3.65))
	var tl := TableProjection.project_point(Vector3(-1.85, -0.18, 3.65))
	draw_colored_polygon(PackedVector2Array([tl, tr, br, bl]), Color("#101b33"))
	draw_line(tl, tr, Color(0.18, 0.68, 1.0, 0.65), 2.5, true)
	draw_line(bl, br, Color(0.05, 0.1, 0.2, 0.9), 2.0, true)

	# Spotlight cone onto table
	var spot_poly := PackedVector2Array([
		Vector2(440, -20),
		Vector2(840, -20),
		TableProjection.project_point(Vector3(1.05, 0.0, 0.1)),
		TableProjection.project_point(Vector3(-1.05, 0.0, 0.1)),
	])
	draw_colored_polygon(spot_poly, Color(0.55, 0.80, 1.0, 0.045))

func _draw_table() -> void:
	var hw := TableProjection.TABLE_HALF_W
	var tl_len := TableProjection.TABLE_LENGTH

	# Floor shadow under table
	var s_fl := TableProjection.project_point(Vector3(-hw * 1.08, -0.76, 0.05))
	var s_fr := TableProjection.project_point(Vector3(hw * 1.08, -0.76, 0.05))
	var s_br := TableProjection.project_point(Vector3(hw * 1.08, -0.76, tl_len + 0.1))
	var s_bl := TableProjection.project_point(Vector3(-hw * 1.08, -0.76, tl_len + 0.1))
	draw_colored_polygon(PackedVector2Array([s_fl, s_fr, s_br, s_bl]), Color(0.0, 0.0, 0.0, 0.45))

	# Table legs (4 legs)
	var leg_offsets := [
		Vector3(-hw * 0.82, 0.0, 0.28),
		Vector3(hw * 0.82, 0.0, 0.28),
		Vector3(-hw * 0.82, 0.0, tl_len - 0.28),
		Vector3(hw * 0.82, 0.0, tl_len - 0.28),
	]
	for lo in leg_offsets:
		var top_p := TableProjection.project_point(lo + Vector3(0, -0.05, 0))
		var bot_p := TableProjection.project_point(lo + Vector3(0, -0.76, 0))
		draw_line(top_p, bot_p, Color("#1e293b"), 9.0, true)
		draw_line(top_p, bot_p, Color("#334155"), 3.0, true)

	# Table corners
	var p_nl := TableProjection.project_point(Vector3(-hw, 0.0, 0.0))
	var p_nr := TableProjection.project_point(Vector3(hw, 0.0, 0.0))
	var p_fr := TableProjection.project_point(Vector3(hw, 0.0, tl_len))
	var p_fl := TableProjection.project_point(Vector3(-hw, 0.0, tl_len))

	# Table front apron / thickness
	var ap_nl := TableProjection.project_point(Vector3(-hw, -0.055, 0.0))
	var ap_nr := TableProjection.project_point(Vector3(hw, -0.055, 0.0))
	draw_colored_polygon(PackedVector2Array([p_nl, p_nr, ap_nr, ap_nl]), Color("#0b1f44"))

	# Table top surface with subtle gradient
	var top_colors := PackedColorArray([
		Color("#1d5ec4"),
		Color("#1d5ec4"),
		Color("#113c85"),
		Color("#113c85"),
	])
	draw_polygon(PackedVector2Array([p_nl, p_nr, p_fr, p_fl]), top_colors)

	# Glossy center sheen
	var sh_nl := TableProjection.project_point(Vector3(-hw * 0.45, 0.0, 0.0))
	var sh_nr := TableProjection.project_point(Vector3(hw * 0.45, 0.0, 0.0))
	var sh_fr := TableProjection.project_point(Vector3(hw * 0.45, 0.0, tl_len))
	var sh_fl := TableProjection.project_point(Vector3(-hw * 0.45, 0.0, tl_len))
	draw_colored_polygon(PackedVector2Array([sh_nl, sh_nr, sh_fr, sh_fl]), Color(1.0, 1.0, 1.0, 0.045))

	# White boundary lines
	var line_col := Color(0.95, 0.97, 1.0, 0.92)
	draw_line(p_nl, p_nr, line_col, 4.0, true)
	draw_line(p_fl, p_fr, line_col, 2.5, true)
	draw_line(p_nl, p_fl, line_col, 3.2, true)
	draw_line(p_nr, p_fr, line_col, 3.2, true)

	# Center service line
	var c_near := TableProjection.project_point(Vector3(0.0, 0.0, 0.0))
	var c_far := TableProjection.project_point(Vector3(0.0, 0.0, tl_len))
	draw_line(c_near, c_far, Color(0.95, 0.97, 1.0, 0.65), 2.0, true)

func _draw_ripples() -> void:
	for r in ripples:
		var t: float = r["age"] / 0.45
		var rad := lerpf(0.02, 0.16, t)
		var alpha := (1.0 - t) * 0.75
		var col: Color = r["color"]
		col.a = alpha
		var center: Vector3 = r["pos"]
		var pts := PackedVector2Array()
		const SEGS := 20
		for i in range(SEGS + 1):
			var ang := (float(i) / SEGS) * TAU
			var wp := center + Vector3(cos(ang) * rad, 0.0, sin(ang) * rad)
			pts.append(TableProjection.project_point(wp))
		draw_polyline(pts, col, 2.2, true)

func _draw_arcade_target() -> void:
	var pulse := 0.85 + 0.15 * sin(time_elapsed * 6.0)
	var pts := PackedVector2Array()
	const SEGS := 24
	for i in range(SEGS + 1):
		var ang := (float(i) / SEGS) * TAU
		var wp := arcade_target_pos + Vector3(cos(ang) * arcade_target_radius * pulse, 0.0, sin(ang) * arcade_target_radius * pulse)
		pts.append(TableProjection.project_point(wp))
	draw_colored_polygon(pts, Color(1.0, 0.82, 0.15, 0.18))
	draw_polyline(pts, Color(1.0, 0.85, 0.2, 0.85), 2.5, true)

func _draw_ball_shadow() -> void:
	if ball == null:
		return
	var bx := ball.pos.x
	var bz := ball.pos.z
	if absf(bx) <= TableProjection.TABLE_HALF_W + 0.05 and bz >= -0.05 and bz <= TableProjection.TABLE_LENGTH + 0.05:
		var height := maxf(0.0, ball.pos.y)
		var proj := TableProjection.project(Vector3(bx, 0.002, bz))
		var r_px := clampf(BallPhysics.BALL_RADIUS * proj["scale"] * (1.15 - height * 0.45), 3.0, 16.0)
		var alpha := clampf(0.45 - height * 0.35, 0.08, 0.45)
		draw_circle(proj["pos"], r_px, Color(0.02, 0.05, 0.12, alpha))

func _draw_net() -> void:
	var nz := TableProjection.NET_Z
	var nh := TableProjection.NET_HEIGHT
	var nw := TableProjection.TABLE_HALF_W + TableProjection.NET_OVERHANG

	var vib := sin(time_elapsed * 55.0) * net_ripple * 0.015
	var n_bl := TableProjection.project_point(Vector3(-nw, 0.0, nz))
	var n_br := TableProjection.project_point(Vector3(nw, 0.0, nz))
	var n_tl := TableProjection.project_point(Vector3(-nw, nh + vib * 0.5, nz))
	var n_tr := TableProjection.project_point(Vector3(nw, nh + vib * 0.5, nz))

	# Net posts
	var post_bl := TableProjection.project_point(Vector3(-nw, -0.02, nz))
	var post_br := TableProjection.project_point(Vector3(nw, -0.02, nz))
	draw_line(post_bl, n_tl + Vector2(0, -4), Color("#94a3b8"), 5.0, true)
	draw_line(post_br, n_tr + Vector2(0, -4), Color("#94a3b8"), 5.0, true)

	# Translucent net body
	draw_colored_polygon(PackedVector2Array([n_tl, n_tr, n_br, n_bl]), Color(0.08, 0.12, 0.20, 0.52))

	# Net mesh grid lines
	const V_LINES := 18
	for i in range(1, V_LINES):
		var t := float(i) / V_LINES
		var x := lerpf(-nw, nw, t)
		var local_vib := vib * maxf(0.0, 1.0 - absf(x - net_ripple_x) * 1.5)
		var p1 := TableProjection.project_point(Vector3(x, 0.0, nz + local_vib))
		var p2 := TableProjection.project_point(Vector3(x, nh, nz + local_vib))
		draw_line(p1, p2, Color(0.78, 0.86, 0.96, 0.26), 1.0, true)

	const H_LINES := 4
	for j in range(1, H_LINES):
		var h := nh * (float(j) / H_LINES)
		var p1 := TableProjection.project_point(Vector3(-nw, h, nz))
		var p2 := TableProjection.project_point(Vector3(nw, h, nz))
		draw_line(p1, p2, Color(0.78, 0.86, 0.96, 0.28), 1.0, true)

	# Crisp white top tape
	draw_line(n_tl, n_tr, Color("#f8fafc"), 4.0, true)

func _shot_color(s_type: String) -> Color:
	match s_type:
		"smash": return Color("#ff7b1a")
		"curve": return Color("#38bdf8")
		"topspin": return Color("#fbbf24")
		"backspin": return Color("#c084fc")
		_: return Color(1.0, 1.0, 1.0)

func _draw_ball_and_trail() -> void:
	if ball == null:
		return

	# Draw connected ribbon + tapered trail so spin curves read clearly
	if ball.trail.size() >= 2:
		var prev_screen := Vector2.ZERO
		var prev_valid := false
		for i in range(ball.trail.size()):
			var tp: Dictionary = ball.trail[i]
			var frac := float(i + 1) / float(ball.trail.size())
			var proj := TableProjection.project(tp["pos"])
			var screen_pt: Vector2 = proj["pos"]
			var rad: float = BallPhysics.BALL_RADIUS * float(proj["scale"]) * frac * 0.92
			var s_type := str(tp.get("type", "smash" if tp.get("smash", false) else ("curve" if tp.get("spin", false) else "normal")))
			var base_col := _shot_color(s_type)
			var alpha_scale := 0.52 if s_type != "normal" and s_type != "serve" else 0.28
			var col := Color(base_col.r, base_col.g, base_col.b, frac * alpha_scale)
			if prev_valid:
				draw_line(prev_screen, screen_pt, Color(base_col.r, base_col.g, base_col.b, frac * alpha_scale * 0.72), maxf(rad * 1.35, 2.0), true)
			draw_circle(screen_pt, maxf(rad, 1.5), col)
			prev_screen = screen_pt
			prev_valid = true

	# Draw ball
	var b_proj := TableProjection.project(ball.pos)
	var b_pos: Vector2 = b_proj["pos"]
	var b_rad := clampf(BallPhysics.BALL_RADIUS * 1.18 * float(b_proj["scale"]), 5.5, 24.0)

	# Smash/spin/hit-ready outer aura
	if ball.active and ball.last_hitter == "ai" and ball.vel.z < 0.0 and ball.bounced_on_target_side and ball.pos.z <= 0.38 and ball.pos.z >= -0.36:
		draw_arc(b_pos, b_rad * 1.55, 0.0, TAU, 24, Color(0.25, 0.95, 0.55, 0.72), 2.5, true)
	var aura_col := _shot_color(ball.shot_type)
	if ball.is_smash:
		draw_circle(b_pos, b_rad * 1.65, Color(aura_col.r, aura_col.g, aura_col.b, 0.38))
	elif ball.shot_type in ["curve", "topspin", "backspin"]:
		draw_circle(b_pos, b_rad * 1.48, Color(aura_col.r, aura_col.g, aura_col.b, 0.28))

	# Spinning indicator arc when ball carries significant spin
	var spin_mag := ball.spin.length()
	if ball.active and spin_mag >= 0.85:
		var spin_dir := -1.0 if ball.spin.x < 0.0 else 1.0
		var ang := time_elapsed * (8.0 + spin_mag * 3.5) * spin_dir
		draw_arc(b_pos, b_rad * 1.32, ang, ang + 2.2, 14, Color(aura_col.r, aura_col.g, aura_col.b, 0.78), 2.0, true)

	# Base ball
	var base_col := Color("#fffbeb") if not ball.is_smash else Color("#ffe0b2")
	draw_circle(b_pos, b_rad, base_col)
	# Subtle bottom-right shading
	draw_circle(b_pos + Vector2(b_rad * 0.18, b_rad * 0.18), b_rad * 0.72, Color(0.85, 0.78, 0.65, 0.32))
	# Crisp specular highlight
	draw_circle(b_pos + Vector2(-b_rad * 0.28, -b_rad * 0.28), b_rad * 0.32, Color(1.0, 1.0, 1.0, 0.92))

func _draw_ai_paddle() -> void:
	var proj := TableProjection.project(ai_paddle_pos)
	var p: Vector2 = proj["pos"]
	var s: float = proj["scale"]
	var r := clampf(0.082 * s, 10.0, 42.0)
	var tilt := clampf(ai_paddle_vel.x * 0.08, -0.35, 0.35)

	draw_set_transform(p + shake_offset, tilt, Vector2.ONE)
	# Handle
	draw_rect(Rect2(-r * 0.18, r * 0.65, r * 0.36, r * 0.75), Color("#8b5a2b"))
	# Rim
	draw_circle(Vector2.ZERO, r, Color("#1e293b"))
	# Rubber
	draw_circle(Vector2.ZERO, r * 0.88, Color("#2563eb"))
	# Highlight
	draw_circle(Vector2(-r * 0.2, -r * 0.2), r * 0.45, Color(1.0, 1.0, 1.0, 0.14))
	if ai_swing_flash > 0.0:
		draw_circle(Vector2.ZERO, r * 1.15, Color(0.4, 0.8, 1.0, ai_swing_flash * 0.35))
	draw_set_transform(shake_offset, 0.0, Vector2.ONE)

func _draw_player_paddle() -> void:
	var theme := GameState.get_paddle_theme()
	var render_pos := player_paddle_pos + Vector3(0.0, 0.0, player_paddle_lunge * 0.11)
	var proj := TableProjection.project(render_pos)
	var p: Vector2 = proj["pos"]
	var s: float = proj["scale"]
	var r := clampf(0.088 * s, 26.0, 68.0)

	var tilt := clampf(player_paddle_vel.x * 0.06, -0.42, 0.42)
	var speed := player_paddle_vel.length()

	draw_set_transform(p + shake_offset, tilt, Vector2.ONE)

	# Soft drop shadow
	draw_circle(Vector2(6, 10), r * 0.96, Color(0.0, 0.0, 0.0, 0.28))

	# Wooden handle
	var handle_col: Color = theme["handle"]
	draw_rect(Rect2(-r * 0.18, r * 0.68, r * 0.36, r * 0.85), handle_col.darkened(0.2))
	draw_rect(Rect2(-r * 0.14, r * 0.68, r * 0.28, r * 0.85), handle_col)

	# Blade rim
	draw_circle(Vector2.ZERO, r, Color("#e2e8f0"))
	# Rubber face (slightly translucent so ball behind paddle stays readable!)
	var rubber: Color = theme["rubber"]
	var rim: Color = theme["rim"]
	rubber.a = 0.88
	draw_circle(Vector2.ZERO, r * 0.91, rubber)
	draw_arc(Vector2.ZERO, r * 0.91, 0.0, TAU, 32, rim, 2.5, true)

	# Glossy specular sheen
	draw_arc(Vector2.ZERO, r * 0.68, -2.4, -0.8, 16, Color(1.0, 1.0, 1.0, 0.28), 4.0, true)

	# Swing flash / active swing or chop ring / speed aura
	if player_swing_flash > 0.0 or speed > 2.2:
		var glow_a := maxf(player_swing_flash * 0.45, clampf((speed - 2.2) * 0.12, 0.0, 0.35))
		draw_circle(Vector2.ZERO, r * 1.15, Color(rim.r, rim.g, rim.b, glow_a))
	if absf(player_paddle_lunge) > 0.08:
		var stance_col := Color(1.0, 0.62, 0.15, absf(player_paddle_lunge) * 0.65) if player_paddle_lunge > 0.0 else Color(0.75, 0.52, 0.99, absf(player_paddle_lunge) * 0.65)
		draw_arc(Vector2.ZERO, r * 1.08, 0.0, TAU, 28, stance_col, 3.0, true)

	draw_set_transform(shake_offset, 0.0, Vector2.ONE)

func _draw_sparks() -> void:
	for sp in sparks:
		var t: float = sp["age"] / sp["life"]
		var col: Color = sp["color"]
		col.a = 1.0 - t
		draw_circle(sp["pos"], sp["size"] * (1.0 - t * 0.6), col)

func _draw_popups() -> void:
	for pop in popups:
		var t: float = pop["age"] / pop["life"]
		var alpha := 1.0 if t < 0.6 else (1.0 - (t - 0.6) / 0.4)
		var col: Color = pop["color"]
		col.a = alpha
		var shadow_col := Color(0.0, 0.0, 0.0, alpha * 0.75)
		var txt: String = pop["text"]
		var fsize := 28
		var sz := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize)
		var pos: Vector2 = pop["pos"] - Vector2(sz.x * 0.5, 0.0)
		draw_string(_font, pos + Vector2(2, 2), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, shadow_col)
		draw_string(_font, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)
