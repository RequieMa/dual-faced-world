extends SceneTree
## 火焰蔓延不是圆形半径：2D 火线网格按风向/燃料各向异性推进。

const MAIN_SCENE := "res://scenes/main.tscn"

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	var demo = (ResourceLoader.load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(demo)
	await process_frame

	var fire = demo.fire_system
	var state: Dictionary = fire.get_state()
	_check("火场有 2D 蔓延网格", state.has("spread_grid") and state.has("wind"),
		str(state))
	_check("初始火源已点燃", int(state.get("spread_cells", 0)) >= 1, str(state))

	fire.tick(12.0)
	state = fire.get_state()
	var extent: Vector2 = state.get("spread_extent", Vector2.ZERO)
	_check("火焰会向空间蔓延", int(state.get("spread_cells", 0)) > 4, str(state))
	_check("蔓延形状不是固定圆半径", extent.x > 0.0 and extent.y > 0.0
		and not is_equal_approx(extent.x, extent.y),
		"extent=%s cells=%s" % [extent, state.get("spread_cells")])
	_check("顺风方向扩展更远", extent.x >= extent.y * 0.95, "extent=%s" % extent)

	var zone := fire.find_child("FireNoGoZone", true, false) as MeshInstance3D
	_check("不可移动区使用火线遮罩",
		zone != null and zone.material_override is ShaderMaterial
		and (zone.material_override as ShaderMaterial).get_shader_parameter("spread_mask") != null)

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
		print("FIRE_SPREAD_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("FIRE_SPREAD_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
