extends SceneTree
## NPC 拿齐道具后从无面人房间门来玩家房汇合，解锁前门 -> Good End。
const MAIN_SCENE := "res://scenes/main.tscn"
var _failures: Array[String] = []
var _checks := 0

func _initialize() -> void:
	var demo = (load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(demo)
	await process_frame
	_check("玩家房不再直通舞台", demo.find_child("AccessCorridorFloor", true, false) == null)
	_check("无面人房门接到玩家房", demo.find_child("FacelessCorridorFloor", true, false) != null)
	_check("无面人起点在无面人房间",
		demo.faceless_patrol.global_position.distance_to(Vector3(5.75, 0.0, -11.5)) < 0.2,
		str(demo.faceless_patrol.global_position))
	demo._on_clue_collected("clue_a", Vector3(-7.8, 0.38, -19.0))
	demo._on_clue_collected("clue_b", Vector3(7.8, 0.38, -19.2))
	_check("拿到两个道具后开始汇合", demo.meet_started)
	# 真正走网格路径：舞台/后台 → 后台侧门 → 无面人房间 → 玩家房。
	for i in 300:
		demo.tick(0.1)
		if demo.meet_complete:
			break
	_check("NPC 沿无面人房间门实际走到玩家房汇合",
		demo.npcs.all(func(npc): return bool(npc.meet_arrived)),
		str(demo.npcs.map(func(npc): return npc.global_position)))
	_check("汇合后前门解锁并进入 Good End 条件",
		demo.meet_complete and demo.door_unlocked,
		"meet=%s door=%s" % [demo.meet_complete, demo.door_unlocked])
	demo.player.global_position = Vector3(0.0, 0.0, 6.9)
	demo.tick(0.1)
	_check("玩家带 NPC 从前门逃出", demo.demo_complete)
	demo.free()
	_report()

func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if ok:
		print("PASS  ", label)
	else:
		_failures.append(label + " " + detail)
		print("FAIL  ", label, "  ", detail)

func _report() -> void:
	if _failures.is_empty():
		print("ROOM_MEET_PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("ROOM_MEET_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		quit(1)
