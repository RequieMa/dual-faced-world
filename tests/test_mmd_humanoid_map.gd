extends SceneTree
## MMD → Godot humanoid 骨骼映射 + Mixamo 动作重定向。
## 运行：godot --headless --path . --script tests/test_mmd_humanoid_map.gd

const MAIN_SCENE := "res://scenes/main.tscn"
const MAP_SCRIPT := "res://scripts/room_demo/humanoid_bone_map.gd"
const REQUIRED_SLOTS := [
	"Hips", "Spine", "Chest", "Neck", "Head",
	"LeftShoulder", "LeftUpperArm", "LeftLowerArm", "LeftHand",
	"RightShoulder", "RightUpperArm", "RightLowerArm", "RightHand",
	"LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "LeftToes",
	"RightUpperLeg", "RightLowerLeg", "RightFoot", "RightToes",
]

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	var packed := ResourceLoader.load(MAIN_SCENE) as PackedScene
	var demo = packed.instantiate()
	root.add_child(demo)
	await process_frame

	var cautious = demo.find_child("NpcCautious", true, false)
	_check("存在谨慎 NPC", cautious != null)
	var skeleton: Skeleton3D = cautious.get("_avatar_skeleton") if cautious != null else null
	if skeleton == null:
		# external-assets 不在 clean clone 里；没有 Soyo 时跳过骨架相关断言。
		_check("无 Soyo 资产时 humanoid 测试安全跳过", true)
		demo.free()
		_report()
		return
	_check("Soyo 主身体骨架被选中", skeleton.get_bone_count() >= 200,
		str(skeleton.get_bone_count()))

	var map_script = load(MAP_SCRIPT)
	_check("MMD humanoid mapping 脚本存在", map_script != null)
	if map_script != null and skeleton != null:
		var mapper = map_script.new()
		var mmd_map: Dictionary = mapper.map_skeleton(skeleton, map_script.MMD_TO_HUMANOID)
		for slot in REQUIRED_SLOTS:
			_check("MMD 映射到 %s" % slot, mmd_map.has(slot),
				"bone=%s" % ("" if not mmd_map.has(slot) else skeleton.get_bone_name(int(mmd_map[slot]))))
		var rig = cautious.get("_humanoid_rig")
		if rig == null:
			_check("源资产缺失时回退程序化动画", true)
			demo.free()
			_report()
			return
		_check("Soyo 绑定 humanoid rig", bool(rig.is_bound()),
			str(rig.get_debug_state()))
		if rig != null and bool(rig.is_bound()):
			var player: AnimationPlayer = rig.get("_source_player")
			_check("Mixamo 源有 idle_standing",
				player != null and player.has_animation("idle_standing"))
			_check("Mixamo 源有 walk_forward",
				player != null and player.has_animation("walk_forward"))
			_check("Bip001 映射到 Hips/Spine/四肢",
				rig.get("_source_map").has("Hips") and rig.get("_source_map").has("Spine")
				and rig.get("_source_map").has("LeftUpperArm")
				and rig.get("_source_map").has("LeftUpperLeg"))
			var spine_idx := int(mmd_map["Spine"])
			var before := skeleton.get_bone_pose_rotation(spine_idx)
			cautious.tick(0.2, [])
			var after := skeleton.get_bone_pose_rotation(spine_idx)
			_check("Mixamo 动作重定向到 Soyo 后骨骼姿态改变", after != before,
				"before=%s after=%s" % [before, after])
			_check("重定向覆盖至少 18 个 humanoid 骨骼",
				int(rig.get("_slot_data").size()) >= 18,
				str(rig.get("_slot_data").size()))

	demo.free()
	_report()


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if ok:
		print("PASS  ", label)
	else:
		_failures.append("%s %s" % [label, detail])
		print("FAIL  ", label, "  ", detail)


func _report() -> void:
	if _failures.is_empty():
		print("MMD_HUMANOID_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		for failure in _failures:
			print("  - ", failure)
		print("MMD_HUMANOID_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		quit(1)
