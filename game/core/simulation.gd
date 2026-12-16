class_name NinjaSimulation
extends RefCounted
## The simulation consumes timestamp-free input bits. Rendering never advances it.
## Future replay metadata must include version, rate, map hash, seed and acceleration.
const VERSION := "n-link-0.6.4"
## N 1.4 DroneObject: 30 prefire / 80 firing / 40 postfire frames at 40 Hz.
const LASER_CHARGE_TIME := 30.0 / 40.0
const LASER_FIRE_TIME := 80.0 / 40.0
const LASER_COOLDOWN_TIME := 40.0 / 40.0
const FLOOR_GUARD_SPEED := 12.0 * (3.0 / 7.0) * 40.0
const RATE := 120
const DT := 1.0 / RATE
const REFERENCE_FRAMES_PER_STEP := 40.0 * DT
const ROCKET_TURN_GAIN := 0.1
enum ChainState { PATROL = 0, WARNING = 2, BURST = 3, REST = 4 }
const CHAIN_WARNING_TICKS := RATE
const CHAIN_FIRST_TICKS := CHAIN_WARNING_TICKS + roundi(0.2 * RATE)
const CHAIN_INTERVAL_TICKS := roundi(0.15 * RATE)
const CHAIN_REST_TICKS := roundi(1.5 * RATE)
const CHAIN_LOST_TICKS := RATE * 2
const DIRECTIONS := [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]
var terrain := NinjaTerrain.new()
var ninja := NinjaBody.new()
var entities: Array[Dictionary] = []
var bullets: Array[Dictionary] = []
var events: Array[String] = []
var rng := RandomNumberGenerator.new()
var level: Dictionary
var tick := 0
var time_left := 90.0
var start_time := 90.0
var elapsed := 0.0
var gold := 0
var total_gold := 0
var won := false
var acceleration := 1.0
var ragdoll := NinjaRagdoll.new()
var effects: Array[Dictionary] = []
var death_fx := NinjaDeathFX.new()
var suicide_rng := RandomNumberGenerator.new()

func _init() -> void:
	suicide_rng.randomize()

func suicide() -> void:
	if not ninja.alive or won: return
	events.clear()
	var explosive := suicide_rng.randf() < 0.5
	ninja.kill("自杀", explosive, ninja.pos)
	if explosive: effects.append({"pos": ninja.pos, "age": 0.0})
	finish_death()

func configuration() -> Dictionary:
	return {"simulation_version": VERSION, "physics_rate": RATE,
		"input_schema": NinjaInputFrame.SCHEMA_VERSION, "acceleration": acceleration, "max_speed": ninja.max_speed,
		"level_id": level.get("id", ""), "level_sha256": level.get("raw_sha256", ""),
		"initial_seed": int(level.get("episode", 0)) * 5 + int(level.get("slot", 0)) + 1}

func load_level(data: Dictionary, seconds: float = 90.0) -> void:
	level = data
	terrain.load_tiles(data.tiles)
	entities.clear()
	bullets.clear()
	ragdoll = NinjaRagdoll.new()
	death_fx = NinjaDeathFX.new()
	effects.clear()
	events.clear()
	tick = 0
	elapsed = 0
	time_left = seconds
	start_time = seconds
	gold = 0
	total_gold = 0
	won = false
	rng.seed = int(data.episode) * 5 + int(data.slot) + 1
	for definition in data.entities:
		var p: Array = definition.params
		var type := int(definition.type)
		var pos := Vector2(p[0], p[1])
		if type == 5:
			ninja.reset(pos)
			continue
		var e := {"type": type, "p": p, "pos": pos, "previous": pos, "home": pos,
			"active": true, "timer": 0.0, "state": 0, "velocity": Vector2.ZERO,
			"dir": Vector2.RIGHT, "target": pos, "aim": pos, "shot": Vector2.ZERO,
			"flash": 0.0, "cooldown": 0.0, "open": false, "turn": false}
		match type:
			0: total_gold += 1
			2: e.dir = Vector2(p[2], p[3])
			4:
				e.dir = DIRECTIONS[int(p[2]) % 4]
				e.pos.y = floorf(pos.y / 24) * 24 + 18
			6:
				e.dir = DIRECTIONS[int(p[5]) % 4]
				e.pos = (pos / 24).floor() * 24 + Vector2(12, 12)
				e.target = e.pos
				e.chasing = false
				e.surface_grab = -1
				e.ai_ticks = 0
				e.beam_length = 0.0
				if int(p[4]) == 2:
					e.phase_ticks = 0
					e.unseen_ticks = 0
			7, 8: e.dir = DIRECTIONS[int(p[2]) % 4]
			9:
				e.trigger = pos
				e.pos = Vector2(p[4] + p[7] + 0.5, p[5] + p[8] + 0.5) * 24
				e.dir = Vector2.DOWN if int(p[2]) == 1 else Vector2.RIGHT
				e.pos += e.dir * 12
				e.open = int(p[3]) == 1 and int(p[6]) == 0
				if int(p[3]) == 0 and int(p[6]) == 0:
					e.trigger = e.pos
			11: e.trigger = Vector2(p[2], p[3])
		if type == 8:
			e.target = pos + e.dir * maxf(0, terrain.ray_distance(pos, e.dir) - 9.1)
		e.home = e.pos
		e.previous = e.pos
		entities.append(e)

func step(bits: int) -> void:
	events.clear()
	if won:
		return
	tick += 1
	for i in range(effects.size() - 1, -1, -1):
		effects[i].age += DT
		if effects[i].age > 0.45: effects.remove_at(i)
	if not ninja.alive:
		finish_death()
		step_after_death()
		death_fx.step(terrain, ragdoll, DT)
		return
	elapsed += DT
	time_left -= DT
	if time_left <= 0:
		time_left = 0
		ninja.kill("时间耗尽")
		finish_death()
		return
	ninja.begin_step(DT, bits, acceleration)
	for e in entities:
		e.previous = e.pos
		e.flash = maxf(0, e.flash - DT)
		e.cooldown = maxf(0, e.cooldown - DT)
		if not e.active:
			continue
		match int(e.type):
			0:
				if overlaps(e.pos, 6):
					e.active = false
					gold += 1
					time_left += 2
					events.append("gold")
			1: update_bounce(e)
			2: update_pad(e)
			3: update_turret(e)
			4: update_floor_guard(e)
			6: update_drone(e)
			7: update_oneway(e)
			8: update_thwump(e)
			9: update_door(e)
			10: update_rocket(e)
			11:
				if not e.open and overlaps(e.trigger, 6):
					e.open = true
					events.append("switch")
			12:
				if overlaps(e.pos, 4):
					detonate_mine(e)
	update_bullets()
	if ninja.alive: ninja.finish_step(terrain)
	if ninja.just_jumped and not events.has("jump"): events.append("jump")
	for e in entities:
		if int(e.type) == 8 and box_contact(ninja.pos, e.pos, Vector2(8.8, 8.8)).get("depth", 0) > 1:
			ninja.kill("挤压", false, e.pos, Vector2.ZERO, NinjaBody.DeathKind.ELECTRIC)
		if int(e.type) == 11 and e.open and overlaps(e.pos, 12) and ninja.alive:
			won = true
			events.append("win")
	if not ninja.alive:
		finish_death()

func finish_death() -> void:
	if ragdoll.active: return
	ragdoll.activate(ninja, rng)
	death_fx.start(ninja, ragdoll, int(level.get("episode", 0)) * 100003 + tick + 1)
	for e in entities:
		if e.type == 6:
			e.chasing = false
			e.state = 0
	events.append("death")

func step_after_death() -> void:
	ragdoll.step(terrain, DT)
	for e in entities:
		e.previous = e.pos
		e.flash = maxf(0, e.flash - DT)
		if not e.active: continue
		match int(e.type):
			1: update_bounce(e)
			4: update_floor_guard(e)
			6: update_drone(e)
			8: update_thwump(e)
			10: update_rocket(e)
			12:
				if ragdoll.touches(e.pos, 5): detonate_mine(e)
	update_bullets()

func detonate_mine(e: Dictionary) -> void:
	e.active = false
	effects.append({"pos": e.pos, "age": 0.0})
	if ninja.alive: ninja.kill("地雷", true, e.pos, (ninja.pos - e.pos).normalized() * 65)
	elif ragdoll.active:
		ragdoll.explode(e.pos, rng)
		death_fx.explode(ragdoll, e.pos)

func overlaps(point: Vector2, radius: float) -> bool:
	return ninja.alive and ninja.pos.distance_squared_to(point) < pow(radius + NinjaBody.RADIUS, 2)

func update_bounce(e: Dictionary) -> void:
	e.velocity += (e.home - e.pos) * 80.0 * DT
	e.velocity *= pow(0.9, DT * 40)
	e.pos += e.velocity * DT
	if not ninja.alive: return
	var hit := box_contact(ninja.pos, e.pos, Vector2(9.6, 9.6))
	if not hit.is_empty():
		e.pos -= hit.normal * hit.depth * 0.8
		# Depenetration is a positional correction, not an impulse divided by DT.
		# The old conversion injected energy when a player spawned inside a block.
		var closing: float = (ninja.velocity - e.velocity).dot(hit.normal)
		if closing < 0:
			var impulse: Vector2 = hit.normal * (-closing * 1.1)
			ninja.velocity += impulse * 0.2
			e.velocity -= impulse * 0.8
		ninja.apply_contact(hit.normal, hit.depth * 0.2, e.velocity)

func update_pad(e: Dictionary) -> void:
	if not ninja.alive: return
	var delta: Vector2 = ninja.pos - e.pos
	if e.cooldown <= 0 and delta.length() < 16 and delta.dot(e.dir) > -4:
		var force: Vector2 = e.dir * (12.0 * 3 / 7 * 40)
		if force.y < 0:
			force.y *= 1 + absf(e.dir.y)
		ninja.velocity = force
		ninja.jumped = false
		e.cooldown = 0.15
		events.append("jump")

func update_oneway(e: Dictionary) -> void:
	if not ninja.alive: return
	var relative: Vector2 = ninja.pos - e.pos
	var before: Vector2 = ninja.previous_pos - e.pos
	var tangent := Vector2(-e.dir.y, e.dir.x)
	var depth: float = 22.0 - relative.dot(e.dir)
	if depth > 0 and before.dot(e.dir) >= 21.5 and absf(relative.dot(tangent)) < 22 and ninja.velocity.dot(e.dir) <= 0:
		ninja.apply_contact(e.dir, depth)

func update_door(e: Dictionary) -> void:
	var p: Array = e.p
	var triggered := overlaps(e.trigger, 5)
	if int(p[6]) == 1:
		if triggered and not e.open:
			e.open = true
			events.append("switch")
	elif int(p[3]) == 1:
		if triggered and e.open:
			e.open = false
			events.append("switch")
	else:
		if overlaps(e.pos, 12):
			e.open = true
			e.timer = 0.125
		else:
			e.timer -= DT
			e.open = e.timer > 0
	if not e.open and ninja.alive:
		var half := Vector2(12, 0.5) if absf(e.dir.y) > 0 else Vector2(0.5, 12)
		var hit := box_contact(ninja.pos, e.pos, half)
		if not hit.is_empty():
			ninja.apply_contact(hit.normal, hit.depth)

func update_thwump(e: Dictionary) -> void:
	var delta: Vector2 = ninja.pos - e.pos
	var tangent := Vector2(-e.dir.y, e.dir.x)
	if ninja.alive and e.state == 0 and delta.dot(e.dir) > 0 and absf(delta.dot(tangent)) < 19 and visible(e.pos, ninja.pos):
		e.state = 1
	if e.state == 1:
		e.pos = e.pos.move_toward(e.target, 171.428571 * DT)
		if e.pos.distance_to(e.target) < 0.01:
			e.state = 2
	elif e.state == 2:
		e.pos = e.pos.move_toward(e.home, 68.571429 * DT)
		if e.pos.distance_to(e.home) < 0.01:
			e.state = 0
	if not ninja.alive: return
	var hit := box_contact(ninja.pos, e.pos, Vector2(9, 9))
	if not hit.is_empty():
		if hit.normal.dot(e.dir) > 0.7:
			ninja.kill("冲撞方块", false, e.pos, e.dir * 60, NinjaBody.DeathKind.ELECTRIC)
		else:
			ninja.apply_contact(hit.normal, hit.depth, (e.pos - e.previous) / DT)

func update_floor_guard(e: Dictionary) -> void:
	var delta: Vector2 = ninja.pos - e.pos
	if ninja.alive and absf(delta.y) < 18 and visible(e.pos, ninja.pos):
		e.state = 1
		e.dir = Vector2(signf(delta.x), 0)
	if e.state == 1:
		var next: Vector2 = e.pos + e.dir * FLOOR_GUARD_SPEED * DT
		if terrain.solid(next + e.dir * 6) or not terrain.solid(next + e.dir * 6 + Vector2(0, 8)):
			e.state = 0
		else:
			e.pos = next
	if overlaps(e.pos, 6):
		ninja.kill("地面守卫", false, e.pos, (ninja.pos - e.pos).normalized() * 60, NinjaBody.DeathKind.ELECTRIC)

func drone_edge_open(at: Vector2, direction: Vector2) -> bool:
	var next := at + direction * 24
	var cell := Vector2i(next / 24)
	return terrain.tile_id(cell.x, cell.y) == 0 and visible(at, next)

func drone_chase(e: Dictionary) -> bool:
	if not ninja.alive or int(e.p[3]) != 1 or int(e.p[4]) != 0: return false
	var cells := Vector2i(ninja.pos / 24) - Vector2i(e.pos / 24)
	var desired := Vector2.ZERO
	var distance := 0
	if cells.x == 0:
		desired = Vector2(0, signf(ninja.pos.y - e.pos.y))
		distance = absi(cells.y)
	elif cells.y == 0:
		desired = Vector2(signf(ninja.pos.x - e.pos.x), 0)
		distance = absi(cells.x)
	else: return false
	# Original AxisSearch refuses to reverse, then commits to the far end of
	# the visible corridor. It does not home toward the player every cell.
	if desired == Vector2.ZERO or desired.dot(e.dir) < -0.5: return false
	var goal: Vector2 = e.pos
	var reached := 0
	while reached < 33 and drone_edge_open(goal, desired):
		goal += desired * 24
		reached += 1
	if reached < distance or reached == 0: return false
	e.dir = desired
	e.target = goal
	e.chasing = true
	if int(e.p[2]) < 2:
		e.surface_grab = posmod(DIRECTIONS.find(desired) + (-1 if int(e.p[2]) == 0 else 1), 4)
	return true

func drone_next_goal(e: Dictionary) -> void:
	var heading := DIRECTIONS.find(e.dir)
	var mode := int(e.p[2])
	var surface_grab := int(e.surface_grab)
	e.surface_grab = -1
	e.chasing = false
	if surface_grab < 0 and drone_chase(e): return
	if surface_grab >= 0: heading = surface_grab
	var turns: Array = [1, 0, 3, 2] if mode % 2 == 0 else [3, 0, 1, 2]
	if mode in [2, 3, 4, 5]:
		var clockwise: bool = mode == 2 or (mode == 4 and not e.turn) or (mode == 5 and int(e.ai_ticks) % 2 == 0)
		turns = [0, 1, 3, 2] if clockwise else [0, 3, 1, 2]
	for turn in turns:
		var direction: Vector2 = DIRECTIONS[posmod(heading + int(turn), 4)]
		if drone_edge_open(e.pos, direction):
			e.dir = direction
			e.target = e.pos + direction * 24
			if mode == 4 and turn != 0: e.turn = not e.turn
			if mode == 5 and turn != 0: e.ai_ticks = 1 if int(e.ai_ticks) % 2 == 0 else 0
			return

func update_drone(e: Dictionary) -> void:
	var weapon := int(e.p[4])
	var speed := [68.571429, 17.142857, 25.714286][clampi(weapon, 0, 2)] as float
	if weapon == 2 and ninja.alive:
		update_chain(e)
	if e.state == 0:
		e.ai_ticks += 1
		if e.pos.distance_to(e.target) < 0.001:
			e.pos = e.target
			drone_next_goal(e)
		e.pos = e.pos.move_toward(e.target, speed * (2 if e.chasing else 1) * DT)
	if overlaps(e.pos, 9):
		ninja.kill("无人机", false, e.pos, (ninja.pos - e.pos).normalized() * 60, NinjaBody.DeathKind.ELECTRIC)
	if weapon == 1 and ninja.alive:
		e.timer += DT
		if e.state == 0 and visible(e.pos, ninja.pos):
			e.state = 2
			e.timer = 0.0
			e.aim = ninja.pos
			# Lock once at acquisition, not at the end of the warning period.
			e.shot = (e.aim - e.pos).normalized()
			e.beam_length = ray_distance(e.pos, e.shot)
		elif e.state == 2:
			if e.timer + 0.000001 >= LASER_CHARGE_TIME:
				e.state = 3
				e.timer = 0.0
				laser_hit(e.pos, e.shot, e.beam_length)
		elif e.state == 3:
			if e.timer + 0.000001 >= LASER_FIRE_TIME:
				e.state = 4
				e.timer = 0.0
			else:
				laser_hit(e.pos, e.shot, e.beam_length)
		elif e.state == 4 and e.timer + 0.000001 >= LASER_COOLDOWN_TIME:
			e.state = 0
			e.timer = 0.0

static func chain_warning_visible(drone: Dictionary) -> bool:
	if drone.state != ChainState.WARNING or drone.phase_ticks >= CHAIN_WARNING_TICKS: return false
	return drone.phase_ticks % (CHAIN_WARNING_TICKS / 2) < CHAIN_WARNING_TICKS / 4

func update_chain(drone: Dictionary) -> void:
	var seen := visible(drone.pos, ninja.pos)
	var regained: bool = seen and drone.unseen_ticks > 0
	if seen:
		drone.unseen_ticks = 0
	elif drone.state == ChainState.PATROL:
		return
	else:
		drone.unseen_ticks += 1
		if drone.unseen_ticks >= CHAIN_LOST_TICKS:
			drone.state = ChainState.PATROL
			drone.unseen_ticks = 0
			return
		if drone.state != ChainState.BURST:
			drone.state = ChainState.REST
			return

	drone.phase_ticks += 1
	if drone.state == ChainState.REST and not regained and drone.phase_ticks < CHAIN_REST_TICKS:
		return
	if drone.state == ChainState.PATROL or drone.state == ChainState.REST:
		drone.state = ChainState.WARNING
		drone.phase_ticks = 0
	if drone.state == ChainState.WARNING:
		drone.aim = ninja.pos
		if drone.phase_ticks < CHAIN_FIRST_TICKS: return
		drone.state = ChainState.BURST
		drone.burst_size = rng.randi_range(5, 9)
		drone.count = 0
		drone.shot = (drone.aim - drone.pos).normalized()
		drone.sweep = -1.0 if drone.shot.cross(ninja.velocity) < 0 else 1.0
	elif drone.state != ChainState.BURST or drone.phase_ticks < CHAIN_INTERVAL_TICKS:
		return

	var progress: float = float(drone.count) / (drone.burst_size - 1)
	var direction: Vector2 = drone.shot.rotated(lerpf(-0.15, 0.15, progress) * drone.sweep)
	bullets.append({"pos": drone.pos, "velocity": direction * 400, "age": 0.0})
	drone.phase_ticks = 0
	drone.count += 1
	if drone.count == drone.burst_size:
		drone.state = ChainState.REST

func update_turret(e: Dictionary) -> void:
	if not ninja.alive: return
	var distance: float = e.aim.distance_to(ninja.pos)
	var tracking := 0.05 if distance < 24 else (0.035 if distance < 42 else 0.03)
	if e.state == 0:
		e.aim = e.aim.lerp(ninja.pos, 1 - pow(1 - tracking, DT * 40))
		e.timer += DT
		if e.timer >= 1.5 and visible(e.pos, ninja.pos):
			e.state = 1
			e.timer = 0
	elif e.state == 1:
		e.timer += DT
		if e.timer >= 0.25:
			e.shot = (e.aim - e.pos).normalized()
			laser_hit(e.pos, e.shot)
			e.flash = 0.12
			e.state = 2
			e.timer = 0
	else:
		e.timer += DT
		if e.timer >= 0.25:
			e.state = 0
			e.timer = 0

func update_rocket(e: Dictionary) -> void:
	if e.state == 0:
		if ninja.alive and visible(e.home, ninja.pos):
			e.timer += DT
			if e.timer >= 0.25:
				e.state = 1
				e.pos = e.home
				e.dir = (ninja.pos - e.home).normalized()
				e.speed = 4.0
				e.thrust = 160.0
				e.timer = 0.0
		else:
			e.timer = 0
	else:
		if ninja.alive:
			var toward_player: Vector2 = e.pos.direction_to(ninja.pos)
			var frame_turn := atan(ROCKET_TURN_GAIN * e.dir.cross(toward_player))
			e.dir = e.dir.rotated(frame_turn * REFERENCE_FRAMES_PER_STEP).normalized()
		e.thrust *= pow(1.1, REFERENCE_FRAMES_PER_STEP)
		e.speed = minf(137.142857, e.speed + e.thrust * DT)
		var next: Vector2 = e.pos + e.dir * e.speed * DT
		if terrain.solid(next) or not visible(e.pos, next):
			e.state = 0
			e.pos = e.home
			e.timer = -0.15
		else:
			e.pos = next
			if overlaps(e.pos, 0.0) or (ragdoll.active and ragdoll.touches(e.pos, 5)):
				effects.append({"pos": e.pos, "age": 0.0})
				if ninja.alive: ninja.kill("追踪导弹", true, e.pos, e.dir * 90)
				else:
					ragdoll.explode(e.pos, rng)
					death_fx.explode(ragdoll, e.pos)
				e.state = 0
				e.pos = e.home
				e.timer = -0.15

func laser_beam_end(e: Dictionary) -> Vector2:
	# Reclip for closing doors, without extending beyond the locked endpoint.
	return e.pos + e.shot * ray_distance(e.pos, e.shot, e.beam_length)

func laser_hit(origin: Vector2, direction: Vector2, maximum: float = 1200.0) -> void:
	if not ninja.alive: return
	var end := origin + direction * ray_distance(origin, direction, maximum)
	if Geometry2D.get_closest_point_to_segment(ninja.pos, origin, end).distance_to(ninja.pos) < 10:
		ninja.kill("激光", false, origin, direction * 65, NinjaBody.DeathKind.SHOT)

func update_bullets() -> void:
	for i in range(bullets.size() - 1, -1, -1):
		var b := bullets[i]
		var before: Vector2 = b.pos
		b.pos += b.velocity * DT
		b.age += DT
		if terrain.solid(b.pos) or not visible(before, b.pos) or b.age > 5:
			bullets.remove_at(i)
		elif ninja.alive and Geometry2D.get_closest_point_to_segment(ninja.pos, before, b.pos).distance_to(ninja.pos) < 10:
			ninja.kill("机枪", false, b.pos, b.velocity.normalized() * 75, NinjaBody.DeathKind.SHOT)
			bullets.remove_at(i)

func visible(a: Vector2, b: Vector2) -> bool:
	var delta := b - a
	return delta.length() < 0.01 or ray_distance(a, delta.normalized(), delta.length()) >= delta.length() - 0.1

func ray_distance(origin: Vector2, direction: Vector2, maximum: float = 1200.0) -> float:
	var result := terrain.ray_distance(origin, direction, maximum)
	for e in entities:
		if e.type != 9 or e.open:
			continue
		var tangent := Vector2(-e.dir.y, e.dir.x) * 12
		var hit = Geometry2D.segment_intersects_segment(origin, origin + direction * result, e.pos - tangent, e.pos + tangent)
		if hit is Vector2:
			result = minf(result, origin.distance_to(hit))
	return result

static func box_contact(point: Vector2, center: Vector2, half: Vector2) -> Dictionary:
	var local := point - center
	var nearest := local.clamp(-half, half)
	var delta := local - nearest
	var distance := delta.length()
	if distance >= 10:
		return {}
	if distance > 0.0001:
		return {"normal": delta / distance, "depth": 10 - distance}
	var gap := half - local.abs()
	if gap.x < gap.y:
		return {"normal": Vector2(1 if local.x >= 0 else -1, 0), "depth": 10 + gap.x}
	return {"normal": Vector2(0, 1 if local.y >= 0 else -1), "depth": 10 + gap.y}
