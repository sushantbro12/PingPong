extends SceneTree

## Headless dedicated relay & matchmaking server entry point.
## Run: godot --headless --script res://server/DedicatedServer.gd -- --port 8080

var _server: MatchRelayServer

func _init() -> void:
	call_deferred("_boot")

func _boot() -> void:
	var port := NetProtocol.DEFAULT_RELAY_PORT
	var env_port := OS.get_environment("PORT")
	if not env_port.is_empty() and env_port.is_valid_int():
		port = int(env_port)

	var args := OS.get_cmdline_user_args()
	for i in range(args.size()):
		if args[i] == "--port" and i + 1 < args.size() and args[i + 1].is_valid_int():
			port = int(args[i + 1])

	_server = MatchRelayServer.new()
	_server.server_started.connect(func(p: int) -> void:
		print("[SpinMaster Server] Listening for WebSocket connections on 0.0.0.0:%d" % p)
		var lan_urls := NetProtocol.format_lan_urls(p)
		if not lan_urls.is_empty():
			print("[SpinMaster Server] LAN Wi-Fi URL(s): %s (UDP auto-discovery on port %d)" % [lan_urls, NetProtocol.LAN_DISCOVERY_PORT])
	)
	_server.server_error.connect(func(msg: String) -> void:
		printerr("[SpinMaster Server] Error: " + msg)
		quit(1)
	)
	root.add_child(_server)
	var err := _server.start_server(port, "*")
	if err != OK:
		quit(1)
