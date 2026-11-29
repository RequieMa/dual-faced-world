extends SceneTree
## GPU compute 火焰 demo 的资产/场景门禁（不依赖 GPU 渲染）。

const FILES := [
	"res://scenes/demo_fire_compute.tscn",
	"res://scenes/demo_fire_compute2.tscn",
	"res://shaders/fire_sim.glsl",
	"res://shaders/fire_correct.glsl",
	"res://shaders/fire_div.glsl",
	"res://shaders/fire_pressure.glsl",
	"res://shaders/fire_project.glsl",
	"res://shaders/fire_s2.glsl",
	"res://shaders/fire_restrict.glsl",
	"res://shaders/fire_prolong.glsl",
	"res://shaders/fire_compute_volume.gdshader",
	"res://shaders/fire_wood.gdshader",
	"res://shaders/fire_rock.gdshader",
]

func _initialize() -> void:
	var missing: Array[String] = []
	for path in FILES:
		if not FileAccess.file_exists(path):
			missing.append(path)
	if not missing.is_empty():
		for path in missing:
			printerr("[FAIL] missing ", path)
		quit(1)
		return
	print("[PASS] GPU compute fire assets")
	quit(0)
