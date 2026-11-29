extends SceneTree
## 飞鼠行为回归：尺寸、巡游、叼取/放下、火焰恐慌，以及视觉是否换成了动态蜜袋鼯模型。

const SQUIRREL_SCRIPT := "res://scripts/room_demo/flying_squirrel.gd"
const CREATURE_SCRIPT := "res://scripts/creature/glider_creature.gd"
const MAIN_SCENE := "res://scenes/main.tscn"

var _failures: Array[String] = []
var _checks := 0
var _started := false


func _initialize() -> void:
	_check("飞鼠脚本存在", ResourceLoader.exists(SQUIRREL_SCRIPT))
	_check("动态模型脚本存在", ResourceLoader.exists(CREATURE_SCRIPT))


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run_tests()
	_report()
	return false


func _run_tests() -> void:
	var squirrel_script = load(SQUIRREL_SCRIPT)
	_check("飞鼠尺寸与线索 primitive 一致", is_equal_approx(float(squirrel_script.SIZE), 0.34),
		str(squirrel_script.SIZE))

	var squirrel = squirrel_script.new()
	root.add_child(squirrel)
	var empty_items: Array[Node3D] = []
	squirrel.setup(Vector3(-4, 0, -4), Vector3(4, 2.6, 4), 7, empty_items)
	_check("飞鼠初始在巡游/滑翔/爬墙状态",
		String(squirrel.get_state()["state"]) in ["wander", "glide", "climb"],
		str(squirrel.get_state()))

	# --- 视觉：必须是新的动态模型，不是旧的 primitive 拼装 -------------------
	var creature = _find_creature(squirrel)
	_check("飞鼠旁边挂的是动态蜜袋鼯模型", creature != null, str(creature))
	_check("旧的 primitive 视觉已移除",
		squirrel.find_child("SquirrelVisual", true, false) == null)
	if creature != null:
		var expected_scale: float = float(squirrel_script.SIZE) / float(squirrel_script.NATURAL_LENGTH)
		_check("模型缩到线索尺寸", is_equal_approx(float(creature.scale.x), expected_scale),
			"%s vs %s" % [creature.scale.x, expected_scale])
		_check("模型网格真的建出来了", int(creature.body_vertex_count()) > 1000,
			str(creature.body_vertex_count()))

	# --- 尺寸按实际线索 primitive 推导（舞台比例再变也不会脱节）--------------
	var big_item := Node3D.new()
	root.add_child(big_item)
	var big_mesh := MeshInstance3D.new()
	var big_box := BoxMesh.new()
	big_box.size = Vector3(0.52, 0.4, 0.52)
	big_mesh.mesh = big_box
	big_item.add_child(big_mesh)
	var sized_squirrel = squirrel_script.new()
	root.add_child(sized_squirrel)
	var big_items: Array[Node3D] = [big_item]
	sized_squirrel.setup(Vector3(-4, 0, -4), Vector3(4, 2.6, 4), 23, big_items)
	var sized_creature = _find_creature(sized_squirrel)
	_check("模型按线索实际尺寸缩放",
		sized_creature != null and is_equal_approx(float(sized_creature.scale.x),
			0.52 / float(squirrel_script.NATURAL_LENGTH)),
		"" if sized_creature == null else "scale=%s target=%s aabb=%s" % [
			sized_creature.scale.x, sized_squirrel._target_size,
			big_mesh.get_aabb().size])
	sized_squirrel.queue_free()
	big_item.queue_free()

	var start: Vector3 = squirrel.global_position
	for i in 12:
		squirrel.tick(0.1)
	_check("飞鼠会移动", squirrel.global_position.distance_to(start) > 0.05,
		str(squirrel.global_position))

	# --- 视觉跟着行为节点走（水平位置、离地高度） ---------------------------
	if creature != null:
		var offset := Vector2(creature.position.x - squirrel.global_position.x,
			creature.position.z - squirrel.global_position.z).length()
		_check("模型水平位置跟随行为节点", offset < 0.01, str(offset))
		_check("模型脚落在房间地面高度",
			absf(creature.position.y - float(squirrel_script.FLOOR_Y)) < 0.01,
			"%s vs %s" % [creature.position.y, squirrel_script.FLOOR_Y])
		var scale_value: float = maxf(float(creature.scale.x), 0.0001)
		var expected_height: float = (squirrel.global_position.y - float(squirrel_script.FLOOR_Y)) \
			/ scale_value + float(load(CREATURE_SCRIPT).WALK_Y)
		_check("模型高度跟随行为节点", absf(float(creature.y) - expected_height) < 0.08,
			"%s vs %s" % [creature.y, expected_height])

	var item := Node3D.new()
	item.name = "CarryTest"
	root.add_child(item)
	item.global_position = squirrel.global_position
	var items: Array[Node3D] = [item]
	squirrel.carryables = items
	squirrel.tick(0.1)
	_check("飞鼠碰到道具会叼起", bool(squirrel.get_state()["carrying"]))
	var dropped: Array[Vector3] = []
	squirrel.item_dropped.connect(func(_node: Node3D, pos: Vector3): dropped.append(pos))
	squirrel.carryables.clear()
	for i in 80:
		squirrel.tick(0.1)
	_check("飞鼠会叼到别处放下", not bool(squirrel.get_state()["carrying"]), str(squirrel.get_state()))
	_check("放下时发出位置信号", not dropped.is_empty(), str(dropped))

	squirrel.global_position = Vector3.ZERO
	var fires: Array[Vector3] = [Vector3(1.2, 0, 0)]
	squirrel.set_fire_sources(fires)
	squirrel.tick(0.2)
	_check("靠近火焰会恐慌", squirrel.is_panicking())
	_check("恐慌时远离火焰", squirrel.global_position.x < 0.0, str(squirrel.global_position))
	if creature != null:
		for i in 4:
			squirrel.tick(0.1)
		_check("恐慌滑翔时翼膜展开", float(creature.gA) > 0.3, str(creature.gA))

	# 主场景检查用 get() 而不是直接读属性：脚本解析失败时也要报 FAIL，而不是把整套测试带崩。
	var main_packed := load(MAIN_SCENE) as PackedScene
	var demo = main_packed.instantiate() if main_packed != null else null
	_check("主场景能实例化", demo != null)
	if demo != null:
		root.add_child(demo)
		var main_squirrels = demo.get("squirrels")
		_check("场景中有 2 只飞鼠",
			main_squirrels is Array and (main_squirrels as Array).size() == 2,
			str(main_squirrels))
		demo.queue_free()
	squirrel.queue_free()
	item.queue_free()


## 动态模型挂在飞鼠的父节点下（视觉自己写父坐标系里的位置，逻辑留在飞鼠节点上）。
## 场上可能有多只飞鼠，必须按飞鼠自己的句柄取，不能按父节点搜。
func _find_creature(squirrel: Node) -> Node:
	return squirrel.get_creature()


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
		print("ROOM_SQUIRREL_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("ROOM_SQUIRREL_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
