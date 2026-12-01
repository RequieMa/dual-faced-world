extends SceneTree
## 火焰 20 秒、无面人 50 秒的出场时序。
const MAIN_SCENE := "res://scenes/main.tscn"
var _failures: Array[String] = []
var _checks := 0

func _initialize() -> void:
	var demo = (load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(demo)
	await process_frame
	_check("开局火焰未出现", not demo.fire_active and not demo.fire_system.visible)
	_check("开局无面人未出现", not demo.faceless_active and not demo.faceless_patrol.visible)
	demo.tick(19.9)
	_check("19.9 秒火焰仍未出现", not demo.fire_active)
	demo.tick(0.2)
	_check("20 秒火焰出现", demo.fire_active and demo.fire_system.visible)
	_check("20 秒无面人仍未出现", not demo.faceless_active and not demo.faceless_patrol.visible)
	demo.tick(29.8)
	_check("49.9 秒无面人仍未出现", not demo.faceless_active)
	demo.tick(0.2)
	_check("50 秒无面人出现", demo.faceless_active and demo.faceless_patrol.visible)
	demo.free()
	_report()

func _check(label: String, ok: bool) -> void:
	_checks += 1
	if ok:
		print("PASS  ", label)
	else:
		_failures.append(label)
		print("FAIL  ", label)

func _report() -> void:
	if _failures.is_empty():
		print("ROOM_SPAWN_DELAY_PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("ROOM_SPAWN_DELAY_FAIL (%d/%d)" % [_failures.size(), _checks])
		quit(1)
