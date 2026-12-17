extends Node

enum Difficulty { ROOKIE, PRO, LEGEND }
enum GameMode { CLASSIC, ARCADE_RALLY, ONLINE_1V1 }

var difficulty: Difficulty = Difficulty.PRO
var game_mode: GameMode = GameMode.CLASSIC
var sound_enabled: bool = true

# Paddle color themes (Miniclip-style unlockable/selectable vibes, all unlocked!)
var paddle_themes: Array[Dictionary] = [
	{"name": "Crimson Pro", "rubber": Color("#e62e2e"), "rim": Color("#ff6b6b"), "handle": Color("#d98a43")},
	{"name": "Cobalt Spin", "rubber": Color("#1e78ff"), "rim": Color("#63a4ff"), "handle": Color("#2b3648")},
	{"name": "Emerald Ace", "rubber": Color("#12b86a"), "rim": Color("#5ce6a0"), "handle": Color("#c87d3b")},
	{"name": "Gold Legend", "rubber": Color("#f59e0b"), "rim": Color("#fde047"), "handle": Color("#1f2937")},
]
var selected_paddle_idx: int = 0

# Persistent stats & online profile
const DEFAULT_RELAY_URL := NetProtocol.AUTO_RELAY_TOKEN
const RELAY_DEFAULT_REV := 3

var best_arcade_rally: int = 0
var total_wins: int = 0
var online_wins: int = 0
var online_matches: int = 0
var nickname: String = "Player"
var relay_server_url: String = DEFAULT_RELAY_URL

const SAVE_PATH := "user://spinmaster_save.cfg"

func _ready() -> void:
	nickname = "Player%03d" % (randi() % 900 + 100)
	load_stats()

func get_paddle_theme() -> Dictionary:
	return get_paddle_theme_by_idx(selected_paddle_idx)

func get_paddle_theme_by_idx(idx: int) -> Dictionary:
	return paddle_themes[clampi(idx, 0, paddle_themes.size() - 1)]

func get_difficulty_name() -> String:
	match difficulty:
		Difficulty.ROOKIE: return "ROOKIE"
		Difficulty.PRO: return "PRO"
		Difficulty.LEGEND: return "LEGEND"
	return "PRO"

func save_stats() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("stats", "best_arcade_rally", best_arcade_rally)
	cfg.set_value("stats", "total_wins", total_wins)
	cfg.set_value("stats", "online_wins", online_wins)
	cfg.set_value("stats", "online_matches", online_matches)
	cfg.set_value("prefs", "selected_paddle_idx", selected_paddle_idx)
	cfg.set_value("prefs", "sound_enabled", sound_enabled)
	cfg.set_value("online", "nickname", nickname)
	cfg.set_value("online", "relay_server_url", relay_server_url)
	cfg.set_value("online", "relay_default_rev", RELAY_DEFAULT_REV)
	cfg.save(SAVE_PATH)

func load_stats() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		best_arcade_rally = int(cfg.get_value("stats", "best_arcade_rally", 0))
		total_wins = int(cfg.get_value("stats", "total_wins", 0))
		online_wins = int(cfg.get_value("stats", "online_wins", 0))
		online_matches = int(cfg.get_value("stats", "online_matches", 0))
		selected_paddle_idx = int(cfg.get_value("prefs", "selected_paddle_idx", 0))
		sound_enabled = bool(cfg.get_value("prefs", "sound_enabled", true))
		var saved_nick := str(cfg.get_value("online", "nickname", "")).strip_edges()
		if not saved_nick.is_empty():
			nickname = saved_nick.substr(0, 14)
		var saved_url := NetProtocol.normalize_ws_url(str(cfg.get_value("online", "relay_server_url", "")))
		var saved_rev := int(cfg.get_value("online", "relay_default_rev", 0))
		if not saved_url.is_empty() and not (saved_rev < RELAY_DEFAULT_REV and saved_url in ["ws://127.0.0.1:8080", "wss://szpgt-103-190-41-93.free.pinggy.net", "ws://192.168.18.9:8080"]):
			relay_server_url = saved_url
