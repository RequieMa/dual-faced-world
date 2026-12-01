extends CharacterBody3D
## 观察房间里的两个 NPC（primitive 占位或 GLB avatar）。
##
## - 视觉：每台 NPC 用带阴影的 SpotLight3D 做视锥（阴影保证光只停在第一个面）；
## - 感知：3D 锥角 + 射线遮挡，墙/家具后的目标不可见；
## - 行为：走走停停，停下时视线偶尔左右/上下扫视；
## - 移动：加速/减速 + 身体轻微起伏，不是瞬间平移。
##
## 用 CharacterBody3D + move_and_slide 移动，墙体/家具的 StaticBody3D 会挡住 NPC。
## 宿主每帧 tick(delta)；测试可读 get_state() 的 look/moving 字段。

signal clue_collected(clue_id: String, position: Vector3)
signal state_changed(state: String)

const AVATAR_LOADER := preload("res://scripts/room_demo/avatar_loader.gd")
const PERSONALITY_RECKLESS := "reckless"
const PERSONALITY_CAUTIOUS := "cautious"

const STATE_WANDER := "wander"
const STATE_PAUSE := "pause"
const STATE_SEEK := "seek"
const STATE_SEARCH := "search"

const ARRIVE_EPSILON := 0.08
const AUTO_SEEK_RADIUS := 2.0
const FIRE_AVOID_RADIUS := 6.0
const FACELESS_THREAT_RADIUS := 4.0
const HIDE_HOLD_SECONDS := 8.0
const HIDE_RELEASE_RADIUS_MULT := 2.0
const WALL_CLEARANCE := 1.2
const MAX_STATIONARY_SECONDS := 5.0
const NPC_ACCEL := 5.0
const NPC_DECEL := 8.0
const EYE_HEIGHT := 1.45
const WALK_BOB_HEIGHT := 0.018
const WALK_BOB_FREQ := 7.0
# 只缩放 SpotLight 的照明范围/角度，不影响 vision_range / 视锥检测参数。
const SPOT_RANGE_SCALE := 0.6
const SPOT_ANGLE_SCALE := 0.6
const LOOK_YAW_DEG := 24.0
const LOOK_PITCH_DEG := 7.0
## NPC 自身视觉层：视锥 SpotLight 不照这一层，避免照亮自己的脸。
const NPC_AVATAR_LAYER := 3

var npc_id := ""
var personality := PERSONALITY_CAUTIOUS
var state := STATE_WANDER
var speed := 1.2
var signal_range := 20.0
var vision_range := 6.0
var vision_half_angle := 30.0

var _waypoints: Array[Vector3] = []
var _target := Vector3.ZERO
var _state_time := 0.0
var _search_remaining := 0.0
var _now := 0.0
var _ignore_until := 0.0
var _wasted := 0
var _signal_active := false
var _seeking_clue_id := ""
var _fire_points: Array[Vector3] = []
var _fire_fleeing := false
var _fire_committed := false
var _fire_flee_target := Vector3.INF
var wet_time := 0.0
var known_water: Array[Vector3] = []
var known_blankets: Array[Vector3] = []
var knows_blanket_combo := false
var _fire_cross_goal := Vector3.INF
var _fire_cross_phase := ""
var _meet_target := Vector3.INF
var meet_arrived := false
var _fire_escape_target := Vector3.INF
var _fire_escape_index := 0
var _faceless_threat := Vector3.INF
var _faceless_threat_radius := FACELESS_THREAT_RADIUS
var _faceless_flee_target := Vector3.INF
var _faceless_fleeing := false
var _faceless_hiding := false
var _hide_hold := 0.0
var _stun_time := 0.0
var _faceless_escape_index := 0
var _hide_spots: Array[Vector3] = []
var _nav_grid = null
var _nav_path := PackedVector3Array()
var _nav_path_index := 0
var _nav_path_goal := Vector3.INF
var _nav_path_cooldown := 0.0
var _nav_min := Vector3.ZERO
var _nav_max := Vector3.ZERO
var _has_nav_bounds := false
var _stationary_time := 0.0
var _unstuck_target := Vector3.INF
var _unstuck_time := 0.0
var _visual_built := false

var _visual_root: Node3D = null
var _vision_pivot: Node3D = null
var _spotlight: SpotLight3D = null
var _cone_visual: MeshInstance3D = null
var _vision_length := 0.0
var _body_mesh: MeshInstance3D = null
var _head_mesh: MeshInstance3D = null
var _avatar: Node3D = null
var _walk_phase := 0.0
var _look_yaw := 0.0
var _look_pitch := 0.0
var _look_target_yaw := 0.0
var _look_target_pitch := 0.0
var _look_timer := 0.0
var _avatar_skeleton: Skeleton3D = null
var _bone_rest: Dictionary = {}
var _bone_leg_l := -1
var _bone_leg_r := -1
var _bone_knee_l := -1
var _bone_knee_r := -1
var _bone_arm_l := -1
var _bone_arm_r := -1
var _bone_spine := -1
var _avatar_walk_phase := 0.0
var _humanoid_rig: Node = null
var _name_label: Label3D = null

var _signal_search_time := 1.2
var _waste_limit := 3
var _ignore_seconds := 12.0


func configure(id: String, personality_name: String, start_pos: Vector3,
		waypoints: Array) -> void:
	npc_id = id
	personality = personality_name if personality_name in [PERSONALITY_RECKLESS, PERSONALITY_CAUTIOUS] \
		else PERSONALITY_CAUTIOUS
	position = start_pos
	_waypoints.clear()
	for point in waypoints:
		if point is Vector3:
			_waypoints.append(point)
	if _waypoints.is_empty():
		_waypoints.append(start_pos)
	_target = _waypoints[0]
	state = STATE_PAUSE
	_state_time = randf_range(0.8, 2.0)
	_search_remaining = 0.0
	_now = 0.0
	_ignore_until = 0.0
	_wasted = 0
	_signal_active = false
	_seeking_clue_id = ""
	_walk_phase = 0.0
	_look_yaw = 0.0
	_look_pitch = 0.0
	_look_target_yaw = 0.0
	_look_target_pitch = 0.0
	_look_timer = randf_range(1.0, 2.0)
	if personality == PERSONALITY_RECKLESS:
		speed = 1.65
		vision_range = 5.5
		vision_half_angle = 32.0
		signal_range = 12.0
		_signal_search_time = 1.2
		_waste_limit = 3
		_ignore_seconds = 12.0
	else:
		speed = 0.60
		vision_range = 6.5
		vision_half_angle = 34.0
		signal_range = 15.0
		_signal_search_time = 4.0
		_waste_limit = 0
		_ignore_seconds = 0.0
	_ensure_visual()
	_update_vision_visual()


func _ready() -> void:
	_ensure_visual()


func tick(delta: float, clues: Array) -> void:
	if delta <= 0.0:
		return
	_now += delta
	if not alive:
		return
	wet_time = maxf(wet_time - delta, 0.0)
	if _stun_time > 0.0:
		# 被无面人抓住：原地僵直，不能再躲/巡逻；时间结束后继续。
		_stun_time = maxf(_stun_time - delta, 0.0)
		_decelerate(delta)
		return
	var before := global_position
	if _meet_target != Vector3.INF:
		_tick_meet(delta)
		_after_move(before, delta)
		_update_walk_animation(delta)
		return
	_update_vision_look(delta)
	_update_vision_visual()
	if _tick_fire_cross(delta):
		_after_move(before, delta)
		_update_walk_animation(delta)
		return
	if _tick_fire_avoidance(delta):
		_after_move(before, delta)
		_update_walk_animation(delta)
		return
	if _tick_faceless_avoidance(delta):
		_after_move(before, delta)
		_update_walk_animation(delta)
		return
	if _tick_unstuck(delta):
		_after_move(before, delta)
		_update_walk_animation(delta)
		return
	match state:
		STATE_WANDER:
			_tick_wander(delta, clues)
		STATE_PAUSE:
			_tick_pause(delta, clues)
		STATE_SEEK:
			_tick_seek(delta, clues)
		STATE_SEARCH:
			_tick_search(delta, clues)
	_after_move(before, delta)
	_update_walk_animation(delta)


## 房间导航边界：避免 NPC 走到墙边甚至贴墙“面壁”。
func set_nav_grid(grid) -> void:
	_nav_grid = grid
	_nav_path = PackedVector3Array()
	_nav_path_goal = Vector3.INF


func set_hide_spots(points: Array) -> void:
	_hide_spots.clear()
	for point in points:
		if point is Vector3:
			_hide_spots.append(point)


func set_navigation_bounds(room_min: Vector3, room_max: Vector3) -> void:
	_nav_min = room_min + Vector3(WALL_CLEARANCE, 0, WALL_CLEARANCE)
	_nav_max = room_max - Vector3(WALL_CLEARANCE, 0, WALL_CLEARANCE)
	_has_nav_bounds = true
	_fire_flee_target = Vector3.INF
	global_position.x = clampf(global_position.x, _nav_min.x, _nav_max.x)
	global_position.z = clampf(global_position.z, _nav_min.z, _nav_max.z)
	_target = _clamp_target(_target)


func _clamp_target(point: Vector3) -> Vector3:
	if not _has_nav_bounds:
		return point
	return Vector3(clampf(point.x, _nav_min.x, _nav_max.x), point.y,
		clampf(point.z, _nav_min.z, _nav_max.z))


func _after_move(before: Vector3, delta: float) -> void:
	if _has_nav_bounds and _meet_target == Vector3.INF and _fire_cross_goal == Vector3.INF \
			and not (_fire_committed and _fire_escape_target != Vector3.INF):
		global_position.x = clampf(global_position.x, _nav_min.x, _nav_max.x)
		global_position.z = clampf(global_position.z, _nav_min.z, _nav_max.z)
	var moved := Vector2(global_position.x - before.x, global_position.z - before.z).length()
	if moved > 0.004:
		_stationary_time = 0.0
		return
	_stationary_time += delta
	if _stationary_time < MAX_STATIONARY_SECONDS:
		return
	# 原地卡住超过 5 秒：无论当前在 pause/search/避火，都强制换目标。
	_stationary_time = 0.0
	_fire_flee_target = Vector3.INF
	velocity = Vector3.ZERO
	_pick_waypoint()
	_set_state(STATE_WANDER)


## 收到玩家激光/截图信号。超出范围或仍在“忽略期”返回 false。
func receive_signal(point: Vector3, now: float = -1.0) -> bool:
	if global_position.distance_to(point) > signal_range:
		return false
	return _accept_signal(point, now)


## 激光射线与视锥相交才响应；不能只按落点距离判断。
func receive_laser(ray_origin: Vector3, ray_end: Vector3, now: float = -1.0) -> bool:
	if not _ray_intersects_vision_cone(ray_origin, ray_end):
		return false
	return _accept_signal(ray_end, now)


func _accept_signal(point: Vector3, now: float) -> bool:
	var at := _now if now < 0.0 else now
	if at < _ignore_until:
		return false
	_target = _clamp_target(Vector3(point.x, global_position.y, point.z))
	_signal_active = true
	_seeking_clue_id = ""
	_stationary_time = 0.0
	_unstuck_target = Vector3.INF
	_unstuck_time = 0.0
	_set_state(STATE_SEEK)
	_maybe_start_fire_cross(_target)
	return true


## 有限线段与有限视锥（顶点在眼睛、轴为视向、半角 vision_half_angle）求交。
func _ray_intersects_vision_cone(ray_origin: Vector3, ray_end: Vector3) -> bool:
	var apex := _vision_origin()
	var axis := _vision_forward()
	if axis.length_squared() < 0.0001:
		return false
	var height := _vision_length
	if height <= 0.01:
		height = vision_range
	var k := tan(deg_to_rad(vision_half_angle))

	var v := ray_origin - apex
	var w := ray_end - ray_origin
	var dv := w.dot(axis)
	var c := v.dot(axis)
	var v_perp := v - axis * c
	var w_perp := w - axis * dv
	var a := w_perp.length_squared() - k * k * dv * dv
	var b := 2.0 * (v_perp.dot(w_perp) - k * k * c * dv)
	var d := v_perp.length_squared() - k * k * c * c

	if _point_in_vision_cone(ray_origin, apex, axis, height, k) 			or _point_in_vision_cone(ray_end, apex, axis, height, k):
		return true
	if absf(a) < 0.00001:
		if absf(b) < 0.00001:
			return false
		var t := -d / b
		return t >= 0.0 and t <= 1.0 and _point_in_vision_cone(ray_origin + w * t, apex, axis, height, k)
	var disc := b * b - 4.0 * a * d
	if disc < 0.0:
		return false
	var root := sqrt(disc)
	for t in [(-b - root) / (2.0 * a), (-b + root) / (2.0 * a)]:
		if t >= 0.0 and t <= 1.0 and _point_in_vision_cone(ray_origin + w * t, apex, axis, height, k):
			return true
	return false


func _point_in_vision_cone(point: Vector3, apex: Vector3, axis: Vector3,
		height: float, k: float) -> bool:
	var offset := point - apex
	var axial := offset.dot(axis)
	if axial < 0.0 or axial > height:
		return false
	return (offset - axis * axial).length() <= k * axial


## 目标点是否在视锥内，且到目标点的射线不被墙/家具挡住。
func sees_point(point: Vector3) -> bool:
	var origin := _vision_origin()
	var offset := point - origin
	var distance := offset.length()
	if distance > vision_range or distance <= 0.01:
		return false
	var forward := _vision_forward()
	var angle := rad_to_deg(forward.angle_to(offset.normalized()))
	if angle > vision_half_angle:
		return false
	return _has_line_of_sight(origin, point, distance)


func is_ignoring_signals() -> bool:
	return _now < _ignore_until


signal died(npc: Node3D, cause: String)

var alive := true
var death_cause := ""


func get_state() -> Dictionary:
	return {
		"id": npc_id,
		"personality": personality,
		"state": state,
		"position": global_position,
		"target": _target,
		"speed": speed,
		"moving_speed": Vector2(velocity.x, velocity.z).length(),
		"look_yaw": _look_yaw,
		"look_pitch": _look_pitch,
		"wasted_signals": _wasted,
		"ignoring": is_ignoring_signals(),
		"fire_fleeing": _fire_fleeing,
		"fire_committed": _fire_committed,
		"wet": wet_time > 0.0,
		"wet_time": wet_time,
		"known_water": known_water.size(),
		"known_blankets": known_blankets.size(),
		"knows_blanket_combo": knows_blanket_combo,
		"fire_cross_phase": _fire_cross_phase,
		"meet_arrived": meet_arrived,
		"faceless_fleeing": _faceless_fleeing,
		"faceless_hiding": _faceless_hiding,
		"stunned": _stun_time > 0.0,
		"alive": alive,
		"death_cause": death_cause,
		"faceless_target": _faceless_flee_target,
		"has_nav_grid": _nav_grid != null,
		"stationary_time": _stationary_time,
		"has_nav_bounds": _has_nav_bounds,
		"vision_range": vision_range,
		"vision_half_angle": vision_half_angle,
		"vision_length": _vision_length,
	}


# --- 内部状态机 ---------------------------------------------------------------

func _tick_wander(delta: float, clues: Array) -> void:
	if _try_seek_visible_clue(clues):
		return
	if _move_toward(_target, speed, delta):
		_state_time = randf_range(2.2, 4.5) if personality == PERSONALITY_RECKLESS \
			else randf_range(2.4, 4.6)
		_set_state(STATE_PAUSE)


func _tick_pause(delta: float, clues: Array) -> void:
	if _try_seek_visible_clue(clues):
		return
	_decelerate(delta)
	_state_time -= delta
	if _state_time <= 0.0:
		_pick_waypoint()
		_set_state(STATE_WANDER)


func _tick_seek(delta: float, clues: Array) -> void:
	if _move_toward(_target, speed, delta):
		_search_remaining = _signal_search_time if _signal_active else 2.0
		_set_state(STATE_SEARCH)


func _tick_search(delta: float, clues: Array) -> void:
	var near := _nearby_clue(clues, 2.2)
	if not near.is_empty() and _can_reach_clue(near):
		_collect_clue(near)
		return
	_decelerate(delta)
	_search_remaining -= delta
	if _search_remaining > 0.0:
		return
	if _signal_active:
		_signal_active = false
		if personality == PERSONALITY_RECKLESS:
			_wasted += 1
			if _waste_limit > 0 and _wasted >= _waste_limit:
				_ignore_until = _now + _ignore_seconds
	_pick_waypoint()
	_set_state(STATE_WANDER)


func _try_seek_visible_clue(clues: Array) -> bool:
	for clue in clues:
		if bool(clue.get("collected", false)):
			continue
		var point: Vector3 = clue.get("position", Vector3.ZERO)
		if global_position.distance_to(point) > AUTO_SEEK_RADIUS:
			continue
		if sees_point(point):
			_target = _clamp_target(Vector3(point.x, global_position.y, point.z))
			_seeking_clue_id = String(clue.get("id", ""))
			_signal_active = false
			_set_state(STATE_SEEK)
			_maybe_start_fire_cross(_target)
			return true
	return false


func _can_reach_clue(clue: Dictionary) -> bool:
	var point: Vector3 = clue.get("position", Vector3.ZERO)
	var origin := _vision_origin()
	var distance := origin.distance_to(point)
	return distance > 0.01 and _has_line_of_sight(origin, point, distance)


func _nearby_clue(clues: Array, radius: float) -> Dictionary:
	for clue in clues:
		if bool(clue.get("collected", false)):
			continue
		var point: Vector3 = clue.get("position", Vector3.ZERO)
		if global_position.distance_to(point) <= radius:
			return clue
	return {}


func _collect_clue(clue: Dictionary) -> void:
	clue["collected"] = true
	var clue_id := String(clue.get("id", ""))
	var point: Vector3 = clue.get("position", Vector3.ZERO)
	var node = clue.get("node")
	if node is Node3D and is_instance_valid(node):
		node.visible = false
	_state_time = 0.8
	_set_state(STATE_PAUSE)
	clue_collected.emit(clue_id, point)


## 带加速/减速的移动；被墙/家具挡住时返回 true，让状态机换目标。
func _move_toward(point: Vector3, move_speed: float, delta: float,
		ignore_bounds: bool = false) -> bool:
	if not ignore_bounds:
		point = _clamp_target(point)
	var offset := point - global_position
	offset.y = 0.0
	var distance := offset.length()
	if distance <= ARRIVE_EPSILON:
		_decelerate(delta)
		return true
	_face_toward(point)
	var direction := offset.normalized()
	velocity.x = move_toward(velocity.x, direction.x * move_speed, NPC_ACCEL * delta)
	velocity.z = move_toward(velocity.z, direction.z * move_speed, NPC_ACCEL * delta)
	var before := global_position
	# 和 faceless 一样用显式 delta 的 move_and_collide：测试/低帧率下不会
	# 因为物理 tick 没推进而原地不动，同时仍然会被墙/家具挡住。
	velocity.y = 0.0
	var motion := Vector3(velocity.x, 0.0, velocity.z) * delta
	var collision := move_and_collide(motion)
	if collision != null:
		var remainder := collision.get_remainder().slide(collision.get_normal())
		if remainder.length_squared() > 0.000001:
			move_and_collide(remainder)
	var moved := Vector2(global_position.x - before.x, global_position.z - before.z).length()
	if moved < 0.0001:
		velocity = Vector3.ZERO
		# 墙角/道具角卡住时，先沿侧向脱困，而不是原地重复撞同一个角。
		var side := Vector3(-direction.z, 0.0, direction.x)
		if _unstuck_target != Vector3.INF and side.dot(_unstuck_target - global_position) < 0.0:
			side = -side
		_unstuck_target = _clamp_target(global_position + side * 1.8)
		if _unstuck_target.distance_to(global_position) < 0.2:
			_unstuck_target = _clamp_target(global_position - side * 1.8)
		if state == STATE_WANDER or state == STATE_PAUSE:
			_unstuck_time = 0.9
		return true
	return distance - moved <= ARRIVE_EPSILON


func _decelerate(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, NPC_DECEL * delta)
	velocity.z = move_toward(velocity.z, 0.0, NPC_DECEL * delta)
	move_and_slide()


func _face_toward(point: Vector3) -> void:
	var flat := Vector3(point.x, global_position.y, point.z)
	if flat.distance_to(global_position) > 0.01:
		look_at(flat, Vector3.UP)


func _pick_waypoint() -> void:
	if _waypoints.is_empty():
		_target = global_position
		return
	var index := randi() % _waypoints.size()
	_target = _clamp_target(_waypoints[index])
	if _target.is_equal_approx(global_position) and _waypoints.size() > 1:
		_target = _waypoints[(index + 1) % _waypoints.size()]


func set_fire_sources(points: Array) -> void:
	_fire_points.clear()
	for point in points:
		_fire_points.append(point)


## 固定避火出口：火焰时不再随机轮换目标，避免 NPC 原地转向打转。
func set_fire_escape_target(point: Vector3) -> void:
	_fire_escape_target = point


func _tick_fire_avoidance(delta: float) -> bool:
	# 没有一个火点：清掉撤离承诺，恢复普通巡逻。
	if _fire_points.is_empty():
		_fire_committed = false
		_fire_fleeing = false
		_fire_flee_target = Vector3.INF
		return false

	var nearest := Vector3.INF
	var nearest_distance := INF
	for point in _fire_points:
		var distance := global_position.distance_to(point)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = point

	# 关键：一旦开始撤离就坚持到后台安全点，不能因为“离最近火点超过 6m”
	# 就恢复巡逻；否则会被 _after_move 的房间边界从后台夹回舞台火里。
	if not _fire_committed:
		if nearest_distance > FIRE_AVOID_RADIUS:
			_fire_fleeing = false
			_fire_flee_target = Vector3.INF
			return false
		_fire_committed = true

	_fire_fleeing = true
	if _fire_escape_target != Vector3.INF:
		_fire_flee_target = _fire_escape_target
		if global_position.distance_to(_fire_escape_target) < 0.65:
			_decelerate(delta)
			return true
	else:
		if _fire_flee_target == Vector3.INF or global_position.distance_to(_fire_flee_target) < 0.35 \
				or _stationary_time > 0.8:
			_fire_flee_target = _best_fire_escape_target(nearest)
	var move_speed := maxf(speed * 1.6, 1.8)
	if _nav_grid != null and _fire_escape_target != Vector3.INF:
		# 火场撤离要跨房间（舞台→后台），不能被本房间的巡逻边界夹住。
		_follow_nav_path(_fire_flee_target, move_speed, delta, true)
	else:
		_move_toward(_fire_flee_target, move_speed, delta,
			_fire_escape_target != Vector3.INF)
	return true

func start_meet(point: Vector3) -> void:
	_meet_target = point
	meet_arrived = false
	_fire_cross_goal = Vector3.INF
	_fire_cross_phase = ""
	_faceless_fleeing = false
	_faceless_hiding = false
	_signal_active = false
	_set_state(STATE_SEEK)


func _tick_meet(delta: float) -> void:
	if global_position.distance_to(_meet_target) < 0.7:
		meet_arrived = true
		velocity = Vector3.ZERO
		_decelerate(delta)
		_set_state(STATE_PAUSE)
		return
	_follow_nav_path(_meet_target, maxf(speed * 1.6, 1.8), delta, true)


func is_wet() -> bool:
	return wet_time > 0.0


func remember_water(point: Vector3) -> void:
	_remember_point(known_water, point)


func remember_blanket(point: Vector3) -> void:
	_remember_point(known_blankets, point)


func learn_wet_blanket_recipe() -> void:
	knows_blanket_combo = true


func _remember_point(list: Array[Vector3], point: Vector3) -> void:
	for existing in list:
		if existing.distance_to(point) < 0.3:
			return
	list.append(Vector3(point.x, global_position.y, point.z))


## 当 NPC 要冲进火海（玩家指到火里/线索在火里）时，先规划“找水→（可选）被子→穿火”。
func request_fire_cross(goal: Vector3) -> bool:
	if known_water.is_empty() or goal == Vector3.INF:
		return false
	if _fire_cross_goal != Vector3.INF:
		return true
	_fire_cross_goal = goal
	_fire_cross_phase = "water"
	_set_state(STATE_SEEK)
	return true


func _point_in_fire(point: Vector3) -> bool:
	if _fire_points.is_empty():
		return false
	for fire in _fire_points:
		if Vector2(fire.x - point.x, fire.z - point.z).length() < 2.0:
			return true
	return false


func _maybe_start_fire_cross(point: Vector3) -> void:
	if _point_in_fire(point) and not known_water.is_empty():
		request_fire_cross(point)


func _nearest_known(points: Array[Vector3]) -> Vector3:
	var best := Vector3.INF
	var best_distance := INF
	for point in points:
		var distance := global_position.distance_to(point)
		if distance < best_distance:
			best_distance = distance
			best = point
	return best


func _tick_fire_cross(delta: float) -> bool:
	if _fire_cross_goal == Vector3.INF:
		return false
	var target := Vector3.INF
	if _fire_cross_phase == "water":
		target = _nearest_known(known_water)
		if target == Vector3.INF:
			_cancel_fire_cross()
			return false
		if global_position.distance_to(target) < 0.65:
			wet_time = maxf(wet_time, 5.0)
			if knows_blanket_combo and not known_blankets.is_empty():
				_fire_cross_phase = "blanket"
			else:
				_fire_cross_phase = "cross"
			_decelerate(delta)
			return true
	elif _fire_cross_phase == "blanket":
		target = _nearest_known(known_blankets)
		if target == Vector3.INF:
			_fire_cross_phase = "cross"
			return true
		if global_position.distance_to(target) < 0.65:
			wet_time = maxf(wet_time, 30.0)
			_fire_cross_phase = "cross"
			_decelerate(delta)
			return true
	elif _fire_cross_phase == "cross":
		if wet_time <= 0.0:
			_cancel_fire_cross()
			return false
		target = _fire_cross_goal
		if global_position.distance_to(target) < 0.65:
			_cancel_fire_cross()
			return false
	else:
		_cancel_fire_cross()
		return false
	if target == Vector3.INF:
		_cancel_fire_cross()
		return false
	_follow_nav_path(target, maxf(speed * 1.6, 1.8), delta, true)
	return true


func _cancel_fire_cross() -> void:
	_fire_cross_goal = Vector3.INF
	_fire_cross_phase = ""


func apply_stun(seconds: float) -> void:
	_stun_time = maxf(seconds, 0.0)
	velocity = Vector3.ZERO
	_faceless_fleeing = false
	_faceless_hiding = false
	_hide_hold = 0.0
	_faceless_flee_target = Vector3.INF
	_nav_path = PackedVector3Array()
	_nav_path_goal = Vector3.INF
	_set_state(STATE_PAUSE)


func is_alive() -> bool:
	return alive


## 被无面人抓住/被火吞没：直接死亡，停止一切 AI，身体倒向侧面。
func die(cause: String) -> void:
	if not alive:
		return
	alive = false
	death_cause = cause
	_stun_time = 0.0
	velocity = Vector3.ZERO
	_fire_fleeing = false
	_fire_committed = false
	_fire_cross_goal = Vector3.INF
	_fire_cross_phase = ""
	_faceless_fleeing = false
	_faceless_hiding = false
	_hide_hold = 0.0
	_faceless_flee_target = Vector3.INF
	_nav_path = PackedVector3Array()
	_nav_path_goal = Vector3.INF
	_set_state(STATE_PAUSE)
	collision_layer = 0
	collision_mask = 0
	if _spotlight != null:
		_spotlight.visible = false
	if _cone_visual != null:
		_cone_visual.visible = false
	if _name_label != null:
		_name_label.visible = false
	if _visual_root != null:
		_visual_root.rotation_degrees.z = 90.0
		_visual_root.position.y = 0.1
	died.emit(self, cause)


func set_faceless_threat(point: Vector3, radius: float = -1.0) -> void:
	_faceless_threat = point
	if radius > 0.0:
		_faceless_threat_radius = radius
	if point == Vector3.INF:
		_faceless_fleeing = false
		_faceless_hiding = false
		_hide_hold = 0.0
		_faceless_flee_target = Vector3.INF
		_nav_path = PackedVector3Array()
		_nav_path_goal = Vector3.INF


func _tick_faceless_avoidance(delta: float) -> bool:
	if _faceless_threat == Vector3.INF:
		_faceless_fleeing = false
		_faceless_hiding = false
		_hide_hold = 0.0
		return false
	var distance := global_position.distance_to(_faceless_threat)
	if not _faceless_fleeing and not _faceless_hiding \
			and distance > _faceless_threat_radius:
		return false
	# 一旦开始躲，就必须跑到盲区；不能刚跑出 3.8m 圈就停在中途。
	_faceless_fleeing = true
	if _faceless_hiding:
		if _faceless_flee_target != Vector3.INF \
				and global_position.distance_to(_faceless_flee_target) < 0.5:
			# 无面人还在附近就继续藏着；走远后计时释放，避免永远躲着。
			if distance > _faceless_threat_radius * HIDE_RELEASE_RADIUS_MULT:
				_hide_hold = maxf(_hide_hold - delta, 0.0)
				if _hide_hold <= 0.0:
					_faceless_fleeing = false
					_faceless_hiding = false
					_faceless_flee_target = Vector3.INF
					_nav_path = PackedVector3Array()
					_nav_path_goal = Vector3.INF
					return false
			else:
				_hide_hold = HIDE_HOLD_SECONDS
			_decelerate(delta)
			return true
		_faceless_hiding = false
	if _faceless_flee_target == Vector3.INF \
			or global_position.distance_to(_faceless_flee_target) < 0.35:
		_faceless_flee_target = _best_faceless_escape_target()
		_nav_path = PackedVector3Array()
		_nav_path_goal = Vector3.INF
	var move_speed := maxf(speed * 1.7, 1.4)
	if _nav_grid != null:
		_follow_nav_path(_faceless_flee_target, move_speed, delta)
	else:
		_move_toward(_faceless_flee_target, move_speed, delta)
	if global_position.distance_to(_faceless_flee_target) < 0.45:
		_faceless_hiding = true
		_hide_hold = HIDE_HOLD_SECONDS
		_decelerate(delta)
	return true


## 网格寻路；目标点被箱子占住时会吸附到最近可走格。
func _follow_nav_path(goal: Vector3, move_speed: float, delta: float,
		ignore_bounds: bool = false) -> void:
	_nav_path_cooldown = maxf(_nav_path_cooldown - delta, 0.0)
	if _nav_path.is_empty() or _nav_path_goal == Vector3.INF \
			or _nav_path_goal.distance_to(goal) > 0.6 or _nav_path_cooldown <= 0.0:
		_nav_path = _nav_grid.find_path(global_position, goal)
		_nav_path_index = 0
		_nav_path_goal = goal
		_nav_path_cooldown = 0.55
	if _nav_path.is_empty():
		_move_toward(goal, move_speed, delta, ignore_bounds)
		return
	while _nav_path_index < _nav_path.size() \
			and global_position.distance_to(_nav_path[_nav_path_index]) < 0.30:
		_nav_path_index += 1
	if _nav_path_index >= _nav_path.size():
		_move_toward(goal, move_speed, delta, ignore_bounds)
		return
	_move_toward(_nav_path[_nav_path_index], move_speed, delta, ignore_bounds)


## 优先去场景里预设的盲区（箱子/柜子背面）。盲区不可走或没有时，退回
## “房间中心/巡逻点/背离无面人方向”里离无面人最远且可走的一个。
func _best_faceless_escape_target() -> Vector3:
	var best := Vector3.INF
	var best_score := INF
	for spot in _hide_spots:
		var target := _clamp_target(Vector3(spot.x, global_position.y, spot.z))
		if _nav_grid != null and not _nav_grid.is_walkable(target):
			continue
		var faceless_distance := target.distance_to(_faceless_threat)
		# 离无面人越远越好，同时别为了一个死角横穿整个房间。
		var score := global_position.distance_to(target) * 0.55 - faceless_distance * 1.4
		if faceless_distance < _faceless_threat_radius * 0.9:
			score += 100.0
		if score < best_score:
			best_score = score
			best = target
	if best != Vector3.INF:
		return best
	var candidates: Array[Vector3] = []
	candidates.append(Vector3((_nav_min.x + _nav_max.x) * 0.5,
		global_position.y, (_nav_min.z + _nav_max.z) * 0.5))
	for point in _waypoints:
		candidates.append(_clamp_target(Vector3(point.x, global_position.y, point.z)))
	var away := global_position - _faceless_threat
	away.y = 0.0
	if away.length() > 0.05:
		candidates.append(_clamp_target(global_position + away.normalized() * 3.0))
	if candidates.is_empty():
		return _clamp_target(global_position + Vector3(1, 0, 0) * 3.0)
	candidates.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_to(_faceless_threat) > b.distance_to(_faceless_threat))
	return candidates[0]


func _tick_unstuck(delta: float) -> bool:
	if _unstuck_time <= 0.0 or _unstuck_target == Vector3.INF:
		return false
	_unstuck_time = maxf(_unstuck_time - delta, 0.0)
	var current := _unstuck_target
	var done := _move_toward(current, maxf(speed, 1.0), delta)
	if done and _unstuck_target == current:
		_unstuck_target = Vector3.INF
		_unstuck_time = 0.0
	return true


func _best_fire_escape_target(fire_point: Vector3) -> Vector3:
	var candidates: Array[Vector3] = []
	candidates.append(Vector3((_nav_min.x + _nav_max.x) * 0.5, global_position.y,
		(_nav_min.z + _nav_max.z) * 0.5))
	for point in _waypoints:
		candidates.append(_clamp_target(Vector3(point.x, global_position.y, point.z)))
	if candidates.is_empty():
		return _clamp_target(global_position + Vector3(1, 0, 0) * 3.0)
	# 稳定轮换：优先最远点，卡住后换下一个。
	candidates.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_to(fire_point) > b.distance_to(fire_point))
	_fire_escape_index = (_fire_escape_index + 1) % candidates.size()
	return candidates[_fire_escape_index]


func _set_state(next_state: String) -> void:
	if state == next_state:
		return
	state = next_state
	state_changed.emit(state)


# --- 视线/扫视 ---------------------------------------------------------------

func _vision_origin() -> Vector3:
	if _vision_pivot != null:
		return _vision_pivot.global_position
	return global_position + Vector3(0, EYE_HEIGHT, 0)


func _vision_forward() -> Vector3:
	if _vision_pivot != null:
		return -_vision_pivot.global_transform.basis.z.normalized()
	var flat := -global_transform.basis.z
	flat.y = 0.0
	return flat.normalized()


func _has_line_of_sight(origin: Vector3, point: Vector3, distance: float) -> bool:
	if not is_inside_tree():
		return true
	var world := get_world_3d()
	if world == null:
		return true
	var space := world.direct_space_state
	if space == null:
		return true
	var query := PhysicsRayQueryParameters3D.create(origin, point)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return true
	# 命中点明显在目标之前 = 被挡住；贴脸的端点/地面不算遮挡。
	return origin.distance_to(hit["position"]) >= distance - 0.02


## 大部分时间看正前方，间歇性左右/上下扫视，幅度不大。
func _update_vision_look(delta: float) -> void:
	_look_timer -= delta
	if _look_timer <= 0.0:
		if randf() < 0.62:
			_look_target_yaw = 0.0
			_look_target_pitch = 0.0
			_look_timer = randf_range(2.0, 4.0)
		else:
			_look_target_yaw = deg_to_rad(randf_range(-LOOK_YAW_DEG, LOOK_YAW_DEG))
			_look_target_pitch = deg_to_rad(randf_range(-LOOK_PITCH_DEG, LOOK_PITCH_DEG))
			_look_timer = randf_range(0.9, 1.8)
	var weight := clampf(delta * 4.0, 0.0, 1.0)
	_look_yaw = lerp_angle(_look_yaw, _look_target_yaw, weight)
	_look_pitch = lerpf(_look_pitch, _look_target_pitch, weight)
	if _vision_pivot != null:
		_vision_pivot.rotation = Vector3(_look_pitch, _look_yaw, 0.0)


# --- 视觉 ---------------------------------------------------------------------

func _ensure_visual() -> void:
	if _visual_built or not is_inside_tree():
		return
	_visual_built = true
	var body_color := Color(0.9, 0.45, 0.2) if personality == PERSONALITY_RECKLESS \
		else Color(0.25, 0.65, 0.9)

	_visual_root = Node3D.new()
	_visual_root.name = "Visual"
	add_child(_visual_root)

	var collision := CollisionShape3D.new()
	collision.name = "NpcCollision"
	var capsule_shape := CapsuleShape3D.new()
	capsule_shape.radius = 0.3
	capsule_shape.height = 1.55
	collision.shape = capsule_shape
	collision.position.y = 0.85
	add_child(collision)

	_body_mesh = MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.35
	capsule.height = 1.4
	_body_mesh.mesh = capsule
	_body_mesh.position.y = 0.9
	_body_mesh.material_override = _material(body_color)
	_body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_body_mesh.layers = 1 << (NPC_AVATAR_LAYER - 1)
	_visual_root.add_child(_body_mesh)

	_head_mesh = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.28
	sphere.height = 0.56
	_head_mesh.mesh = sphere
	_head_mesh.position.y = 1.72
	_head_mesh.material_override = _material(body_color.lightened(0.2))
	_head_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_head_mesh.layers = 1 << (NPC_AVATAR_LAYER - 1)
	_visual_root.add_child(_head_mesh)

	var label := Label3D.new()
	_name_label = label
	label.text = "%s（%s）" % [npc_id, "莽撞" if personality == PERSONALITY_RECKLESS else "谨慎"]
	label.position.y = 2.2
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 36
	label.modulate = body_color
	_visual_root.add_child(label)

	_vision_pivot = Node3D.new()
	_vision_pivot.name = "VisionPivot"
	_vision_pivot.position = Vector3(0, EYE_HEIGHT, 0)
	add_child(_vision_pivot)

	_spotlight = SpotLight3D.new()
	_spotlight.name = "VisionSpot"
	_spotlight.light_color = body_color.lightened(0.25)
	_spotlight.light_energy = 2.0
	_spotlight.spot_range = vision_range * SPOT_RANGE_SCALE
	_spotlight.spot_angle = vision_half_angle * 2.0 * SPOT_ANGLE_SCALE
	_spotlight.spot_angle_attenuation = 1.0
	_spotlight.shadow_enabled = true
	_spotlight.shadow_bias = 0.02
	# 不照 NPC 自身 avatar 层（第 3 层），否则眼位聚光会打亮自己的脸。
	_spotlight.light_cull_mask = 0xFFFFFFFF & ~(1 << (NPC_AVATAR_LAYER - 1))
	# 只要直接照射，不参与 GI/间接光。
	if "light_indirect_energy" in _spotlight:
		_spotlight.light_indirect_energy = 0.0
	if "light_volumetric_fog_energy" in _spotlight:
		_spotlight.light_volumetric_fog_energy = 0.0
	# 保持在眼位；依靠 body/head/avatar 关闭投影避免自遮挡，避免灯跑进墙里。
	_spotlight.position = Vector3.ZERO
	_vision_pivot.add_child(_spotlight)

	# 只画很短的一段锥体做方向提示，避免遮住监控画面；真实遮挡靠 spotlight 阴影。
	_cone_visual = MeshInstance3D.new()
	_cone_visual.name = "VisionCone"
	var cone_mesh := CylinderMesh.new()
	cone_mesh.height = 1.0
	cone_mesh.top_radius = 0.02
	cone_mesh.bottom_radius = tan(deg_to_rad(vision_half_angle))
	cone_mesh.radial_segments = 16
	cone_mesh.rings = 1
	cone_mesh.cap_top = false
	cone_mesh.cap_bottom = false
	_cone_visual.mesh = cone_mesh
	_cone_visual.rotation_degrees.x = 90.0
	_cone_visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var cone_material := StandardMaterial3D.new()
	cone_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cone_material.albedo_color = Color(body_color.r, body_color.g, body_color.b, 0.8)
	cone_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cone_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_cone_visual.material_override = cone_material
	_vision_pivot.add_child(_cone_visual)
	# 可见圆锥太干扰监控画面；只保留 spotlight 照明，圆锥 mesh 隐藏。
	_cone_visual.visible = false

	_update_vision_visual()


func _update_vision_visual() -> void:
	if _spotlight == null:
		return
	_spotlight.spot_range = vision_range * SPOT_RANGE_SCALE
	_spotlight.spot_angle = vision_half_angle * 2.0 * SPOT_ANGLE_SCALE
	_vision_length = _first_visible_distance()
	if _cone_visual != null and _cone_visual.mesh is CylinderMesh:
		var cone_mesh := _cone_visual.mesh as CylinderMesh
		cone_mesh.bottom_radius = tan(deg_to_rad(vision_half_angle))
		cone_mesh.top_radius = 0.02
	if _cone_visual != null:
		# 一直画到第一个遮挡物；没有遮挡就画满视距。
		var visual_length := maxf(_vision_length, 0.12)
		_cone_visual.scale = Vector3(visual_length, visual_length, visual_length)
		_cone_visual.position = Vector3(0, 0, -visual_length * 0.5)


## 从眼睛沿当前视线打一条射线，返回第一个遮挡物距离（没有就返回射程）。
func _first_visible_distance() -> float:
	if _vision_pivot == null or not is_inside_tree():
		return vision_range
	var world := get_world_3d()
	if world == null:
		return vision_range
	var origin := _vision_pivot.global_position
	var target := origin + _vision_forward() * vision_range
	var query := PhysicsRayQueryParameters3D.create(origin, target)
	query.exclude = [get_rid()]
	var hit := world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return vision_range
	return clampf(origin.distance_to(hit["position"]), 0.12, vision_range)


## 走路时身体/avatar 轻微起伏，停下回正；碰撞体不动。
func _update_walk_animation(delta: float) -> void:
	if _visual_root == null:
		return
	var horizontal := Vector2(velocity.x, velocity.z).length()
	if horizontal > 0.08:
		_walk_phase += delta * (WALK_BOB_FREQ + horizontal * 1.5)
		var bob := sin(_walk_phase) * WALK_BOB_HEIGHT
		_visual_root.position = Vector3(0, bob, 0)
	else:
		_visual_root.position = _visual_root.position.lerp(Vector3.ZERO, clampf(delta * 8.0, 0.0, 1.0))
	_update_avatar_animation(delta)


## 替换 primitive avatar（GLB 模型由 room_demo 加载）；视锥和名字标签保留。
func attach_avatar(avatar: Node3D) -> void:
	if avatar == null:
		return
	_ensure_visual()
	if _visual_root == null:
		add_child(avatar)
	else:
		_visual_root.add_child(avatar)
	_avatar = avatar
	AVATAR_LOADER.fit_in_parent(avatar, 1.72)
	_set_avatar_layers(avatar)
	_disable_shadow_casting(avatar)
	_setup_avatar_skeleton(avatar)
	if _body_mesh != null:
		_body_mesh.visible = false
	if _head_mesh != null:
		_head_mesh.visible = false


## Soyo 是 MMD 骨骼、鸡哥无骨骼；这里给有骨架的 NPC 加轻量 idle/walk 动作，
## 不依赖 Mixamo（Mixamo 资产只重定向到了 Lumine 的 Bip001）。
func _setup_avatar_skeleton(root: Node) -> void:
	_avatar_skeleton = null
	_bone_rest.clear()
	_bone_leg_l = -1
	_bone_leg_r = -1
	_bone_knee_l = -1
	_bone_knee_r = -1
	_bone_arm_l = -1
	_bone_arm_r = -1
	_bone_spine = -1
	# Soyo 有两个骨架：84 骨的 dress 和 223 骨的身体；选骨骼最多的那个，
	# 否则会只动衣服骨架、找不到足/ひざ/上半身。
	var best_bones := 0
	for node in root.find_children("*", "Skeleton3D", true, false):
		var candidate := node as Skeleton3D
		if candidate.get_bone_count() > best_bones:
			best_bones = candidate.get_bone_count()
			_avatar_skeleton = candidate
	if _avatar_skeleton == null:
		return
	_bone_leg_l = _find_bone(_avatar_skeleton, ["足.L", "Bip001 L Thigh", "LeftUpLeg"])
	_bone_leg_r = _find_bone(_avatar_skeleton, ["足.R", "Bip001 R Thigh", "RightUpLeg"])
	_bone_knee_l = _find_bone(_avatar_skeleton, ["ひざ.L", "Bip001 L Calf", "LeftLeg"])
	_bone_knee_r = _find_bone(_avatar_skeleton, ["ひざ.R", "Bip001 R Calf", "RightLeg"])
	_bone_arm_l = _find_bone(_avatar_skeleton, ["腕.L", "Bip001 L UpperArm", "LeftArm"])
	_bone_arm_r = _find_bone(_avatar_skeleton, ["腕.R", "Bip001 R UpperArm", "RightArm"])
	_bone_spine = _find_bone(_avatar_skeleton, ["上半身", "Bip001 Spine", "Spine"])
	for index in [_bone_leg_l, _bone_leg_r, _bone_knee_l, _bone_knee_r,
			_bone_arm_l, _bone_arm_r, _bone_spine]:
		if index >= 0:
			_bone_rest[index] = _avatar_skeleton.get_bone_pose_rotation(index)


func _find_bone(skeleton: Skeleton3D, names: Array) -> int:
	for bone_name in names:
		var index := skeleton.find_bone(String(bone_name))
		if index >= 0:
			return index
	return -1


func _set_bone_offset(index: int, angle: float) -> void:
	if _avatar_skeleton == null or index < 0:
		return
	var rest: Quaternion = _bone_rest.get(index,
		_avatar_skeleton.get_bone_pose_rotation(index))
	_avatar_skeleton.set_bone_pose_rotation(index, rest * Quaternion(Vector3.RIGHT, angle))


func _update_avatar_animation(delta: float) -> void:
	if _humanoid_rig != null and _humanoid_rig.is_bound():
		var horizontal := Vector2(velocity.x, velocity.z).length()
		var walking := horizontal > 0.08
		var anim := "walk_forward" if walking else "idle_standing"
		var speed_scale := clampf(horizontal / 1.2, 0.65, 1.25) if walking else 1.0
		_humanoid_rig.drive(anim, delta, speed_scale)
		return
	if _avatar_skeleton == null:
		return
	var horizontal := Vector2(velocity.x, velocity.z).length()
	var ratio := clampf(horizontal / maxf(speed, 0.1), 0.0, 1.0)
	if horizontal > 0.08:
		_avatar_walk_phase += delta * (6.0 + horizontal * 2.0)
	var swing := sin(_avatar_walk_phase) * deg_to_rad(17.0) * ratio
	var idle := sin(_now * 1.8) * deg_to_rad(1.1)
	_set_bone_offset(_bone_leg_l, swing)
	_set_bone_offset(_bone_leg_r, -swing)
	_set_bone_offset(_bone_knee_l, -maxf(0.0, sin(_avatar_walk_phase)) * deg_to_rad(24.0) * ratio)
	_set_bone_offset(_bone_knee_r, -maxf(0.0, -sin(_avatar_walk_phase)) * deg_to_rad(24.0) * ratio)
	_set_bone_offset(_bone_arm_l, -swing * 0.65 + idle * 0.4)
	_set_bone_offset(_bone_arm_r, swing * 0.65 + idle * 0.4)
	_set_bone_offset(_bone_spine, idle + absf(swing) * 0.08)


func attach_humanoid_rig(rig: Node) -> void:
	if rig == null or _avatar_skeleton == null:
		return
	if rig.bind_target(_avatar_skeleton):
		_humanoid_rig = rig


func _set_avatar_layers(node: Node) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).layers = 1 << (NPC_AVATAR_LAYER - 1)
	for child in node.get_children():
		_set_avatar_layers(child)


## avatar 的 GLB 网格也不投影，避免眼位 spotlight 被自身模型挡住。
func _disable_shadow_casting(node: Node) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_disable_shadow_casting(child)


func has_avatar() -> bool:
	return _avatar != null


func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.8
	return material
