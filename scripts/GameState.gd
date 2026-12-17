extends Node

enum Difficulty { ROOKIE, PRO, LEGEND }
enum GameMode { CLASSIC, ARCADE_TOUR }

var difficulty: Difficulty = Difficulty.PRO
var game_mode: GameMode = GameMode.CLASSIC
var sound_enabled: bool = true

# Paddle color themes with subtle character boosts
var paddle_themes: Array[Dictionary] = [
	{"name": "Crimson Pro", "boost_tag": "smash", "boost_label": "+Smash", "rubber": Color("#e62e2e"), "rim": Color("#ff6b6b"), "handle": Color("#d98a43")},
	{"name": "Cobalt Spin", "boost_tag": "curve", "boost_label": "+Curve", "rubber": Color("#1e78ff"), "rim": Color("#63a4ff"), "handle": Color("#2b3648")},
	{"name": "Emerald Ace", "boost_tag": "control", "boost_label": "+Control", "rubber": Color("#12b86a"), "rim": Color("#5ce6a0"), "handle": Color("#c87d3b")},
	{"name": "Gold Legend", "boost_tag": "topspin", "boost_label": "+Topspin", "rubber": Color("#f59e0b"), "rim": Color("#fde047"), "handle": Color("#1f2937")},
]
var selected_paddle_idx: int = 0

# Arcade Tour progression (10 levels)
var arcade_level: int = 1
var arcade_unlocked_level: int = 1
var arcade_clears: int = 0

# Persistent stats
var total_wins: int = 0

const SAVE_PATH := "user://spinmaster_save.cfg"

func _ready() -> void:
	load_stats()

func get_paddle_theme() -> Dictionary:
	return paddle_themes[clampi(selected_paddle_idx, 0, paddle_themes.size() - 1)]

func get_current_arcade_stage() -> Dictionary:
	return ArcadeLevels.get_level(arcade_level)

func get_difficulty_name() -> String:
	match difficulty:
		Difficulty.ROOKIE: return "ROOKIE"
		Difficulty.PRO: return "PRO"
		Difficulty.LEGEND: return "LEGEND"
	return "PRO"

func save_stats() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("stats", "total_wins", total_wins)
	cfg.set_value("stats", "arcade_clears", arcade_clears)
	cfg.set_value("arcade", "level", arcade_level)
	cfg.set_value("arcade", "unlocked_level", arcade_unlocked_level)
	cfg.set_value("prefs", "selected_paddle_idx", selected_paddle_idx)
	cfg.set_value("prefs", "sound_enabled", sound_enabled)
	cfg.save(SAVE_PATH)

func load_stats() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		total_wins = int(cfg.get_value("stats", "total_wins", 0))
		arcade_clears = int(cfg.get_value("stats", "arcade_clears", 0))
		arcade_unlocked_level = clampi(int(cfg.get_value("arcade", "unlocked_level", 1)), 1, ArcadeLevels.MAX_LEVEL)
		arcade_level = clampi(int(cfg.get_value("arcade", "level", arcade_unlocked_level)), 1, arcade_unlocked_level)
		selected_paddle_idx = clampi(int(cfg.get_value("prefs", "selected_paddle_idx", 0)), 0, paddle_themes.size() - 1)
		sound_enabled = bool(cfg.get_value("prefs", "sound_enabled", true))
