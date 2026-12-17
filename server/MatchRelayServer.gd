class_name MatchRelayServer
extends Node

## Multi-room WebSocket room-code relay & authoritative physics referee.

const CODE_ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const MAX_PACKETS_PER_PEER_TICK := 32

var listen_port: int = NetProtocol.DEFAULT_RELAY_PORT
var bind_address: String = "*"

var _tcp_server: TCPServer = TCPServer.new()
var _udp_discovery: PacketPeerUDP = null
var _discovery_enabled: bool = false
var _running: bool = false
var _next_client_id: int = 1

# client_id -> { "ws": WebSocketPeer, "no_delay_set": bool, "hello_done": bool, "name": String, "paddle_idx": int, "rtt_ms": int, "room_code": String, "token": String }
var _clients: Dictionary = {}
# room_code -> MatchRoom
var _rooms: Dictionary = {}

signal server_started(port: int)
signal server_error(msg: String)

func start_server(port: int = NetProtocol.DEFAULT_RELAY_PORT, address: String = "*", discovery_port: int = NetProtocol.LAN_DISCOVERY_PORT) -> Error:
	stop_server()
	listen_port = port
	bind_address = address
	var err := _tcp_server.listen(listen_port, bind_address)
	if err != OK:
		server_error.emit("Failed to listen on port %d (err=%d)" % [listen_port, err])
		return err
	if discovery_port > 0 and (bind_address == "*" or bind_address == "0.0.0.0"):
		_udp_discovery = PacketPeerUDP.new()
		if _udp_discovery.bind(discovery_port, "0.0.0.0") == OK:
			_discovery_enabled = true
		else:
			_udp_discovery = null
			_discovery_enabled = false
	_running = true
	server_started.emit(listen_port)
	return OK

func stop_server() -> void:
	_running = false
	_discovery_enabled = false
	if _udp_discovery != null:
		_udp_discovery.close()
		_udp_discovery = null
	for cid in _clients.keys():
		var ws: WebSocketPeer = _clients[cid]["ws"]
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			ws.close(1000, "Server stopped")
	_clients.clear()
	_rooms.clear()
	if _tcp_server.is_listening():
		_tcp_server.stop()

func _exit_tree() -> void:
	stop_server()

func _physics_process(delta: float) -> void:
	if not _running:
		return
	_poll_discovery()
	_accept_new_connections()
	_poll_clients()
	_tick_rooms(delta)

func _poll_discovery() -> void:
	if not _discovery_enabled or _udp_discovery == null:
		return
	var processed := 0
	while _udp_discovery.get_available_packet_count() > 0 and processed < 16:
		processed += 1
		var raw := _udp_discovery.get_packet().get_string_from_utf8().strip_edges()
		var peer_ip := _udp_discovery.get_packet_ip()
		var peer_port := _udp_discovery.get_packet_port()
		var is_probe := (raw == NetProtocol.LAN_DISCOVER_MAGIC)
		if not is_probe:
			var parsed := NetProtocol.decode(raw)
			is_probe = (str(parsed.get("t", "")) == NetProtocol.LAN_DISCOVER_MAGIC)
		if is_probe and not peer_ip.is_empty() and peer_port > 0:
			var reply := NetProtocol.encode({
				"t": NetProtocol.LAN_OFFER_MAGIC,
				"v": NetProtocol.PROTO_VERSION,
				"port": listen_port,
				"rooms": _rooms.size()
			})
			_udp_discovery.set_dest_address(peer_ip, peer_port)
			_udp_discovery.put_packet(reply.to_utf8_buffer())

func _accept_new_connections() -> void:
	while _tcp_server.is_connection_available():
		var tcp := _tcp_server.take_connection()
		if tcp == null:
			break
		tcp.set_no_delay(true)
		var ws := WebSocketPeer.new()
		if ws.accept_stream(tcp) != OK:
			continue
		var cid := _next_client_id
		_next_client_id += 1
		_clients[cid] = {
			"ws": ws,
			"no_delay_set": false,
			"hello_done": false,
			"name": "Player",
			"paddle_idx": 0,
			"rtt_ms": 40,
			"room_code": "",
			"token": _make_token(cid)
		}

func _poll_clients() -> void:
	var to_remove: Array[int] = []
	for cid in _clients.keys():
		var entry: Dictionary = _clients[cid]
		var ws: WebSocketPeer = entry["ws"]
		ws.poll()
		var state := ws.get_ready_state()
		if state == WebSocketPeer.STATE_OPEN:
			if not bool(entry["no_delay_set"]):
				ws.set_no_delay(true)
				entry["no_delay_set"] = true
			var count := 0
			while ws.get_available_packet_count() > 0 and count < MAX_PACKETS_PER_PEER_TICK:
				count += 1
				var pkt := ws.get_packet()
				if ws.was_string_packet():
					var msg := NetProtocol.decode(pkt.get_string_from_utf8())
					if not msg.is_empty():
						_handle_client_msg(cid, msg)
		elif state == WebSocketPeer.STATE_CLOSED:
			to_remove.append(cid)

	for cid in to_remove:
		_on_client_disconnected(cid)

func _tick_rooms(delta: float) -> void:
	for code in _rooms.keys():
		if _rooms.has(code):
			(_rooms[code] as MatchRoom).tick(delta)

func _send_client(cid: int, msg: Dictionary) -> void:
	if not _clients.has(cid):
		return
	var ws: WebSocketPeer = _clients[cid]["ws"]
	if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send_text(NetProtocol.encode(msg))

func _send_error(cid: int, code: String, text: String) -> void:
	_send_client(cid, {
		"t": NetProtocol.S_ERROR,
		"code": code,
		"msg": text
	})

func _handle_client_msg(cid: int, msg: Dictionary) -> void:
	if not _clients.has(cid):
		return
	var t := str(msg.get("t", ""))
	var client: Dictionary = _clients[cid]

	if t == NetProtocol.C_HELLO:
		var ver := int(msg.get("v", 0))
		if ver != NetProtocol.PROTO_VERSION:
			_send_error(cid, "VERSION", "Protocol mismatch (server v%d)" % NetProtocol.PROTO_VERSION)
			return
		client["hello_done"] = true
		client["name"] = NetProtocol.sanitize_name(str(msg.get("name", "Player")))
		client["paddle_idx"] = clampi(int(msg.get("paddle_idx", 0)), 0, 3)

		var reconnect_tok := str(msg.get("token", ""))
		if not reconnect_tok.is_empty() and _try_reconnect(cid, reconnect_tok):
			return

		_send_client(cid, {
			"t": NetProtocol.S_WELCOME,
			"v": NetProtocol.PROTO_VERSION,
			"client_id": cid,
			"token": client["token"]
		})
		return

	if not bool(client["hello_done"]):
		return

	match t:
		NetProtocol.C_PING:
			var ts := int(msg.get("ts", 0))
			var reported_rtt := int(msg.get("rtt_ms", client["rtt_ms"]))
			client["rtt_ms"] = clampi(reported_rtt, 0, 400)
			_send_client(cid, {
				"t": NetProtocol.S_PONG,
				"ts": ts,
				"server_ms": Time.get_ticks_msec()
			})
		NetProtocol.C_ROOM_CREATE:
			_leave_current_room(cid)
			var code := _generate_room_code()
			var room := _create_room(code)
			room.add_player(cid, client["name"], client["paddle_idx"], client["token"])
			client["room_code"] = code
			_send_client(cid, {"t": NetProtocol.S_ROOM_CREATED, "code": code})
		NetProtocol.C_ROOM_JOIN:
			var code := NetProtocol.sanitize_room_code(str(msg.get("code", "")))
			if code.is_empty() or not _rooms.has(code):
				_send_error(cid, "NO_ROOM", "Room '%s' not found" % code)
				return
			var room: MatchRoom = _rooms[code]
			if room.is_full():
				_send_error(cid, "ROOM_FULL", "Room '%s' is already full" % code)
				return
			_leave_current_room(cid)
			room.add_player(cid, client["name"], client["paddle_idx"], client["token"])
			client["room_code"] = code
			if room.is_full():
				room.start_match()
		NetProtocol.C_ROOM_LEAVE:
			_leave_current_room(cid)
		NetProtocol.C_POSE:
			var room := _get_client_room(cid)
			if room != null:
				room.handle_pose(room.find_seat_by_client(cid), msg)
		NetProtocol.C_SHOT:
			var room := _get_client_room(cid)
			if room != null:
				var seat := room.find_seat_by_client(cid)
				if seat >= 0:
					var opp_entry: Dictionary = room.seats[1 - seat]
					var opp_cid := int(opp_entry.get("client_id", -1))
					var opp_rtt := int(_clients.get(opp_cid, {}).get("rtt_ms", 40))
					room.handle_shot(seat, msg, int(client["rtt_ms"]), opp_rtt)
		NetProtocol.C_MISS_REPORT:
			var room := _get_client_room(cid)
			if room != null:
				room.handle_miss_report(room.find_seat_by_client(cid), msg)
		NetProtocol.C_FORFEIT:
			var room := _get_client_room(cid)
			if room != null:
				room.handle_forfeit(room.find_seat_by_client(cid))
		NetProtocol.C_REMATCH_VOTE:
			var room := _get_client_room(cid)
			if room != null:
				room.handle_rematch_vote(room.find_seat_by_client(cid), bool(msg.get("accept", true)))

func _create_room(code: String) -> MatchRoom:
	var room := MatchRoom.new(code)
	room.send_to_seat.connect(func(seat: int, payload: Dictionary) -> void:
		if seat < 0 or seat > 1 or room.seats[seat].is_empty():
			return
		_send_client(int(room.seats[seat]["client_id"]), payload)
	)
	room.broadcast.connect(func(payload: Dictionary) -> void:
		for i in range(2):
			if not room.seats[i].is_empty() and bool(room.seats[i]["connected"]):
				_send_client(int(room.seats[i]["client_id"]), payload)
	)
	room.room_finished.connect(_cleanup_room)
	_rooms[code] = room
	return room

func _cleanup_room(code: String) -> void:
	if not _rooms.has(code):
		return
	var room: MatchRoom = _rooms[code]
	for i in range(2):
		if not room.seats[i].is_empty():
			var cid := int(room.seats[i]["client_id"])
			if _clients.has(cid) and str(_clients[cid]["room_code"]) == code:
				_clients[cid]["room_code"] = ""
	_rooms.erase(code)

func _get_client_room(cid: int) -> MatchRoom:
	if not _clients.has(cid):
		return null
	var code := str(_clients[cid]["room_code"])
	if code.is_empty() or not _rooms.has(code):
		return null
	return _rooms[code]

func _leave_current_room(cid: int) -> void:
	var room := _get_client_room(cid)
	if room == null:
		return
	var seat := room.find_seat_by_client(cid)
	if seat >= 0:
		if room.phase == MatchRoom.RoomPhase.WAITING:
			_cleanup_room(room.room_code)
			return
		var other := 1 - seat
		if room.phase != MatchRoom.RoomPhase.MATCH_OVER:
			room.handle_forfeit(seat)
		if not room.seats[other].is_empty() and bool(room.seats[other]["connected"]):
			_send_client(int(room.seats[other]["client_id"]), {"t": NetProtocol.S_OPP_LEFT})
		room.seats[seat] = {}
	_clients[cid]["room_code"] = ""
	if room.seat_count() == 0:
		_cleanup_room(room.room_code)

func _try_reconnect(cid: int, token: String) -> bool:
	for code in _rooms.keys():
		var room: MatchRoom = _rooms[code]
		var seat := room.find_seat_by_token(token)
		if seat >= 0 and not bool(room.seats[seat]["connected"]):
			_clients[cid]["room_code"] = code
			_clients[cid]["token"] = token
			_send_client(cid, {
				"t": NetProtocol.S_WELCOME,
				"v": NetProtocol.PROTO_VERSION,
				"client_id": cid,
				"token": token
			})
			room.mark_reconnected(seat, cid)
			return true
	return false

func _on_client_disconnected(cid: int) -> void:
	var room := _get_client_room(cid)
	if room != null:
		var seat := room.find_seat_by_client(cid)
		if seat >= 0:
			if room.phase == MatchRoom.RoomPhase.WAITING:
				_cleanup_room(room.room_code)
			else:
				room.mark_disconnected(seat)
	_clients.erase(cid)

func _generate_room_code() -> String:
	for _attempt in range(32):
		var code := ""
		for _i in range(5):
			code += CODE_ALPHABET[randi() % CODE_ALPHABET.length()]
		if not _rooms.has(code):
			return code
	return "R%04d" % (randi() % 10000)

func _make_token(cid: int) -> String:
	return "%d-%d-%d" % [Time.get_ticks_usec(), cid, randi()]
