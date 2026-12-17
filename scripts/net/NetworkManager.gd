extends Node

## Autoload managing client WebSocket connection to the room-code relay server,
## RTT ping, reconnects, and online match session state.

enum ConnState { DISCONNECTED, CONNECTING, CONNECTED }

var conn_state: ConnState = ConnState.DISCONNECTED
var server_url: String = ""

var client_id: int = -1
var reconnect_token: String = ""
var ping_ms: int = 0

# Active match metadata
var in_online_match: bool = false
var room_code: String = ""
var local_seat: int = 0
var mirrored: bool = false
var opponent_name: String = "Opponent"
var opponent_paddle_idx: int = 1
var initial_server_seat: int = 0
var initial_scores: Array[int] = [0, 0]
var match_reconnected: bool = false

var _ws: WebSocketPeer = null
var _pending_action: String = ""
var _pending_room_code: String = ""
var _hello_sent: bool = false
var _no_delay_set: bool = false
var _manual_disconnect: bool = false
var _ping_timer: float = 0.0
var _pose_timer: float = 0.0
var _last_pose_xy: Vector2 = Vector2(999.0, 999.0)

var _reconnect_attempts: int = 0
var _reconnect_timer: float = 0.0
var _awaiting_reconnect: bool = false
var _cli_server_mode: bool = false

var discovered_lan_url: String = ""
var _lan_scan_udp: PacketPeerUDP = null
var _lan_scan_timer: float = 0.0
var _lan_retry_sent: bool = false
var _lan_scan_port: int = NetProtocol.LAN_DISCOVERY_PORT
var _lan_found_msec: int = 0
var _pending_auto_connect: bool = false

signal state_changed(new_state: ConnState)
signal lan_server_found(ws_url: String)
signal lan_scan_finished(ws_url: String)
signal room_created(code: String)
signal match_started(info: Dictionary)
signal opponent_pose_received(local_pos: Vector3, local_vel: Vector2)
signal shot_received(shot: Dictionary)
signal point_over_received(info: Dictionary)
signal match_over_received(info: Dictionary)
signal opponent_disconnected(grace_sec: int)
signal opponent_reconnected()
signal opponent_left()
signal rematch_status_received(p0_ready: bool, p1_ready: bool)
signal rematch_started(server_seat: int)
signal ping_updated(ms: int)
signal error_received(code: String, msg: String)
signal connection_closed(reason: String)

func _ready() -> void:
	var user_args := OS.get_cmdline_user_args()
	var all_args := OS.get_cmdline_args()
	if "--server" in user_args or "--server" in all_args:
		_start_cli_dedicated_server(user_args + all_args)

func _start_cli_dedicated_server(args: PackedStringArray) -> void:
	_cli_server_mode = true
	var port := NetProtocol.DEFAULT_RELAY_PORT
	var env_port := OS.get_environment("PORT")
	if not env_port.is_empty() and env_port.is_valid_int():
		port = int(env_port)
	for i in range(args.size()):
		if args[i] == "--port" and i + 1 < args.size() and args[i + 1].is_valid_int():
			port = int(args[i + 1])

	var srv := MatchRelayServer.new()
	srv.server_started.connect(func(p: int) -> void:
		print("[SpinMaster Server] Listening for WebSocket connections on 0.0.0.0:%d" % p)
		var lan_urls := NetProtocol.format_lan_urls(p)
		if not lan_urls.is_empty():
			print("[SpinMaster Server] LAN Wi-Fi URL(s): %s (UDP auto-discovery on port %d)" % [lan_urls, NetProtocol.LAN_DISCOVERY_PORT])
	)
	srv.server_error.connect(func(msg: String) -> void:
		printerr("[SpinMaster Server] Error: " + msg)
		get_tree().quit(1)
	)
	add_child(srv)
	srv.start_server(port, "*")

func is_cli_server_mode() -> bool:
	return _cli_server_mode

func _exit_tree() -> void:
	stop_all()

func _process(delta: float) -> void:
	if _cli_server_mode:
		return

	_poll_lan_scan(delta)

	if _awaiting_reconnect:
		_reconnect_timer -= delta
		if _reconnect_timer <= 0.0:
			_awaiting_reconnect = false
			_open_socket(server_url)
		return

	if _ws == null:
		return

	_ws.poll()
	var st := _ws.get_ready_state()

	if st == WebSocketPeer.STATE_OPEN:
		if not _no_delay_set:
			_ws.set_no_delay(true)
			_no_delay_set = true
		if conn_state != ConnState.CONNECTED:
			conn_state = ConnState.CONNECTED
			state_changed.emit(conn_state)
		if not _hello_sent:
			_send_hello()
			_hello_sent = true

		_ping_timer += delta
		if _ping_timer >= NetProtocol.PING_INTERVAL:
			_ping_timer = 0.0
			_send_ping()

		_pose_timer += delta

		while _ws.get_available_packet_count() > 0:
			var pkt := _ws.get_packet()
			if _ws.was_string_packet():
				var msg := NetProtocol.decode(pkt.get_string_from_utf8())
				if not msg.is_empty():
					_handle_server_msg(msg)

	elif st == WebSocketPeer.STATE_CLOSED:
		var code := _ws.get_close_code()
		var reason := _ws.get_close_reason()
		_ws = null
		var was_in_match := in_online_match
		conn_state = ConnState.DISCONNECTED
		state_changed.emit(conn_state)

		if not _manual_disconnect and was_in_match and not reconnect_token.is_empty() and _reconnect_attempts < 3:
			_reconnect_attempts += 1
			_awaiting_reconnect = true
			_reconnect_timer = 1.5
			error_received.emit("RECONNECTING", "Connection lost — retrying (%d/3)..." % _reconnect_attempts)
			return

		in_online_match = false
		if not _manual_disconnect:
			if server_url == discovered_lan_url:
				discovered_lan_url = ""
				_lan_found_msec = 0
			var msg := reason if not reason.is_empty() else ("Disconnected (code %d)" % code if code >= 0 else "Could not connect to room server")
			connection_closed.emit(msg)

func start_lan_scan(timeout_sec: float = 0.9, discovery_port: int = NetProtocol.LAN_DISCOVERY_PORT) -> void:
	stop_lan_scan()
	_lan_scan_port = discovery_port
	_lan_scan_timer = maxf(timeout_sec, 0.1)
	_lan_retry_sent = false
	_lan_scan_udp = PacketPeerUDP.new()
	_lan_scan_udp.set_broadcast_enabled(true)
	if _lan_scan_udp.bind(0, "0.0.0.0") != OK:
		_lan_scan_udp = null
		_lan_scan_timer = 0.0
		_finish_lan_scan("")
		return
	_send_lan_probe()

func stop_lan_scan() -> void:
	if _lan_scan_udp != null:
		_lan_scan_udp.close()
		_lan_scan_udp = null
	_lan_scan_timer = 0.0
	_lan_retry_sent = false

func _send_lan_probe() -> void:
	if _lan_scan_udp == null:
		return
	var pkt := NetProtocol.LAN_DISCOVER_MAGIC.to_utf8_buffer()
	for target in NetProtocol.get_lan_broadcast_targets():
		_lan_scan_udp.set_dest_address(target, _lan_scan_port)
		_lan_scan_udp.put_packet(pkt)

func _poll_lan_scan(delta: float) -> void:
	if _lan_scan_udp == null:
		return
	var found_best := ""
	while _lan_scan_udp.get_available_packet_count() > 0:
		var raw := _lan_scan_udp.get_packet().get_string_from_utf8()
		var pkt_ip := _lan_scan_udp.get_packet_ip()
		if pkt_ip.begins_with("::ffff:"):
			pkt_ip = pkt_ip.substr(7)
		var msg := NetProtocol.decode(raw)
		if str(msg.get("t", "")) != NetProtocol.LAN_OFFER_MAGIC:
			continue
		if int(msg.get("v", 0)) != NetProtocol.PROTO_VERSION:
			continue
		var port := int(msg.get("port", NetProtocol.DEFAULT_RELAY_PORT))
		if pkt_ip.is_empty() or port <= 0:
			continue
		var candidate := "ws://%s:%d" % [pkt_ip, port]
		if found_best.is_empty() or (found_best.begins_with("ws://127.0.0.1:") and not pkt_ip.begins_with("127.")):
			found_best = candidate

	if not found_best.is_empty():
		discovered_lan_url = found_best
		_lan_found_msec = Time.get_ticks_msec()
		lan_server_found.emit(found_best)
		_finish_lan_scan(found_best)
		return

	_lan_scan_timer -= delta
	if not _lan_retry_sent and _lan_scan_timer <= 0.6:
		_lan_retry_sent = true
		_send_lan_probe()
	if _lan_scan_timer <= 0.0:
		_finish_lan_scan("")

func _finish_lan_scan(found_url: String) -> void:
	stop_lan_scan()
	lan_scan_finished.emit(found_url)
	if not _pending_auto_connect:
		return
	_pending_auto_connect = false
	if found_url.is_empty():
		var act := _pending_action
		_pending_action = ""
		_pending_room_code = ""
		if not act.is_empty():
			error_received.emit("LAN_NOT_FOUND", "No SpinMaster server found on Wi-Fi. Start the server or click (Change) to enter IP.")
		return
	server_url = found_url
	_open_socket(found_url)

func create_room(raw_url: String) -> Error:
	return _connect_and_act(raw_url, "create", "")

func join_room(raw_url: String, code: String) -> Error:
	return _connect_and_act(raw_url, "join", NetProtocol.sanitize_room_code(code))

func _connect_and_act(raw_url: String, action: String, code: String) -> Error:
	var url := NetProtocol.normalize_ws_url(raw_url, NetProtocol.DEFAULT_RELAY_PORT)
	if url.is_empty():
		error_received.emit("INVALID_URL", "Room server address is empty")
		return ERR_INVALID_PARAMETER
	stop_all()
	_pending_action = action
	_pending_room_code = code
	if url == NetProtocol.AUTO_RELAY_TOKEN:
		if not discovered_lan_url.is_empty() and (Time.get_ticks_msec() - _lan_found_msec) <= 5000:
			server_url = discovered_lan_url
			return _open_socket(discovered_lan_url)
		_pending_auto_connect = true
		conn_state = ConnState.CONNECTING
		state_changed.emit(conn_state)
		start_lan_scan(0.9)
		return OK
	server_url = url
	return _open_socket(url)

func _open_socket(url: String) -> Error:
	_manual_disconnect = false
	_hello_sent = false
	_no_delay_set = false
	_ping_timer = 0.0
	_ws = WebSocketPeer.new()
	conn_state = ConnState.CONNECTING
	state_changed.emit(conn_state)
	var err := _ws.connect_to_url(url)
	if err != OK:
		_ws = null
		conn_state = ConnState.DISCONNECTED
		state_changed.emit(conn_state)
		error_received.emit("CONNECT_FAILED", "Failed to connect to %s" % url)
	return err

func stop_all() -> void:
	_manual_disconnect = true
	_pending_auto_connect = false
	stop_lan_scan()
	_awaiting_reconnect = false
	_reconnect_attempts = 0
	in_online_match = false
	_pending_action = ""
	_pending_room_code = ""
	reconnect_token = ""

	if _ws != null:
		if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			_send_json({"t": NetProtocol.C_ROOM_LEAVE})
			_ws.poll()
			_ws.close(1000, "Client left")
			_ws.poll()
		_ws = null

	if conn_state != ConnState.DISCONNECTED:
		conn_state = ConnState.DISCONNECTED
		state_changed.emit(conn_state)

func leave_match() -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		if in_online_match:
			_send_json({"t": NetProtocol.C_FORFEIT})
			_ws.poll()
	stop_all()

func send_pose(local_pos: Vector3, local_vel: Vector2, force: bool = false) -> void:
	if not in_online_match or conn_state != ConnState.CONNECTED:
		return
	var xy := Vector2(local_pos.x, local_pos.y)
	if not force:
		if _pose_timer < NetProtocol.POSE_INTERVAL:
			return
		if xy.distance_squared_to(_last_pose_xy) < 0.00002 and local_vel.length_squared() < 0.01:
			return
	_pose_timer = 0.0
	_last_pose_xy = xy

	var c_pos := NetProtocol.mirror_pos(local_pos, mirrored)
	var c_vel := NetProtocol.mirror_paddle_vel(local_vel, mirrored)
	_send_json({
		"t": NetProtocol.C_POSE,
		"x": snappedf(c_pos.x, 0.001),
		"y": snappedf(c_pos.y, 0.001),
		"vx": snappedf(c_vel.x, 0.01),
		"vy": snappedf(c_vel.y, 0.01)
	})

func send_shot(seq: int, local_pos: Vector3, local_vel: Vector3, spin: Vector2, is_smash: bool, is_spin: bool, is_serve: bool) -> void:
	if not in_online_match or conn_state != ConnState.CONNECTED:
		return
	var c_pos := NetProtocol.mirror_pos(local_pos, mirrored)
	var c_vel := NetProtocol.mirror_vel(local_vel, mirrored)
	_send_json({
		"t": NetProtocol.C_SHOT,
		"seq": seq,
		"px": c_pos.x,
		"py": c_pos.y,
		"pz": c_pos.z,
		"vx": c_vel.x,
		"vy": c_vel.y,
		"vz": c_vel.z,
		"sx": spin.x,
		"sy": spin.y,
		"smash": is_smash,
		"spin": is_spin,
		"serve": is_serve,
		"client_ms": Time.get_ticks_msec()
	})

func send_miss_report(seq: int, reason: String) -> void:
	if not in_online_match or conn_state != ConnState.CONNECTED:
		return
	_send_json({"t": NetProtocol.C_MISS_REPORT, "seq": seq, "reason": reason})

func send_rematch_vote(accept: bool) -> void:
	if conn_state == ConnState.CONNECTED:
		_send_json({"t": NetProtocol.C_REMATCH_VOTE, "accept": accept})

func _send_hello() -> void:
	var payload := {
		"t": NetProtocol.C_HELLO,
		"v": NetProtocol.PROTO_VERSION,
		"name": GameState.nickname,
		"paddle_idx": GameState.selected_paddle_idx
	}
	if _awaiting_reconnect or (_reconnect_attempts > 0 and not reconnect_token.is_empty()):
		payload["token"] = reconnect_token
	_send_json(payload)

func _send_ping() -> void:
	_send_json({
		"t": NetProtocol.C_PING,
		"ts": Time.get_ticks_msec(),
		"rtt_ms": ping_ms
	})

func _send_json(msg: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(NetProtocol.encode(msg))

func _handle_server_msg(msg: Dictionary) -> void:
	var t := str(msg.get("t", ""))
	match t:
		NetProtocol.S_WELCOME:
			client_id = int(msg.get("client_id", -1))
			reconnect_token = str(msg.get("token", reconnect_token))
			_reconnect_attempts = 0
			_send_ping()
			if _pending_action == "create":
				_send_json({"t": NetProtocol.C_ROOM_CREATE})
			elif _pending_action == "join":
				_send_json({"t": NetProtocol.C_ROOM_JOIN, "code": _pending_room_code})
			_pending_action = ""
			_pending_room_code = ""
		NetProtocol.S_PONG:
			var ts := int(msg.get("ts", 0))
			if ts > 0:
				ping_ms = clampi(Time.get_ticks_msec() - ts, 0, 999)
				ping_updated.emit(ping_ms)
		NetProtocol.S_ROOM_CREATED:
			room_code = str(msg.get("code", ""))
			room_created.emit(room_code)
		NetProtocol.S_MATCH_START:
			in_online_match = true
			room_code = str(msg.get("room_code", ""))
			local_seat = int(msg.get("seat", 0))
			mirrored = (local_seat == 1)
			opponent_name = str(msg.get("opp_name", "Opponent"))
			opponent_paddle_idx = int(msg.get("opp_paddle_idx", 1))
			initial_server_seat = int(msg.get("server_seat", 0))
			initial_scores.assign([int(msg.get("p0_score", 0)), int(msg.get("p1_score", 0))])
			match_reconnected = bool(msg.get("reconnected", false))
			_reconnect_attempts = 0
			match_started.emit(msg)
		NetProtocol.S_OPP_POSE:
			var c_pos := Vector3(float(msg.get("x", 0.0)), float(msg.get("y", 0.25)), 2.84 if local_seat == 0 else -0.05)
			var c_vel := Vector2(float(msg.get("vx", 0.0)), float(msg.get("vy", 0.0)))
			opponent_pose_received.emit(
				NetProtocol.mirror_pos(c_pos, mirrored),
				NetProtocol.mirror_paddle_vel(c_vel, mirrored)
			)
		NetProtocol.S_SHOT_RELAY:
			var c_pos := NetProtocol.vec3_from_dict(msg, "px", "py", "pz")
			var c_vel := NetProtocol.vec3_from_dict(msg, "vx", "vy", "vz")
			shot_received.emit({
				"seq": int(msg.get("seq", 0)),
				"pos": NetProtocol.mirror_pos(c_pos, mirrored),
				"vel": NetProtocol.mirror_vel(c_vel, mirrored),
				"spin": Vector2(float(msg.get("sx", 0.0)), float(msg.get("sy", 0.0))),
				"is_smash": bool(msg.get("smash", false)),
				"is_spin": bool(msg.get("spin", false)),
				"is_serve": bool(msg.get("serve", false)),
				"transit_ms": int(msg.get("transit_ms", 40)),
				"rally": int(msg.get("rally", 1))
			})
		NetProtocol.S_POINT_OVER:
			point_over_received.emit(msg)
		NetProtocol.S_MATCH_OVER:
			match_over_received.emit(msg)
		NetProtocol.S_OPP_DISCONNECTED:
			opponent_disconnected.emit(int(msg.get("grace_sec", 10)))
		NetProtocol.S_OPP_RECONNECTED:
			opponent_reconnected.emit()
		NetProtocol.S_OPP_LEFT:
			opponent_left.emit()
		NetProtocol.S_REMATCH_STATUS:
			rematch_status_received.emit(bool(msg.get("p0_ready", false)), bool(msg.get("p1_ready", false)))
		NetProtocol.S_REMATCH_START:
			rematch_started.emit(int(msg.get("server_seat", 0)))
		NetProtocol.S_ERROR:
			error_received.emit(str(msg.get("code", "ERR")), str(msg.get("msg", "Unknown error")))
