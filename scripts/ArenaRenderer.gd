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

# Optional Arcade Tour stage theme (empty = classic stadium)
var stage_theme: Dictionary = {}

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
	var scenery: Dictionary = stage_theme.get("scenery", {})
	var sky_top: Color = scenery.get("sky_top", Color("#070c18"))
	var sky_bot: Color = scenery.get("sky_bot", Color("#0b1834"))
	var floor_col: Color = scenery.get("floor_col", Color("#0b1324"))
	var glow_col: Color = scenery.get("glow_col", Color(0.11, 0.27, 0.55, 0.26))
	var barrier_col: Color = scenery.get("barrier_col", Color("#101b33"))
	var accent_col: Color = scenery.get("accent_col", Color(0.18, 0.68, 1.0, 0.75))
	var scenery_id: String = str(scenery.get("id", "classic"))

	var horizon_y := TableProjection.project_point(Vector3(0.0, -0.76, 4.4)).y

	# Deep arena sky backdrop gradient (oversized for any aspect ratio)
	var sky_poly := PackedVector2Array([
		Vector2(-500, -400),
		Vector2(2100, -400),
		Vector2(2100, horizon_y + 10),
		Vector2(-500, horizon_y + 10),
	])
	draw_polygon(sky_poly, PackedColorArray([sky_top, sky_top, sky_bot, sky_bot]))

	# Upper stadium atmospheric glow
	draw_circle(Vector2(640, 120), 460, Color(glow_col.r, glow_col.g, glow_col.b, glow_col.a * 0.85))
	draw_circle(Vector2(640, 240), 300, Color(glow_col.r, glow_col.g, glow_col.b, glow_col.a * 0.55))

	# Stadium floor horizon (oversized below)
	draw_rect(Rect2(-500, horizon_y, 2600, 1200), floor_col)

	# Stage-specific distant scenery & animated atmosphere
	_draw_scenery_backdrop(scenery_id, horizon_y, accent_col)

	# Far tournament barrier / LED board
	var bl := TableProjection.project_point(Vector3(-1.85, -0.76, 3.65))
	var br := TableProjection.project_point(Vector3(1.85, -0.76, 3.65))
	var tr := TableProjection.project_point(Vector3(1.85, -0.18, 3.65))
	var tl := TableProjection.project_point(Vector3(-1.85, -0.18, 3.65))
	draw_colored_polygon(PackedVector2Array([tl, tr, br, bl]), barrier_col)
	draw_line(tl, tr, Color(accent_col.r, accent_col.g, accent_col.b, 0.72), 2.5, true)
	draw_line(bl, br, Color(0.05, 0.08, 0.14, 0.9), 2.0, true)

	# Spotlight cone onto table
	var spot_poly := PackedVector2Array([
		Vector2(440, -20),
		Vector2(840, -20),
		TableProjection.project_point(Vector3(1.05, 0.0, 0.1)),
		TableProjection.project_point(Vector3(-1.05, 0.0, 0.1)),
	])
	draw_colored_polygon(spot_poly, Color(accent_col.r, accent_col.g, accent_col.b, 0.048))

func _draw_scenery_backdrop(scenery_id: String, horizon_y: float, accent_col: Color) -> void:
	match scenery_id:
		"backyard":
			# Distant wooden fence & cozy dusk bushes + overhead string lights
			draw_rect(Rect2(-20, horizon_y - 34, 1320, 34), Color("#2a1c12"))
			for fx in range(20, 1280, 48):
				draw_line(Vector2(fx, horizon_y - 40), Vector2(fx, horizon_y), Color("#422b1b"), 6.0)
			for bx: int in [90, 210, 1060, 1180]:
				draw_circle(Vector2(bx, horizon_y - 16), 44, Color("#153821"))
			for i in range(11):
				var lx := 60.0 + i * 116.0
				var sag := sin((float(i) / 10.0) * PI) * 34.0
				var ly := 44.0 + sag
				if i < 10:
					var nx := 60.0 + (i + 1) * 116.0
					var ny := 44.0 + sin((float(i + 1) / 10.0) * PI) * 34.0
					draw_line(Vector2(lx, ly), Vector2(nx, ny), Color(0.1, 0.1, 0.1, 0.8), 2.0)
				var pulse := 0.75 + 0.25 * sin(time_elapsed * 2.5 + i)
				draw_circle(Vector2(lx, ly + 6), 11.0, Color(1.0, 0.78, 0.28, 0.22 * pulse))
				draw_circle(Vector2(lx, ly + 6), 4.5, Color(1.0, 0.90, 0.55, 0.92 * pulse))
		"gym":
			# Hardwood floor planks + wall panels + overhead gym lamps
			for px in range(-200, 1500, 110):
				draw_line(Vector2(640 + (px - 640) * 0.45, horizon_y), Vector2(px, 760), Color(0.18, 0.10, 0.04, 0.45), 2.0)
			for wx: int in [140, 340, 940, 1140]:
				draw_rect(Rect2(wx - 45, 58, 90, 62), Color(0.28, 0.36, 0.55, 0.28))
				draw_rect(Rect2(wx - 35, 28, 70, 16), Color("#e2e8f0"))
				draw_circle(Vector2(wx, 52), 45, Color(1.0, 0.85, 0.45, 0.12))
			for bi in range(4):
				var bx := 120.0 + bi * 340.0
				draw_colored_polygon(PackedVector2Array([Vector2(bx, 20), Vector2(bx + 36, 20), Vector2(bx + 36, 95), Vector2(bx + 18, 112), Vector2(bx, 95)]), Color(0.85, 0.28, 0.18, 0.45))
		"beach":
			# Glowing sunset sun, ocean strip with waves, and curved palm silhouettes
			draw_circle(Vector2(640, horizon_y - 42), 68, Color(1.0, 0.75, 0.28, 0.35))
			draw_circle(Vector2(640, horizon_y - 42), 44, Color("#fde047"))
			draw_rect(Rect2(-40, horizon_y - 26, 1360, 26), Color("#0e4a6f"))
			for wi in range(10):
				var wx := fmod(wi * 140.0 + time_elapsed * 22.0, 1340.0) - 30.0
				draw_line(Vector2(wx, horizon_y - 12 + (wi % 2) * 5), Vector2(wx + 54, horizon_y - 12 + (wi % 2) * 5), Color(0.75, 0.94, 1.0, 0.35), 2.0)
			for side: float in [-1.0, 1.0]:
				var base_x := 640.0 + side * 525.0
				var top_p := Vector2(base_x - side * 42.0, horizon_y - 175.0)
				draw_line(Vector2(base_x, horizon_y + 18), top_p, Color("#1e1b18"), 14.0, true)
				for a in range(5):
					var ang := -0.4 + a * 0.45 + sin(time_elapsed * 1.4 + a) * 0.04
					var tip := top_p + Vector2(cos(ang) * 90.0 * -side, sin(ang) * 55.0)
					draw_line(top_p, tip, Color("#0f291e"), 7.0, true)
		"dojo":
			# Crimson shoji panels, glowing paper lanterns, drifting sakura petals
			for sx in range(40, 1260, 160):
				draw_rect(Rect2(sx, 36, 120, horizon_y - 48), Color(0.28, 0.10, 0.12, 0.35))
				draw_rect(Rect2(sx, 36, 120, horizon_y - 48), Color(0.55, 0.28, 0.22, 0.35), false, 2.0)
			for lx: float in [170.0, 1110.0]:
				var sway := sin(time_elapsed * 1.6 + lx) * 4.0
				draw_line(Vector2(lx, 0), Vector2(lx + sway, 68), Color("#1f2937"), 2.0)
				draw_circle(Vector2(lx + sway, 94), 34, Color(1.0, 0.35, 0.25, 0.22))
				draw_circle(Vector2(lx + sway, 94), 22, Color("#f87171"))
			for pi in range(14):
				var px := fmod(pi * 97.0 + time_elapsed * (24.0 + (pi % 3) * 8.0), 1320.0) - 20.0
				var py := fmod(pi * 53.0 + time_elapsed * (18.0 + (pi % 4) * 5.0), 340.0)
				draw_circle(Vector2(px, py), 3.5, Color(1.0, 0.72, 0.85, 0.65))
		"cyber":
			# Perspective neon grid floor + skyline monoliths + equalizer bars
			for gx in range(-400, 1700, 120):
				draw_line(Vector2(640 + (gx - 640) * 0.35, horizon_y), Vector2(gx, 760), Color(0.85, 0.20, 0.95, 0.28), 1.5)
			for gy in range(1, 7):
				var yy := horizon_y + pow(float(gy) / 6.0, 1.8) * 320.0
				draw_line(Vector2(-40, yy), Vector2(1320, yy), Color(0.14, 0.85, 0.96, 0.22), 1.5)
			for bx: int in [75, 160, 235, 1015, 1095, 1175]:
				var bh := 95.0 + float((bx * 17) % 90)
				draw_rect(Rect2(bx, horizon_y - bh, 52, bh), Color("#14092b"))
				draw_line(Vector2(bx, horizon_y - bh), Vector2(bx + 52, horizon_y - bh), Color("#22d3ee"), 2.5)
			for ei in range(16):
				var ex := 360.0 + ei * 36.0
				var eh := 12.0 + absf(sin(time_elapsed * 4.5 + ei * 0.7)) * 28.0
				draw_rect(Rect2(ex, horizon_y - eh, 20, eh), Color(0.14, 0.85, 0.96, 0.45))
		"ice":
			# Arctic aurora + jagged snow-capped peaks + falling snow
			for ai in range(3):
				var pts := PackedVector2Array()
				for s in range(16):
					var ax := float(s) * 90.0 - 20.0
					var ay := 72.0 + ai * 26.0 + sin(time_elapsed * 0.8 + s * 0.6 + ai) * 18.0
					pts.append(Vector2(ax, ay))
				draw_polyline(pts, Color(0.25, 0.95, 0.82, 0.16), 18.0, true)
			var peaks: Array[Vector2] = [Vector2(80, 110), Vector2(260, 145), Vector2(460, 95), Vector2(820, 105), Vector2(1020, 140), Vector2(1190, 90)]
			for pk: Vector2 in peaks:
				var base_y := horizon_y
				draw_colored_polygon(PackedVector2Array([Vector2(pk.x - 135, base_y), pk, Vector2(pk.x + 135, base_y)]), Color("#103252"))
				draw_colored_polygon(PackedVector2Array([Vector2(pk.x - 42, lerpf(pk.y, base_y, 0.32)), pk, Vector2(pk.x + 42, lerpf(pk.y, base_y, 0.32))]), Color("#e0f2fe"))
			for si in range(22):
				var sx := fmod(si * 67.0 + sin(time_elapsed + si) * 18.0, 1300.0)
				var sy := fmod(si * 43.0 + time_elapsed * (26.0 + (si % 3) * 9.0), 420.0)
				draw_circle(Vector2(sx, sy), 2.5, Color(0.92, 0.98, 1.0, 0.6))
		"volcano":
			# Basalt pillars, molten magma horizon glow, rising embers
			for px: int in [85, 220, 1040, 1165]:
				draw_rect(Rect2(px - 28, 30, 56, horizon_y - 30), Color("#1b0c0a"))
				draw_line(Vector2(px + 28, 30), Vector2(px + 28, horizon_y), Color(1.0, 0.38, 0.08, 0.45), 2.0)
			draw_rect(Rect2(-40, horizon_y - 12, 1360, 16), Color(1.0, 0.35, 0.05, 0.45))
			for ei in range(22):
				var ex := fmod(ei * 61.0 + sin(time_elapsed * 1.5 + ei) * 20.0, 1280.0)
				var ey := horizon_y - fmod(ei * 37.0 + time_elapsed * (45.0 + (ei % 4) * 14.0), 260.0)
				draw_circle(Vector2(ex, ey), 2.8, Color(1.0, 0.62, 0.12, 0.72))
		"rain":
			# Tokyo night towers + vertical neon strips + falling rain streaks
			for tx: int in [60, 150, 230, 990, 1080, 1180]:
				var th := 130.0 + float((tx * 13) % 95)
				draw_rect(Rect2(tx, horizon_y - th, 68, th), Color("#0a1224"))
				draw_line(Vector2(tx + 12, horizon_y - th + 16), Vector2(tx + 12, horizon_y - 18), Color(0.45, 0.55, 1.0, 0.55), 3.0)
			for ri in range(32):
				var rx := fmod(ri * 47.0 - time_elapsed * 90.0, 1320.0)
				if rx < 0.0:
					rx += 1320.0
				var ry := fmod(ri * 59.0 + time_elapsed * 420.0, 620.0)
				draw_line(Vector2(rx, ry), Vector2(rx - 8.0, ry + 24.0), Color(0.62, 0.74, 1.0, 0.24), 1.5)
		"space":
			# Starfield, nebula glow, ringed planet, orbital floor grid
			for si in range(42):
				var sx := float((si * 173 + 41) % 1260) + 10.0
				var sy := float((si * 97 + 23) % int(maxf(horizon_y - 20.0, 100.0))) + 10.0
				var tw := 0.45 + 0.55 * absf(sin(time_elapsed * 2.2 + si))
				draw_circle(Vector2(sx, sy), 1.4 + float(si % 2), Color(0.92, 0.94, 1.0, tw * 0.8))
			draw_circle(Vector2(1010, 118), 50, Color("#7e22ce"))
			draw_circle(Vector2(996, 106), 44, Color("#a855f7"))
			draw_arc(Vector2(1010, 118), 86, -0.35, PI + 0.35, 24, Color(0.92, 0.72, 1.0, 0.55), 5.0, true)
			for gx in range(-300, 1600, 160):
				draw_line(Vector2(640 + (gx - 640) * 0.4, horizon_y), Vector2(gx, 760), Color(0.65, 0.45, 1.0, 0.20), 1.5)
		"stadium":
			# Championship gold tier lights, camera flashes, dual gold spotlights
			for tier in range(3):
				var ty := horizon_y - 24.0 - tier * 26.0
				draw_line(Vector2(40, ty), Vector2(1240, ty), Color(0.85, 0.68, 0.22, 0.18), 6.0)
			for fi in range(18):
				var fx := 90.0 + fi * 64.0
				var fy := horizon_y - 26.0 - float((fi * 7) % 3) * 26.0
				var flash := pow(maxf(0.0, sin(time_elapsed * 4.0 + fi * 1.9)), 8.0)
				draw_circle(Vector2(fx, fy), 3.0 + flash * 5.0, Color(1.0, 0.92, 0.55, 0.25 + flash * 0.75))
			for i in range(8):
				var bx := 140.0 + i * 140.0
				draw_circle(Vector2(bx, 68.0), 28.0, Color(1.0, 0.82, 0.25, 0.14))
		_:
			# Subtle animated arena bokeh lights (classic)
			for i in range(10):
				var bx := 110.0 + i * 118.0
				var by := 88.0 + sin(time_elapsed * 0.9 + i * 1.3) * 10.0
				var col := Color(0.25, 0.65, 1.0, 0.10) if i % 2 == 0 else Color(1.0, 0.72, 0.25, 0.08)
				draw_circle(Vector2(bx, by), 22.0 + (i % 3) * 8.0, col)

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

	var tbl: Dictionary = stage_theme.get("table", {})
	var t_top: Color = tbl.get("top", Color("#1d5ec4"))
	var t_bot: Color = tbl.get("bottom", Color("#113c85"))
	var t_apron: Color = tbl.get("apron", Color("#0b1f44"))
	var line_col: Color = tbl.get("line", Color(0.95, 0.97, 1.0, 0.92))

	# Table front apron / thickness
	var ap_nl := TableProjection.project_point(Vector3(-hw, -0.055, 0.0))
	var ap_nr := TableProjection.project_point(Vector3(hw, -0.055, 0.0))
	draw_colored_polygon(PackedVector2Array([p_nl, p_nr, ap_nr, ap_nl]), t_apron)

	# Table top surface with subtle gradient
	var top_colors := PackedColorArray([t_top, t_top, t_bot, t_bot])
	draw_polygon(PackedVector2Array([p_nl, p_nr, p_fr, p_fl]), top_colors)

	# Glossy center sheen
	var sh_nl := TableProjection.project_point(Vector3(-hw * 0.45, 0.0, 0.0))
	var sh_nr := TableProjection.project_point(Vector3(hw * 0.45, 0.0, 0.0))
	var sh_fr := TableProjection.project_point(Vector3(hw * 0.45, 0.0, tl_len))
	var sh_fl := TableProjection.project_point(Vector3(-hw * 0.45, 0.0, tl_len))
	draw_colored_polygon(PackedVector2Array([sh_nl, sh_nr, sh_fr, sh_fl]), Color(1.0, 1.0, 1.0, 0.045))

	# Boundary lines
	draw_line(p_nl, p_nr, line_col, 4.0, true)
	draw_line(p_fl, p_fr, line_col, 2.5, true)
	draw_line(p_nl, p_fl, line_col, 3.2, true)
	draw_line(p_nr, p_fr, line_col, 3.2, true)

	# Center service line
	var c_near := TableProjection.project_point(Vector3(0.0, 0.0, 0.0))
	var c_far := TableProjection.project_point(Vector3(0.0, 0.0, tl_len))
	draw_line(c_near, c_far, Color(line_col.r, line_col.g, line_col.b, 0.65), 2.0, true)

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

	var net_cfg: Dictionary = stage_theme.get("net", {})
	var net_body: Color = net_cfg.get("body", Color(0.08, 0.12, 0.20, 0.52))
	var net_tape: Color = net_cfg.get("tape", Color("#f8fafc"))
	var net_post: Color = net_cfg.get("post", Color("#94a3b8"))
	var net_mesh: Color = net_cfg.get("mesh", Color(0.78, 0.86, 0.96, 0.26))

	# Net posts
	var post_bl := TableProjection.project_point(Vector3(-nw, -0.02, nz))
	var post_br := TableProjection.project_point(Vector3(nw, -0.02, nz))
	draw_line(post_bl, n_tl + Vector2(0, -4), net_post, 5.0, true)
	draw_line(post_br, n_tr + Vector2(0, -4), net_post, 5.0, true)

	# Translucent net body
	draw_colored_polygon(PackedVector2Array([n_tl, n_tr, n_br, n_bl]), net_body)

	# Net mesh grid lines
	const V_LINES := 18
	for i in range(1, V_LINES):
		var t := float(i) / V_LINES
		var x := lerpf(-nw, nw, t)
		var local_vib := vib * maxf(0.0, 1.0 - absf(x - net_ripple_x) * 1.5)
		var p1 := TableProjection.project_point(Vector3(x, 0.0, nz + local_vib))
		var p2 := TableProjection.project_point(Vector3(x, nh, nz + local_vib))
		draw_line(p1, p2, net_mesh, 1.0, true)

	const H_LINES := 4
	for j in range(1, H_LINES):
		var h := nh * (float(j) / H_LINES)
		var p1 := TableProjection.project_point(Vector3(-nw, h, nz))
		var p2 := TableProjection.project_point(Vector3(nw, h, nz))
		draw_line(p1, p2, net_mesh, 1.0, true)

	# Crisp top tape
	draw_line(n_tl, n_tr, net_tape, 4.0, true)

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

	var ball_cfg: Dictionary = stage_theme.get("ball", {})
	var stage_ball_col: Color = ball_cfg.get("col", Color("#fffbeb"))
	var stage_ball_shade: Color = ball_cfg.get("shade", Color(0.85, 0.78, 0.65, 0.32))
	var stage_ball_glow: Color = ball_cfg.get("glow", Color(1.0, 1.0, 1.0))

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
			var base_col := _shot_color(s_type) if s_type != "normal" and s_type != "serve" else stage_ball_glow
			var alpha_scale := 0.52 if s_type != "normal" and s_type != "serve" else 0.30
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
	elif not ball_cfg.is_empty():
		draw_circle(b_pos, b_rad * 1.35, Color(stage_ball_glow.r, stage_ball_glow.g, stage_ball_glow.b, 0.22))

	# Spinning indicator arc when ball carries significant spin
	var spin_mag := ball.spin.length()
	if ball.active and spin_mag >= 0.85:
		var spin_dir := -1.0 if ball.spin.x < 0.0 else 1.0
		var ang := time_elapsed * (8.0 + spin_mag * 3.5) * spin_dir
		draw_arc(b_pos, b_rad * 1.32, ang, ang + 2.2, 14, Color(aura_col.r, aura_col.g, aura_col.b, 0.78), 2.0, true)

	# Base ball
	var base_col := stage_ball_col if not ball.is_smash else stage_ball_col.lerp(Color("#ffd180"), 0.5)
	draw_circle(b_pos, b_rad, base_col)
	# Subtle bottom-right shading
	draw_circle(b_pos + Vector2(b_rad * 0.18, b_rad * 0.18), b_rad * 0.72, stage_ball_shade)
	# Crisp specular highlight
	draw_circle(b_pos + Vector2(-b_rad * 0.28, -b_rad * 0.28), b_rad * 0.32, Color(1.0, 1.0, 1.0, 0.92))

func _draw_ai_paddle() -> void:
	var proj := TableProjection.project(ai_paddle_pos)
	var p: Vector2 = proj["pos"]
	var s: float = proj["scale"]
	var r := clampf(0.082 * s, 10.0, 42.0)
	var tilt := clampf(ai_paddle_vel.x * 0.08, -0.35, 0.35)
	var p_cfg: Dictionary = stage_theme.get("paddle", {})
	var handle_col: Color = p_cfg.get("handle", Color("#8b5a2b"))
	var rim_col: Color = p_cfg.get("rim", Color("#1e293b"))
	var rubber_col: Color = p_cfg.get("rubber", Color("#2563eb"))

	draw_set_transform(p + shake_offset, tilt, Vector2.ONE)
	# Handle
	draw_rect(Rect2(-r * 0.18, r * 0.65, r * 0.36, r * 0.75), handle_col)
	# Rim
	draw_circle(Vector2.ZERO, r, rim_col)
	# Rubber
	draw_circle(Vector2.ZERO, r * 0.88, rubber_col)
	# Highlight
	draw_circle(Vector2(-r * 0.2, -r * 0.2), r * 0.45, Color(1.0, 1.0, 1.0, 0.14))
	if ai_swing_flash > 0.0:
		draw_circle(Vector2.ZERO, r * 1.15, Color(rim_col.r, rim_col.g, rim_col.b, ai_swing_flash * 0.38))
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
