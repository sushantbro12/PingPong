extends Node

var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next_idx: int = 0
const POOL_SIZE := 12

func _ready() -> void:
	var sfx_names := [
		"paddle_hit",
		"table_bounce",
		"smash",
		"net_hit",
		"score_win",
		"score_lose",
		"ui_click",
		"match_win"
	]
	for sfx_name in sfx_names:
		var path := "res://assets/sfx/%s.wav" % sfx_name
		if ResourceLoader.exists(path):
			_streams[sfx_name] = load(path)
	for i in range(POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_players.append(p)

func play(sfx_name: String, pitch_min: float = 0.96, pitch_max: float = 1.04, volume_db: float = 0.0) -> void:
	if not GameState.sound_enabled:
		return
	if not _streams.has(sfx_name):
		return
	var p := _players[_next_idx]
	_next_idx = (_next_idx + 1) % POOL_SIZE
	p.stream = _streams[sfx_name]
	p.pitch_scale = randf_range(pitch_min, pitch_max)
	p.volume_db = volume_db
	p.play()
