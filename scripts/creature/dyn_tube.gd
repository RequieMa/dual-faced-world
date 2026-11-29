extends RefCounted
## 动态管道网格：沿一条每帧都会变的中心线扫出椭圆截面环。
##
## 对应参考 3d(1).html 的 DynTube：
## - 顶点色只在构造时按 (u, theta) 烘焙一次，之后每帧只写位置和法线；
## - 法线用解析式（椭圆径向 + 锥度前倾），省掉每帧 computeVertexNormals；
## - 两端各多一个封口顶点，用扇形把管口堵住。

var rings := 8
var sides := 8
var mesh := ArrayMesh.new()

var _verts: PackedVector3Array
var _norms: PackedVector3Array
var _colors: PackedColorArray
var _indices: PackedInt32Array


func _init(p_rings: int = 8, p_sides: int = 8, color_fn: Callable = Callable()) -> void:
	rings = maxi(p_rings, 2)
	sides = maxi(p_sides, 3)
	var count := rings * sides + 2
	var cap0 := rings * sides
	var cap1 := cap0 + 1
	_verts.resize(count)
	_norms.resize(count)
	_colors.resize(count)
	for r in rings:
		for s in sides:
			var color := Color.WHITE
			if color_fn.is_valid():
				color = color_fn.call(float(r) / float(rings - 1),
					TAU * float(s) / float(sides))
			_colors[r * sides + s] = color
	_colors[cap0] = color_fn.call(0.0, 0.0) if color_fn.is_valid() else Color.WHITE
	_colors[cap1] = color_fn.call(1.0, 0.0) if color_fn.is_valid() else Color.WHITE
	_indices = _build_indices()
	_commit()


func vertex_count() -> int:
	return rings * sides + 2


func triangle_count() -> int:
	return _indices.size() / 3


## 用新的中心线 / 椭圆半径重建网格。origin 是网格局部空间原点（世界坐标），
## 顶点写进局部空间，这样节点自身可以在世界里移动。
func update(centers: PackedVector3Array, rx: PackedFloat32Array, ry: PackedFloat32Array,
		roll: float = 0.0, origin: Vector3 = Vector3.ZERO) -> void:
	var ring_count := mini(rings, mini(centers.size(), mini(rx.size(), ry.size())))
	if ring_count < 2:
		return
	var cos_roll := cos(roll)
	var sin_roll := sin(roll)
	var tangent_first := Vector3.FORWARD
	var tangent_last := Vector3.FORWARD
	for r in ring_count:
		var next_r := mini(r + 1, ring_count - 1)
		var prev_r := maxi(r - 1, 0)
		var tangent := centers[next_r] - centers[prev_r]
		if tangent.length_squared() < 1e-12:
			tangent = Vector3.RIGHT
		tangent = tangent.normalized()
		if r == 0:
			tangent_first = tangent
		if r == ring_count - 1:
			tangent_last = tangent
		# 参考的 frameAt：N = UP x dir，B = dir x N，再绕 dir 滚 roll。
		var normal_n := Vector3.UP.cross(tangent)
		if normal_n.length_squared() < 1e-8:
			normal_n = Vector3(0.0, 0.0, 1.0)
		normal_n = normal_n.normalized()
		var normal_b := tangent.cross(normal_n)
		if roll != 0.0:
			var rolled := normal_n * cos_roll + normal_b * sin_roll
			normal_b = normal_b * cos_roll - normal_n * sin_roll
			normal_n = rolled
		var center := centers[r] - origin
		var radius_a := rx[r]
		var radius_b := ry[r]
		var span := centers[next_r].distance_to(centers[prev_r])
		var slope := 0.0
		if span > 1e-6 and r > 0 and r < ring_count - 1:
			slope = (rx[next_r] - rx[prev_r]) / span
		var base := r * sides
		for s in sides:
			var theta := TAU * float(s) / float(sides)
			var cos_th := cos(theta)
			var sin_th := sin(theta)
			_verts[base + s] = center + normal_n * (cos_th * radius_a) \
				+ normal_b * (sin_th * radius_b)
			# 椭圆参数点的外法线 ∝ (cosθ*b, sinθ*a)；再按半径变化前倾一点。
			var vertex_normal := (normal_n * (cos_th * radius_b)
				+ normal_b * (sin_th * radius_a)).normalized()
			if slope != 0.0:
				vertex_normal = (vertex_normal - tangent * slope).normalized()
			_norms[base + s] = vertex_normal
	var cap_index := rings * sides
	_verts[cap_index] = centers[0] - origin - tangent_first * (rx[0] * 0.4)
	_norms[cap_index] = -tangent_first
	var last_ring := ring_count - 1
	_verts[cap_index + 1] = centers[last_ring] - origin \
		+ tangent_last * (rx[last_ring] * 0.7)
	_norms[cap_index + 1] = tangent_last
	_commit()


func _build_indices() -> PackedInt32Array:
	# 绕序：Godot 的正反面约定与右手螺旋相反（见 PlaneMesh 的三角形），
	# 所以相对参考代码每个三角形都反过来写。
	var indices := PackedInt32Array()
	for r in rings - 1:
		for s in sides:
			var a := r * sides + s
			var b := r * sides + (s + 1) % sides
			var c := (r + 1) * sides + s
			var d := (r + 1) * sides + (s + 1) % sides
			indices.append(a)
			indices.append(c)
			indices.append(b)
			indices.append(b)
			indices.append(c)
			indices.append(d)
	var cap0 := rings * sides
	var cap1 := cap0 + 1
	var last := (rings - 1) * sides
	for s in sides:
		indices.append(cap0)
		indices.append(s)
		indices.append((s + 1) % sides)
		indices.append(cap1)
		indices.append(last + (s + 1) % sides)
		indices.append(last + s)
	return indices


func _commit() -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _verts
	arrays[Mesh.ARRAY_NORMAL] = _norms
	arrays[Mesh.ARRAY_COLOR] = _colors
	arrays[Mesh.ARRAY_INDEX] = _indices
	mesh.clear_surfaces()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
