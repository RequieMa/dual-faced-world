extends SceneTree
## 场景尺度：参考真实舞台/人体比例，舞台必须比旧版更大、更高。

const MAIN_SCENE := "res://scenes/main.tscn"

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	var packed := ResourceLoader.load(MAIN_SCENE) as PackedScene
	var demo = packed.instantiate()
	root.add_child(demo)
	await process_frame

	var stage := demo.find_child("RoomAFloor", true, false) as MeshInstance3D
	var stage_mesh := stage.mesh as BoxMesh if stage != null else null
	_check("舞台地面 ≥ 18m × 17m",
		stage_mesh != null and stage_mesh.size.x >= 18.0 and stage_mesh.size.z >= 17.0,
		"" if stage_mesh == null else str(stage_mesh.size))
	var ceiling := demo.find_child("RoomACeiling", true, false) as MeshInstance3D
	var ceiling_mesh := ceiling.mesh as BoxMesh if ceiling != null else null
	var stage_net_height := 0.0
	if ceiling != null and ceiling_mesh != null:
		stage_net_height = ceiling.position.y - ceiling_mesh.size.y * 0.5
	_check("舞台净高 ≥ 6m（真实舞台高空间）", stage_net_height >= 6.0,
		"height=%.2f" % stage_net_height)
	var backstage := demo.find_child("RoomBFloor", true, false) as MeshInstance3D
	var backstage_mesh := backstage.mesh as BoxMesh if backstage != null else null
	_check("后台地面 ≥ 14m × 11m",
		backstage_mesh != null and backstage_mesh.size.x >= 14.0 and backstage_mesh.size.z >= 11.0,
		"" if backstage_mesh == null else str(backstage_mesh.size))
	var platform := demo.find_child("StagePlatform", true, false) as MeshInstance3D
	var platform_mesh := platform.mesh as BoxMesh if platform != null else null
	_check("舞台地台 ≥ 14m × 10m",
		platform_mesh != null and platform_mesh.size.x >= 14.0 and platform_mesh.size.z >= 10.0,
		"" if platform_mesh == null else str(platform_mesh.size))

	var player: Node = demo.player
	var body_capsule := player.get("_body_mesh").mesh as CapsuleMesh
	var human_height := body_capsule.height if body_capsule != null else 0.0
	_check("玩家胶囊接近 1.7m 人体", human_height >= 1.4 and human_height <= 1.8,
		"capsule=%.2f" % human_height)
	var door := demo.find_child("DoorMesh", true, false) as MeshInstance3D
	var door_mesh := door.mesh as BoxMesh if door != null else null
	_check("门高至少 2.1m，符合人体尺度",
		door_mesh != null and door_mesh.size.y >= 2.1,
		"" if door_mesh == null else str(door_mesh.size))

	_check("舞台机位抬高到新净高内", demo.feeds[0]["camera"].global_position.y >= 4.5,
		str(demo.feeds[0]["camera"].global_position))
	_check("舞台有顶部桁架", demo.find_child("StageTruss", true, false) != null)
	_check("舞台有三盏面光", demo.find_child("StageSpot0", true, false) != null
		and demo.find_child("StageSpot1", true, false) != null
		and demo.find_child("StageSpot2", true, false) != null)
	_check("C3 机位不穿后台顶", demo.feeds[2]["camera"].global_position.y < 3.05,
		str(demo.feeds[2]["camera"].global_position))
	_check("C4 机位不穿侧门顶/后墙",
		demo.feeds[3]["camera"].global_position.y < 3.05
		and demo.feeds[3]["camera"].global_position.z > -12.9,
		str(demo.feeds[3]["camera"].global_position))
	var zone := demo.fire_system.find_child("FireNoGoZone", true, false) as MeshInstance3D
	_check("火焰不可移动区有红色标记",
		zone != null and zone.material_override is ShaderMaterial)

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
		print("ROOM_SCALE_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("ROOM_SCALE_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
