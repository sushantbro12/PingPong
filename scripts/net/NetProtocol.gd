class_name NetProtocol
extends RefCounted

## Shared online 1v1 wire protocol, validation bounds, and coordinate mirroring helpers.

const PROTO_VERSION := 1
const DEFAULT_RELAY_PORT := 8080
const LAN_DISCOVERY_PORT := 42880
const LAN_DISCOVER_MAGIC := "SPINMASTER_DISCOVER_V1"
const LAN_OFFER_MAGIC := "SPINMASTER_SERVER_V1"
const AUTO_RELAY_TOKEN := "auto"
const MAX_BALL_SPEED := 24.0
const MAX_SPIN_X := 2.5
const MAX_SPIN_Y := 1.5
const POSE_INTERVAL := 0.04 # 25 Hz paddle pose updates
const PING_INTERVAL := 2.0
const DISCONNECT_GRACE_SEC := 10.0

# Client -> Server message types
const C_HELLO := "hello"
const C_ROOM_CREATE := "room_create"
const C_ROOM_JOIN := "room_join"
const C_ROOM_LEAVE := "room_leave"
const C_POSE := "pose"
const C_SHOT := "shot"
const C_MISS_REPORT := "miss_report"
const C_REMATCH_VOTE := "rematch_vote"
const C_FORFEIT := "forfeit"
const C_PING := "ping"

# Server -> Client message types
const S_WELCOME := "welcome"
const S_ROOM_CREATED := "room_created"
const S_MATCH_START := "match_start"
const S_OPP_POSE := "opp_pose"
const S_SHOT_RELAY := "shot_relay"
const S_POINT_OVER := "point_over"
const S_MATCH_OVER := "match_over"
const S_OPP_DISCONNECTED := "opp_disconnected"
const S_OPP_RECONNECTED := "opp_reconnected"
const S_OPP_LEFT := "opp_left"
const S_REMATCH_STATUS := "rematch_status"
const S_REMATCH_START := "rematch_start"
const S_ERROR := "error"
const S_PONG := "pong"

static func mirror_pos(pos: Vector3, mirrored: bool) -> Vector3:
	## Convert between canonical arena space and Seat 1's rotated local view (involution).
	if not mirrored:
		return pos
	return Vector3(-pos.x, pos.y, TableProjection.TABLE_LENGTH - pos.z)

static func mirror_vel(vel: Vector3, mirrored: bool) -> Vector3:
	## Convert velocity between canonical space and Seat 1's rotated local view (involution).
	if not mirrored:
		return vel
	return Vector3(-vel.x, vel.y, -vel.z)

static func mirror_paddle_vel(pv: Vector2, mirrored: bool) -> Vector2:
	if not mirrored:
		return pv
	return Vector2(-pv.x, pv.y)

static func encode(msg: Dictionary) -> String:
	return JSON.stringify(msg)

static func decode(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) == TYPE_DICTIONARY:
		return parsed as Dictionary
	return {}

static func sanitize_name(raw: String) -> String:
	var cleaned := raw.strip_edges()
	var out := ""
	for i in range(cleaned.length()):
		var ch := cleaned.unicode_at(i)
		if (ch >= 32 and ch <= 126):
			out += cleaned[i]
		if out.length() >= 14:
			break
	out = out.strip_edges()
	return out if not out.is_empty() else "Player"

static func sanitize_room_code(raw: String) -> String:
	var upper := raw.strip_edges().to_upper()
	var out := ""
	for i in range(upper.length()):
		var c := upper[i]
		if (c >= "A" and c <= "Z") or (c >= "0" and c <= "9"):
			out += c
		if out.length() >= 8:
			break
	return out

static func normalize_ws_url(raw: String, default_port: int = DEFAULT_RELAY_PORT) -> String:
	## Normalize user-entered IP, host:port, domain, "auto", or ws:// / wss:// URL into a valid WebSocket URL.
	var s := raw.strip_edges()
	if s.is_empty():
		return ""
	if s.to_lower() == AUTO_RELAY_TOKEN:
		return AUTO_RELAY_TOKEN
	var scheme := ""
	var rest := s
	if s.begins_with("ws://"):
		scheme = "ws://"
		rest = s.substr(5)
	elif s.begins_with("wss://"):
		scheme = "wss://"
		rest = s.substr(6)
	elif s.begins_with("http://"):
		scheme = "ws://"
		rest = s.substr(7)
	elif s.begins_with("https://"):
		scheme = "wss://"
		rest = s.substr(8)

	var host_part := rest
	var path_part := ""
	var slash_idx := rest.find("/")
	if slash_idx >= 0:
		host_part = rest.substr(0, slash_idx)
		path_part = rest.substr(slash_idx)

	# Strip accidental trailing period from copy-pasted URLs (breaks TLS SAN verification)
	while host_part.ends_with("."):
		host_part = host_part.left(host_part.length() - 1)
	if host_part.is_empty():
		return ""

	if not scheme.is_empty():
		return scheme + host_part + path_part

	var has_port := false
	if host_part.begins_with("["):
		has_port = host_part.find("]:") >= 0
	elif host_part.find(":") >= 0:
		has_port = true

	if has_port:
		return "ws://" + host_part + path_part

	var looks_local := host_part == "localhost" or host_part.is_valid_ip_address()
	if looks_local:
		return "ws://%s:%d%s" % [host_part, default_port, path_part]
	return "wss://%s%s" % [host_part, path_part]

static func is_private_lan_ipv4(ip: String) -> bool:
	var parts := ip.split(".")
	if parts.size() != 4:
		return false
	for p in parts:
		if not p.is_valid_int():
			return false
	var a := int(parts[0])
	var b := int(parts[1])
	if a == 10 or (a == 192 and b == 168):
		return true
	if a == 172 and b >= 16 and b <= 31:
		return true
	return false

static func get_local_lan_ips() -> PackedStringArray:
	var out := PackedStringArray()
	for addr in IP.get_local_addresses():
		if is_private_lan_ipv4(addr) and addr not in out:
			out.append(addr)
	return out

static func format_lan_urls(port: int) -> String:
	var urls := PackedStringArray()
	for ip in get_local_lan_ips():
		urls.append("ws://%s:%d" % [ip, port])
	return ", ".join(urls)

static func get_lan_broadcast_targets() -> PackedStringArray:
	var targets := PackedStringArray()
	for addr in get_local_lan_ips():
		var parts := addr.split(".")
		var bcast := "%s.%s.%s.255" % [parts[0], parts[1], parts[2]]
		if bcast not in targets:
			targets.append(bcast)
	if "255.255.255.255" not in targets:
		targets.append("255.255.255.255")
	if "127.0.0.1" not in targets:
		targets.append("127.0.0.1")
	return targets

static func vec3_from_dict(d: Dictionary, px_k: String = "px", py_k: String = "py", pz_k: String = "pz") -> Vector3:
	return Vector3(float(d.get(px_k, 0.0)), float(d.get(py_k, 0.0)), float(d.get(pz_k, 0.0)))
