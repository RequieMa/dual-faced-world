extends CharacterBody3D
## 无面人巡逻者：三层同心圆搜索范围。
## - 外圈：警觉停下 5 秒，然后缓慢逼近
## - 中圈：朝目标冲刺
## - 内圈：攻击并发出 player_caught
## 视觉先用 primitive，后面可替换模型。

signal player_caught

const SEARCH_RINGS := [1.2, 2.8, 5.0]
const ALERT_SECONDS := 5.0
const PATROL_SPEED := 0.95
const SLOW_SPEED := 0.50
const DASH_SPEED := 2.8
const ATTACK_COOLDOWN := 3.0

var waypoints: Array[Vector3] = []
var target: Node3D = null
var state := "patrol"
var alert_remaining := 0.0
var caught_count := 0

var _waypoint_index := 0
var _attack_cooldown := 0.0
var _move_speed := 0.0
var _nav_min := Vector3(-19.5, 0, -29.0)
var _nav_max := Vector3(9.2, 0, -13.2)
var _has_nav_bounds := false
var _rings: Array[MeshInstance3D] = []
var _body: MeshInstance3D = null
var _head: MeshInstance3D = null
var _agent: NavigationAgent3D = null
var _patrol_target := Vector3.INF


func _ready() -> void:
	_build_visuals()


func set_navigation_bounds(room_min: Vector3, room_max: Vector3) -> void:
	_nav_min = room_min
	_nav_max = room_max
	_has_nav_bounds = true
	global_position = _clamp_point(global_position)


func _clamp_point(point: Vector3) -> Vector3:
	if not _has_nav_bounds:
		return point
	return Vector3(clampf(point.x, _nav_min.x, _nav_max.x), point.y,
		clampf(point.z, _nav_min.z, _nav_max.z))


func _target_is_on_map() -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if not _has_nav_bounds:
		return true
	var p := target.global_position
	return p.x >= _nav_min.x and p.x <= _nav_max.x and p.z >= _nav_min.z and p.z <= _nav_max.z


func setup(points: Array, who: Node3D) -> void:
	waypoints.clear()
	for point in points:
		waypoints.append(point as Vector3)
	target = who
	_waypoint_index = 0
	if not waypoints.is_empty():
		global_position = waypoints[0]


func get_ring_radii() -> Array:
	return SEARCH_RINGS.duplicate()


func reset_patrol() -> void:
	state = "patrol"
	alert_remaining = 0.0
	_attack_cooldown = 0.0
	_move_speed = 0.0
	_waypoint_index = 0
	_patrol_target = Vector3.INF
	if _agent != null:
		_agent.target_position = global_position
	if not waypoints.is_empty():
		global_position = waypoints[0]


func get_state() -> Dictionary:
	return {
		"state": state,
		"alert_remaining": alert_remaining,
		"distance": _target_distance(),
		"rings": get_ring_radii(),
		"caught_count": caught_count,
		"position": global_position,
		"nav_target": _patrol_target,
		"has_nav": _nav_ready(),
	}


func tick(delta: float) -> void:
	if delta <= 0.0 or target == null or not is_instance_valid(target):
		return
	if _attack_cooldown > 0.0:
		_attack_cooldown = maxf(_attack_cooldown - delta, 0.0)
		return
	if not _target_is_on_map():
		# 玩家回到控制室/玩家房间时，无面人不能跨地图追击。
		state = "patrol"
		alert_remaining = 0.0
		_patrol(delta)
		return

	var distance := _target_distance()
	if distance <= SEARCH_RINGS[0]:
		_attack()
		return
	if distance <= SEARCH_RINGS[1]:
		state = "dash"
		alert_remaining = 0.0
		_move_toward_target(DASH_SPEED, delta)
		return
	if distance <= SEARCH_RINGS[2]:
		if state != "alert" and state != "slow":
			state = "alert"
			alert_remaining = ALERT_SECONDS
			return
		if state == "alert":
			alert_remaining = maxf(alert_remaining - delta, 0.0)
			_move_speed = move_toward(_move_speed, 0.0, 5.0 * delta)
			if alert_remaining > 0.0:
				return
			state = "slow"
		_move_toward_target(SLOW_SPEED, delta)
		return

	state = "patrol"
	alert_remaining = 0.0
	_patrol(delta)


func _target_distance() -> float:
	if target == null or not is_instance_valid(target):
		return INF
	var offset := target.global_position - global_position
	return Vector2(offset.x, offset.z).length()


func _move_toward_target(speed: float, delta: float) -> void:
	var point := _clamp_point(target.global_position)
	point.y = 0.0
	if _nav_usable_for(point):
		_agent.target_position = point
		var next := _agent.get_next_path_position()
		if next.distance_to(global_position) > 0.05:
			point = next
	_move_toward_point(point, speed, delta)


func _move_toward_point(point: Vector3, speed: float, delta: float) -> void:
	point = _clamp_point(point)
	point.y = 0.0
	# 不再瞬间切到全速：从 0 加速到冲刺速度。
	_move_speed = move_toward(_move_speed, speed, 3.5 * delta)
	global_position = _clamp_point(global_position.move_toward(point, _move_speed * delta))


func _nav_ready() -> bool:
	if _agent == null or not _agent.is_inside_tree():
		return false
	var map := _agent.get_navigation_map()
	return map.is_valid() and not NavigationServer3D.map_get_regions(map).is_empty()


func _nav_usable_for(point: Vector3) -> bool:
	if not _nav_ready():
		return false
	var map := _agent.get_navigation_map()
	var here := NavigationServer3D.map_get_closest_point(map, global_position)
	var there := NavigationServer3D.map_get_closest_point(map, point)
	return here.distance_to(global_position) < 0.8 and there.distance_to(point) < 1.2


func _pick_patrol_target() -> void:
	_patrol_target = Vector3.INF
	if _nav_ready():
		var map := _agent.get_navigation_map()
		for attempt in 12:
			var candidate := NavigationServer3D.map_get_random_point(map, 1, true)
			if candidate == Vector3.ZERO or candidate.distance_to(global_position) < 2.0:
				continue
			_patrol_target = _clamp_point(candidate)
			return
	if waypoints.is_empty():
		_patrol_target = _clamp_point(global_position)
		return
	_waypoint_index = (_waypoint_index + 1) % waypoints.size()
	_patrol_target = _clamp_point(waypoints[_waypoint_index])


func _patrol(delta: float) -> void:
	if _patrol_target == Vector3.INF \
			or global_position.distance_to(_patrol_target) < 0.35:
		_pick_patrol_target()
	if _nav_usable_for(_patrol_target):
		_agent.target_position = _patrol_target
		var next := _agent.get_next_path_position()
		if next.distance_to(global_position) > 0.05:
			_move_toward_point(next, PATROL_SPEED, delta)
			return
	_move_toward_point(_patrol_target, PATROL_SPEED, delta)


func _attack() -> void:
	state = "attack"
	caught_count += 1
	_attack_cooldown = ATTACK_COOLDOWN
	player_caught.emit()


func _build_visuals() -> void:
	_agent = NavigationAgent3D.new()
	_agent.name = "NavAgent"
	_agent.path_desired_distance = 0.45
	_agent.target_desired_distance = 0.55
	_agent.avoidance_enabled = false
	add_child(_agent)

	var collision := CollisionShape3D.new()
	var capsule_shape := CapsuleShape3D.new()
	capsule_shape.radius = 0.32
	capsule_shape.height = 1.6
	collision.shape = capsule_shape
	collision.position.y = 0.9
	add_child(collision)

	_body = MeshInstance3D.new()
	var body_mesh := CapsuleMesh.new()
	body_mesh.radius = 0.34
	body_mesh.height = 1.45
	_body.mesh = body_mesh
	_body.position.y = 0.88
	_body.material_override = _material(Color(0.12, 0.12, 0.14))
	add_child(_body)

	_head = MeshInstance3D.new()
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.24
	head_mesh.height = 0.48
	_head.mesh = head_mesh
	_head.position.y = 1.56
	_head.material_override = _material(Color(0.72, 0.70, 0.66))
	add_child(_head)

	for side in [-1.0, 1.0]:
		var arm := MeshInstance3D.new()
		var arm_mesh := CapsuleMesh.new()
		arm_mesh.radius = 0.075
		arm_mesh.height = 0.78
		arm.mesh = arm_mesh
		arm.position = Vector3(side * 0.38, 1.02, 0.0)
		arm.rotation_degrees.z = side * 9.0
		arm.material_override = _material(Color(0.10, 0.10, 0.12))
		add_child(arm)

	# 地面上的三层同心搜索圈。
	var colors := [Color(1.0, 0.18, 0.12), Color(1.0, 0.64, 0.10), Color(0.35, 0.72, 1.0)]
	for index in SEARCH_RINGS.size():
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		var radius: float = SEARCH_RINGS[index]
		torus.inner_radius = maxf(radius - 0.025, 0.02)
		torus.outer_radius = radius + 0.025
		torus.rings = 48
		ring.mesh = torus
		ring.position.y = 0.035
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color = Color(colors[index].r, colors[index].g, colors[index].b, 0.42)
		material.emission_enabled = true
		material.emission = colors[index]
		material.emission_energy_multiplier = 0.65
		ring.material_override = material
		add_child(ring)
		_rings.append(ring)


func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.85
	return material
