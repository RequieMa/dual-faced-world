extends SceneTree
## 离线把 Mixamo/Lumine 的完整 GLB 剥成只含 Skeleton3D + AnimationPlayer 的
## humanoid 源场景，避免运行时加载 10MB 网格/贴图。
##
## 运行：
##   godot --headless --path . --script tools/extract_humanoid_source.gd

const SRC := "res://external-assets/animations/lumine_mixamo_animations.glb"
const DST := "res://external-assets/generated/lumine_humanoid_source.res"


func _initialize() -> void:
	if not FileAccess.file_exists(SRC):
		push_error("missing %s" % SRC)
		quit(1)
		return
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(ProjectSettings.globalize_path(SRC), state)
	if err != OK:
		push_error("GLB load failed: %s" % err)
		quit(1)
		return
	var root := doc.generate_scene(state) as Node3D
	if root == null:
		push_error("generate_scene failed")
		quit(1)
		return

	# 只保留骨架和 AnimationPlayer；网格、材质、贴图全部从打包场景里移除。
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	for mesh in meshes:
		var parent := mesh.get_parent()
		if parent != null:
			parent.remove_child(mesh)
		mesh.free()
	var skeleton := _find_biggest_skeleton(root)
	var player := _find_animation_player(root)
	# 只保留 room demo 需要的 3 个动作，避免加载 36 个 Mixamo 动作。
	if player != null:
		var keep := ["idle_standing", "walk_forward", "run_forward"]
		var lib := AnimationLibrary.new()
		for action in keep:
			if player.has_animation(action):
				lib.add_animation(action, player.get_animation(action))
		if player.has_animation_library(""):
			player.remove_animation_library("")
		player.add_animation_library("", lib)
	if skeleton == null or player == null:
		push_error("source skeleton/animation player not found")
		quit(1)
		return
	var packed := PackedScene.new()
	err = packed.pack(root)
	if err != OK:
		push_error("pack failed: %s" % err)
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DST.get_base_dir()))
	err = ResourceSaver.save(packed, DST)
	if err != OK:
		push_error("save failed: %s" % err)
		quit(1)
		return
	print("saved ", DST, " skeleton=", skeleton.get_bone_count(),
		" anims=", player.get_animation_list())
	quit(0)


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
		return root
	for child in root.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null
