extends Node2D

var _t: float = 0.0

func _process(delta: float) -> void:
	_t += delta
	queue_redraw()

func _draw() -> void:
	# Deep stadium backdrop
	draw_rect(Rect2(0, 0, 1280, 720), Color("#070d1b"))
	draw_circle(Vector2(640, 180), 480, Color(0.08, 0.19, 0.42, 0.35))
	draw_circle(Vector2(640, 520), 420, Color(0.06, 0.15, 0.32, 0.25))

	# Perspective table silhouette in background
	var hw := TableProjection.TABLE_HALF_W
	var tl := TableProjection.TABLE_LENGTH
	var p_nl := TableProjection.project_point(Vector3(-hw, 0.0, 0.0))
	var p_nr := TableProjection.project_point(Vector3(hw, 0.0, 0.0))
	var p_fr := TableProjection.project_point(Vector3(hw, 0.0, tl))
	var p_fl := TableProjection.project_point(Vector3(-hw, 0.0, tl))
	draw_colored_polygon(PackedVector2Array([p_nl, p_nr, p_fr, p_fl]), Color(0.09, 0.28, 0.58, 0.45))
	draw_line(p_nl, p_nr, Color(1, 1, 1, 0.25), 3.0, true)
	draw_line(p_nl, p_fl, Color(1, 1, 1, 0.25), 2.5, true)
	draw_line(p_nr, p_fr, Color(1, 1, 1, 0.25), 2.5, true)
	draw_line(p_fl, p_fr, Color(1, 1, 1, 0.25), 2.0, true)

	# Animated bouncing ping-pong ball across the background table
	var z := 1.37 + sin(_t * 2.2) * 1.15
	var x := cos(_t * 1.3) * 0.45
	var y := absf(sin(_t * 4.4)) * 0.36 + 0.02
	var proj := TableProjection.project(Vector3(x, y, z))
	var sh_proj := TableProjection.project(Vector3(x, 0.002, z))
	var rad := clampf(BallPhysics.BALL_RADIUS * proj["scale"], 5.0, 20.0)
	draw_circle(sh_proj["pos"], rad * 0.9, Color(0, 0, 0, 0.3))
	draw_circle(proj["pos"], rad, Color("#fffbeb"))
	draw_circle(proj["pos"] + Vector2(-rad * 0.25, -rad * 0.25), rad * 0.32, Color(1, 1, 1, 0.9))
