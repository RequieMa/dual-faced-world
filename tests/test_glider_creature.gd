extends SceneTree
## 蜜袋鼯复刻回归：genome 可复现、骨架/步态/滑翔在跑、翼膜展开、两骨 IK、
## 尾巴不穿地，以及独立 demo 真的换了动态模型（不再是旧的静态摆件）。

const GENOME := preload("res://scripts/creature/glider_genome.gd")
const CREATURE := preload("res://scripts/creature/glider_creature.gd")
const CREATURE_PATH := "res://scripts/creature/glider_creature.gd"
const DEMO_SCENE := "res://scenes/demo_squirrel.tscn"
const OLD_STATIC_SCRIPT := "res://scripts/demos/reference_squirrel.gd"
const STEP := 1.0 / 60.0

var _failures: Array[String] = []
var _checks := 0
var _started := false


func _initialize() -> void:
	_check("旧的静态复刻脚本已移除", not ResourceLoader.exists(OLD_STATIC_SCRIPT))
	_check("新 creature 脚本存在", ResourceLoader.exists(CREATURE_PATH))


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
	_demo_tests()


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
	_check("身体+尾巴是一根管道", tube != null and tube.rings >= 32 and tube.sides >= 8,
		"%s x %s" % [tube.rings, tube.sides])
	_check("顶点数与环x边一致", creature.body_vertex_count() == tube.rings * tube.sides + 2,
		"%s vs %s" % [creature.body_vertex_count(), tube.rings * tube.sides + 2])
	_check("有四个肢管", creature.limbs.size() == 4, str(creature.limbs.size()))
	_check("有左右两片翼膜", creature.membranes.size() == 2, str(creature.membranes.size()))
	_check("眼睛/耳朵/手掌都建出来了",
		creature.eyes.size() == 2 and creature.ears.size() == 2 and creature.hands.size() == 4,
		"%s / %s / %s" % [creature.eyes.size(), creature.ears.size(), creature.hands.size()])

	_check("头部法线朝外", _head_normals_outward(creature.head_mesh))

	# 行走：目标在 6m 外，边走边看有没有迈步。
	var target := Vector3(6.0, 0.0, 0.0)
	var start: Vector3 = creature.global_position
	var any_step := false
	for i in 180:
		creature.tick(STEP, target)
		for leg in creature.legs:
			if leg.stepping:
				any_step = true
				break
	var moved: float = creature.global_position.distance_to(start)
	_check("会朝目标走动", moved > 0.3, str(moved))
	_check("行走时贴地", absf(creature.y - CREATURE.WALK_Y) < 0.05, str(creature.y))
	_check("没有在空中展开", creature.gA < 0.1, str(creature.gA))
	_check("地面行走有踏步", any_step)
	var walk_span: float = creature.membrane_span()

	# 滑翔：起飞后抬升、翼膜展开，最后自己落回地面。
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

	# 两骨 IK：每根骨长都要对得上。
	var ik_ok := true
	var ik_detail := ""
	for leg in creature.legs:
		var first: float = leg.root.distance_to(leg.joint)
		var second: float = leg.joint.distance_to(leg.end)
		if absf(first - float(leg.a)) > 0.001 or absf(second - float(leg.b)) > 0.001:
			ik_ok = false
			ik_detail = "a=%s/%s b=%s/%s" % [first, leg.a, second, leg.b]
	_check("两骨 IK 骨长守恒", ik_ok, ik_detail)

	# 尾巴永不穿地 + 没有 NaN（多起落几轮）。
	var mesh_finite := true
	var tail_above := true
	var random := RandomNumberGenerator.new()
	random.seed = 99
	for i in 400:
		var wander := Vector3(random.randf_range(-4, 4), 0.0, random.randf_range(-4, 4))
		if i % 120 == 0:
			creature.takeoff(wander)
		creature.tick(STEP, wander)
		for point in creature.tail:
			if point.y < -0.02:
				tail_above = false
		if i % 40 == 0 and not _tube_vertices_finite(creature.body_tube):
			mesh_finite = false
	_check("尾巴不会穿到地下", tail_above)
	_check("管道顶点没有 NaN/Inf", mesh_finite)

	# 骨架叠加：开关 + 顶点数。
	creature.set_bones_visible(true)
	creature.tick(STEP, Vector3.ZERO)
	var bone_arrays: Array = creature.bones_instance.mesh.surface_get_arrays(0)
	var bone_verts: PackedVector3Array = bone_arrays[Mesh.ARRAY_VERTEX]
	_check("骨架线数 = 链段 + 四腿两骨",
		creature.bones_instance.visible and bone_verts.size() == creature.bone_vertex_count(),
		"%s vs %s" % [bone_verts.size(), creature.bone_vertex_count()])

	root.remove_child(creature)
	creature.free()


func _demo_tests() -> void:
	if not ResourceLoader.exists(DEMO_SCENE):
		_check("demo 场景存在", false)
		return
	var packed := load(DEMO_SCENE) as PackedScene
	var demo := packed.instantiate()
	root.add_child(demo)
	demo._process(0.016)
	var creature_count := 0
	for node in demo.find_children("*", "Node3D", true, false):
		if node.get_script() == CREATURE:
			creature_count += 1
	_check("demo 里跑的是新 creature", creature_count == 1, str(creature_count))
	var squirrel = demo.get("squirrel")
	_check("demo 暴露 squirrel 句柄", squirrel != null and squirrel.get_script() == CREATURE)
	_check("demo 场景里没有旧的静态模型",
		demo.find_child("GliderVisual", true, false) == null)
	root.remove_child(demo)
	demo.free()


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


func _tube_vertices_finite(tube) -> bool:
	var arrays: Array = tube.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for vertex in vertices:
		if not (is_finite(vertex.x) and is_finite(vertex.y) and is_finite(vertex.z)):
			return false
	return true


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
