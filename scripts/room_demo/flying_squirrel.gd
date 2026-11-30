extends Node3D
## 场景里的两只飞鼠：行为逻辑在本节点上，视觉换成 scripts/creature 的动态蜜袋鼯模型。
##
## 行为（保持原样）：
## - 在地面/空中/墙面之间随机巡游，滑翔时展开翼膜；
## - 碰到可叼走的道具会叼起来，飞一段后换位置放下；
## - 预留火焰敏感接口：有火源进入警戒半径时立即转向、加速并逃离。
##
## 视觉：参考 3d(1).html 复刻的 GliderCreature（每帧按骨架重扫网格）。
## 本节点只负责把位置/朝向/高度/滑翔权重喂给它（tick_driven），
## 尺寸按 NATURAL_LENGTH 缩到 SIZE，和线索/钥匙 primitive 一致。

signal item_picked(item: Node3D)
signal item_dropped(item: Node3D, position: Vector3)

const CREATURE_SCRIPT := preload("res://scripts/creature/glider_creature.gd")
const GENOME_SCRIPT := preload("res://scripts/creature/glider_genome.gd")

const SIZE := 0.34
## 复刻模型的自然长度（头到尾巴尖），用来算缩放。
const NATURAL_LENGTH := 2.1
## 缩到 0.34m 之后描边只有 1mm，按 1/scale 放大回约 2.5mm 世界尺寸。
const OUTLINE_WORLD := 0.0025
## 观察室是深色 + glow 的场景，接近白/灰的配色会糊成一团光晕，只用暖色系。
const WARM_PALETTES := ["奶茶", "肉桂", "焦糖"]
const WANDER_SPEED := 0.38
const GLIDE_SPEED := 1.15
const CLIMB_SPEED := 0.55
const FLEE_SPEED := 2.1
const FIRE_WARNING_RADIUS := 3.5
const FIRE_PANIC_RADIUS := 2.2
const CARRY_RADIUS := 0.90
const CARRY_TIME_MIN := 3.0
const CARRY_TIME_MAX := 6.0
const FLOOR_Y := 0.18

const FUR := Color(0.93, 0.81, 0.65)
const SHADE := Color(0.83, 0.66, 0.49)
const PINK := Color(0.91, 0.63, 0.57)
const LINE := Color(0.23, 0.16, 0.13)

var room_min := Vector3(-9.2, 0, -21.2)
var room_max := Vector3(-2.4, 2.7, -14.4)
var carryables: Array[Node3D] = []
var fire_points: Array[Vector3] = []

var _rng := RandomNumberGenerator.new()
var _target := Vector3.ZERO
var _state := "wander"
var _state_time := 0.0
var _speed := WANDER_SPEED
var _carried: Node3D = null
var _carry_time := 0.0
var _panic := false
var _panic_near := false
var _creature = null
var _creature_scale := 1.0
var _heading := 0.0
## 实际采用的体长：优先按叼得动的线索 primitive 量出来，量不到才用 SIZE。
var _target_size := SIZE


func setup(bounds_min: Vector3, bounds_max: Vector3, seed_value: int,
		carryable_items: Array[Node3D] = []) -> void:
	room_min = bounds_min
	room_max = bounds_max
	carryables = carryable_items
	_rng.seed = seed_value
	_target_size = _measure_target_size(carryable_items)
	position = Vector3(
		_rng.randf_range(room_min.x + 0.4, room_max.x - 0.4),
		FLOOR_Y,
		_rng.randf_range(room_min.z + 0.4, room_max.z - 0.4))
	_build_creature()
	_pick_target()


## 舞台比例/线索尺寸以后再变，飞鼠也会跟着缩放，不会和道具脱节。
func _measure_target_size(items: Array[Node3D]) -> float:
	for item in items:
		if item == null or not is_instance_valid(item):
			continue
		var visual := _first_visual(item)
		if visual == null:
			continue
		var size: Vector3 = visual.get_aabb().size * visual.global_transform.basis.get_scale()
		var widest := maxf(size.x, maxf(size.y, size.z))
		if widest > 0.01:
			return widest
	return SIZE


func _first_visual(node: Node) -> VisualInstance3D:
	if node is VisualInstance3D:
		return node as VisualInstance3D
	for child in node.get_children():
		var found := _first_visual(child)
		if found != null:
			return found
	return null


func tick(delta: float) -> void:
	if delta <= 0.0:
		return
	_state_time -= delta
	_update_fire_panic()
	_update_carry(delta)

	if _state_time <= 0.0:
		_pick_target()
	var target := _target
	var move_speed := _speed
	if _panic:
		target = _fire_safe_target()
		target.y = 0.9
		move_speed = FLEE_SPEED * (1.35 if _panic_near else 1.0)
	elif _state == "wander":
		target.y = FLOOR_Y
		move_speed = WANDER_SPEED
	elif _state == "glide":
		move_speed = GLIDE_SPEED
	elif _state == "climb":
		move_speed = CLIMB_SPEED

	var next := global_position.move_toward(target, move_speed * delta)
	next.x = clampf(next.x, room_min.x + 0.22, room_max.x - 0.22)
	next.z = clampf(next.z, room_min.z + 0.22, room_max.z - 0.22)
	next.y = clampf(next.y, FLOOR_Y, room_max.y)
	global_position = next

	var flat := Vector3(target.x, global_position.y, target.z)
	if flat.distance_to(global_position) > 0.03:
		look_at(flat, Vector3.UP)
		_heading = atan2(target.z - global_position.z, target.x - global_position.x)

	if global_position.distance_to(_target) < 0.12:
		_state_time = 0.0
	# 步态/转向用的速度：本成员原本只在初始化时赋值，这里跟上真实移动速度。
	_speed = move_speed
	_update_creature(delta)
	_try_pickup()


func set_fire_sources(points: Array[Vector3]) -> void:
	fire_points = points.duplicate()


func add_fire_source(point: Vector3) -> void:
	fire_points.append(point)


func is_panicking() -> bool:
	return _panic


func get_state() -> Dictionary:
	return {
		"state": _state,
		"position": global_position,
		"target": _target,
		"squirrel_panic": _panic,
		"panic_near": _panic_near,
		"carrying": _carried != null,
	}


# --- 视觉：动态蜜袋鼯模型 -----------------------------------------------------


func _build_creature() -> void:
	_creature_scale = _target_size / NATURAL_LENGTH
	_heading = 0.0
	_creature = CREATURE_SCRIPT.new()
	_creature.name = "SquirrelCreature"
	_creature.scale = Vector3.ONE * _creature_scale
	_creature.base_height = FLOOR_Y
	_creature.outline_width = OUTLINE_WORLD / _creature_scale
	# 视觉与逻辑同处一个父节点：creature 自己写父坐标系里的位置，
	# 逻辑仍然留在本节点上（room_demo 与测试读的是 global_position）。
	var host := get_parent()
	if host == null:
		host = self
	host.add_child(_creature)
	var genome_seed := int(_rng.seed) % 99991 + 1
	var genome = GENOME_SCRIPT.new(genome_seed)
	var guard := 0
	while not WARM_PALETTES.has(String(genome.palette_name)) and guard < 64:
		guard += 1
		genome_seed += 1
		genome = GENOME_SCRIPT.new(genome_seed)
	_creature.setup(genome, Vector3(global_position.x, 0.0, global_position.z), _heading)
	_creature.base_height = FLOOR_Y


func _update_creature(delta: float) -> void:
	if _creature == null or not is_instance_valid(_creature):
		return
	var host: Node = _creature.get_parent()
	var local_position: Vector3 = global_position
	# 父节点是 Node3D（房间的 World）才需要换空间；测试里挂在 Window 下就直接用世界坐标。
	if host is Node3D:
		local_position = (host as Node3D).to_local(global_position)
	var gliding_now := _state == "glide" or _panic
	var height_above_floor := maxf(0.0, global_position.y - FLOOR_Y)
	var inverse_scale := 1.0 / maxf(_creature_scale, 0.0001)
	_creature.tick_driven(delta, local_position, _heading, FLOOR_Y,
		height_above_floor * inverse_scale + CREATURE_SCRIPT.WALK_Y,
		1.0 if gliding_now else 0.0, _speed * inverse_scale)


## 视觉模型句柄（调试/测试用）。
func get_creature() -> Node:
	return _creature


func _exit_tree() -> void:
	if _creature != null and is_instance_valid(_creature):
		_creature.queue_free()
		_creature = null


# --- 巡游/叼取/火焰 -----------------------------------------------------------

func _pick_target() -> void:
	var roll := _rng.randf()
	if roll < 0.52:
		_state = "wander"
		_target = Vector3(
			_rng.randf_range(room_min.x + 0.5, room_max.x - 0.5),
			FLOOR_Y,
			_rng.randf_range(room_min.z + 0.5, room_max.z - 0.5))
		_state_time = _rng.randf_range(1.6, 3.2)
	elif roll < 0.82:
		_state = "glide"
		_target = Vector3(
			_rng.randf_range(room_min.x + 0.6, room_max.x - 0.6),
			_rng.randf_range(1.2, 2.55),
			_rng.randf_range(room_min.z + 0.6, room_max.z - 0.6))
		_state_time = _rng.randf_range(2.0, 4.0)
	else:
		_state = "climb"
		var side := _rng.randi_range(0, 3)
		_target = Vector3(
			room_min.x + 0.3 if side == 0 else room_max.x - 0.3 if side == 1
				else _rng.randf_range(room_min.x + 0.4, room_max.x - 0.4),
			_rng.randf_range(1.4, 2.5),
			room_min.z + 0.3 if side == 2 else room_max.z - 0.3 if side == 3
				else _rng.randf_range(room_min.z + 0.4, room_max.z - 0.4))
		_state_time = _rng.randf_range(2.0, 4.0)


func _update_fire_panic() -> void:
	_panic = false
	_panic_near = false
	for point in fire_points:
		var distance := global_position.distance_to(point)
		if distance < FIRE_WARNING_RADIUS:
			_panic = true
			_panic_near = distance < FIRE_PANIC_RADIUS
			return


## 在房间的四个角和中心里选离所有火点最远的点，避免只按“最近火点”反方向跑，
## 结果跑进另一片火区。
func _fire_safe_target() -> Vector3:
	if fire_points.is_empty():
		return global_position
	var candidates: Array[Vector3] = [
		Vector3(room_min.x + 0.8, FLOOR_Y, room_min.z + 0.8),
		Vector3(room_max.x - 0.8, FLOOR_Y, room_min.z + 0.8),
		Vector3(room_min.x + 0.8, FLOOR_Y, room_max.z - 0.8),
		Vector3(room_max.x - 0.8, FLOOR_Y, room_max.z - 0.8),
		Vector3((room_min.x + room_max.x) * 0.5, FLOOR_Y,
			(room_min.z + room_max.z) * 0.5),
	]
	var best := global_position
	var best_score := -INF
	for candidate in candidates:
		var score := INF
		for point in fire_points:
			score = minf(score, Vector2(candidate.x - point.x, candidate.z - point.z).length())
		if score > best_score:
			best_score = score
			best = candidate
	return best


func _away_from_fire() -> Vector3:
	var away := Vector3.ZERO
	for point in fire_points:
		var offset := global_position - point
		offset.y = 0.0
		if offset.length_squared() > 0.001:
			away += offset.normalized()
	if away.length_squared() < 0.001:
		return Vector3(-1, 0, -1).normalized()
	return away.normalized()


func _update_carry(delta: float) -> void:
	if _carried == null:
		return
	_carry_time -= delta
	var item := _carried
	if not is_instance_valid(item) or not item.visible:
		# NPC 可能已经把线索收走；不要让它被飞鼠重新“复活”。
		_carried = null
		return
	# 叼在嘴边：模型朝 +X（_heading），所以用朝向往外推一点。
	var mouth := Vector3(cos(_heading), 0.0, sin(_heading)) * 0.1
	item.global_position = global_position + mouth + Vector3(0, 0.06, 0)
	if _carry_time <= 0.0:
		var drop_position := Vector3(
			_rng.randf_range(room_min.x + 0.5, room_max.x - 0.5),
			0.38,
			_rng.randf_range(room_min.z + 0.5, room_max.z - 0.5))
		item.global_position = drop_position
		item.visible = true
		item_dropped.emit(item, drop_position)
		_carried = null


func _try_pickup() -> void:
	if _carried != null or _panic:
		return
	for item in carryables:
		if not is_instance_valid(item) or not item.visible:
			continue
		if global_position.distance_to(item.global_position) <= CARRY_RADIUS:
			_carried = item
			_carry_time = _rng.randf_range(CARRY_TIME_MIN, CARRY_TIME_MAX)
			item_picked.emit(item)
			return
