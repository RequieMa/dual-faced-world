class_name FireLayout
extends RefCounted
## Procedural campfire layout of the reference project (src/scene.js), seeded so it is reproducible.
## Logs are capsules (a, b, radius, burn); stones are ellipsoids the shader cuts rocks from.
## The same records feed the simulation's fuel-emitter geometry and the rendered meshes.

const TEEPPEE_COUNT := 5
const STONE_COUNT := 14
const STONE_RING := 0.64
const STONE_SHRINK := 0.64
const BED_RADIUS := 0.325
const EMBER_RADIUS := 0.47
const KEEP_CLEAR := [Vector3(-0.56, 0.16, -0.05), Vector3(-0.48, 0.15, -0.04)]


class Rng:
	var _state: int

	func _init(seed_value: int) -> void:
		_state = seed_value & 0xffffffff

	func next() -> float:
		_state = (_state * 1664525 + 1013904223) & 0xffffffff
		return float(_state) / 4294967296.0


static func build(seed_value: int = 7) -> Dictionary:
	var rng := Rng.new(seed_value)
	var logs: Array[Dictionary] = []
	for i in 2:
		var a := Vector3(-0.40, 0.055, -0.17) if i == 0 else Vector3(-0.36, 0.060, 0.15)
		var b := Vector3(0.38, 0.065, -0.13) if i == 0 else Vector3(0.41, 0.050, 0.19)
		logs.append({"a": a, "b": b, "r": 0.062 if i == 0 else 0.058, "burn": 0.8})
	for i in TEEPPEE_COUNT:
		var ang := float(i) / float(TEEPPEE_COUNT) * TAU + 0.35 + (rng.next() - 0.5) * 0.4
		var rb := 0.30 + rng.next() * 0.06
		var base := Vector3(cos(ang) * rb, 0.03, sin(ang) * rb)
		var top_r := 0.035 + rng.next() * 0.03
		var ta := ang + PI + (rng.next() - 0.5) * 0.8
		var top := Vector3(cos(ta) * top_r, 0.36 + rng.next() * 0.1, sin(ta) * top_r)
		logs.append({"a": base, "b": top, "r": 0.032 + rng.next() * 0.012, "burn": 1.0})
	logs.append({"a": Vector3(-0.12, 0.035, 0.02), "b": Vector3(0.10, 0.03, -0.05), "r": 0.035, "burn": 1.0})

	var stone_rng := Rng.new(seed_value * 7919 + 13)
	var raw: Array[Dictionary] = []
	for i in STONE_COUNT:
		var l := 0.095 + stone_rng.next() * 0.05
		var u := stone_rng.next()
		raw.append({
			"l": l,
			"w": l * (0.6 + stone_rng.next() * 0.25),
			"h": l * (0.55 + stone_rng.next() * 0.25),
			"kind": 0 if u < 0.4 else (1 if u < 0.6 else (2 if u < 0.8 else 3)),
			"seed": stone_rng.next(),
		})

	var gap_center := atan2(KEEP_CLEAR[0].z, KEEP_CLEAR[0].x)
	var gap_width := 0.62
	var avail := TAU - gap_width
	var arcs: Array[float] = []
	var arc_total := 0.0
	for s in raw:
		var arc := 2.0 * float(s["l"]) / STONE_RING
		arcs.append(arc)
		arc_total += arc
	var slack := (avail - arc_total) / float(STONE_COUNT)
	var stones: Array[Dictionary] = []
	var phi := gap_center + gap_width * 0.5
	for i in STONE_COUNT:
		var s := raw[i]
		var arc := arcs[i]
		var gap := slack * (0.4 + 1.2 * stone_rng.next())
		phi += arc * 0.5 + (0.0 if i == 0 else gap * 0.5)
		var rr := STONE_RING + (stone_rng.next() - 0.5) * 0.05 + (float(s["w"]) - 0.08) * 0.3
		var rot := -phi - PI * 0.5 + (stone_rng.next() - 0.5) * 0.3
		var cy := 0.005 + stone_rng.next() * 0.03
		stones.append({
			"c": Vector3(cos(phi) * rr, cy, sin(phi) * rr),
			"s": Vector3(float(s["l"]) / STONE_SHRINK, float(s["h"]) / STONE_SHRINK,
				float(s["w"]) / STONE_SHRINK),
			"rot": rot,
			"kind": float(s["kind"]) + float(s["seed"]) * 0.999,
		})
		phi += arc * 0.5 + gap * 0.5

	return {
		"logs": logs,
		"stones": stones,
		"bed_radius": BED_RADIUS,
		"ember_radius": EMBER_RADIUS,
		"stone_ring": STONE_RING,
	}


static func pack_logs(logs: Array, max_logs: int = 16) -> PackedFloat32Array:
	var data := PackedFloat32Array()
	data.resize(max_logs * 8)
	for i in mini(logs.size(), max_logs):
		var l: Dictionary = logs[i]
		var a: Vector3 = l["a"]
		var b: Vector3 = l["b"]
		data[i * 8 + 0] = a.x
		data[i * 8 + 1] = a.y
		data[i * 8 + 2] = a.z
		data[i * 8 + 3] = l["r"]
		data[i * 8 + 4] = b.x
		data[i * 8 + 5] = b.y
		data[i * 8 + 6] = b.z
		data[i * 8 + 7] = l["burn"]
	return data


static func pack_stones(stones: Array, max_stones: int = 16) -> PackedFloat32Array:
	var data := PackedFloat32Array()
	data.resize(max_stones * 8)
	for i in mini(stones.size(), max_stones):
		var s: Dictionary = stones[i]
		var c: Vector3 = s["c"]
		var e: Vector3 = s["s"]
		data[i * 8 + 0] = c.x
		data[i * 8 + 1] = c.y
		data[i * 8 + 2] = c.z
		data[i * 8 + 3] = s["rot"]
		data[i * 8 + 4] = e.x
		data[i * 8 + 5] = e.y
		data[i * 8 + 6] = e.z
		data[i * 8 + 7] = s["kind"]
	return data


## Shape class of a log record, mirroring the shaders: 0 round, 1 split wedge, 2 coal chunk.
static func log_class(a: Vector3, b: Vector3, radius: float) -> int:
	if a.distance_to(b) < 0.3:
		return 2
	if radius < 0.05:
		return 1
	return 0


## Sanity gate used by the unit test: every stone lies inside the shader's annulus/height bounds.
static func stone_within_bounds(stone: Dictionary) -> bool:
	var c: Vector3 = stone["c"]
	var e: Vector3 = stone["s"]
	var r := Vector2(c.x, c.z).length()
	var ext := maxf(e.x, e.z)
	return r - ext >= 0.40 - 1e-4 and r + ext <= 0.93 + 1e-4 and c.y + e.y <= 0.19 + 1e-4
