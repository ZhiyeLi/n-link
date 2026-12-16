extends SceneTree
var failures: Array[String] = []
var checks := 0

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)
		printerr("FAIL: ", description)

func _initialize() -> void:
	call_deferred("run")

func find_text(parent: Node, text: String) -> Node:
	for child in parent.get_children():
		if child is Button and child.text == text: return child
		var nested := find_text(child, text)
		if nested != null: return nested
	return null

func find_class(parent: Node, kind: String) -> Array[Node]:
	var result: Array[Node] = []
	for child in parent.get_children():
		if child.is_class(kind): result.append(child)
		result.append_array(find_class(child, kind))
	return result

func key(code: int, pressed: bool = true) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	return event

func tap_key(code: int) -> void:
	var down := key(code)
	if code < 128: down.unicode = code
	root.push_input(down, true)
	root.push_input(key(code, false), true)

func click_at(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = button
		event.pressed = pressed
		if pressed and button == MOUSE_BUTTON_LEFT: event.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(event, true)

func check_zoom_shortcuts(main) -> void:
	var zoom: SpinBox = main.zoom_control
	var field := zoom.get_line_edit()
	var center := field.get_global_rect().get_center()
	var arrow := zoom.get_global_rect().position + Vector2(zoom.size.x - 6, 7)
	var original: Dictionary = main.settings.bindings.duplicate(true)
	main.settings.bindings.jump[1] = 0
	main.settings.bindings.confirm[0] = KEY_SPACE
	NinjaBindings.install(main.settings.bindings)
	click_at(arrow)
	await process_frame
	check(main.settings.map_zoom == 1.75, "Clicking the zoom arrow changes the zoom")
	tap_key(KEY_R)
	check(main.state == "dead", "R works immediately after a zoom arrow click")
	tap_key(KEY_SPACE)
	check(main.state == "playing" and main.sim.tick == 0 and not field.has_focus(), "Bound Space retries without a mouse click")
	click_at(center)
	await process_frame
	var select_all := key(KEY_A)
	select_all.ctrl_pressed = true
	root.push_input(select_all, true)
	root.push_input(key(KEY_A, false), true)
	check(field.has_focus() and field.has_selection(), "Ctrl+A edits the zoom even when A is bound to movement")
	tap_key(KEY_3)
	tap_key(KEY_ENTER)
	await process_frame
	check(main.settings.map_zoom == 3.0 and not field.has_focus(), "Submitting a typed zoom returns keyboard focus to the game")
	tap_key(KEY_R)
	check(main.state == "dead", "R works after submitting a zoom")
	click_at(center)
	await process_frame
	click_at(center, MOUSE_BUTTON_WHEEL_UP)
	await process_frame
	tap_key(KEY_SPACE)
	check(main.state == "playing" and main.sim.ninja.alive and main.settings.map_zoom == 3.25, "Space retries after wheel zoom on the death screen")
	main.settings.bindings = original
	NinjaBindings.install(original)
	click_at(center)
	await process_frame
	field.select_all()
	for code in [KEY_2, KEY_PERIOD, KEY_5]: tap_key(code)
	tap_key(KEY_R)
	await process_frame
	check(main.state == "dead" and main.settings.map_zoom == 2.5, "R commits a pending fractional zoom and acts on the same press")
	tap_key(KEY_ENTER)
	check(main.state == "playing" and main.map_view.camera.zoom == 2.5, "Default Enter retries and preserves the field value")
	click_at(arrow)
	tap_key(KEY_SPACE)
	check(not field.has_focus() and NinjaInputFrame.pending_jump, "Default Space still jumps after a zoom change")
	click_at(arrow)
	await process_frame
	tap_key(KEY_ESCAPE)
	check(main.state == "paused", "Pause works directly after zooming")
	main.retry()

func check_grid(main, expected: int) -> void:
	var unlocked := 0
	var total := 0
	for child in main.menu.get_children():
		if child is Button and child.text.is_valid_int():
			total += 1
			if not child.disabled: unlocked += 1
	check(total == 100 and unlocked == expected, "Grid has %d playable episodes out of 100" % expected)

func check_controls(main) -> void:
	check(Engine.physics_ticks_per_second == 120 and Engine.max_fps == 0 and not main.settings.vsync, "Uncapped rendering and 120 Hz physics")
	check(not Input.use_accumulated_input, "Input does not wait for a render frame")
	main.sim.entities.clear()
	main.sim.terrain.load_tiles("0".repeat(713))
	main.sim.ninja.reset(Vector2(200, 566))
	for step in range(6): main.sim.step(0)
	for step in range(36): main.sim.step(NinjaInputFrame.RIGHT)
	check(main.sim.ninja.velocity.x == 216.0, "Default ground movement reaches 216 px/s in 300 ms")
	main.sim.ninja.reset(Vector2(40, 300))
	main.sim.ninja.velocity = Vector2(-100, -120)
	main._input(key(KEY_SPACE))
	main._input(key(KEY_SPACE, false))
	main._physics_process(NinjaSimulation.DT)
	check(main.sim.ninja.jump_buffer == 0.12, "A quick tap queues a 120 ms jump")
	for step in range(12):
		main._physics_process(NinjaSimulation.DT)
		if main.sim.ninja.just_jumped: break
	check(main.sim.ninja.just_jumped and main.sim.ninja.wall_jump, "Buffered tap fires on wall contact")
	main.sim.ninja.reset(Vector2(34, 300))
	main.sim.step(NinjaInputFrame.LEFT)
	check(main.sim.ninja.wall_grace == 0.10, "Wall contact arms 100 ms grace")
	main.sim.ninja.velocity = Vector2(100, -80)
	for step in range(8): main.sim.step(NinjaInputFrame.RIGHT)
	main._input(key(KEY_SPACE))
	main._physics_process(NinjaSimulation.DT)
	check(main.sim.ninja.just_jumped, "A tap after leaving the wall still jumps")

func check_progress(main, base: String) -> void:
	main.show_menu()
	find_text(main.menu, "00").pressed.emit()
	for slot in range(5):
		main.sim.won = true
		main._physics_process(NinjaSimulation.DT)
		if slot < 4: check(main.settings.completed.is_empty(), "Partial episodes stay incomplete")
		main.next_level()
	check_grid(main, 11)
	check(not find_text(main.menu, "10").disabled and find_text(main.menu, "11").disabled, "Finishing 00 opens only 10")
	var saved := NinjaSettings.new(false, base)
	check(saved.completed.has("0") and saved.best_times.has("0") and saved.is_unlocked(10), "Completion survives restart with integer keys")
	check(saved.acceleration == 2.5 and saved.max_fps == 0, "Restart preserves custom tuning")
	find_text(main.menu, "设置").pressed.emit()
	find_text(main.overlay, "开放全部关卡").button_pressed = true
	main.close_settings()
	check_grid(main, 100)
	check(NinjaSettings.new(false, base).unlock_all, "Unlock override survives restart")
	find_text(main.menu, "99").pressed.emit()
	check(main.sim.level.id == "99-0", "Override allows starting the final episode")
	main.show_settings("paused")
	find_text(main.overlay, "开放全部关卡").button_pressed = false
	main.close_settings()
	find_text(main.overlay, "关卡选择").pressed.emit()
	check_grid(main, 11)
	check(not NinjaSettings.new(false, base).unlock_all and main.settings.completed == saved.completed, "Disabling override keeps real progress only")
	find_text(main.menu, "开始  09").pressed.emit()
	check(main.sim.level.id == "09-0", "Quick start cannot reopen a locked last episode")
	main.show_menu()
	main.show_settings("menu")
	find_text(main.overlay, "开放全部关卡").button_pressed = true
	find_text(main.overlay, "恢复默认").pressed.emit()
	check(not main.settings.unlock_all and main.settings.is_unlocked(10), "General reset preserves earned unlocks")
	check(main.sim.acceleration == 4.0 and main.sim.ninja.max_speed == 216.0, "Reset and first run share movement defaults")
	saved.completed = {"0.0": true, "5.0": true, "5": true, "7": false}
	saved.best_times = {"5.0": 83.5, "5": 67.0}
	saved.save()
	var migrated := NinjaSettings.new(false, base)
	check(migrated.completed.size() == 2 and migrated.is_unlocked(15) and not migrated.is_unlocked(17), "Legacy decimal episode IDs restore without phantom wins")
	check(migrated.best_times == {"5": 83.5}, "Merging legacy records keeps the better time")

func run() -> void:
	var base := ProjectSettings.globalize_path("res://.local/first-play-%d" % Time.get_ticks_usec())
	var main = load("res://scenes/main.tscn").instantiate()
	main.settings = NinjaSettings.new(false, base)
	Engine.max_fps = 60
	Engine.physics_ticks_per_second = 60
	Input.use_accumulated_input = true
	root.add_child(main)
	await process_frame
	main.set_physics_process(false)
	check(main.state == "menu", "Boots to menu")
	check(main.menu.get_node("Wordmark").text == "n:link" and main.hud.get_node("Wordmark").text == "n:link", "Menu and HUD use the same n:link wordmark")
	check_grid(main, 10)
	check(not find_text(main.menu, "09").disabled and find_text(main.menu, "10").disabled, "Only row 00-09 starts unlocked")
	check(main.skins.preset_name == "默认 / Default" and main.skins.entries.is_empty(), "First boot loads the complete default appearance")
	check(FileAccess.file_exists(main.settings.path) and main.sim.acceleration == 4.0, "Startup applies and saves defaults without opening settings")
	main.start_episode(10)
	check(main.state == "menu" and main.settings.last_episode == 0, "Direct start cannot bypass a lock")
	find_text(main.menu, "00").pressed.emit()
	check(main.state == "playing" and main.sim.level.id == "00-0", "Episode selector starts original first level")
	await check_zoom_shortcuts(main)
	check_controls(main)
	check(NinjaSkinPresets.load_file(main.skins, "res://data/presets/iengtv.nvskin").ok, "Can switch appearance after the first run")
	main.retry()
	check_controls(main)
	main.retry()
	for i in range(30): main._physics_process(1.0 / 120)
	find_text(main.hud, "暂停").pressed.emit()
	check(main.state == "paused" and main.world.paused, "Pause stops simulation and presentation")
	var pause_labels := find_class(main.overlay, "Label")
	check(pause_labels.size() == 1 and pause_labels[0].text == "暂停", "Pause shows only a heading and actions")
	find_text(main.overlay, "设置").pressed.emit()
	check(main.state == "settings", "Pause opens settings")
	var unlimited = find_text(main.overlay, "无限帧率")
	unlimited.button_pressed = false
	check(main.settings.max_fps == 144 and Engine.max_fps == 144, "FPS UI activates manual cap")
	for child in find_class(main.overlay, "SpinBox"):
		if child.name == "MaxFPS":
			child.value = 165
			child.get_line_edit().grab_focus()
			tap_key(KEY_R)
			check(child.get_line_edit().has_focus() and main.state == "settings", "Game shortcuts leave settings fields alone")
			child.get_line_edit().release_focus()
	for child in find_class(main.overlay, "HSlider"):
		if child.max_value == 4: child.value = 2.5
	check(main.settings.max_fps == 165 and Engine.max_fps == 165, "Manual FPS spinbox applies")
	check(main.sim.acceleration == 2.5, "Acceleration slider applies to simulation")
	unlimited.button_pressed = true
	check(Engine.max_fps == 0, "Unlimited toggle removes cap")
	find_text(main.overlay, "按键绑定").pressed.emit()
	check(main.binding_buttons.size() == 21, "Every game action has three editable bindings")
	main.binding_buttons["left0"].pressed.emit()
	main._input(key(KEY_H))
	check(main.settings.bindings.left[0] == KEY_H, "Captured key replaces primary left binding")
	Input.parse_input_event(key(KEY_H))
	await process_frame
	check((NinjaInputFrame.sample() & NinjaInputFrame.LEFT) != 0, "New binding produces movement input")
	Input.parse_input_event(key(KEY_H, false))
	await process_frame
	check((NinjaInputFrame.sample() & NinjaInputFrame.LEFT) == 0, "Key release stops movement input")
	Input.parse_input_event(key(KEY_LEFT))
	await process_frame
	check((NinjaInputFrame.sample() & NinjaInputFrame.LEFT) == 0, "Removed binding no longer moves player")
	Input.parse_input_event(key(KEY_LEFT, false))
	main.binding_buttons["jump0"].pressed.emit()
	main._input(key(KEY_H))
	check(main.binding_action == "jump" and main.binding_notice.text.contains("已用于"), "Conflicting binding rejected without stealing the key")
	find_text(main.overlay, "取消绑定").pressed.emit()
	main.binding_buttons["fullscreen0"].pressed.emit()
	main._input(key(KEY_F10))
	check(main.settings.bindings.fullscreen[0] == KEY_F10, "Fullscreen is remappable")
	var data = JSON.parse_string(FileAccess.get_file_as_string(main.settings.path))
	check(data.bindings.left[0] == KEY_H and data.bindings.fullscreen[0] == KEY_F10, "Bindings persist to disk")
	find_text(main.overlay, "恢复默认").pressed.emit()
	check(main.settings.bindings == NinjaBindings.DEFAULTS, "Binding defaults can be restored")
	find_text(main.overlay, "完成").pressed.emit()
	check(main.state == "paused", "Closing settings returns to pause")
	find_text(main.overlay, "继续").pressed.emit()
	check(main.state == "playing" and not main.world.paused, "Resume works")
	main.sim.time_left = 0.001
	main._physics_process(1.0 / 120)
	check(main.state == "dead", "Death shows retry banner")
	var banner: Panel = main.overlay.get_node("DeathBanner")
	check(banner.position.y + banner.size.y <= main.map_view.position.y, "Death notice stays above the playfield")
	check(main.overlay.get_child_count() == 1 and not main.world.paused, "Death has no dimming veil and does not freeze presentation")
	var death_tick: int = main.sim.tick
	for i in range(30): main._physics_process(NinjaSimulation.DT)
	check(main.sim.tick == death_tick + 30 and main.sim.ragdoll.age > 0.2, "Main scene continues physics while death banner is visible")
	find_text(main.hud, "设置").pressed.emit()
	find_text(main.overlay, "完成").pressed.emit()
	check(main.state == "dead" and not main.world.paused, "Settings returns to the running death scene")
	find_text(main.overlay, "重试  " + main.key_hint("confirm")).pressed.emit()
	check(main.state == "playing" and main.sim.time_left == 90, "Retry restores level-start time")
	check(not main.sim.ragdoll.active, "Retry clears previous corpse")
	main.sim.won = true
	main._physics_process(1.0 / 120)
	find_text(main.overlay, "下一关  " + main.key_hint("confirm")).pressed.emit()
	check(main.level_index == 1 and main.sim.level.id == "00-1", "Completion advances to next original map")
	main.sim.ninja.velocity = Vector2(100, 0)
	main.on_focus_lost()
	check(main.state == "paused" and (NinjaInputFrame.sample() & 7) == 0, "Focus loss releases controls and pauses")
	check_progress(main, base)
	main.queue_free()
	await process_frame
	print("UI_TEST_RESULT: ", JSON.stringify({"checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
