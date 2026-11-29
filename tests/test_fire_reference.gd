extends SceneTree
## 程序化火焰参考复刻（procedural-fire -> Godot）的资产/物理契约门禁。
## 不依赖 GPU：只验证纯函数（黑体谱/LUT、营火布局）、求解器标定常数与 shader 契约；
## 运行时行为由 scenes/demo_fire_reference.tscn 承担，截图与 Q/soot 读数见 docs/FIRE_PARITY.md。

const FireColor = preload("res://scripts/fire/fire_color.gd")
const FireLayout = preload("res://scripts/fire/fire_layout.gd")
const FireSim = preload("res://scripts/fire/fire_sim.gd")

const COMPUTE_SHADERS := [
	"geo", "adv1", "adv2", "curl", "forces", "div", "smooth", "restrict",
	"prolong", "project", "lights", "sharpen", "noise_gen", "curl_gen", "stats", "profile", "sparks", "downsample",
]
const RENDER_SHADERS := [
	"fire_volume.gdshader", "fire_surface.gdshader", "fire_spark.gdshader", "fire_slice.gdshader",
	"fire_ember.gdshader", "fire_camera.gdshader", "fire_particle.gdshader",
]

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	_check_assets()
	_check_old_port_removed()
	_check_blackbody()
	_check_layout()
	_check_calibration()
	_check_shader_contract()
	_check_api()
	_report()


func _check_assets() -> void:
	_check("复刻场景存在", ResourceLoader.exists("res://scenes/demo_fire_reference.tscn"))
	_check("程序化篝火音频脚本存在", FileAccess.file_exists("res://scripts/audio/fire_audio.gd"))
	_check("复刻 demo 脚本存在", FileAccess.file_exists("res://scripts/demos/fire_reference_demo.gd"))
	_check("求解器脚本存在", FileAccess.file_exists("res://scripts/fire/fire_sim.gd"))
	for name in COMPUTE_SHADERS:
		_check("compute shader %s 存在" % name, FileAccess.file_exists("res://shaders/fire/%s.glsl" % name))
	for name in RENDER_SHADERS:
		_check("render shader %s 存在" % name, FileAccess.file_exists("res://shaders/fire/%s" % name))


func _check_old_port_removed() -> void:
	_check("旧 v1 demo 已移除", not FileAccess.file_exists("res://scenes/demo_fire_compute.tscn"))
	_check("旧 v2 demo 已移除", not FileAccess.file_exists("res://scenes/demo_fire_compute2.tscn"))
	_check("旧单体 sim shader 已移除", not FileAccess.file_exists("res://shaders/fire_sim.glsl"))
	_check("旧 volume shader 已移除", not FileAccess.file_exists("res://shaders/fire_compute_volume.gdshader"))


func _check_blackbody() -> void:
	var n := 128
	var img: Image = FireColor.blackbody_lut(n, 400.0, 3000.0, 5000.0)
	_check("黑体 LUT 尺寸", img.get_width() == n and img.get_height() == 2)
	var lum := func(t: float) -> float:
		var x := int(round((t - 400.0) / 2600.0 * float(n - 1)))
		return img.get_pixel(x, 0).a
	_check("可见亮度随温度单调增加（1500K > 1200K > 1000K）",
		lum.call(1500.0) > lum.call(1200.0) and lum.call(1200.0) > lum.call(1000.0),
		"%f %f %f" % [lum.call(1000.0), lum.call(1200.0), lum.call(1500.0)])
	var x1500 := int(round((1500.0 - 400.0) / 2600.0 * float(n - 1)))
	var c1500 := img.get_pixel(x1500, 0)
	_check("1500K 黑体为暖橙（R > G > B）", c1500.r > c1500.g and c1500.g > c1500.b,
		str(c1500))
	var x1000 := int(round((1000.0 - 400.0) / 2600.0 * float(n - 1)))
	_check("1000K 相对 1500K 很暗", img.get_pixel(x1000, 0).r < 0.1 * c1500.r,
		"%f vs %f" % [img.get_pixel(x1000, 0).r, c1500.r])
	# 碳烟行（λ^-1.39）比黑体略蓝：1500K 时 B/R 更大
	_check("碳烟光谱比黑体偏蓝", img.get_pixel(x1500, 1).b / maxf(img.get_pixel(x1500, 1).r, 1e-6)
		>= img.get_pixel(x1500, 0).b / maxf(c1500.r, 1e-6))
	var xyz := FireColor.blackbody_xyz(1500.0)
	var no_wb: Vector3 = FireColor.white_balance(xyz, 0.0)
	var wb: Vector3 = FireColor.white_balance(xyz, 5000.0)
	_check("5000K 白平衡把 1500K 的蓝通道往上拉", wb.z > no_wb.z, "%f vs %f" % [no_wb.z, wb.z])
	_check("1500K 可见光内 Planck 谱随波长变长而上升（550nm > 450nm）",
		FireColor.planck(550.0, 1500.0) > FireColor.planck(450.0, 1500.0))


func _check_layout() -> void:
	var a := FireLayout.build(7)
	var b := FireLayout.build(7)
	_check("营火布局可复现（同 seed 同一根原木）",
		a["logs"][0]["a"] == b["logs"][0]["a"] and a["logs"][0]["b"] == b["logs"][0]["b"])
	_check("原木数量 8（2 底木 + 5 架木 + 1 炭块）", a["logs"].size() == 8, str(a["logs"].size()))
	_check("石圈 14 块", a["stones"].size() == 14, str(a["stones"].size()))
	_check("煤床半径 0.325m", is_equal_approx(float(a["bed_radius"]), 0.325))
	var classes := [0, 0, 0]
	for log in a["logs"]:
		var cls: int = FireLayout.log_class(log["a"], log["b"], log["r"])
		classes[cls] += 1
	_check("形态分类：2 圆木 / 5 劈柴 / 1 炭块", classes == [2, 5, 1], str(classes))
	var out_of_bounds := 0
	for stone in a["stones"]:
		if not FireLayout.stone_within_bounds(stone):
			out_of_bounds += 1
	_check("所有石头都在 shader 假定的石圈范围/高度内", out_of_bounds == 0, str(out_of_bounds))
	var packed: PackedFloat32Array = FireLayout.pack_logs(a["logs"])
	_check("原木打包为 16 x 8 floats", packed.size() == 128)
	var packed_stones: PackedFloat32Array = FireLayout.pack_stones(a["stones"])
	_check("石头打包为 16 x 8 floats", packed_stones.size() == 128)


func _check_calibration() -> void:
	var d: Dictionary = FireSim.DEFAULTS
	for key in ["fuelSrc", "bedFuel", "ignT", "kMix", "rs", "heatOut", "expansion",
			"sootForm", "sootOx", "radCool", "buoyancy", "vortEps", "turbAmp", "visc", "lamAge"]:
		_check("求解器标定项 %s 存在" % key, d.has(key))
	_check("化学计量比 rs = 4.7", is_equal_approx(float(d["rs"]), 4.7))
	_check("放热 heatOut = 7700 K/单位燃料", is_equal_approx(float(d["heatOut"]), 7700.0))
	_check("浮力系数 = βg·1000/T∞ = 26.8", is_equal_approx(float(d["buoyancy"]), 26.8))
	_check("点火温度 550K", is_equal_approx(float(d["ignT"]), 550.0))
	_check("混合速率 kMix = 30/s", is_equal_approx(float(d["kMix"]), 30.0))
	_check("膨胀系数 0.7", is_equal_approx(float(d["expansion"]), 0.7))


func _check_shader_contract() -> void:
	var forces := FileAccess.get_file_as_string("res://shaders/fire/forces.glsl")
	_check("forces 含年龄门控碳烟（15-50ms）", forces.contains("smoothstep(0.015, 0.05, ageF)"))
	_check("forces 含碳烟氧化项", forces.contains("0.25 + o"))
	_check("forces 含涡量约束与 curl 噪声", forces.contains("vortT") and forces.contains("curlT"))
	var adv2 := FileAccess.get_file_as_string("res://shaders/fire/adv2.glsl")
	_check("adv2 含 Selle min/max 限幅", adv2.contains("Selle"))
	var smooth_shader := FileAccess.get_file_as_string("res://shaders/fire/smooth.glsl")
	_check("压力平滑含 Dirichlet/Neumann 边界",
		smooth_shader.contains("Neumann") and smooth_shader.contains("Dirichlet"))
	var lights_shader := FileAccess.get_file_as_string("res://shaders/fire/lights.glsl")
	_check("火光提取含时间滤波状态", lights_shader.contains("lstate"))
	var vol := FileAccess.get_file_as_string("res://shaders/fire/fire_volume.gdshader")
	_check("体积渲染含 8 点 B 样条重建", vol.contains("sample_cubic"))
	_check("体积渲染用碳烟黑体行", vol.contains("bb_row(T, 1)"))
	_check("体积渲染含蓝色化学发光项", vol.contains("0.15, 0.3, 1.0"))
	var surf := FileAccess.get_file_as_string("res://shaders/fire/fire_surface.gdshader")
	_check("场景材质含龟裂裂纹场", surf.contains("crack_field"))
	_check("体积渲染含热浪折射", vol.contains("haze") and vol.contains("bg_uv"))
	_check("场景材质含地面反弹光", surf.contains("bounce"))
	_check("场景材质含接触 AO 近似", surf.contains("contact AO"))
	_check("场景材质含碳烟软阴影", surf.contains("fire_occlusion"))
	var demo := FileAccess.get_file_as_string("res://scripts/demos/fire_reference_demo.gd")
	_check("石圈使用噪声位移的自建网格", demo.contains("_rock_mesh"))


func _check_api() -> void:
	var sim: RefCounted = FireSim.new()
	for method in ["initialize", "prepare", "step", "reset", "compute_stats", "compute_profile",
			"state_texture", "sharp_state_texture", "s2_texture", "curl_texture",
			"blackbody_texture", "spark_texture", "burst_sparks", "velocity_at", "velocity_texture", "lights", "set_params"]:
		_check("求解器 API %s" % method, sim.has_method(method))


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
		print("FIRE_REFERENCE_TEST_PASS (%d checks)" % _checks)
		quit(0)
	else:
		printerr("FIRE_REFERENCE_TEST_FAIL (%d/%d failed)" % [_failures.size(), _checks])
		for failure in _failures:
			printerr("  - ", failure)
		quit(1)
