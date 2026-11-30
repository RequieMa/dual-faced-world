extends SceneTree
## 谨慎 NPC 的盲区躲避、无面人缩小后的搜索圈，以及火焰起点/速度。

const MAIN_SCENE := "res://scenes/main.tscn"

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	var demo = (ResourceLoader.load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(demo)
	await process_frame

	var fire = demo.fire_system
	_check("火焰起点在舞台角落",
		fire.SOURCE.x < -15.0 and fire.SOURCE.z < -24.0, str(fire.SOURCE))
	_check("装配常量与火焰源一致",
		demo.FIRE_SOURCE_POS.distance_to(Vector3(fire.SOURCE.x, 0.0, fire.SOURCE.z)) < 0.01,
		"%s vs %s" % [demo.FIRE_SOURCE_POS, fire.SOURCE])

	var backstage_floor := demo.find_child("RoomBFloor", true, false) as MeshInstance3D
	var backstage_mesh := backstage_floor.mesh as BoxMesh if backstage_floor != null else null
	_check("后台房间扩大到至少 14×11m",
		backstage_mesh != null and backstage_mesh.size.x >= 14.0 and backstage_mesh.size.z >= 11.0,
		"" if backstage_mesh == null else str(backstage_mesh.size))
	var faceless_spawn: Vector3 = demo.faceless_patrol.global_position
	_check("无面人起点在放大后的后台内",
		faceless_spawn.x > 9.0 and faceless_spawn.z < -14.0 and faceless_spawn.z > -26.0,
		str(faceless_spawn))

	var rings: Array = demo.faceless_patrol.get_ring_radii()
	_check("无面人搜索圈缩小到外圈 3m 左右",
		float(rings[2]) <= 3.2, str(rings))
	_check("无面人冲刺速度不过快", float(demo.faceless_patrol.DASH_SPEED) <= 2.4,
		str(demo.faceless_patrol.DASH_SPEED))

	_check("主场景有网格寻路", demo.nav_grid != null)
	_check("无面人接入网格寻路",
		bool(demo.faceless_patrol.get_state().get("has_grid", false)))

	var cautious = demo.npcs[1]
	_check("谨慎 NPC 挂上网格寻路", cautious._nav_grid != null)
	_check("谨慎 NPC 有盲区点", cautious._hide_spots.size() >= 2,
		str(cautious._hide_spots))
	var all_walkable := true
	for spot in cautious._hide_spots:
		if not demo.nav_grid.is_walkable(spot):
			all_walkable = false
	_check("谨慎 NPC 的盲区点都可行走", all_walkable, str(cautious._hide_spots))

	# 火焰 12 秒只能烧开一小片，不能直接铺满舞台。
	fire.tick(12.0)
	var fire_state: Dictionary = fire.get_state()
	var fire_extent: Vector2 = fire_state.get("spread_extent", Vector2.ZERO)
	_check("火焰 12 秒不会烧满舞台", fire_extent.length() < 5.0,
		str(fire_state))
	_check("火焰半径 12 秒仍受控", float(fire_state.get("radius", 0.0)) < 3.0,
		str(fire_state))
	fire.tick(999.0)
	var c1_camera: Camera3D = demo.feeds[0]["camera"]
	_check("火势最终仍能威胁 C1（机位烧毁玩法可达）",
		fire.threatens_camera(c1_camera.global_position),
		"radius=%.1f cam=%s" % [fire.radius, c1_camera.global_position])

	# 把无面人放到谨慎 NPC 背后，NPC 应选择盲区、走网格路径并最终停下。
	cautious.set_fire_sources([])
	var threat: Vector3 = cautious.global_position + Vector3(0.0, 0.0, 1.8)
	cautious.set_faceless_threat(threat, 3.8)
	cautious.tick(0.2, [])
	var threat_state: Dictionary = cautious.get_state()
	_check("NPC 进入无面人躲避", bool(threat_state.get("faceless_fleeing", false)),
		str(threat_state))
	_check("NPC 选了盲区目标",
		(threat_state.get("faceless_target", Vector3.INF) as Vector3) != Vector3.INF,
		str(threat_state))
	_check("NPC 用网格路径去盲区", cautious._nav_path.size() > 0,
		"path=%d" % cautious._nav_path.size())

	var start: Vector3 = cautious.global_position
	for i in 50:
		cautious.tick(0.2, [])
	var moved := start.distance_to(cautious.global_position)
	var final_state: Dictionary = cautious.get_state()
	_check("NPC 会实际跑向盲区", moved > 0.5,
		"moved=%.2f target=%s" % [moved, final_state.get("faceless_target")])
	_check("NPC 到盲区后停下隐藏",
		bool(final_state.get("faceless_hiding", false))
		or cautious.global_position.distance_to(final_state.get("faceless_target", Vector3.INF)) < 0.6,
		str(final_state))

	# 网格必须能穿过舞台/后台之间的门洞，否则 NPC 会被隔墙困住。
	var door_path: PackedVector3Array = demo.nav_grid.find_path(Vector3(4.5, 0.0, -18.0),
		Vector3(-11.0, 0.0, -22.0))
	_check("网格寻路能穿过舞台/后台门洞", door_path.size() > 10,
		"points=%d" % door_path.size())

	# 无面人在主场景里应该生成网格路径，而不是穿过箱子直线走。
	var faceless_start: Vector3 = demo.faceless_patrol.global_position
	for i in 20:
		demo.faceless_patrol.tick(0.1)
	var faceless_state: Dictionary = demo.faceless_patrol.get_state()
	_check("无面人巡逻会生成路径", int(faceless_state.get("path_points", 0)) > 0,
		str(faceless_state))
	_check("无面人会实际巡逻移动",
		faceless_start.distance_to(demo.faceless_patrol.global_position) > 0.3,
		"moved=%.2f" % faceless_start.distance_to(demo.faceless_patrol.global_position))

	# 主循环必须把无面人位置传给 NPC（而不是只有测试里手动传）。
	var wiring_npc = demo.npcs[1]
	demo.faceless_patrol.global_position = wiring_npc.global_position + Vector3(0.0, 0.0, 2.0)
	demo.tick(0.2)
	_check("主循环会自动让 NPC 躲避无面人",
		bool(wiring_npc.get_state().get("faceless_fleeing", false)),
		str(wiring_npc.get_state()))

	# 玩家坐下看监控时，无面人不能冻结。
	demo.player.seated = true
	var seated_start: Vector3 = demo.faceless_patrol.global_position
	for i in 10:
		demo.tick(0.1)
	_check("玩家坐下时无面人仍会巡逻",
		seated_start.distance_to(demo.faceless_patrol.global_position) > 0.2,
		"moved=%.2f" % seated_start.distance_to(demo.faceless_patrol.global_position))
	demo.player.seated = false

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
		print("ROOM_HIDE_NAV_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("ROOM_HIDE_NAV_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
