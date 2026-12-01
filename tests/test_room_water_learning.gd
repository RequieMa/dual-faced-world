extends SceneTree
## NPC 记住水桶/被子，冲火前找水打湿；玩家提示后学习水+被子组合。
const MAIN_SCENE := "res://scenes/main.tscn"
var _failures: Array[String] = []
var _checks := 0

func _initialize() -> void:
	var demo = (load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(demo)
	await process_frame
	var npc = demo.npcs[1]
	npc.global_position = Vector3(1.4, 0.0, -16.4)
	demo._update_npc_hazard_knowledge()
	_check("NPC 遇到水桶会记住", npc.known_water.size() > 0,
		str(npc.get_state()))
	npc.global_position = Vector3(8.2, 0.0, -20.2)
	demo._update_npc_hazard_knowledge()
	_check("NPC 遇到被子会记住", npc.known_blankets.size() > 0,
		str(npc.get_state()))
	npc.learn_wet_blanket_recipe()
	_check("NPC 学会水+被子配方", npc.knows_blanket_combo)
	npc.global_position = Vector3(1.4, 0.0, -16.4)
	npc.request_fire_cross(Vector3(0.0, 0.0, -18.0))
	npc.tick(0.1, [])
	_check("冲火前先在水桶打湿 5 秒", npc.wet_time >= 4.9,
		str(npc.get_state()))
	npc.global_position = Vector3(8.2, 0.0, -20.2)
	npc.tick(0.1, [])
	_check("学会配方后打湿被子，防火 30 秒", npc.wet_time >= 29.0,
		str(npc.get_state()))
	var player = demo.player
	player.global_position = Vector3(-6.4, 0.0, -2.2)
	player.fire_protection_time = 0.0
	demo._try_hazard_interaction()
	_check("水桶不再打湿玩家", player.fire_protection_time < 0.01,
		"time=%.1f" % player.fire_protection_time)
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
		print("ROOM_WATER_LEARNING_PASS (%d checks)" % _checks)
		quit(0)
	else:
		print("ROOM_WATER_LEARNING_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		quit(1)
