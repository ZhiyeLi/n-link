extends SceneTree

var sim := NinjaSimulation.new()
var rocket: Dictionary
var failures: Array[String] = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		printerr(message)

func reset() -> void:
	sim.load_level({"id":"rocket", "episode":0, "slot":0, "tiles":"0".repeat(713),
		"entities":[{"type":5, "params":[708,300]}, {"type":10, "params":[108,300]}]})
	rocket = sim.entities[0]

func advance(ticks: int) -> void:
	for tick in range(ticks): sim.update_rocket(rocket)

func check_pacing() -> void:
	reset()
	advance(29)
	check(rocket.state == 0, "No early launch")
	advance(2)
	check(rocket.state == 1 and rocket.pos == rocket.home, "Launch timing is unchanged")
	advance(30)
	check(is_equal_approx(rocket.speed, 71.9546785), "Straight-line acceleration is unchanged")
	advance(15)
	check(is_equal_approx(rocket.speed, 137.142857), "Top speed is unchanged")
	check(absf(rocket.pos.x - rocket.home.x - 21.59335) < 0.001, "First 375 ms travel distance is unchanged")
	rocket.pos = Vector2(767.9, 300)
	advance(1)
	check(rocket.state == 0 and rocket.pos == rocket.home, "Contact with terrain returns the sprite to its base")
	advance(48)
	check(rocket.state == 0, "Wall reset preserves the previous delay")
	advance(1)
	check(rocket.state == 1, "The next launch still occurs on the same tick")

func check_turns() -> void:
	reset()
	advance(31 + 45)
	var radii := {15:132.5, 30:68.63, 90:34.4, 150:68.63, 175:393.39}
	for degrees in radii:
		for side in [-1, 1]:
			rocket.pos = Vector2(396, 300)
			rocket.dir = Vector2.RIGHT
			sim.ninja.pos = rocket.pos + Vector2.from_angle(deg_to_rad(degrees * side)) * 200.0
			advance(1)
			var turn: float = rocket.dir.angle() * side
			var radius: float = rocket.speed * NinjaSimulation.DT / maxf(turn, 0.000001)
			check(absf(radius - radii[degrees]) < 0.05, "Reference curve at %d degrees" % (degrees * side))
			check(rocket.dir.is_normalized(), "Turning preserves movement speed")
	rocket.pos = Vector2(396, 300)
	rocket.dir = Vector2.RIGHT
	sim.ninja.pos = Vector2(196, 300)
	advance(30)
	check(rocket.dir == Vector2.RIGHT, "A player directly behind does not trigger a forced U-turn")

func check_grazes() -> void:
	for gap in [9.9, 10.0, 10.1, 11.0, 12.9]:
		reset()
		rocket.state = 1
		rocket.speed = 120.0
		rocket.thrust = 0.0
		sim.ninja.pos = rocket.home + Vector2(1.0 + gap, 0)
		advance(1)
		check(sim.ninja.alive == (gap >= 10.0), "Strict 10 px boundary at gap %.1f" % gap)
	reset()
	sim.ninja.reset(Vector2(396, 566))
	rocket.state = 1
	rocket.pos = Vector2(391, 555)
	rocket.speed = 137.142857
	rocket.thrust = 160.0
	for tick in range(10): sim.step(0)
	check(sim.ninja.alive and rocket.pos.x > sim.ninja.pos.x, "A close overhead pass remains playable in the full simulation")

func _initialize() -> void:
	check_pacing()
	check_turns()
	check_grazes()
	print("ROCKET_TEST_RESULT: ", checks, " checks, ", failures.size(), " failures")
	quit(0 if failures.is_empty() else 1)
