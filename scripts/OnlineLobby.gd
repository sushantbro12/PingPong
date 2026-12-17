extends Control

@onready var nickname_edit: LineEdit = $MainCard/VBox/ProfileRow/NicknameEdit
@onready var paddle_swatch: ColorRect = $MainCard/VBox/ProfileRow/Swatch
@onready var paddle_btn: Button = $MainCard/VBox/ProfileRow/PaddleBtn
@onready var ping_lbl: Label = $MainCard/VBox/ProfileRow/PingLabel
@onready var sound_btn: Button = $TopRight/SoundBtn

@onready var relay_url_edit: LineEdit = $MainCard/VBox/Columns/RelayCard/VBox/RelayUrlRow/RelayUrlEdit
@onready var quick_match_btn: Button = $MainCard/VBox/Columns/RelayCard/VBox/RelayActions/QuickMatchBtn
@onready var create_room_btn: Button = $MainCard/VBox/Columns/RelayCard/VBox/RelayActions/CreateRoomBtn
@onready var created_code_row: HBoxContainer = $MainCard/VBox/Columns/RelayCard/VBox/CreatedCodeRow
@onready var created_code_lbl: Label = $MainCard/VBox/Columns/RelayCard/VBox/CreatedCodeRow/CodeLabel
@onready var join_code_edit: LineEdit = $MainCard/VBox/Columns/RelayCard/VBox/JoinCodeRow/JoinCodeEdit
@onready var join_room_btn: Button = $MainCard/VBox/Columns/RelayCard/VBox/JoinCodeRow/JoinRoomBtn

@onready var host_port_edit: LineEdit = $MainCard/VBox/Columns/DirectCard/VBox/HostRow/PortEdit
@onready var host_direct_btn: Button = $MainCard/VBox/Columns/DirectCard/VBox/HostRow/HostDirectBtn
@onready var host_info_lbl: Label = $MainCard/VBox/Columns/DirectCard/VBox/HostInfoRow/HostInfoLabel
@onready var copy_addr_btn: Button = $MainCard/VBox/Columns/DirectCard/VBox/HostInfoRow/CopyAddrBtn
@onready var direct_addr_edit: LineEdit = $MainCard/VBox/Columns/DirectCard/VBox/JoinDirectRow/DirectAddrEdit
@onready var join_direct_btn: Button = $MainCard/VBox/Columns/DirectCard/VBox/JoinDirectRow/JoinDirectBtn

@onready var status_lbl: Label = $MainCard/VBox/StatusRow/StatusLabel
@onready var cancel_btn: Button = $MainCard/VBox/StatusRow/CancelBtn

var _busy: bool = false
var _copyable_addr: String = ""
var _created_code: String = ""

func _ready() -> void:
	NetworkManager.stop_all()

	nickname_edit.text = GameState.nickname
	relay_url_edit.text = GameState.relay_server_url
	host_port_edit.text = str(GameState.direct_host_port)
	direct_addr_edit.text = GameState.direct_join_addr
	created_code_row.visible = false
	copy_addr_btn.visible = false
	cancel_btn.visible = false
	host_info_lbl.text = "Host starts a local WebSocket server and attempts automatic UPnP port forwarding."
	_set_status("Choose Quick Match, Room Code, or Direct Host/Join to start.", Color("#93c5fd"))
	_refresh_profile()

	NetworkManager.queue_waiting.connect(_on_queue_waiting)
	NetworkManager.room_created.connect(_on_room_created)
	NetworkManager.match_started.connect(_on_match_started)
	NetworkManager.ping_updated.connect(_on_ping_updated)
	NetworkManager.error_received.connect(_on_net_error)
	NetworkManager.connection_closed.connect(_on_connection_closed)
	NetworkManager.host_info_updated.connect(_on_host_info_updated)

func _exit_tree() -> void:
	if NetworkManager.queue_waiting.is_connected(_on_queue_waiting):
		NetworkManager.queue_waiting.disconnect(_on_queue_waiting)
	if NetworkManager.room_created.is_connected(_on_room_created):
		NetworkManager.room_created.disconnect(_on_room_created)
	if NetworkManager.match_started.is_connected(_on_match_started):
		NetworkManager.match_started.disconnect(_on_match_started)
	if NetworkManager.ping_updated.is_connected(_on_ping_updated):
		NetworkManager.ping_updated.disconnect(_on_ping_updated)
	if NetworkManager.error_received.is_connected(_on_net_error):
		NetworkManager.error_received.disconnect(_on_net_error)
	if NetworkManager.connection_closed.is_connected(_on_connection_closed):
		NetworkManager.connection_closed.disconnect(_on_connection_closed)
	if NetworkManager.host_info_updated.is_connected(_on_host_info_updated):
		NetworkManager.host_info_updated.disconnect(_on_host_info_updated)

func _refresh_profile() -> void:
	var theme := GameState.get_paddle_theme()
	paddle_btn.text = theme["name"]
	paddle_swatch.color = theme["rubber"]
	sound_btn.text = "SFX: ON" if GameState.sound_enabled else "SFX: OFF"

func _save_inputs() -> void:
	GameState.nickname = NetProtocol.sanitize_name(nickname_edit.text)
	nickname_edit.text = GameState.nickname
	if not relay_url_edit.text.strip_edges().is_empty():
		GameState.relay_server_url = relay_url_edit.text.strip_edges()
	var p := int(host_port_edit.text.strip_edges())
	if p >= 1024 and p <= 65535:
		GameState.direct_host_port = p
	else:
		host_port_edit.text = str(GameState.direct_host_port)
	GameState.direct_join_addr = direct_addr_edit.text.strip_edges()
	GameState.save_stats()

func _set_busy(busy: bool) -> void:
	_busy = busy
	quick_match_btn.disabled = busy
	create_room_btn.disabled = busy
	join_room_btn.disabled = busy
	host_direct_btn.disabled = busy
	join_direct_btn.disabled = busy
	cancel_btn.visible = busy

func _set_status(text: String, col: Color) -> void:
	status_lbl.text = text
	status_lbl.modulate = col

func _on_paddle_btn_pressed() -> void:
	AudioManager.play("ui_click")
	GameState.selected_paddle_idx = (GameState.selected_paddle_idx + 1) % GameState.paddle_themes.size()
	_save_inputs()
	_refresh_profile()

func _on_sound_btn_pressed() -> void:
	GameState.sound_enabled = not GameState.sound_enabled
	GameState.save_stats()
	_refresh_profile()
	AudioManager.play("ui_click")

func _on_back_btn_pressed() -> void:
	AudioManager.play("ui_click")
	NetworkManager.stop_all()
	get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")

func _on_quick_match_btn_pressed() -> void:
	AudioManager.play("ui_click")
	_save_inputs()
	created_code_row.visible = false
	copy_addr_btn.visible = false
	_set_busy(true)
	_set_status("Connecting to relay server for Quick Match...", Color("#38bdf8"))
	if NetworkManager.connect_to_relay(GameState.relay_server_url, "queue") != OK:
		_set_busy(false)

func _on_create_room_btn_pressed() -> void:
	AudioManager.play("ui_click")
	_save_inputs()
	created_code_row.visible = false
	copy_addr_btn.visible = false
	_set_busy(true)
	_set_status("Connecting to relay server to create room...", Color("#38bdf8"))
	if NetworkManager.connect_to_relay(GameState.relay_server_url, "create") != OK:
		_set_busy(false)

func _on_join_room_btn_pressed() -> void:
	AudioManager.play("ui_click")
	_save_inputs()
	var code := NetProtocol.sanitize_room_code(join_code_edit.text)
	join_code_edit.text = code
	if code.is_empty():
		_set_status("Enter a room code first (e.g. K7P9M).", Color("#f87171"))
		return
	created_code_row.visible = false
	copy_addr_btn.visible = false
	_set_busy(true)
	_set_status("Joining room %s..." % code, Color("#38bdf8"))
	if NetworkManager.connect_to_relay(GameState.relay_server_url, "join", code) != OK:
		_set_busy(false)

func _on_copy_code_btn_pressed() -> void:
	AudioManager.play("ui_click")
	if not _created_code.is_empty():
		DisplayServer.clipboard_set(_created_code)
		_set_status("Copied room code '%s' to clipboard!" % _created_code, Color("#4ade80"))

func _on_host_direct_btn_pressed() -> void:
	AudioManager.play("ui_click")
	_save_inputs()
	created_code_row.visible = false
	_set_busy(true)
	_set_status("Starting direct match server on port %d..." % GameState.direct_host_port, Color("#38bdf8"))
	if NetworkManager.host_direct_match(GameState.direct_host_port) != OK:
		_set_busy(false)

func _on_copy_addr_btn_pressed() -> void:
	AudioManager.play("ui_click")
	if not _copyable_addr.is_empty():
		DisplayServer.clipboard_set(_copyable_addr)
		_set_status("Copied host address '%s' to clipboard!" % _copyable_addr, Color("#4ade80"))

func _on_join_direct_btn_pressed() -> void:
	AudioManager.play("ui_click")
	_save_inputs()
	if GameState.direct_join_addr.is_empty():
		_set_status("Enter the host IP:Port or URL first.", Color("#f87171"))
		return
	created_code_row.visible = false
	copy_addr_btn.visible = false
	_set_busy(true)
	_set_status("Connecting to %s..." % GameState.direct_join_addr, Color("#38bdf8"))
	if NetworkManager.join_direct_host(GameState.direct_join_addr) != OK:
		_set_busy(false)

func _on_cancel_btn_pressed() -> void:
	AudioManager.play("ui_click")
	NetworkManager.stop_all()
	created_code_row.visible = false
	copy_addr_btn.visible = false
	ping_lbl.text = "PING: --"
	_set_busy(false)
	_set_status("Cancelled. Ready.", Color("#93c5fd"))

func _on_queue_waiting(pos: int) -> void:
	_set_status("Searching for an opponent... (Queue #%d)" % pos, Color("#fde047"))

func _on_room_created(code: String) -> void:
	if code == "DIRECT":
		_set_status("Hosting match on port %d — waiting for opponent to join..." % NetworkManager.host_port, Color("#fde047"))
		return
	_created_code = code
	created_code_lbl.text = "ROOM CODE: %s" % code
	created_code_row.visible = true
	_set_status("Share room code '%s' with your friend — waiting for them to join..." % code, Color("#fde047"))

func _on_host_info_updated(lan_ips: PackedStringArray, ext_ip: String, status_text: String) -> void:
	var lines: Array[String] = []
	if not ext_ip.is_empty():
		_copyable_addr = "%s:%d" % [ext_ip, NetworkManager.host_port]
		lines.append("Internet: %s" % _copyable_addr)
	elif lan_ips.size() > 0:
		_copyable_addr = "%s:%d" % [lan_ips[0], NetworkManager.host_port]
	else:
		_copyable_addr = "127.0.0.1:%d" % NetworkManager.host_port

	if lan_ips.size() > 0:
		lines.append("LAN: %s:%d" % [lan_ips[0], NetworkManager.host_port])
	lines.append(status_text)
	host_info_lbl.text = "\n".join(lines)
	copy_addr_btn.visible = true

func _on_ping_updated(ms: int) -> void:
	ping_lbl.text = "PING: %dms" % ms

func _on_net_error(_code: String, msg: String) -> void:
	_set_busy(false)
	NetworkManager.stop_all()
	_set_status(msg, Color("#f87171"))

func _on_connection_closed(reason: String) -> void:
	_set_busy(false)
	ping_lbl.text = "PING: --"
	_set_status("Connection closed: " + reason, Color("#f87171"))

func _on_match_started(_info: Dictionary) -> void:
	AudioManager.play("score_win")
	GameState.game_mode = GameState.GameMode.ONLINE_1V1
	_set_status("Opponent found! Launching match vs %s..." % NetworkManager.opponent_name, Color("#4ade80"))
	get_tree().change_scene_to_file("res://scenes/GameArena.tscn")
