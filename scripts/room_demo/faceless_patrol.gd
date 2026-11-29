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
	# 不再瞬间切到全速：从 0 加速到冲刺速度。
	_move_speed = move_toward(_move_speed, speed, 3.5 * delta)
	global_position = _clamp_point(global_position.move_toward(point, _move_speed * delta))


func _patrol(delta: float) -> void:
	if waypoints.is_empty():
		return
	var point := _clamp_point(waypoints[_waypoint_index])
	point.y = 0.0
	if global_position.distance_to(point) <= 0.08:
		_waypoint_index = (_waypoint_index + 1) % waypoints.size()
		point = _clamp_point(waypoints[_waypoint_index])
		point.y = 0.0
	_move_speed = move_toward(_move_speed, PATROL_SPEED, 2.5 * delta)
	global_position = _clamp_point(global_position.move_toward(point, _move_speed * delta))


func _attack() -> void:
	state = "attack"
	caught_count += 1
	_attack_cooldown = ATTACK_COOLDOWN
	player_caught.emit()


func _build_visuals() -> void:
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
