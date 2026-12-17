extends SceneTree

## Headless integration test suite for Online 1v1 Multiplayer:
## 1) Mirrored BallPhysics symmetry
## 2) Relay server room create/join, pose relay, rally shots, point scoring, forfeit
## 3) Quick Match queue & Direct Host auto-room
## 4) OnlineLobby & online GameArena scene instantiation

func _init() -> void:
	call_deferred("_run_tests")

func _fail(msg: String) -> void:
	push_error("ONLINE TEST FAILED: " + msg)
	printerr("ONLINE TEST FAILED: " + msg)
	quit(1)

func _pump(server: MatchRelayServer, clients: Array[WebSocketPeer], frames: int = 10) -> Array[Array]:
	var out: Array[Array] = []
	for _c in clients:
		out.append([])
	for _f in range(frames):
		server._physics_process(1.0 / 60.0)
		for idx in range(clients.size()):
			var ws := clients[idx]
			ws.poll()
			while ws.get_available_packet_count() > 0:
				var pkt := ws.get_packet()
				if ws.was_string_packet():
					var d := NetProtocol.decode(pkt.get_string_from_utf8())
					if not d.is_empty():
						out[idx].append(d)
		await process_frame
	return out

func _wait_until(server: MatchRelayServer, clients: Array[WebSocketPeer], max_frames: int, pred: Callable) -> Array[Array]:
	var collected: Array[Array] = []
	for _c in clients:
		collected.append([])
	for _f in range(max_frames):
		var batch := await _pump(server, clients, 1)
		for idx in range(clients.size()):
			for m in batch[idx]:
				collected[idx].append(m)
		if pred.call(collected):
			return collected
	return collected

func _find_msg(msgs: Array, msg_type: String) -> Dictionary:
	for m in msgs:
		if str(m.get("t", "")) == msg_type:
			return m
	return {}

func _run_tests() -> void:
	await process_frame

	# 1. Verify mirrored BallPhysics symmetry with spin + table bounce
	var b1 := BallPhysics.new()
	var b2 := BallPhysics.new()
	var p_start := Vector3(-0.2, 0.28, 0.05)
	var v_start := Vector3(0.4, 1.35, 4.4)
	var spin := Vector2(1.1, 0.5)
	b1.launch(p_start, v_start, spin, "player", false, true, false)
	b2.launch(NetProtocol.mirror_pos(p_start, true), NetProtocol.mirror_vel(v_start, true), spin, "ai", false, true, false)
	for _i in range(45):
		b1.step(1.0 / 60.0)
		b2.step(1.0 / 60.0)
	var m_pos := NetProtocol.mirror_pos(b1.pos, true)
	var m_vel := NetProtocol.mirror_vel(b1.vel, true)
	if m_pos.distance_to(b2.pos) > 0.002 or m_vel.distance_to(b2.vel) > 0.002:
		_fail("Mirrored physics diverged: %s vs %s" % [str(m_pos), str(b2.pos)])
		return
	if not b1.bounced_on_target_side or not b2.bounced_on_target_side:
		_fail("Mirrored ball did not bounce symmetrically")
		return

	# 2. Verify URL normalization
	if NetProtocol.normalize_ws_url("192.168.1.10:8765") != "ws://192.168.1.10:8765":
		_fail("normalize_ws_url ip:port failed")
		return
	if NetProtocol.normalize_ws_url("spinmaster.example.com") != "wss://spinmaster.example.com":
		_fail("normalize_ws_url domain failed")
		return

	# 3. Verify OnlineLobby.tscn & GameArena.tscn in ONLINE_1V1 mode load cleanly
	var lobby_scene := load("res://scenes/OnlineLobby.tscn") as PackedScene
	if lobby_scene == null:
		_fail("OnlineLobby.tscn failed to load")
		return
	var lobby := lobby_scene.instantiate()
	root.add_child(lobby)
	await process_frame
	lobby.queue_free()
	await process_frame

	# 4. End-to-end Relay Server Room, Rally, Scoring, and Forfeit test
	var relay := MatchRelayServer.new()
	root.add_child(relay)
	var relay_port := 18871
	if relay.start_server(relay_port, false, "127.0.0.1") != OK:
		_fail("Failed to start test relay server")
		return

	var c0 := WebSocketPeer.new()
	var c1 := WebSocketPeer.new()
	c0.connect_to_url("ws://127.0.0.1:%d" % relay_port)
	c1.connect_to_url("ws://127.0.0.1:%d" % relay_port)

	var peers: Array[WebSocketPeer] = [c0, c1]
	await _wait_until(relay, peers, 120, func(_m: Array) -> bool:
		return c0.get_ready_state() == WebSocketPeer.STATE_OPEN and c1.get_ready_state() == WebSocketPeer.STATE_OPEN
	)
	if c0.get_ready_state() != WebSocketPeer.STATE_OPEN or c1.get_ready_state() != WebSocketPeer.STATE_OPEN:
		_fail("WebSocket peers failed to open")
		return

	c0.send_text(NetProtocol.encode({"t": NetProtocol.C_HELLO, "v": NetProtocol.PROTO_VERSION, "name": "Alice", "paddle_idx": 0}))
	c1.send_text(NetProtocol.encode({"t": NetProtocol.C_HELLO, "v": NetProtocol.PROTO_VERSION, "name": "Bob", "paddle_idx": 2}))
	var welcomes := await _wait_until(relay, peers, 60, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_WELCOME).is_empty() and not _find_msg(col[1], NetProtocol.S_WELCOME).is_empty()
	)
	if _find_msg(welcomes[0], NetProtocol.S_WELCOME).is_empty():
		_fail("Missing welcome packet")
		return

	c0.send_text(NetProtocol.encode({"t": NetProtocol.C_ROOM_CREATE}))
	var created_msgs := await _wait_until(relay, peers, 60, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_ROOM_CREATED).is_empty()
	)
	var created := _find_msg(created_msgs[0], NetProtocol.S_ROOM_CREATED)
	var code := str(created.get("code", ""))
	if code.length() < 4:
		_fail("Invalid room code created: " + code)
		return

	c1.send_text(NetProtocol.encode({"t": NetProtocol.C_ROOM_JOIN, "code": code}))
	var started_msgs := await _wait_until(relay, peers, 60, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_MATCH_START).is_empty() and not _find_msg(col[1], NetProtocol.S_MATCH_START).is_empty()
	)
	var m0 := _find_msg(started_msgs[0], NetProtocol.S_MATCH_START)
	var m1 := _find_msg(started_msgs[1], NetProtocol.S_MATCH_START)
	if m0.is_empty() or m1.is_empty():
		_fail("Match did not start on room join")
		return
	var server_seat := int(m0["server_seat"])
	var recv_seat := 1 - server_seat

	# Pose relay test
	c0.send_text(NetProtocol.encode({"t": NetProtocol.C_POSE, "x": 0.25, "y": 0.30, "vx": 1.2, "vy": 0.0}))
	var pose_msgs := await _wait_until(relay, peers, 30, func(col: Array) -> bool:
		return not _find_msg(col[1], NetProtocol.S_OPP_POSE).is_empty()
	)
	if _find_msg(pose_msgs[1], NetProtocol.S_OPP_POSE).is_empty():
		_fail("Pose was not relayed")
		return

	# Serve from server_seat in canonical coordinates
	var srv_peer := peers[server_seat]
	var rcv_peer := peers[recv_seat]
	var serve_pos := Vector3(0.0, 0.28, 0.02 if server_seat == 0 else 2.72)
	var bounce_z := 0.55 if server_seat == 0 else 2.19
	var t1 := 0.145
	var vz := (bounce_z - serve_pos.z) / t1
	var vy0 := (BallPhysics.BALL_RADIUS - serve_pos.y - 0.5 * BallPhysics.GRAVITY * t1 * t1) / t1
	var serve_vel := Vector3(0.0, vy0, vz)

	srv_peer.send_text(NetProtocol.encode({
		"t": NetProtocol.C_SHOT, "seq": 1,
		"px": serve_pos.x, "py": serve_pos.y, "pz": serve_pos.z,
		"vx": serve_vel.x, "vy": serve_vel.y, "vz": serve_vel.z,
		"sx": 0.0, "sy": 0.0, "smash": false, "spin": false, "serve": true
	}))

	var relay_msgs := await _wait_until(relay, peers, 40, func(col: Array) -> bool:
		return not _find_msg(col[recv_seat], NetProtocol.S_SHOT_RELAY).is_empty()
	)
	var shot_r := _find_msg(relay_msgs[recv_seat], NetProtocol.S_SHOT_RELAY)
	if shot_r.is_empty():
		_fail("Serve shot was not relayed to receiver")
		return

	# Pump ~0.48s so serve crosses net & bounces on receiver side, then return it!
	await _pump(relay, peers, 30)
	var ret_pos := Vector3(0.0, 0.24, 2.75 if recv_seat == 1 else -0.02)
	var ret_vel := Vector3(0.0, 1.5, -4.6 if recv_seat == 1 else 4.6)
	rcv_peer.send_text(NetProtocol.encode({
		"t": NetProtocol.C_SHOT, "seq": 2,
		"px": ret_pos.x, "py": ret_pos.y, "pz": ret_pos.z,
		"vx": ret_vel.x, "vy": ret_vel.y, "vz": ret_vel.z,
		"sx": 0.0, "sy": 0.0, "smash": false, "spin": false, "serve": false
	}))

	var ret_msgs := await _wait_until(relay, peers, 40, func(col: Array) -> bool:
		return not _find_msg(col[server_seat], NetProtocol.S_SHOT_RELAY).is_empty()
	)
	var shot_ret := _find_msg(ret_msgs[server_seat], NetProtocol.S_SHOT_RELAY)
	if shot_ret.is_empty() or int(shot_ret.get("rally", 0)) != 2:
		_fail("Return shot was not relayed with rally=2")
		return

	# Let server_seat miss (report miss after bounce) and verify S_POINT_OVER
	await _pump(relay, peers, 28)
	srv_peer.send_text(NetProtocol.encode({"t": NetProtocol.C_MISS_REPORT, "seq": 2, "reason": "MISSED"}))
	var pt_msgs := await _wait_until(relay, peers, 40, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_POINT_OVER).is_empty() and not _find_msg(col[1], NetProtocol.S_POINT_OVER).is_empty()
	)
	var pt0 := _find_msg(pt_msgs[0], NetProtocol.S_POINT_OVER)
	if pt0.is_empty() or int(pt0.get("winner_seat", -1)) != recv_seat:
		_fail("Point was not awarded properly to returner")
		return

	# Forfeit test
	srv_peer.send_text(NetProtocol.encode({"t": NetProtocol.C_FORFEIT}))
	var ov_msgs := await _wait_until(relay, peers, 40, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_MATCH_OVER).is_empty() and not _find_msg(col[1], NetProtocol.S_MATCH_OVER).is_empty()
	)
	var ov := _find_msg(ov_msgs[recv_seat], NetProtocol.S_MATCH_OVER)
	if ov.is_empty() or int(ov.get("winner_seat", -1)) != recv_seat or str(ov.get("code", "")) != "FORFEIT":
		_fail("Forfeit did not end match cleanly")
		return

	# Rematch test
	c0.send_text(NetProtocol.encode({"t": NetProtocol.C_REMATCH_VOTE, "accept": true}))
	c1.send_text(NetProtocol.encode({"t": NetProtocol.C_REMATCH_VOTE, "accept": true}))
	var rm_msgs := await _wait_until(relay, peers, 40, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_REMATCH_START).is_empty() and not _find_msg(col[1], NetProtocol.S_REMATCH_START).is_empty()
	)
	if _find_msg(rm_msgs[0], NetProtocol.S_REMATCH_START).is_empty() or _find_msg(rm_msgs[1], NetProtocol.S_REMATCH_START).is_empty():
		_fail("Rematch did not restart match when both players accepted")
		return

	c0.close()
	c1.close()

	# 5. Quick Match queue + Direct Host test
	var q0 := WebSocketPeer.new()
	var q1 := WebSocketPeer.new()
	q0.connect_to_url("ws://127.0.0.1:%d" % relay_port)
	q1.connect_to_url("ws://127.0.0.1:%d" % relay_port)
	var qpeers: Array[WebSocketPeer] = [q0, q1]
	await _wait_until(relay, qpeers, 120, func(_m: Array) -> bool:
		return q0.get_ready_state() == WebSocketPeer.STATE_OPEN and q1.get_ready_state() == WebSocketPeer.STATE_OPEN
	)
	q0.send_text(NetProtocol.encode({"t": NetProtocol.C_HELLO, "v": NetProtocol.PROTO_VERSION, "name": "Q1", "paddle_idx": 1}))
	q1.send_text(NetProtocol.encode({"t": NetProtocol.C_HELLO, "v": NetProtocol.PROTO_VERSION, "name": "Q2", "paddle_idx": 3}))
	await _pump(relay, qpeers, 6)
	q0.send_text(NetProtocol.encode({"t": NetProtocol.C_QUEUE_JOIN}))
	q1.send_text(NetProtocol.encode({"t": NetProtocol.C_QUEUE_JOIN}))
	var q_start := await _wait_until(relay, qpeers, 60, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_MATCH_START).is_empty() and not _find_msg(col[1], NetProtocol.S_MATCH_START).is_empty()
	)
	if _find_msg(q_start[0], NetProtocol.S_MATCH_START).is_empty():
		_fail("Quick Match queue failed to match two players")
		return

	q0.close()
	q1.close()
	relay.stop_server()
	relay.queue_free()

	# Direct Host auto-room check
	var direct := MatchRelayServer.new()
	root.add_child(direct)
	var direct_port := 18872
	if direct.start_server(direct_port, true, "127.0.0.1") != OK:
		_fail("Failed to start direct host test server")
		return
	var d0 := WebSocketPeer.new()
	var d1 := WebSocketPeer.new()
	d0.connect_to_url("ws://127.0.0.1:%d" % direct_port)
	d1.connect_to_url("ws://127.0.0.1:%d" % direct_port)
	var dpeers: Array[WebSocketPeer] = [d0, d1]
	await _wait_until(direct, dpeers, 120, func(_m: Array) -> bool:
		return d0.get_ready_state() == WebSocketPeer.STATE_OPEN and d1.get_ready_state() == WebSocketPeer.STATE_OPEN
	)
	d0.send_text(NetProtocol.encode({"t": NetProtocol.C_HELLO, "v": NetProtocol.PROTO_VERSION, "name": "Host", "paddle_idx": 0}))
	d1.send_text(NetProtocol.encode({"t": NetProtocol.C_HELLO, "v": NetProtocol.PROTO_VERSION, "name": "Guest", "paddle_idx": 1}))
	var d_start := await _wait_until(direct, dpeers, 60, func(col: Array) -> bool:
		return not _find_msg(col[0], NetProtocol.S_MATCH_START).is_empty() and not _find_msg(col[1], NetProtocol.S_MATCH_START).is_empty()
	)
	if _find_msg(d_start[0], NetProtocol.S_MATCH_START).is_empty() or _find_msg(d_start[1], NetProtocol.S_MATCH_START).is_empty():
		_fail("Direct host mode failed to auto-match Host and Guest")
		return

	d0.close()
	d1.close()
	direct.stop_server()
	direct.queue_free()
	await process_frame

	# 6. GameArena in ONLINE_1V1 mode (mirrored Seat 1) + NetworkManager integration check
	var net_mgr := get_root().get_node_or_null("NetworkManager")
	var gs := get_root().get_node_or_null("GameState")
	if net_mgr == null or gs == null:
		_fail("Autoloads NetworkManager or GameState missing")
		return

	var prev_mode: int = gs.game_mode
	gs.game_mode = gs.GameMode.ONLINE_1V1
	net_mgr.in_online_match = true
	net_mgr.local_seat = 1
	net_mgr.mirrored = true
	net_mgr.opponent_name = "TestOpponent"
	net_mgr.opponent_paddle_idx = 2
	net_mgr.initial_server_seat = 1
	net_mgr.initial_scores.assign([2, 3])
	net_mgr.ping_ms = 28

	var arena_scene := load("res://scenes/GameArena.tscn") as PackedScene
	var arena := arena_scene.instantiate()
	root.add_child(arena)
	await process_frame

	if arena.player_score != 3 or arena.ai_score != 2 or arena.server != "player":
		_fail("Online GameArena did not map Seat 1 scores/server properly")
		return
	if arena.ai_name_lbl.text != "TestOpponent":
		_fail("Online GameArena did not show opponent name")
		return

	arena._perform_player_serve()
	if arena.phase != arena.Phase.PLAYING or not arena.ball.active:
		_fail("Online Seat 1 serve did not launch ball")
		return

	net_mgr.shot_received.emit({
		"seq": 9,
		"pos": Vector3(0.0, 0.25, 2.74),
		"vel": Vector3(0.0, 1.4, -4.5),
		"spin": Vector2.ZERO,
		"is_smash": false,
		"is_spin": false,
		"is_serve": false,
		"transit_ms": 30,
		"rally": 3
	})
	if arena.current_rally != 3 or arena.ball.last_hitter != "ai":
		_fail("Online GameArena failed to apply incoming shot_received")
		return

	net_mgr.point_over_received.emit({
		"winner_seat": 1,
		"code": "WINNER",
		"p0_score": 2,
		"p1_score": 4,
		"next_server_seat": 0
	})
	if arena.player_score != 4 or arena.server != "ai":
		_fail("Online GameArena failed to apply point_over_received")
		return

	net_mgr.rematch_started.emit(0)
	if arena.player_score != 0 or arena.ai_score != 0 or arena.server != "ai":
		_fail("Online GameArena failed to reset on rematch_started")
		return

	arena.queue_free()
	await process_frame
	net_mgr.stop_all()
	gs.game_mode = prev_mode

	print("ALL ONLINE MULTIPLAYER INTEGRATION TESTS PASSED")
	quit(0)
