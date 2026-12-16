extends SceneTree

var sim := NinjaSimulation.new()
var drone: Dictionary
var origin: Vector2
var failures: Array[String] = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		printerr(message)

func reset() -> void:
	sim.load_level({"id":"chain", "episode":0, "slot":0, "tiles":"0".repeat(713),
		"entities":[{"type":5, "params":[348,108]}, {"type":6, "params":[108,108,2,0,2,0]}]})
	drone = sim.entities[0]
	origin = drone.pos

func advance(ticks: int) -> void:
	for tick in range(ticks): sim.update_drone(drone)

func check_timing() -> void:
	reset()
	var changes := []
	var lit := false
	for tick in range(144):
		sim.update_drone(drone)
		if NinjaSimulation.chain_warning_visible(drone) != lit:
			changes.append(tick)
			lit = not lit
	check(changes == [0, 30, 60, 90], "Two flashes start immediately and end before the extra wait")
	check(drone.pos == origin and sim.bullets.is_empty(), "No movement or shot before 1.2 s")
	sim.update_drone(drone)
	check(sim.bullets.size() == 1 and NinjaSkinStates.state(drone) == "fire", "First shot at exactly 144 ticks after detection")
	var locked: Vector2 = drone.shot
	sim.ninja.pos = Vector2(108, 360)
	advance(17)
	check(sim.bullets.size() == 1, "No early follow-up shot")
	advance(1)
	check(sim.bullets.size() == 2 and drone.shot == locked, "Shots are 0.15 s apart with a fixed sweep")
	advance((drone.burst_size - 2) * 18)
	check(sim.bullets.size() == drone.burst_size and NinjaSkinStates.state(drone) == "cooldown", "Burst ends on its last shot")
	check(sim.bullets[0].velocity.y < 0 and sim.bullets.back().velocity.y > 0 and sim.bullets.back().velocity.x > 0, "Sweep stays centered on the original direction")
	advance(179)
	check(drone.pos == origin and NinjaSkinStates.state(drone) == "cooldown", "Remains stationary between bursts")
	advance(1)
	check(NinjaSimulation.chain_warning_visible(drone) and drone.pos == origin, "A fresh warning precedes the next burst")

func check_visibility() -> void:
	reset()
	var door := {"type":9, "open":false, "pos":Vector2(240,108), "dir":Vector2.RIGHT}
	sim.entities.append(door)
	advance(1)
	check(drone.pos != origin and NinjaSkinStates.state(drone) == "move", "Closed door prevents acquisition")
	origin = drone.pos
	door.open = true
	advance(1)
	check(drone.pos == origin and NinjaSimulation.chain_warning_visible(drone), "Stops and signals as soon as the door opens")
	advance(143)
	door.open = false
	advance(239)
	check(drone.pos == origin and sim.bullets.is_empty() and not NinjaSimulation.chain_warning_visible(drone), "Lost sight cancels warning and holds position")
	door.open = true
	advance(1)
	check(drone.pos == origin and NinjaSimulation.chain_warning_visible(drone), "Regaining sight restarts the warning")
	advance(143)
	check(sim.bullets.is_empty(), "Interrupted warning cannot shorten the next warning")
	advance(1)
	door.open = false
	advance(239)
	check(drone.pos == origin and sim.bullets.size() == drone.burst_size, "Only the committed sweep finishes behind cover")
	advance(1)
	check(drone.pos != origin and NinjaSkinStates.state(drone) == "move", "Resumes movement 240 ticks after losing sight, not after burst end")
	reset()
	advance(1)
	var tiles: String = sim.level.tiles
	tiles[(10 - 1) * 23 + 4 - 1] = "1"
	sim.terrain.load_tiles(tiles)
	advance(240)
	check(sim.bullets.is_empty() and drone.pos != origin, "Terrain can also interrupt the warning and restart patrol")

func check_bursts() -> void:
	reset()
	advance(145)
	var sizes := {}
	for round_index in range(32):
		var size: int = drone.burst_size
		sizes[size] = true
		advance((size - 1) * 18)
		check(size >= 5 and size <= 9 and sim.bullets.size() == size, "Burst %d has the chosen 5–9 shots" % round_index)
		sim.bullets.clear()
		advance(180 + 144)
	check(sizes.size() == 5, "Seeded sequence covers every burst length")
	sim.suicide()
	check(not NinjaSimulation.chain_warning_visible(drone) and drone.state == 0, "Death ends the attack")
	reset()
	check(sim.bullets.is_empty() and drone.phase_ticks == 0 and drone.unseen_ticks == 0, "Retry clears all timing and shots")
	for tick in range(144): sim.step(0)
	check(sim.bullets.is_empty(), "Full simulation respects the complete warning")
	sim.step(0)
	check(sim.bullets.size() == 1 and drone.pos == origin, "Full simulation emits the first shot on time")

func _initialize() -> void:
	check_timing()
	check_visibility()
	check_bursts()
	print("CHAIN_TEST_RESULT: ", checks, " checks, ", failures.size(), " failures")
	quit(0 if failures.is_empty() else 1)
