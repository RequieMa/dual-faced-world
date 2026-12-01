extends SceneTree
## 关卡 flow：通关道具随机起点 + 无面人三层搜索圈。

const MAIN_SCENE := "res://scenes/main.tscn"
const FACELESS_SCRIPT := "res://scripts/room_demo/faceless_patrol.gd"
const FIRE_SOURCE := Vector3(-17.0, 0.0, -26.5)

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	_check("存在无面人脚本", ResourceLoader.exists(FACELESS_SCRIPT))
	var packed := ResourceLoader.load(MAIN_SCENE) as PackedScene
	var demo = packed.instantiate()
	root.add_child(demo)
	await process_frame

	# 通关道具不能和火焰起点重合/贴得太近。
	var clue_a: Dictionary = demo._clues[0]
	var clue_b: Dictionary = demo._clues[1]
	var pa: Vector3 = clue_a["position"]
	var pb: Vector3 = clue_b["position"]
	_check("通关道具 A 远离火焰起点",
		Vector2(pa.x - FIRE_SOURCE.x, pa.z - FIRE_SOURCE.z).length() > 4.0, str(pa))
	_check("通关道具 B 远离火焰起点",
		Vector2(pb.x - FIRE_SOURCE.x, pb.z - FIRE_SOURCE.z).length() > 4.0, str(pb))
	_check("两个通关道具不重合", pa.distance_to(pb) > 2.0, str([pa, pb]))

	demo.reroll_clue_positions(7)
	var p7: Vector3 = demo._clues[0]["position"]
	demo.reroll_clue_positions(9)
	var p9: Vector3 = demo._clues[0]["position"]
	_check("不同 seed 会随机到不同起点", p7.distance_to(p9) > 0.01, str([p7, p9]))
	_check("随机后的线索仍在舞台安全区",
		p9.x >= -19.5 and p9.x <= -2.5 and p9.z >= -29.5 and p9.z <= -13.5, str(p9))

	_check("存在无面人 NavMesh 区域",
		demo.find_child("FacelessNavRegion", true, false) is NavigationRegion3D)
	_check("无面人有 NavigationAgent3D",
		demo.faceless_patrol.find_child("NavAgent", true, false) is NavigationAgent3D)
	await physics_frame
	demo.faceless_patrol.tick(0.2)
	var nav_state: Dictionary = demo.faceless_patrol.get_state()
	_check("无面人实际使用导航地图", bool(nav_state.get("has_nav", false)), str(nav_state))
	_check("无面人会选择导航巡逻点",
		(nav_state.get("nav_target", Vector3.INF) as Vector3) != Vector3.INF, str(nav_state))

	# 新地图：无面人从无面人房间出发，可以穿过房门进入玩家房；巡逻点不能出地图。
	var all_in_map := true
	var has_room_start := false
	var has_player_room := false
	for point in demo.faceless_patrol.waypoints:
		var p := point as Vector3
		if p.z < -29.5 or p.z > 6.5 or p.x < -20.0 or p.x > 15.0:
			all_in_map = false
		if p.distance_to(Vector3(5.75, 0.0, -11.5)) < 0.3:
			has_room_start = true
		if p.z > -6.0:
			has_player_room = true
	_check("无面人巡逻覆盖无面人房间与玩家房",
		all_in_map and has_room_start and has_player_room,
		str(demo.faceless_patrol.waypoints))

	# 三层搜索圈。
	var patrol = load(FACELESS_SCRIPT).new()
	root.add_child(patrol)
	var target := Node3D.new()
	root.add_child(target)
	var rings: Array = patrol.get_ring_radii()
	var alert_point := (float(rings[1]) + float(rings[2])) * 0.5
	var dash_point := (float(rings[0]) + float(rings[1])) * 0.5
	var attack_point := float(rings[0]) * 0.6
	target.global_position = Vector3(alert_point, 0.0, 0.0)
	patrol.setup([Vector3.ZERO, Vector3(0.0, 0.0, 5.0)], target)
	patrol.global_position = Vector3.ZERO
	var caught := [false]
	patrol.player_caught.connect(func() -> void: caught[0] = true)
	_check("无面人有三层搜索圈", patrol.get_ring_radii().size() == 3,
		str(patrol.get_ring_radii()))
	_check("三层由内到外递增", patrol.get_ring_radii()[0] < patrol.get_ring_radii()[1]
		and patrol.get_ring_radii()[1] < patrol.get_ring_radii()[2])

	# 外层：先警觉停 5 秒，然后缓慢靠近。
	patrol.tick(0.1)
	_check("外层先进入 alert", String(patrol.get_state()["state"]) == "alert",
		str(patrol.get_state()))

	var alert_pos: Vector3 = patrol.global_position
	patrol.tick(4.5)
	_check("alert 期间不移动", patrol.global_position.is_equal_approx(alert_pos),
		str(patrol.global_position))
	patrol.tick(0.6)
	_check("alert 结束后转 slow", String(patrol.get_state()["state"]) == "slow",
		str(patrol.get_state()))
	var slow_start: Vector3 = patrol.global_position
	patrol.tick(1.0)
	_check("slow 会缓慢靠近玩家",
		patrol.global_position.distance_to(target.global_position)
		< slow_start.distance_to(target.global_position), str(patrol.global_position))

	# 中层：朝玩家冲刺。
	patrol.reset_patrol()
	target.global_position = Vector3(dash_point, 0.0, 0.0)
	patrol.tick(0.1)
	_check("中层进入 dash", String(patrol.get_state()["state"]) == "dash",
		str(patrol.get_state()))
	_check("冲刺速度不会超过玩家太多", float(patrol.DASH_SPEED) <= 3.2,
		str(patrol.DASH_SPEED))
	var dash_start: Vector3 = patrol.global_position
	patrol.tick(0.2)
	_check("dash 有起步位移且不是瞬移", patrol.global_position.distance_to(dash_start) > 0.05
		and patrol.global_position.distance_to(dash_start) < 0.5, str(patrol.global_position))

	# 内层：攻击并发出 caught。
	target.global_position = Vector3(attack_point, 0.0, 0.0)
	patrol.tick(0.1)
	_check("内层进入 attack", String(patrol.get_state()["state"]) == "attack",
		str(patrol.get_state()))
	_check("内层攻击发出 player_caught", caught[0], str(patrol.get_state()))

	# 玩家在搜索圈外时，无面人必须沿地图巡逻点行走。
	target.global_position = Vector3(20.0, 0.0, 20.0)
	patrol.reset_patrol()
	var patrol_start: Vector3 = patrol.global_position
	patrol.tick(0.6)
	_check("搜索圈外无面人会巡逻移动",
		patrol.global_position.distance_to(patrol_start) > 0.15,
		str(patrol.global_position))

	patrol.queue_free()
	target.queue_free()
	demo.queue_free()
	_report()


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
		print("ROOM_FLOW_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("ROOM_FLOW_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
