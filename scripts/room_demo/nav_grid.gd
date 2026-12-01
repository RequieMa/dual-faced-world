extends RefCounted
## 观察区的 2D 网格寻路（AStar2D）。
##
## 主场景的 NavigationRegion3D 是手写的舞台/后台矩形，不知道箱子/柜子/道具堆；
## NPC 直接朝目标点走会被家具挡住。这里把场景里的 StaticBody3D 障碍投到
## 0.4m 网格上（按 NPC 半径膨胀），给 NPC 躲无面人和无面人巡逻/追击用。
##
## 只覆盖观察区，不包含玩家控制室；地图边界外一律不可走。

const CELL_SIZE := 0.4
const DEFAULT_AGENT_RADIUS := 0.36

var _min := Vector3.ZERO
var _max := Vector3.ZERO
var _cell := CELL_SIZE
var _cols := 0
var _rows := 0
var _walkable := PackedByteArray()
var _astar := AStar2D.new()


func build(bounds_min: Vector3, bounds_max: Vector3, obstacle_rects: Array[Rect2],
		cell_size: float = CELL_SIZE) -> void:
	_min = bounds_min
	_max = bounds_max
	_cell = maxf(cell_size, 0.1)
	_cols = maxi(1, ceili((_max.x - _min.x) / _cell))
	_rows = maxi(1, ceili((_max.z - _min.z) / _cell))
	_walkable.resize(_cols * _rows)
	_walkable.fill(0)
	_astar.clear()
	for z in _rows:
		for x in _cols:
			var point := _cell_center(x, z)
			var blocked := false
			for rect in obstacle_rects:
				if rect.has_point(Vector2(point.x, point.z)):
					blocked = true
					break
			if blocked:
				continue
			var index := _index(x, z)
			_walkable[index] = 1
			_astar.add_point(index, Vector2(point.x, point.z))
	for z in _rows:
		for x in _cols:
			if not _is_walkable_cell(x, z):
				continue
			var index := _index(x, z)
			for direction: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, -1)]:
				var nx: int = x + direction.x
				var nz: int = z + direction.y
				if not _in_bounds(nx, nz) or not _is_walkable_cell(nx, nz):
					continue
				# 斜走不能切角：两条正交邻格都必须可走。
				if direction.x != 0 and direction.y != 0 \
						and (not _is_walkable_cell(x + direction.x, z)
							or not _is_walkable_cell(x, z + direction.y)):
					continue
				_astar.connect_points(index, _index(nx, nz))


func is_walkable(point: Vector3) -> bool:
	var cell := _cell_of(point)
	return _is_walkable_cell(cell.x, cell.y)


## 返回从 from 到 to 的路径（世界坐标，y=0）。目标/起点被障碍占住时，
## 自动吸附到最近的可走格；无路可走返回空数组。
func find_path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var start := _nearest_walkable(_cell_of(from))
	var goal := _nearest_walkable(_cell_of(to))
	var result := PackedVector3Array()
	if start < 0 or goal < 0:
		return result
	var ids := _astar.get_id_path(start, goal)
	for id in ids:
		var point := _astar.get_point_position(id)
		result.append(Vector3(point.x, 0.0, point.y))
	return result


func get_cell_size() -> float:
	return _cell


func get_size() -> Vector2i:
	return Vector2i(_cols, _rows)


func _cell_of(point: Vector3) -> Vector2i:
	return Vector2i(
		clampi(int(floor((point.x - _min.x) / _cell)), 0, _cols - 1),
		clampi(int(floor((point.z - _min.z) / _cell)), 0, _rows - 1))


func _cell_center(x: int, z: int) -> Vector3:
	return Vector3(_min.x + (float(x) + 0.5) * _cell, 0.0,
		_min.z + (float(z) + 0.5) * _cell)


func _index(x: int, z: int) -> int:
	return z * _cols + x


func _in_bounds(x: int, z: int) -> bool:
	return x >= 0 and z >= 0 and x < _cols and z < _rows


func _is_walkable_cell(x: int, z: int) -> bool:
	if not _in_bounds(x, z):
		return false
	return _walkable[_index(x, z)] == 1


func _nearest_walkable(cell: Vector2i) -> int:
	if _is_walkable_cell(cell.x, cell.y):
		return _index(cell.x, cell.y)
	for radius in range(1, 12):
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dz)) != radius:
					continue
				var nx := cell.x + dx
				var nz := cell.y + dz
				if _is_walkable_cell(nx, nz):
					return _index(nx, nz)
	return -1


## 场景里的 StaticBody3D（墙/箱子/柜子）投成 2D 障碍矩形，按 agent 半径膨胀。
## 地面/天花板/地台这种 y 很薄的 box 不算障碍。
static func collect_obstacles(root: Node, bounds_min: Vector3, bounds_max: Vector3,
		agent_radius: float = DEFAULT_AGENT_RADIUS) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	for node in root.find_children("*", "StaticBody3D", true, false):
		var body := node as StaticBody3D
		for child in body.get_children():
			if not child is CollisionShape3D:
				continue
			var shape := (child as CollisionShape3D).shape
			if not shape is BoxShape3D:
				continue
			var size: Vector3 = (shape as BoxShape3D).size
			if size.y < 0.5:
				continue
			var center := (child as CollisionShape3D).global_position
			# 门楣/天花横梁等 overhead 障碍不能把门洞堵死；只收录会碰到
			# agent 身体的低处障碍。
			if center.y - size.y * 0.5 > 1.9:
				continue
			if center.x + size.x * 0.5 < bounds_min.x or center.x - size.x * 0.5 > bounds_max.x \
					or center.z + size.z * 0.5 < bounds_min.z or center.z - size.z * 0.5 > bounds_max.z:
				continue
			var rect := Rect2(center.x - size.x * 0.5, center.z - size.z * 0.5, size.x, size.z)
			rects.append(rect.grow(agent_radius))
	return rects
