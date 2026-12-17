extends Node

## Autoload managing client WebSocket connection, optional embedded direct-host server,
## UPnP port forwarding, RTT ping, and online match session state.

enum ConnState { DISCONNECTED, CONNECTING, CONNECTED }

var conn_state: ConnState = ConnState.DISCONNECTED
var server_url: String = ""
var is_direct_host: bool = false
var host_port: int = NetProtocol.DEFAULT_DIRECT_PORT

var client_id: int = -1
var reconnect_token: String = ""
var ping_ms: int = 0
var server_mode: String = "relay"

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

# Direct host discovery info
var local_lan_ips: PackedStringArray = PackedStringArray()
var upnp_external_ip: String = ""
var upnp_status_text: String = ""

var _ws: WebSocketPeer = null
var _host_server: MatchRelayServer = null
var _pending_action: String = ""
var _pending_room_code: String = ""
var _hello_sent: bool = false
var _no_delay_set: bool = false
var _manual_disconnect: bool = false
var _ping_timer: float = 0.0
var _pose_timer: float = 0.0
var _last_pose_xy: Vector2 = Vector2(999.0, 999.0)

var _upnp_thread: Thread = null
var _upnp_instance: UPNP = null
var _upnp_mapped_port: int = 0

var _reconnect_attempts: int = 0
var _reconnect_timer: float = 0.0
var _awaiting_reconnect: bool = false

# Dedicated server CLI mode
var _cli_server_mode: bool = false

signal state_changed(new_state: ConnState)
signal connected_welcome(mode: String)
signal queue_waiting(position: int)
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
signal host_info_updated(lan_ips: PackedStringArray, external_ip: String, status_text: String)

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
	)
	srv.server_error.connect(func(msg: String) -> void:
		printerr("[SpinMaster Server] Error: " + msg)
		get_tree().quit(1)
	)
	add_child(srv)
	srv.start_server(port, false, "*")

func is_cli_server_mode() -> bool:
	return _cli_server_mode

func _exit_tree() -> void:
	_join_upnp_thread()
	_remove_upnp_mapping()
	stop_all()

func _process(delta: float) -> void:
	if _cli_server_mode:
		return

	if _awaiting_reconnect:
		_reconnect_timer -= delta
		if _reconnect_timer <= 0.0:
			_awaiting_reconnect = false
			_attempt_reconnect()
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

		if not _manual_disconnect and was_in_match and not is_direct_host and not reconnect_token.is_empty() and _reconnect_attempts < 3:
			_reconnect_attempts += 1
			_awaiting_reconnect = true
			_reconnect_timer = 1.5
			error_received.emit("RECONNECTING", "Connection lost — retrying (%d/3)..." % _reconnect_attempts)
			return

		in_online_match = false
		if not _manual_disconnect:
			var msg := reason if not reason.is_empty() else ("Disconnected (code %d)" % code if code >= 0 else "Could not connect to server")
			connection_closed.emit(msg)

func connect_to_relay(raw_url: String, action: String = "", room_to_join: String = "") -> Error:
	var url := NetProtocol.normalize_ws_url(raw_url, NetProtocol.DEFAULT_RELAY_PORT)
	if url.is_empty():
		error_received.emit("INVALID_URL", "Please enter a valid server address")
		return ERR_INVALID_PARAMETER
	stop_all()
	is_direct_host = false
	server_url = url
	_pending_action = action
	_pending_room_code = NetProtocol.sanitize_room_code(room_to_join)
	return _open_socket(url)

func join_direct_host(raw_addr: String) -> Error:
	var url := NetProtocol.normalize_ws_url(raw_addr, NetProtocol.DEFAULT_DIRECT_PORT)
	if url.is_empty():
		error_received.emit("INVALID_URL", "Please enter the host IP:Port or URL")
		return ERR_INVALID_PARAMETER
	stop_all()
	is_direct_host = false
	server_url = url
	_pending_action = ""
	_pending_room_code = ""
	return _open_socket(url)

func host_direct_match(port: int = NetProtocol.DEFAULT_DIRECT_PORT) -> Error:
	stop_all()
	host_port = clampi(port, 1024, 65535)
	is_direct_host = true

	_host_server = MatchRelayServer.new()
	add_child(_host_server)
	var err := _host_server.start_server(host_port, true, "*")
	if err != OK:
		_host_server.queue_free()
		_host_server = null
		is_direct_host = false
		error_received.emit("HOST_FAILED", "Could not listen on port %d (already in use?)" % host_port)
		return err

	local_lan_ips = _gather_lan_ipv4s()
	upnp_external_ip = ""
	upnp_status_text = "Checking UPnP router mapping..."
	host_info_updated.emit(local_lan_ips, upnp_external_ip, upnp_status_text)

	_join_upnp_thread()
	_upnp_thread = Thread.new()
	_upnp_thread.start(_upnp_worker.bind(host_port))

	server_url = "ws://127.0.0.1:%d" % host_port
	_pending_action = ""
	return _open_socket(server_url)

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

func _attempt_reconnect() -> void:
	if server_url.is_empty():
		return
	_open_socket(server_url)

func stop_all() -> void:
	_manual_disconnect = true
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

	if _host_server != null:
		_host_server.stop_server()
		_host_server.queue_free()
		_host_server = null

	_join_upnp_thread()
	_remove_upnp_mapping()
	is_direct_host = false

	if conn_state != ConnState.DISCONNECTED:
		conn_state = ConnState.DISCONNECTED
		state_changed.emit(conn_state)

func leave_match() -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		if in_online_match:
			_send_json({"t": NetProtocol.C_FORFEIT})
			_ws.poll()
	stop_all()

func send_queue_join() -> void:
	_send_json({"t": NetProtocol.C_QUEUE_JOIN})

func send_room_create() -> void:
	_send_json({"t": NetProtocol.C_ROOM_CREATE})

func send_room_join(code: String) -> void:
	_send_json({"t": NetProtocol.C_ROOM_JOIN, "code": NetProtocol.sanitize_room_code(code)})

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
	_send_json({
		"t": NetProtocol.C_MISS_REPORT,
		"seq": seq,
		"reason": reason
	})

func send_rematch_vote(accept: bool) -> void:
	if conn_state != ConnState.CONNECTED:
		return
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
			server_mode = str(msg.get("mode", "relay"))
			_reconnect_attempts = 0
			_send_ping()
			connected_welcome.emit(server_mode)
			if _pending_action == "queue":
				send_queue_join()
			elif _pending_action == "create":
				send_room_create()
			elif _pending_action == "join":
				send_room_join(_pending_room_code)
			_pending_action = ""
			_pending_room_code = ""
		NetProtocol.S_PONG:
			var ts := int(msg.get("ts", 0))
			if ts > 0:
				ping_ms = clampi(Time.get_ticks_msec() - ts, 0, 999)
				ping_updated.emit(ping_ms)
		NetProtocol.S_QUEUE_WAITING:
			queue_waiting.emit(int(msg.get("position", 1)))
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
			var l_pos := NetProtocol.mirror_pos(c_pos, mirrored)
			var l_vel := NetProtocol.mirror_paddle_vel(c_vel, mirrored)
			opponent_pose_received.emit(l_pos, l_vel)
		NetProtocol.S_SHOT_RELAY:
			var c_pos := NetProtocol.vec3_from_dict(msg, "px", "py", "pz")
			var c_vel := NetProtocol.vec3_from_dict(msg, "vx", "vy", "vz")
			var l_pos := NetProtocol.mirror_pos(c_pos, mirrored)
			var l_vel := NetProtocol.mirror_vel(c_vel, mirrored)
			shot_received.emit({
				"seq": int(msg.get("seq", 0)),
				"pos": l_pos,
				"vel": l_vel,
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

func _gather_lan_ipv4s() -> PackedStringArray:
	var res := PackedStringArray()
	for addr in IP.get_local_addresses():
		if addr.is_valid_ip_address() and addr.find(":") == -1 and not addr.begins_with("127.") and not addr.begins_with("169.254."):
			if addr not in res:
				res.append(addr)
	return res

func _upnp_worker(port: int) -> void:
	var upnp := UPNP.new()
	var disc := upnp.discover(1000, 2, "InternetGatewayDevice")
	if disc != UPNP.UPNP_RESULT_SUCCESS:
		call_deferred("_on_upnp_done", upnp, "", false, "No UPnP router found (LAN / Manual Forward / VPN)")
		return
	var map_res := upnp.add_port_mapping(port, port, "SpinMaster Ping Pong", "TCP", 0)
	if map_res != UPNP.UPNP_RESULT_SUCCESS:
		call_deferred("_on_upnp_done", upnp, "", false, "UPnP port map declined (code %d) — use Manual Forward or Relay" % map_res)
		return
	var ext_ip := upnp.query_external_address()
	if ext_ip.is_empty() or not ext_ip.is_valid_ip_address():
		call_deferred("_on_upnp_done", upnp, "", true, "Port %d forwarded via UPnP (lookup external IP manually)" % port)
		return
	call_deferred("_on_upnp_done", upnp, ext_ip, true, "Internet Ready via UPnP (%s:%d)" % [ext_ip, port])

func _on_upnp_done(upnp: UPNP, ext_ip: String, mapped: bool, status: String) -> void:
	if not is_direct_host:
		if mapped:
			upnp.delete_port_mapping(host_port, "TCP")
		return
	_upnp_instance = upnp if mapped else null
	_upnp_mapped_port = host_port if mapped else 0
	upnp_external_ip = ext_ip
	upnp_status_text = status
	host_info_updated.emit(local_lan_ips, upnp_external_ip, upnp_status_text)

func _join_upnp_thread() -> void:
	if _upnp_thread != null and _upnp_thread.is_started():
		_upnp_thread.wait_to_finish()
	_upnp_thread = null

func _remove_upnp_mapping() -> void:
	if _upnp_instance != null and _upnp_mapped_port > 0:
		_upnp_instance.delete_port_mapping(_upnp_mapped_port, "TCP")
		_upnp_instance = null
		_upnp_mapped_port = 0
