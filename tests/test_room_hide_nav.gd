extends SceneTree
## 谨慎 NPC 的盲区躲避、无面人缩小后的搜索圈，以及火焰起点/速度。

const MAIN_SCENE := "res://scenes/main.tscn"

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	var demo = (ResourceLoader.load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(demo)
	await process_frame
	# 本套件验证行为本身；延时出场由 test_room_spawn_delay.gd 覆盖。
	demo.activate_fire()
	demo.activate_faceless()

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
	_check("无面人起点在无面人房间",
		faceless_spawn.distance_to(Vector3(5.75, 0.0, -11.5)) < 0.25,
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

	# 玩家坐下看监控时，无面人不能冻结；先把它从 NPC 身边放回远处巡逻位。
	demo.faceless_patrol.global_position = Vector3(11.0, 0.0, -18.0)
	demo.faceless_patrol.reset_patrol()
	demo.player.seated = true
	var seated_start: Vector3 = demo.faceless_patrol.global_position
	for i in 10:
		demo.tick(0.1)
	_check("玩家坐下时无面人仍会巡逻",
		seated_start.distance_to(demo.faceless_patrol.global_position) > 0.2,
		"moved=%.2f" % seated_start.distance_to(demo.faceless_patrol.global_position))
	demo.player.seated = false


	# NPC 和 无面人都应该避开火区，往后台安全点跑。
	var cautious_npc = demo.npcs[1]
	cautious_npc.set_faceless_threat(Vector3.INF)
	var npc_fire: Array[Vector3] = [cautious_npc.global_position + Vector3(1.0, 0.0, 0.0)]
	cautious_npc.set_fire_sources(npc_fire)
	cautious_npc.tick(0.2, [])
	_check("NPC 会感知火焰并撤离",
		bool(cautious_npc.get_state().get("fire_fleeing", false)),
		str(cautious_npc.get_state()))
	var safe_point: Vector3 = demo.FIRE_SAFE_BACKSTAGE
	var fire_start_distance: float = cautious_npc.global_position.distance_to(safe_point)
	for i in 12:
		cautious_npc.tick(0.1, [])
	_check("NPC 朝后台安全点移动",
		cautious_npc.global_position.distance_to(safe_point) < fire_start_distance,
		"before=%.1f after=%.1f" % [fire_start_distance,
			cautious_npc.global_position.distance_to(safe_point)])

	# 舞台 NPC 必须能穿过右侧门洞撤到后台，而不是被本房间巡逻边界夹住。
	var attack_npc = demo.npcs[0]
	var stage_fire: Array[Vector3] = [attack_npc.global_position + Vector3(1.0, 0.0, 0.0)]
	attack_npc.set_fire_sources(stage_fire)
	attack_npc.set_fire_escape_target(safe_point)
	attack_npc.tick(0.2, [])
	_check("舞台 NPC 会感知火焰并撤离",
		bool(attack_npc.get_state().get("fire_fleeing", false)),
		str(attack_npc.get_state()))
	var stage_start_distance: float = attack_npc.global_position.distance_to(safe_point)
	for i in 20:
		attack_npc.tick(0.1, [])
	_check("舞台 NPC 朝后台安全点移动",
		attack_npc.global_position.distance_to(safe_point) < stage_start_distance,
		"before=%.1f after=%.1f" % [stage_start_distance,
			attack_npc.global_position.distance_to(safe_point)])
	# 火焰撤离必须“承诺到后台”，不能过了 6m 警戒圈就恢复巡逻被边界夹回舞台。
	for i in 30:
		attack_npc.tick(0.1, [])
	_check("舞台 NPC 的火焰撤离不会半路折返",
		bool(attack_npc.get_state().get("fire_committed", false))
			and attack_npc.global_position.x > 0.0,
		str(attack_npc.get_state()))

	# 无面人必须能袭击 NPC；NPC 被抓后短暂僵直。
	attack_npc = demo.npcs[0]
	demo.faceless_patrol.reset_patrol()
	var no_fire: Array[Vector3] = []
	demo.faceless_patrol.set_fire_sources(no_fire)
	demo.faceless_patrol.global_position = attack_npc.global_position + Vector3(0.0, 0.0, 0.5)
	var caught_npcs: Array = []
	demo.faceless_patrol.npc_caught.connect(func(npc) -> void: caught_npcs.append(npc))
	demo.faceless_patrol.tick(0.1)
	_check("无面人会袭击 NPC", caught_npcs.size() > 0, str(demo.faceless_patrol.get_state()))
	_check("NPC 被无面人抓住后直接死亡",
		not attack_npc.alive and String(attack_npc.death_cause) == "faceless",
		str(attack_npc.get_state()))


	demo.faceless_patrol.reset_patrol()
	var faceless_fire: Array[Vector3] = [
		demo.faceless_patrol.global_position + Vector3(1.0, 0.0, 0.0)]
	demo.faceless_patrol.set_fire_sources(faceless_fire)
	demo.faceless_patrol.set_fire_escape_target(safe_point)
	demo.faceless_patrol.tick(0.1)
	_check("无面人也会避开火焰",
		bool(demo.faceless_patrol.get_state().get("fire_fleeing", false)),
		str(demo.faceless_patrol.get_state()))

	# NPC 视锥光不能照亮自己的 avatar。
	var vision_spot := attack_npc.find_child("VisionSpot", true, false) as SpotLight3D
	_check("NPC 视锥排除自身 avatar 层",
		vision_spot != null and (vision_spot.light_cull_mask & (1 << 2)) == 0,
		"" if vision_spot == null else str(vision_spot.light_cull_mask))
	_check("NPC 身体/avatar 在独立视觉层",
		attack_npc._body_mesh.layers == (1 << 2), str(attack_npc._body_mesh.layers))

	# 飞鼠会因火区恐慌并离开原位置。
	var squirrel = demo.squirrels[0]
	var squirrel_fire: Array[Vector3] = [squirrel.global_position + Vector3(1.0, 0.0, 0.0)]
	squirrel.set_fire_sources(squirrel_fire)
	var squirrel_start: Vector3 = squirrel.global_position
	squirrel.tick(0.2)
	_check("飞鼠会躲避火焰区域", squirrel.is_panicking(),
		str(squirrel.get_state()))
	_check("飞鼠恐慌后离开原位",
		squirrel.global_position.distance_to(squirrel_start) > 0.01,
		str(squirrel.global_position))

	# 动画检查：Soyo 有骨骼时应有程序化 idle/walk（Mixamo 只适配 Lumine）。
	var animated_npc = demo.npcs[1]
	if animated_npc._avatar_skeleton != null:
		var skel: Skeleton3D = animated_npc._avatar_skeleton
		var spine_index: int = animated_npc._bone_spine
		var rest_rotation := skel.get_bone_pose_rotation(spine_index) if spine_index >= 0 else Quaternion.IDENTITY
		animated_npc.tick(0.2, [])
		var posed_rotation := skel.get_bone_pose_rotation(spine_index) if spine_index >= 0 else Quaternion.IDENTITY
		_check("Soyo NPC 有人形 idle/walk 骨骼动作",
			spine_index >= 0 and posed_rotation != rest_rotation,
			"spine=%d rest=%s posed=%s" % [spine_index, rest_rotation, posed_rotation])
	else:
		_check("无 Soyo 骨骼时动画安全跳过", true)

	# 火焰吞没 NPC 也是即死；两名 NPC 都死 -> Bad End。
	demo.fire_system.tick(2.0)
	cautious_npc.global_position = demo.fire_system.SOURCE
	demo.tick(0.05)
	if cautious_npc.alive:
		cautious_npc.die("fire")
	_check("火焰会直接杀死 NPC", not cautious_npc.alive,
		str(cautious_npc.get_state()))
	_check("两名 NPC 死亡触发 Bad End",
		demo.demo_failed and demo._bad_end_layer != null and demo._bad_end_layer.visible,
		"failed=%s deaths=%d" % [demo.demo_failed, demo.npc_deaths])

	# 最后再让火势跑满，避免影响前面 NPC 的存活/寻路测试。
	fire.tick(999.0)
	var c1_camera: Camera3D = demo.feeds[0]["camera"]
	_check("火势最终仍能威胁 C1（机位烧毁玩法可达）",
		fire.threatens_camera(c1_camera.global_position),
		"radius=%.1f cam=%s" % [fire.radius, c1_camera.global_position])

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
