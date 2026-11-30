extends SceneTree
## 主场景 StageFire 使用离线烘焙的 flipbook 火焰；玩法层保持不变。
##
## 烘焙产物在 external-assets/generated/（不入库）。本测试同时覆盖：
## - 有产物：BakedFireRoot + 3 层 billboard + 8 个动态火光；
## - 无产物（CI/干净 clone）：回退旧视觉，玩法仍然可用，不崩。

const MAIN_SCENE := "res://scenes/main.tscn"
const BAKED_SCRIPT := "res://scripts/room_demo/fire_baked_system.gd"
const LEGACY_SCRIPT := "res://scripts/room_demo/fire_system.gd"
const FLIPBOOK_SHADER := "res://shaders/fire_flipbook.gdshader"
const FLIPBOOK_TEXTURE := "res://external-assets/generated/fire_flipbook.png"
const LIGHT_DATA := "res://external-assets/generated/fire_flipbook.json"
const BAKER := "res://tools/bake_fire_flipbook.gd"

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	_check("flipbook 火焰系统脚本存在", ResourceLoader.exists(BAKED_SCRIPT))
	_check("flipbook shader 存在", ResourceLoader.exists(FLIPBOOK_SHADER))
	_check("离线烘焙器存在", ResourceLoader.exists(BAKER))
	_check("旧火焰实现仍保留给 demo_fire", ResourceLoader.exists(LEGACY_SCRIPT))

	var demo = (ResourceLoader.load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(demo)
	await process_frame

	var fire = demo.fire_system
	_check("StageFire 不空", fire != null)
	_check("StageFire 使用 flipbook 火焰系统",
		fire != null and fire.get_script().resource_path == BAKED_SCRIPT,
		"" if fire == null else String(fire.get_script().resource_path))

	var has_asset := FileAccess.file_exists(FLIPBOOK_TEXTURE) and FileAccess.file_exists(LIGHT_DATA)
	if has_asset:
		var card_root := fire.find_child("BakedFireCards", true, false) as Node3D
		_check("有产物时存在 BakedFireCards", card_root != null)
		var cards: Array[Node] = fire.find_children("BakedFireCard_*", "MeshInstance3D", true, false)
		_check("火片池已创建", cards.size() == 32, "cards=%d" % cards.size())
		var visible_cards := cards.filter(func(node): return node.visible)
		_check("火片按红色火线可见", visible_cards.size() > 0,
			"visible=%d" % visible_cards.size())
		var all_flipbook := true
		for node in visible_cards:
			var material := (node as MeshInstance3D).material_override as ShaderMaterial
			if material == null or material.shader == null \
					or material.shader.resource_path != FLIPBOOK_SHADER:
				all_flipbook = false
		_check("火片使用 flipbook shader", all_flipbook)
		_check("烘焙火焰已启用", bool(fire.get_state().get("baked_ready", false)),
			str(fire.get_state()))
		var lights: Array[Node] = fire.find_children("FireLight_*", "OmniLight3D", true, false)
		_check("有 8 个动态火光", lights.size() == 8, "count=%d" % lights.size())
		_check("动态火光不投影", lights.all(func(light): return not (light as OmniLight3D).shadow_enabled))
		_check("旧 billboard 火舌已移除", fire._flames.is_empty())
	else:
		_check("无产物时回退旧视觉", not bool(fire.get_state().get("baked_ready", true)),
			str(fire.get_state()))
		_check("回退时仍有可见旧体积火",
			fire.find_child("FireVolume", true, false) != null)

	# 玩法回归：2D 火线、灼烧判定、飞鼠火源点都不能因为换视觉而丢。
	fire.tick(12.0)
	var state: Dictionary = fire.get_state()
	_check("火焰仍在蔓延", int(state.get("spread_cells", 0)) > 4, str(state))
	_check("火焰仍能判定灼烧点", fire.threatens_point(fire.SOURCE + Vector3(0, 0.2, 0)))
	_check("火焰仍给飞鼠提供火源点", fire.get_fire_points().size() > 0,
		"points=%d" % fire.get_fire_points().size())
	_check("火焰仍会随时间扩张", float(state.get("radius", 0.0)) > fire.FIRE_START_RADIUS,
		str(state))
	if has_asset:
		var live_cards: Array[Node] = fire.find_children("BakedFireCard_*", "MeshInstance3D", true, false)
		var live_visible := live_cards.filter(func(node): return node.visible)
		_check("火片数量随火线增长", live_visible.size() >= 8,
			"visible=%d" % live_visible.size())
		var min_x := INF
		var max_x := -INF
		var min_z := INF
		var max_z := -INF
		var all_on_fire := true
		for node in live_visible:
			var point: Vector3 = (node as Node3D).global_position
			min_x = minf(min_x, point.x)
			max_x = maxf(max_x, point.x)
			min_z = minf(min_z, point.z)
			max_z = maxf(max_z, point.z)
			if not fire._burning_near_world(point + Vector3(0, 0.2, 0)):
				all_on_fire = false
		_check("每张火片都落在红色火线格上", all_on_fire)
		var card_extent := Vector2(max_x - min_x, max_z - min_z)
		var spread_extent: Vector2 = state.get("spread_extent", Vector2.ZERO)
		_check("火片范围跟随红色火线", card_extent.x >= spread_extent.x * 0.5
			and card_extent.y >= spread_extent.y * 0.5,
			"cards=%s spread=%s" % [card_extent, spread_extent])
	_check("焦痕/禁区保留",
		fire.find_child("FireScorch", true, false) != null
		and fire.find_child("FireNoGoZone", true, false) != null)
	_check("火焰音频保留", fire._audio != null)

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
		print("STAGE_FIRE_BAKED_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("STAGE_FIRE_BAKED_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
