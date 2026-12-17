extends Control

@onready var mode_btn: Button = $CenterCard/VBox/ModeRow/ModeButton
@onready var diff_btn: Button = $CenterCard/VBox/DiffRow/DiffButton
@onready var paddle_btn: Button = $CenterCard/VBox/PaddleRow/PaddleButton
@onready var paddle_swatch: ColorRect = $CenterCard/VBox/PaddleRow/Swatch
@onready var stats_lbl: Label = $CenterCard/VBox/StatsLabel
@onready var sound_btn: Button = $TopRight/SoundButton
@onready var backdrop: Node2D = $Backdrop

var _anim_t: float = 0.0

func _ready() -> void:
	if NetworkManager.is_cli_server_mode():
		visible = false
		set_process(false)
		return
	NetworkManager.stop_all()
	if GameState.game_mode == GameState.GameMode.ONLINE_1V1:
		GameState.game_mode = GameState.GameMode.CLASSIC
	_refresh_ui()

func _process(delta: float) -> void:
	_anim_t += delta
	backdrop.queue_redraw()

func _refresh_ui() -> void:
	if GameState.game_mode == GameState.GameMode.CLASSIC:
		mode_btn.text = "CLASSIC MATCH (TO 11)"
		diff_btn.disabled = false
	else:
		mode_btn.text = "ARCADE RALLY (TARGETS)"
		diff_btn.disabled = true

	diff_btn.text = GameState.get_difficulty_name()
	var theme := GameState.get_paddle_theme()
	paddle_btn.text = theme["name"]
	paddle_swatch.color = theme["rubber"]
	sound_btn.text = "SFX: ON" if GameState.sound_enabled else "SFX: OFF"
	stats_lbl.text = "Solo Wins: %d  •  Online Wins: %d  •  Best Arcade: %d" % [
		GameState.total_wins,
		GameState.online_wins,
		GameState.best_arcade_rally
	]

func _on_mode_button_pressed() -> void:
	AudioManager.play("ui_click")
	if GameState.game_mode == GameState.GameMode.CLASSIC:
		GameState.game_mode = GameState.GameMode.ARCADE_RALLY
	else:
		GameState.game_mode = GameState.GameMode.CLASSIC
	_refresh_ui()

func _on_diff_button_pressed() -> void:
	AudioManager.play("ui_click")
	GameState.difficulty = ((int(GameState.difficulty) + 1) % 3) as GameState.Difficulty
	_refresh_ui()

func _on_paddle_button_pressed() -> void:
	AudioManager.play("ui_click")
	GameState.selected_paddle_idx = (GameState.selected_paddle_idx + 1) % GameState.paddle_themes.size()
	GameState.save_stats()
	_refresh_ui()

func _on_sound_button_pressed() -> void:
	GameState.sound_enabled = not GameState.sound_enabled
	GameState.save_stats()
	_refresh_ui()
	AudioManager.play("ui_click")

func _on_play_button_pressed() -> void:
	AudioManager.play("ui_click")
	if GameState.game_mode == GameState.GameMode.ONLINE_1V1:
		GameState.game_mode = GameState.GameMode.CLASSIC
	get_tree().change_scene_to_file("res://scenes/GameArena.tscn")

func _on_online_button_pressed() -> void:
	AudioManager.play("ui_click")
	get_tree().change_scene_to_file("res://scenes/OnlineLobby.tscn")
