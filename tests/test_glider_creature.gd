extends SceneTree
## 蜜袋鼯 creature 回归（游戏内飞鼠用的是这套模型）。
##
## 独立 showcase 工程（含场景/相机/输入/HUD）已经拆到 ../procedural-glider 另仓，
## 这里只测游戏依赖的部分：骨架→网格绑定、翼膜咬合、局部空间、顶点色、步态、滑翔、IK。
## 断言必须能证伪「静态摆件」。

const GENOME := preload("res://scripts/creature/glider_genome.gd")
const CREATURE := preload("res://scripts/creature/glider_creature.gd")
const CREATURE_PATH := "res://scripts/creature/glider_creature.gd"
const STEP := 1.0 / 60.0

var _failures: Array[String] = []
var _checks := 0
var _started := false


func _initialize() -> void:
	_check("creature 脚本存在", ResourceLoader.exists(CREATURE_PATH))


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run_tests()
	_report()
	return false


func _run_tests() -> void:
	_genome_tests()
	_creature_tests()


func _genome_tests() -> void:
	var default_genome = GENOME.new(1)
	_check("seed 1 是手调的奶茶个体", String(default_genome.palette_name) == "奶茶",
		String(default_genome.palette_name))
	_check("seed 1 用参考默认尺寸",
		int(default_genome.n_seg) == 8 and is_equal_approx(float(default_genome.body_w), 0.24)
		and is_equal_approx(float(default_genome.head_r), 0.19),
		"%s / %s / %s" % [default_genome.n_seg, default_genome.body_w, default_genome.head_r])

	var same_a = GENOME.new(4242)
	var same_b = GENOME.new(4242)
	_check("同 seed 完全复现",
		int(same_a.n_seg) == int(same_b.n_seg)
		and is_equal_approx(same_a.body_w, same_b.body_w)
		and is_equal_approx(same_a.tail_seg, same_b.tail_seg)
		and same_a.palette_name == same_b.palette_name,
		"%s vs %s" % [same_a.palette_name, same_b.palette_name])

	var varied := false
	for seed_value in [7, 13, 99, 123456]:
		var other = GENOME.new(seed_value)
		if not is_equal_approx(other.body_w, float(default_genome.body_w)):
			varied = true
		_check("n_seg 落在参考区间（seed %d）" % seed_value,
			int(other.n_seg) >= 7 and int(other.n_seg) <= 9, str(other.n_seg))
		_check("body_w 落在参考区间（seed %d）" % seed_value,
			float(other.body_w) >= 0.21 and float(other.body_w) <= 0.27, str(other.body_w))
	_check("不同 seed 会得到不同个体", varied)


func _creature_tests() -> void:
	var creature = CREATURE.new()
	root.add_child(creature)
	creature.setup(GENOME.new(1), Vector3(0, 0, 0), 0.0)

	var tube = creature.body_tube
	_check("身体+尾巴是一根管道", tube != null and tube.rings >= 64 and tube.sides >= 16,
		"%s x %s" % [tube.rings, tube.sides])

	var body_arrays: Array = tube.mesh.surface_get_arrays(0)
	var body_verts: PackedVector3Array = body_arrays[Mesh.ARRAY_VERTEX]
	_check("管道网格真的建出来了",
		body_verts.size() == tube.rings * tube.sides + 2,
		"%s vs %s" % [body_verts.size(), tube.rings * tube.sides + 2])
	_check("有四个肢管", creature.limbs.size() == 4, str(creature.limbs.size()))
	_check("有左右两片翼膜", creature.membranes.size() == 2, str(creature.membranes.size()))
	_check("眼睛/耳朵/手掌都建出来了",
		creature.eyes.size() == 2 and creature.ears.size() == 2 and creature.hands.size() == 4,
		"%s / %s / %s" % [creature.eyes.size(), creature.ears.size(), creature.hands.size()])
	_check("头部法线朝外", _head_normals_outward(creature.head_mesh))

	# --- 骨架 → 网格绑定（这是「每帧重扫」的核心，静态摆件必挂）--------------
	var before := body_verts
	for i in 20:
		creature.tick(STEP, Vector3(6.0, 0.0, 0.0))
	var after := _body_vertices(creature)
	var moved := 0
	for i in after.size():
		if after[i].distance_to(before[i]) > 1e-3:
			moved += 1
	_check("走两步之后身体顶点真的被重扫了",
		moved > after.size() / 2, "%s / %s" % [moved, after.size()])

	# 走了一段之后再取样：网格如果没重建（还是零/旧数据）就必然对不上。
	var origin: Vector3 = creature.origin
	var refreshed := _body_vertices(creature)
	var first_ring := _ring_center(refreshed, 0, tube.sides)
	_check("第 0 环咬在头部",
		first_ring.distance_to(creature.head - origin) < 0.02,
		"%s vs %s" % [first_ring, creature.head - origin])
	var last_ring := _ring_center(refreshed, tube.rings - 1, tube.sides)
	var tail_tip: Vector3 = creature.tail[creature.tail.size() - 1]
	_check("最后一环咬在尾巴尖",
		last_ring.distance_to(tail_tip - origin) < 0.02,
		"%s vs %s" % [last_ring, tail_tip - origin])

	# 尾巴跟着身体走，而且确实拖在身体后面（不是恒真的长度断言）。
	var tail_root: Vector3 = creature.sp[creature.n_seg - 1]
	var tail_flat := Vector2(tail_tip.x - tail_root.x, tail_tip.z - tail_root.z)
	var forward_flat := Vector2(creature.fwd.x, creature.fwd.z).normalized()
	_check("尾巴拖在身体后方", tail_flat.dot(forward_flat) < 0.0,
		str(tail_flat.dot(forward_flat)))
	var tail_tip_before: Vector3 = tail_tip
	for i in 20:
		creature.tick(STEP, Vector3(6.0, 0.0, 0.0))
	_check("尾尖跟着身体移动",
		creature.tail[creature.tail.size() - 1].distance_to(tail_tip_before) > 0.1)

	# --- 局部坐标：节点移动时网格仍然贴在原点附近 -----------------------------
	creature.pos = Vector3(100.0, 0.0, 100.0)
	creature.tick(STEP, Vector3(100.0, 0.0, 100.0))
	var far_verts := _body_vertices(creature)
	var furthest := 0.0
	for vertex in far_verts:
		furthest = maxf(furthest, vertex.length())
	_check("网格写在局部空间（挪到 100m 外也不炸）",
		creature.position.distance_to(Vector3(100.0, 0.0, 100.0)) < 0.5 and furthest < 3.0,
		"node=%s max=%s" % [creature.position, furthest])

	# --- 顶点色：烘焙过、并且转成线性空间 -------------------------------------
	var colors: PackedColorArray = body_arrays[Mesh.ARRAY_COLOR]
	var distinct := {}
	for color in colors:
		distinct["%.3f|%.3f|%.3f" % [color.r, color.g, color.b]] = true
	_check("顶点色不是一片白", distinct.size() >= 3, str(distinct.size()))
	var linear_fur: Color = creature.fur.srgb_to_linear()
	var found_linear_fur := false
	for color in colors:
		if absf(color.r - linear_fur.r) < 0.02 and absf(color.g - linear_fur.g) < 0.02 \
				and absf(color.b - linear_fur.b) < 0.02:
			found_linear_fur = true
			break
	_check("顶点色已从 sRGB 转线性（否则整体发白）", found_linear_fur,
		"fur=%s linear=%s" % [creature.fur, linear_fur])

	# --- 行走 ---------------------------------------------------------------
	creature.pos = Vector3.ZERO
	creature.ang = 0.0
	creature.tick(STEP, Vector3(6.0, 0.0, 0.0))
	var target := Vector3(6.0, 0.0, 0.0)
	var start: Vector3 = creature.global_position
	var any_step := false
	for i in 180:
		creature.tick(STEP, target)
		for leg in creature.legs:
			if leg.stepping:
				any_step = true
				break
	var moved_distance: float = creature.global_position.distance_to(start)
	_check("会朝目标走动", moved_distance > 0.3, str(moved_distance))
	_check("行走时贴地", absf(creature.y - CREATURE.WALK_Y) < 0.05, str(creature.y))
	_check("没有在空中展开", creature.gA < 0.1, str(creature.gA))
	_check("地面行走有踏步", any_step)
	var walk_span: float = creature.membrane_span()

	# --- 滑翔 ---------------------------------------------------------------
	var landing: Vector3 = creature.global_position + Vector3(4.0, 0.0, 0.0)
	creature.takeoff(landing)
	_check("takeoff 进入滑翔", creature.gliding)
	var peak_y: float = creature.y
	var peak_glide: float = creature.gA
	var peak_span: float = creature.membrane_span()
	for i in 300:
		creature.tick(STEP, landing)
		peak_y = maxf(peak_y, creature.y)
		peak_glide = maxf(peak_glide, creature.gA)
		peak_span = maxf(peak_span, creature.membrane_span())
	_check("滑翔时抬升到地面以上", peak_y > CREATURE.WALK_Y + 0.2, str(peak_y))
	_check("滑翔姿态权重升上来", peak_glide > 0.5, str(peak_glide))
	_check("滑翔时翼膜展开", peak_span > walk_span * 1.2, "%s vs %s" % [peak_span, walk_span])
	_check("滑翔会落回地面", not creature.gliding and creature.y < CREATURE.WALK_Y + 0.08,
		"%s / %s" % [creature.gliding, creature.y])

	# --- 两骨 IK -------------------------------------------------------------
	var ik_ok := true
	var ik_detail := ""
	for leg in creature.legs:
		var upper: float = leg.root.distance_to(leg.joint)
		var lower: float = leg.joint.distance_to(leg.end)
		if absf(upper - float(leg.a)) > 0.001 or absf(lower - float(leg.b)) > 0.001:
			ik_ok = false
			ik_detail = "a=%s/%s b=%s/%s" % [upper, leg.a, lower, leg.b]
	_check("两骨 IK 骨长守恒", ik_ok, ik_detail)

	# --- 翼膜：Coons 四角必须咬在肩/胯/前后脚上 ------------------------------
	var membrane_ok := true
	var membrane_detail := ""
	for membrane in creature.membranes:
		var side := int(membrane.side)
		var front_leg = null
		var hind_leg = null
		for leg in creature.legs:
			if leg.side != side:
				continue
			if leg.front:
				front_leg = leg
			else:
				hind_leg = leg
		if front_leg == null or hind_leg == null:
			membrane_ok = false
			continue
		if membrane.mesh.get_surface_count() == 0:
			# 翼膜从没被提交过（例如重建被关掉）：直接判失败，而不是读空 surface 崩掉。
			membrane_ok = false
			membrane_detail = "翼膜没有 surface"
			continue
		var arrays: Array = membrane.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var rows: int = int(CREATURE.MEMB_U)
		var cols: int = int(CREATURE.MEMB_V)
		var local_origin: Vector3 = creature.origin
		var corners := {
			"F.root": [0, front_leg.root - local_origin],
			"F.end": [cols - 1, front_leg.end - local_origin],
			"H.root": [(rows - 1) * cols, hind_leg.root - local_origin],
			"H.end": [rows * cols - 1, hind_leg.end - local_origin],
		}
		for label in corners:
			var entry: Array = corners[label]
			var actual: Vector3 = verts[int(entry[0])]
			if actual.distance_to(entry[1]) > 0.02:
				membrane_ok = false
				membrane_detail = "%s: %s vs %s" % [label, actual, entry[1]]
	_check("翼膜四角咬在肩/胯/脚上", membrane_ok, membrane_detail)

	# --- 尾巴：链长守恒（防 dir 未归一化）+ 不穿地 + 全部网格无 NaN ----------
	var tail_length := 0.0
	for j in range(1, creature.tail.size()):
		tail_length += creature.tail[j].distance_to(creature.tail[j - 1])
	var expected_tail: float = float(creature.tail_n) * float(creature._tail_seg)
	_check("尾巴链长 ≈ 节数 × 节长（dir 归一化没退化）",
		tail_length > expected_tail * 0.85 and tail_length < expected_tail * 1.05,
		"%s vs %s" % [tail_length, expected_tail])

	var random := RandomNumberGenerator.new()
	random.seed = 99
	var tail_above := true
	for i in 400:
		var wander := Vector3(random.randf_range(-4, 4), 0.0, random.randf_range(-4, 4))
		if i % 120 == 0:
			creature.takeoff(wander)
		creature.tick(STEP, wander)
		for point in creature.tail:
			if point.y < -0.02:
				tail_above = false
	_check("尾巴不会穿到地下", tail_above)

	# --- 骨骼叠加 -----------------------------------------------------------
	creature.set_bones_visible(true)
	creature.tick(STEP, Vector3.ZERO)
	var bone_arrays: Array = creature.bones_instance.mesh.surface_get_arrays(0)
	var bone_verts: PackedVector3Array = bone_arrays[Mesh.ARRAY_VERTEX]
	_check("骨架线数 = 链段 + 四腿两骨",
		creature.bones_instance.visible and bone_verts.size() == creature.bone_vertex_count(),
		"%s vs %s" % [bone_verts.size(), creature.bone_vertex_count()])
	# 放在开骨骼之后：骨骼线也算网格顶点。
	_check("所有网格顶点没有 NaN/Inf", _all_mesh_vertices_finite(creature))

	root.remove_child(creature)
	creature.free()


func _body_vertices(creature) -> PackedVector3Array:
	var arrays: Array = creature.body_tube.mesh.surface_get_arrays(0)
	return arrays[Mesh.ARRAY_VERTEX]


func _ring_center(vertices: PackedVector3Array, ring: int, sides: int) -> Vector3:
	var sum := Vector3.ZERO
	for s in sides:
		sum += vertices[ring * sides + s]
	return sum / float(sides)


func _all_mesh_vertices_finite(node: Node) -> bool:
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var instance := child as MeshInstance3D
		if instance == null or instance.mesh == null:
			continue
		for surface in instance.mesh.get_surface_count():
			var arrays: Array = instance.mesh.surface_get_arrays(surface)
			if arrays.is_empty():
				continue
			var vertices = arrays[Mesh.ARRAY_VERTEX]
			if vertices == null:
				continue
			for vertex in vertices:
				if not (is_finite(vertex.x) and is_finite(vertex.y) and is_finite(vertex.z)):
					return false
	return true


func _head_normals_outward(mesh: ArrayMesh) -> bool:
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	if vertices.is_empty() or normals.size() != vertices.size():
		return false
	var total := 0.0
	for i in vertices.size():
		total += normals[i].dot(vertices[i])
	return total > 0.0


func _check(label: String, condition: bool, detail: String = "") -> void:
	_checks += 1
	if condition:
		print("PASS  ", label)
	else:
		var message := label
		if not detail.is_empty():
			message += "  [" + detail + "]"
		_failures.append(message)
		printerr("FAIL  ", message)


func _report() -> void:
	print("----")
	if _failures.is_empty():
		print("GLIDER_CREATURE_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("GLIDER_CREATURE_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
