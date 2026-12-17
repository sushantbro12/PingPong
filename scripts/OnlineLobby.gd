extends Control

@onready var nickname_edit: LineEdit = $CenterCard/VBox/ProfileRow/NicknameEdit
@onready var paddle_swatch: ColorRect = $CenterCard/VBox/ProfileRow/Swatch
@onready var paddle_btn: Button = $CenterCard/VBox/ProfileRow/PaddleBtn
@onready var sound_btn: Button = $TopRight/SoundBtn

@onready var create_room_btn: Button = $CenterCard/VBox/CreateRoomBtn
@onready var created_code_row: HBoxContainer = $CenterCard/VBox/CreatedCodeRow
@onready var created_code_lbl: Label = $CenterCard/VBox/CreatedCodeRow/CodeLabel
@onready var join_code_edit: LineEdit = $CenterCard/VBox/JoinRow/JoinCodeEdit
@onready var join_room_btn: Button = $CenterCard/VBox/JoinRow/JoinRoomBtn

@onready var status_lbl: Label = $CenterCard/VBox/StatusRow/StatusLabel
@onready var cancel_btn: Button = $CenterCard/VBox/StatusRow/CancelBtn

@onready var server_toggle_btn: Button = $CenterCard/VBox/ServerFooter/ServerToggleBtn
@onready var server_url_row: HBoxContainer = $CenterCard/VBox/ServerUrlRow
@onready var relay_url_edit: LineEdit = $CenterCard/VBox/ServerUrlRow/RelayUrlEdit

var _created_code: String = ""

func _ready() -> void:
	NetworkManager.stop_all()

	nickname_edit.text = GameState.nickname
	relay_url_edit.text = GameState.relay_server_url
	created_code_row.visible = false
	cancel_btn.visible = false
	server_url_row.visible = false
	_refresh_profile()
	_refresh_server_toggle()
	_set_status("Create a room to get a code, or enter a friend's room code.", Color("#93c5fd"))

	NetworkManager.room_created.connect(_on_room_created)
	NetworkManager.match_started.connect(_on_match_started)
	NetworkManager.error_received.connect(_on_net_error)
	NetworkManager.connection_closed.connect(_on_connection_closed)
	NetworkManager.lan_server_found.connect(_on_lan_server_found)
	NetworkManager.lan_scan_finished.connect(_on_lan_scan_finished)
	if GameState.relay_server_url == NetProtocol.AUTO_RELAY_TOKEN:
		NetworkManager.start_lan_scan(0.9)

func _exit_tree() -> void:
	NetworkManager.stop_lan_scan()
	if NetworkManager.room_created.is_connected(_on_room_created):
		NetworkManager.room_created.disconnect(_on_room_created)
	if NetworkManager.match_started.is_connected(_on_match_started):
		NetworkManager.match_started.disconnect(_on_match_started)
	if NetworkManager.error_received.is_connected(_on_net_error):
		NetworkManager.error_received.disconnect(_on_net_error)
	if NetworkManager.connection_closed.is_connected(_on_connection_closed):
		NetworkManager.connection_closed.disconnect(_on_connection_closed)
	if NetworkManager.lan_server_found.is_connected(_on_lan_server_found):
		NetworkManager.lan_server_found.disconnect(_on_lan_server_found)
	if NetworkManager.lan_scan_finished.is_connected(_on_lan_scan_finished):
		NetworkManager.lan_scan_finished.disconnect(_on_lan_scan_finished)

func _refresh_profile() -> void:
	var theme := GameState.get_paddle_theme()
	paddle_btn.text = theme["name"]
	paddle_swatch.color = theme["rubber"]
	sound_btn.text = "SFX: ON" if GameState.sound_enabled else "SFX: OFF"

func _refresh_server_toggle() -> void:
	if GameState.relay_server_url == NetProtocol.AUTO_RELAY_TOKEN:
		if not NetworkManager.discovered_lan_url.is_empty():
			server_toggle_btn.text = "Server: Wi-Fi Auto (%s)  (Change)" % NetworkManager.discovered_lan_url
		else:
			server_toggle_btn.text = "Server: Wi-Fi Auto (scanning...)  (Change)"
	else:
		server_toggle_btn.text = "Server: %s  (Change)" % GameState.relay_server_url

func _save_inputs() -> void:
	GameState.nickname = NetProtocol.sanitize_name(nickname_edit.text)
	nickname_edit.text = GameState.nickname
	var normalized := NetProtocol.normalize_ws_url(relay_url_edit.text)
	if not normalized.is_empty():
		GameState.relay_server_url = normalized
		relay_url_edit.text = normalized
	GameState.save_stats()
	_refresh_server_toggle()

func _set_busy(busy: bool) -> void:
	create_room_btn.disabled = busy
	join_room_btn.disabled = busy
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

func _on_create_room_btn_pressed() -> void:
	AudioManager.play("ui_click")
	_save_inputs()
	created_code_row.visible = false
	_set_busy(true)
	_set_status("Creating room...", Color("#38bdf8"))
	if NetworkManager.create_room(GameState.relay_server_url) != OK:
		_set_busy(false)

func _on_copy_code_btn_pressed() -> void:
	AudioManager.play("ui_click")
	if not _created_code.is_empty():
		DisplayServer.clipboard_set(_created_code)
		_set_status("Copied room code '%s' — share it with your opponent!" % _created_code, Color("#4ade80"))

func _on_join_room_btn_pressed() -> void:
	AudioManager.play("ui_click")
	_save_inputs()
	var code := NetProtocol.sanitize_room_code(join_code_edit.text)
	join_code_edit.text = code
	if code.is_empty():
		_set_status("Enter a room code first (e.g. K7P9M).", Color("#f87171"))
		return
	created_code_row.visible = false
	_set_busy(true)
	_set_status("Joining room %s..." % code, Color("#38bdf8"))
	if NetworkManager.join_room(GameState.relay_server_url, code) != OK:
		_set_busy(false)

func _on_join_code_edit_text_submitted(_new_text: String) -> void:
	_on_join_room_btn_pressed()

func _on_cancel_btn_pressed() -> void:
	AudioManager.play("ui_click")
	NetworkManager.stop_all()
	created_code_row.visible = false
	_created_code = ""
	_set_busy(false)
	_set_status("Cancelled.", Color("#93c5fd"))

func _on_server_toggle_btn_pressed() -> void:
	AudioManager.play("ui_click")
	server_url_row.visible = not server_url_row.visible

func _on_server_reset_btn_pressed() -> void:
	AudioManager.play("ui_click")
	relay_url_edit.text = GameState.DEFAULT_RELAY_URL
	_save_inputs()
	NetworkManager.discovered_lan_url = ""
	NetworkManager.start_lan_scan(0.9)
	_refresh_server_toggle()
	_set_status("Reset server to Wi-Fi Auto discovery.", Color("#93c5fd"))

func _on_lan_server_found(_ws_url: String) -> void:
	_refresh_server_toggle()

func _on_lan_scan_finished(ws_url: String) -> void:
	if GameState.relay_server_url == NetProtocol.AUTO_RELAY_TOKEN and ws_url.is_empty() and NetworkManager.discovered_lan_url.is_empty():
		server_toggle_btn.text = "Server: Wi-Fi Auto (no server yet)  (Change)"
	else:
		_refresh_server_toggle()

func _on_room_created(code: String) -> void:
	_created_code = code
	created_code_lbl.text = "ROOM CODE: %s" % code
	created_code_row.visible = true
	_set_status("Waiting for opponent to join with code '%s'..." % code, Color("#fde047"))

func _on_net_error(_code: String, msg: String) -> void:
	_set_busy(false)
	created_code_row.visible = false
	NetworkManager.stop_all()
	_set_status(msg, Color("#f87171"))

func _on_connection_closed(reason: String) -> void:
	_set_busy(false)
	created_code_row.visible = false
	_set_status("Connection error: " + reason, Color("#f87171"))

func _on_match_started(_info: Dictionary) -> void:
	AudioManager.play("score_win")
	GameState.game_mode = GameState.GameMode.ONLINE_1V1
	_set_status("Opponent joined! Starting match vs %s..." % NetworkManager.opponent_name, Color("#4ade80"))
	get_tree().change_scene_to_file("res://scenes/GameArena.tscn")
