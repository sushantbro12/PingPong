class_name TableProjection
extends RefCounted

# Standard ITTF table dimensions in meters
const TABLE_HALF_W: float = 0.7625
const TABLE_LENGTH: float = 2.74
const NET_Z: float = 1.37
const NET_HEIGHT: float = 0.1525
const NET_OVERHANG: float = 0.12

# Camera setup (behind & above player's end for clear perspective)
const CAM_POS := Vector3(0.0, 1.12, -1.62)
const LOOK_TARGET := Vector3(0.0, 0.02, 1.37)
const FOCAL_LEN: float = 920.0
const SCREEN_CENTER := Vector2(640.0, 405.0)

static var _forward: Vector3
static var _right: Vector3
static var _up: Vector3
static var _initialized: bool = false

static func _ensure_init() -> void:
	if _initialized:
		return
	_forward = (LOOK_TARGET - CAM_POS).normalized()
	_right = Vector3.UP.cross(_forward).normalized()
	_up = _forward.cross(_right).normalized()
	_initialized = true

static func project(world_pos: Vector3) -> Dictionary:
	_ensure_init()
	var rel := world_pos - CAM_POS
	var lz := rel.dot(_forward)
	if lz < 0.15:
		lz = 0.15
	var lx := rel.dot(_right)
	var ly := rel.dot(_up)
	var scale := FOCAL_LEN / lz
	var screen := Vector2(
		SCREEN_CENTER.x + lx * scale,
		SCREEN_CENTER.y - ly * scale
	)
	return {
		"pos": screen,
		"scale": scale,
		"depth": lz
	}

static func project_point(world_pos: Vector3) -> Vector2:
	return project(world_pos)["pos"]

static func screen_to_plane_z(screen_pos: Vector2, plane_z: float) -> Vector3:
	_ensure_init()
	var dx := (screen_pos.x - SCREEN_CENTER.x) / FOCAL_LEN
	var dy := -(screen_pos.y - SCREEN_CENTER.y) / FOCAL_LEN
	var ray_dir := (_forward + _right * dx + _up * dy).normalized()
	if absf(ray_dir.z) < 0.001:
		return Vector3(0.0, 0.2, plane_z)
	var t := (plane_z - CAM_POS.z) / ray_dir.z
	t = maxf(t, 0.1)
	return CAM_POS + ray_dir * t
