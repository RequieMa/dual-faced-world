extends Node
## 把 Mixamo/Lumine（Bip001）动作实时重定向到任意已映射的 humanoid 骨架。
##
## 结构：
##   HumanoidRig（隐藏源模型 + AnimationPlayer）
##     └─ 源 Skeleton3D：Bip001，播放 idle_standing / walk_forward
##   目标 Skeleton3D（Soyo 的 MMD 身体骨架）由 MMD_TO_HUMANOID 映射到同一组
##   SkeletonProfileHumanoid 槽位。
##
## 重定向公式与 Godot 的 RetargetModifier3D（非 global 模式）一致：
##   用源/目标各自的 rest 修正骨骼朝向，把源 pose 转到目标 rest 空间。
##   只重定向旋转：Mixamo 的 walk_forward 带 Hips 根位移（1.5s 前移约 0.6m），
##   NPC 的世界位置由 AI/CharacterBody3D 控制，套根位移会让人物相对身体滑动。

const MAP_SCRIPT := preload("res://scripts/room_demo/humanoid_bone_map.gd")
const SOURCE_SCENE := "res://external-assets/generated/lumine_humanoid_source.res"
const IDLE_ANIM := "idle_standing"
const WALK_ANIM := "walk_forward"
const REQUIRED_SLOTS := 18

var _source_model: Node3D = null
var _source_skeleton: Skeleton3D = null
var _source_player: AnimationPlayer = null
var _source_map: Dictionary = {}
var _target_skeleton: Skeleton3D = null
var _target_map: Dictionary = {}
var _slot_data: Array[Dictionary] = []
var _motion_ratio := 1.0
var _current_anim := ""
var _is_ready := false


## 同步加载隐藏的 Mixamo 源。资产缺失时返回 false，调用方回退程序化动作。
func setup() -> bool:
	# 离线抽取的纯骨架/动作源；不加载 Mixamo 的网格与 4K 贴图。
	if not ResourceLoader.exists(SOURCE_SCENE):
		return false
	var packed := ResourceLoader.load(SOURCE_SCENE) as PackedScene
	if packed == null:
		return false
	_source_model = packed.instantiate() as Node3D
	if _source_model == null:
		return false
	add_child(_source_model)
	_source_skeleton = _find_biggest_skeleton(_source_model)
	_source_player = _find_animation_player(_source_model)
	if _source_skeleton == null or _source_player == null:
		return false
	_source_map = MAP_SCRIPT.map_skeleton(_source_skeleton, MAP_SCRIPT.BIP001_TO_HUMANOID)
	if _source_map.is_empty():
		return false
	for anim_name in [IDLE_ANIM, WALK_ANIM, "run_forward"]:
		if _source_player.has_animation(anim_name):
			_source_player.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR
	# 源模型只提供骨架/动作，不渲染也不参与碰撞；动作由 drive() 手动推进。
	_source_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_source_player.play(IDLE_ANIM)
	_source_player.advance(0.0)
	_current_anim = IDLE_ANIM
	_source_model.visible = false
	return true


## 绑定 Soyo 身体骨架；成功后每帧由 NPC tick 调 drive()。
func bind_target(skeleton: Skeleton3D) -> bool:
	if not _is_source_ready() or skeleton == null:
		return false
	_target_skeleton = skeleton
	_target_map = MAP_SCRIPT.map_skeleton(_target_skeleton, MAP_SCRIPT.MMD_TO_HUMANOID)
	_slot_data.clear()
	_motion_ratio = 1.0
	if _source_skeleton.get_motion_scale() > 0.001:
		_motion_ratio = _target_skeleton.get_motion_scale() / _source_skeleton.get_motion_scale()

	var slots := MAP_SCRIPT.humanoid_slots()
	for slot in slots:
		if not _source_map.has(slot) or not _target_map.has(slot):
			continue
		var source_index := int(_source_map[slot])
		var target_index := int(_target_map[slot])
		var source_parent := _source_skeleton.get_bone_parent(source_index)
		var source_parent_rest := Transform3D.IDENTITY
		if source_parent >= 0:
			source_parent_rest = _source_skeleton.get_bone_global_rest(source_parent)
		var target_parent := _target_skeleton.get_bone_parent(target_index)
		var target_parent_rest := Transform3D.IDENTITY
		if target_parent >= 0:
			target_parent_rest = _target_skeleton.get_bone_global_rest(target_parent)

		var pre := source_parent_rest.basis
		var post := _source_skeleton.get_bone_rest(source_index).basis.inverse() \
			* source_parent_rest.basis.inverse()
		pre = target_parent_rest.basis.inverse() * pre
		post = post * target_parent_rest.basis \
			* _target_skeleton.get_bone_rest(target_index).basis

		_slot_data.append({
			"slot": slot,
			"source": source_index,
			"target": target_index,
			"pre": pre,
			"post": post,
			"source_rest_origin": _source_skeleton.get_bone_rest(source_index).origin,
			"target_rest_origin": _target_skeleton.get_bone_rest(target_index).origin,
			"is_hips": slot == "Hips",
		})
	_is_ready = _slot_data.size() >= REQUIRED_SLOTS
	return _is_ready


func is_bound() -> bool:
	return _is_ready and _target_skeleton != null and _slot_data.size() >= REQUIRED_SLOTS


func drive(anim_name: String, delta: float, speed_scale: float = 1.0) -> void:
	if not is_bound():
		return
	if anim_name != _current_anim and _source_player.has_animation(anim_name):
		_source_player.play(anim_name)
		_current_anim = anim_name
	if delta > 0.0 and _source_player != null:
		_source_player.advance(delta * maxf(speed_scale, 0.0))
	_apply_pose()


func get_debug_state() -> Dictionary:
	return {
		"ready": _is_ready,
		"source_bones": _source_skeleton.get_bone_count() if _source_skeleton != null else 0,
		"target_bones": _target_skeleton.get_bone_count() if _target_skeleton != null else 0,
		"slots": _slot_data.size(),
		"anim": _current_anim,
	}


func _apply_pose() -> void:
	for data in _slot_data:
		var pre_basis: Basis = data["pre"]
		var post_basis: Basis = data["post"]
		var source_rest_origin: Vector3 = data["source_rest_origin"]
		var target_rest_origin: Vector3 = data["target_rest_origin"]
		var extracted := _source_skeleton.get_bone_pose(int(data["source"]))
		extracted.basis = pre_basis * extracted.basis * post_basis
		var target_index := int(data["target"])
		var rotation := extracted.basis.get_rotation_quaternion().normalized()
		var fix_deg := float(MAP_SCRIPT.HUMANOID_ROTATION_FIX_DEG.get(String(data["slot"]), 0.0))
		if absf(fix_deg) > 0.001:
			rotation = rotation * Quaternion(Vector3.UP, deg_to_rad(fix_deg))
		_target_skeleton.set_bone_pose_rotation(target_index, rotation)


func _is_source_ready() -> bool:
	return _source_skeleton != null and _source_player != null and not _source_map.is_empty()


func _find_biggest_skeleton(root: Node) -> Skeleton3D:
	var best: Skeleton3D = null
	var best_bones := 0
	for node in root.find_children("*", "Skeleton3D", true, false):
		var candidate := node as Skeleton3D
		if candidate.get_bone_count() > best_bones:
			best = candidate
			best_bones = candidate.get_bone_count()
	return best


func _find_animation_player(root: Node) -> AnimationPlayer:
	if root is AnimationPlayer:
		return root as AnimationPlayer
	for child in root.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null
