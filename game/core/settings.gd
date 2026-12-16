class_name NinjaSettings
extends RefCounted

const EPISODE_COUNT := 100
const COLUMNS := 10
const DEFAULT_ACCELERATION := 4.0

var max_fps: int
var vsync: bool
var acceleration: float
var max_speed: float
var show_collisions: bool
var unlock_all: bool
var map_zoom := 1.5
var fullscreen: bool = false
var volume: float
var completed: Dictionary = {}
var best_times: Dictionary = {}
var last_episode: int = 0
var bindings: Dictionary = NinjaBindings.DEFAULTS.duplicate(true)
var path: String

func _init(test_mode: bool = false, base: String = "") -> void:
	if base.is_empty():
		base = ProjectSettings.globalize_path("res://.local") if OS.has_feature("editor") else OS.get_executable_path().get_base_dir().path_join("userdata")
	path = base.path_join("test_settings.json" if test_mode else "settings.json")
	DirAccess.make_dir_recursive_absolute(base)
	var data := {}
	if not test_mode and FileAccess.file_exists(path):
		var stored = JSON.parse_string(FileAccess.get_file_as_string(path))
		if stored is Dictionary: data = stored
	load_general(data)
	map_zoom = clampf(float(data.get("map_zoom", 1.5)), 1, 4)
	fullscreen = bool(data.get("fullscreen", false))
	load_progress(data)
	if data.get("bindings", {}) is Dictionary:
		bindings = NinjaBindings.normalized(data.get("bindings", {}))

func load_general(data: Dictionary = {}) -> void:
	max_fps = clampi(int(data.get("max_fps", 0)), 0, 1000)
	vsync = bool(data.get("vsync", false))
	acceleration = clampf(float(data.get("acceleration", DEFAULT_ACCELERATION)), 0.25, 4.0)
	max_speed = clampf(float(data.get("max_speed", NinjaBody.SPEED)), 60.0, 400.0)
	show_collisions = bool(data.get("show_collisions", false))
	unlock_all = bool(data.get("unlock_all", false))
	volume = clampf(float(data.get("volume", 0.45)), 0.0, 1.0)

func load_progress(data: Dictionary) -> void:
	last_episode = clampi(int(data.get("last_episode", 0)), 0, EPISODE_COUNT - 1)
	completed.clear()
	best_times.clear()
	for field in ["completed", "best_times"]:
		var records = data.get(field, {})
		if not records is Dictionary: continue
		for key in records:
			var number := str(key).trim_suffix(".0")
			if not number.is_valid_int() or int(number) < 0 or int(number) >= EPISODE_COUNT: continue
			var episode := str(int(number))
			if field == "completed":
				if records[key] is bool and records[key]: completed[episode] = true
			elif records[key] is float or records[key] is int:
				best_times[episode] = maxf(best_times.get(episode, 0.0), records[key])

func is_unlocked(episode: int) -> bool:
	if episode < 0 or episode >= EPISODE_COUNT: return false
	return unlock_all or episode < COLUMNS or completed.has(str(episode)) or completed.has(str(episode - COLUMNS))

func start_choice() -> int:
	var episode := last_episode
	while episode >= COLUMNS and not is_unlocked(episode):
		episode -= COLUMNS
	return episode

func complete_episode(episode: int, remaining: float) -> void:
	var key := str(episode)
	completed[key] = true
	best_times[key] = maxf(best_times.get(key, 0.0), remaining)
	save()

func apply() -> void:
	Engine.physics_ticks_per_second = NinjaSimulation.RATE
	Input.use_accumulated_input = false
	Engine.max_fps = max_fps
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)

func save() -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({"format_version": 4, "max_fps": max_fps, "unlock_all": unlock_all,
			"max_speed": max_speed, "show_collisions": show_collisions, "map_zoom": map_zoom,
			"vsync": vsync, "acceleration": acceleration, "fullscreen": fullscreen,
			"volume": volume, "completed": completed, "best_times": best_times,
			"last_episode": last_episode, "bindings": bindings}, "\t"))
