extends Control

@onready var mode_btn: Button = $CenterCard/VBox/ModeRow/ModeButton
@onready var diff_title_lbl: Label = $CenterCard/VBox/DiffRow/Label
@onready var diff_btn: Button = $CenterCard/VBox/DiffRow/DiffButton
@onready var paddle_btn: Button = $CenterCard/VBox/PaddleRow/PaddleButton
@onready var paddle_swatch: ColorRect = $CenterCard/VBox/PaddleRow/Swatch
@onready var stats_lbl: Label = $CenterCard/VBox/StatsLabel
@onready var tips_lbl: Label = $CenterCard/VBox/TipsLabel
@onready var play_btn: Button = $CenterCard/VBox/PlayButton
@onready var sound_btn: Button = $TopRight/SoundButton
@onready var backdrop: Node2D = $Backdrop

var _anim_t: float = 0.0

func _ready() -> void:
	_refresh_ui()

func _process(delta: float) -> void:
	_anim_t += delta
	backdrop.queue_redraw()

func _refresh_ui() -> void:
	if GameState.game_mode == GameState.GameMode.CLASSIC:
		mode_btn.text = "CLASSIC MATCH (TO 11)"
		diff_title_lbl.text = "DIFFICULTY"
		diff_btn.disabled = false
		diff_btn.text = GameState.get_difficulty_name()
		tips_lbl.text = "Swipe Sideways: Curve • Up: Topspin • Down/Right-Click: Chop\nHigh Ball + Fast Up-Swipe (or Left-Click Swing): SMASH!"
		play_btn.text = "PLAY NOW"
	else:
		mode_btn.text = "ARCADE MODE (10 LEVELS)"
		diff_title_lbl.text = "STAGE"
		diff_btn.disabled = false
		var st := GameState.get_current_arcade_stage()
		diff_btn.text = "LVL %d/%d • %s (%s)" % [GameState.arcade_level, ArcadeLevels.MAX_LEVEL, st["name"], st["arena_name"]]
		tips_lbl.text = "VS %s (%s) • First to %d\nBoost: %s — %s" % [
			st["name"], st["title"], int(st["points_to_win"]), st["boost_name"], st["boost_desc"]
		]
		play_btn.text = "FIGHT LVL %d" % GameState.arcade_level

	var theme := GameState.get_paddle_theme()
	paddle_btn.text = "%s (%s)" % [theme["name"], theme["boost_label"]]
	paddle_swatch.color = theme["rubber"]
	sound_btn.text = "SFX: ON" if GameState.sound_enabled else "SFX: OFF"
	stats_lbl.text = "Matches Won: %d  •  Arcade Progress: %d/10 (%d★)" % [
		GameState.total_wins,
		GameState.arcade_unlocked_level,
		GameState.arcade_clears,
	]

func _on_mode_button_pressed() -> void:
	AudioManager.play("ui_click")
	if GameState.game_mode == GameState.GameMode.CLASSIC:
		GameState.game_mode = GameState.GameMode.ARCADE_TOUR
	else:
		GameState.game_mode = GameState.GameMode.CLASSIC
	_refresh_ui()

func _on_diff_button_pressed() -> void:
	AudioManager.play("ui_click")
	if GameState.game_mode == GameState.GameMode.ARCADE_TOUR:
		GameState.arcade_level = (GameState.arcade_level % GameState.arcade_unlocked_level) + 1
		GameState.save_stats()
	else:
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
	get_tree().change_scene_to_file("res://scenes/GameArena.tscn")
