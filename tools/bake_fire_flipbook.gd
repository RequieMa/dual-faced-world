extends SceneTree
## 离线烘焙火焰 flipbook：跑参考 GPU 求解器 + 体积 raymarch，把最终 LDR 画面
## 逐帧写进 8×8 图集，同时把每帧的 8 个提取火光写成 JSON。
##
## 用法：
##   godot --path . --script tools/bake_fire_flipbook.gd
##
## 产物（默认，不入库）：
##   external-assets/generated/fire_flipbook.png
##   external-assets/generated/fire_flipbook.json
##
## 参数（可选）：
##   --out=res://path/fire_flipbook.png
##   --frames=64 --size=256 --cols=8

const FireSimScript := preload("res://scripts/fire/fire_sim.gd")
const FireLayoutScript := preload("res://scripts/fire/fire_layout.gd")
const VOLUME_SHADER := preload("res://shaders/fire/fire_volume.gdshader")
const CAMERA_SHADER := preload("res://shaders/fire/fire_camera.gdshader")

const FRAME_SIZE := 256
const COLS := 8
const ROWS := 8
const FRAME_COUNT := 64
const SIM_DT := 1.0 / 90.0
const STEPS_PER_FRAME := 3      # 90Hz 求解器 → 30fps 图集
const WARMUP_STEPS := 720       # 先烧 8 秒，确保每一帧都是成熟火焰
const OUTPUT_PNG := "res://external-assets/generated/fire_flipbook.png"
const OUTPUT_JSON := "res://external-assets/generated/fire_flipbook.json"

var _out_png := OUTPUT_PNG
var _out_json := OUTPUT_JSON
var _frame_size := FRAME_SIZE
var _frame_count := FRAME_COUNT
var _cols := COLS
var _rows := ROWS

var _sim
var _volume_material: ShaderMaterial
var _volume: MeshInstance3D
var _sub: SubViewport
var _post_sub: SubViewport
var _camera: Camera3D
var _light_pos := PackedVector4Array()
var _light_col := PackedVector4Array()


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		var a := String(arg)
		if a.begins_with("--out="):
			_out_png = a.substr(6)
			_out_json = _out_png.get_basename() + ".json"
		elif a.begins_with("--frames="):
			_frame_count = int(a.substr(9))
		elif a.begins_with("--size="):
			_frame_size = int(a.substr(7))
		elif a.begins_with("--cols="):
			_cols = int(a.substr(7))
	root.size = Vector2i(_frame_size, _frame_size)
	DisplayServer.window_set_size(Vector2i(_frame_size, _frame_size))
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true)
	DisplayServer.window_move_to_foreground()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.set_default_clear_color(Color.BLACK)
	print("BAKE start size=%d frames=%d grid=%dx%d" % [_frame_size, _frame_count, _cols, _rows])
	_bake()


func _bake() -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		printerr("BAKE_FAIL: 需要真实渲染器（Forward+/Vulkan），不要用 --headless")
		quit(1)
		return

	var layout := FireLayoutScript.build(7)
	_sim = FireSimScript.new()
	_sim.res = Vector3i(96, 144, 96)
	_sim.size = Vector3(1.2, 1.8, 1.2)
	_sim.vcycles = 2
	if not _sim.initialize(rd, FireLayoutScript.pack_logs(layout["logs"]), 0):
		printerr("BAKE_FAIL: 求解器初始化失败")
		quit(1)
		return
	_sim.set_params({
		"intensity": 0.65, "smolder": 0.05, "buoyancy": 40.0,
		"sootForm": 28.0, "turbAmp": 1.1, "vortEps": 9.0,
	})
	_sim.prepare()
	_build_bake_view()
	print("BAKE warmup %d steps..." % WARMUP_STEPS)
	for i in WARMUP_STEPS:
		_sim.step(SIM_DT)
	print("BAKE warmup done t=%.2fs" % _sim.time)

	var cell_w := _frame_size
	var cell_h := _frame_size
	var atlas := Image.create_empty(_cols * cell_w, _rows * cell_h, false, Image.FORMAT_RGBA8)
	atlas.fill(Color(0, 0, 0, 1))
	var light_frames: Array = []
	var saved_size := Vector2i.ZERO

	for frame in _frame_count:
		for step in STEPS_PER_FRAME:
			_sim.step(SIM_DT)
		_update_uniforms()
		await RenderingServer.frame_post_draw
		var image := _post_sub.get_texture().get_image()
		if image == null:
			printerr("BAKE_FAIL: 拿不到 viewport 图像")
			quit(1)
			return
		if saved_size == Vector2i.ZERO:
			saved_size = image.get_size()
			cell_w = saved_size.x
			cell_h = saved_size.y
			if cell_w != _frame_size or cell_h != _frame_size:
				atlas = Image.create_empty(_cols * cell_w, _rows * cell_h, false, Image.FORMAT_RGBA8)
				atlas.fill(Color(0, 0, 0, 1))
				print("BAKE actual window size=", saved_size)
		image.convert(Image.FORMAT_RGBA8)
		var col := frame % _cols
		var row := int(floor(float(frame) / float(_cols)))
		atlas.blit_rect(image, Rect2i(0, 0, cell_w, cell_h),
			Vector2i(col * cell_w, row * cell_h))
		light_frames.append(_capture_lights())
		if frame % 8 == 0:
			print("BAKE frame %d/%d t=%.2fs" % [frame, _frame_count, _sim.time])

	var png_path := ProjectSettings.globalize_path(_out_png)
	var err := atlas.save_png(png_path)
	if err != OK:
		printerr("BAKE_FAIL: 保存 PNG 失败 err=", err)
		quit(1)
		return
	var json := {
		"frames": _frame_count,
		"fps": 30.0,
		"cols": _cols,
		"rows": _rows,
		"cell": [cell_w, cell_h],
		"lights": light_frames,
	}
	var json_file := FileAccess.open(ProjectSettings.globalize_path(_out_json), FileAccess.WRITE)
	if json_file != null:
		json_file.store_string(JSON.stringify(json))
		json_file.close()
	print("BAKE ok png=%s json=%s atlas=%dx%d frames=%d" % [
		png_path, ProjectSettings.globalize_path(_out_json),
		atlas.get_width(), atlas.get_height(), _frame_count])
	quit(0)


func _build_bake_view() -> void:
	_sub = SubViewport.new()
	_sub.size = Vector2i(_frame_size, _frame_size)
	_sub.use_hdr_2d = true
	_sub.transparent_bg = true
	_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_sub)

	_post_sub = SubViewport.new()
	_post_sub.size = Vector2i(_frame_size, _frame_size)
	_post_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_post_sub)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.1, 0.12, 0.16)
	env.ambient_light_energy = 0.02
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.glow_enabled = true
	env.glow_intensity = 1.0
	env.glow_bloom = 0.15
	env.glow_hdr_threshold = 0.65
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_sub.add_child(world_env)

	_camera = Camera3D.new()
	_camera.position = Vector3(0.0, 0.85, 2.3)
	_camera.fov = 42.0
	_camera.near = 0.02
	_camera.far = 30.0
	_sub.add_child(_camera)
	_camera.current = true
	_camera.look_at(Vector3(0.0, 0.85, 0.0))

	_volume_material = ShaderMaterial.new()
	_volume_material.shader = VOLUME_SHADER
	_volume_material.render_priority = -1
	_volume_material.set_shader_parameter("state_tex", _sim.sharp_state_texture())
	_volume_material.set_shader_parameter("s2_tex", _sim.s2_texture())
	_volume_material.set_shader_parameter("curl_tex", _sim.curl_texture())
	_volume_material.set_shader_parameter("blackbody_lut", _sim.blackbody_texture())
	_volume_material.set_shader_parameter("box_min", _sim.origin)
	_volume_material.set_shader_parameter("box_max", _sim.origin + _sim.size)
	_volume_material.set_shader_parameter("grid", Vector3(_sim.res))
	_volume_material.set_shader_parameter("step_mul", 0.7)
	_volume_material.set_shader_parameter("max_steps", 640)
	_volume_material.set_shader_parameter("soot_abs", 2.0)
	_volume_material.set_shader_parameter("soot_emit", 10.0)
	_volume_material.set_shader_parameter("emit_k", 4.0)
	_volume_material.set_shader_parameter("blue_k", 0.35)
	_volume_material.set_shader_parameter("smoke_scat", 0.02)
	_volume_material.set_shader_parameter("smoke_g", 0.5)
	_volume_material.set_shader_parameter("detail_amt", 0.6)
	_volume_material.set_shader_parameter("detail_freq", 3.2)
	_volume_material.set_shader_parameter("detail_speed", 0.9)
	_volume_material.set_shader_parameter("emit_temp_lo", 750.0)
	_volume_material.set_shader_parameter("exposure", 0.45)
	_volume_material.set_shader_parameter("soot_edge", 0.0)
	_volume_material.set_shader_parameter("haze_k", 0.0)
	_volume = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = _sim.size
	_volume.mesh = box
	_volume.position = _sim.origin + _sim.size * 0.5
	_volume.material_override = _volume_material
	_volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sub.add_child(_volume)
	_light_pos.resize(8)
	_light_col.resize(8)
	_update_uniforms()

	# HDR 体积 → 相机 tonemap → 根 viewport，抓根 viewport 就是最终 LDR 火焰。
	var rect := TextureRect.new()
	rect.texture = _sub.get_texture()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var camera_material := ShaderMaterial.new()
	camera_material.shader = CAMERA_SHADER
	camera_material.set_shader_parameter("exposure", 12.0)
	camera_material.set_shader_parameter("vignette_amount", 0.0)
	camera_material.set_shader_parameter("grain_amount", 0.0)
	rect.material = camera_material
	var layer := CanvasLayer.new()
	layer.layer = -1
	_post_sub.add_child(layer)
	layer.add_child(rect)


func _update_uniforms() -> void:
	if _sim == null or _volume_material == null:
		return
	var lights: Array = _sim.lights()
	for index in 8:
		if index < lights.size() and float(lights[index].get("weight", 0.0)) > 0.0:
			var info: Dictionary = lights[index]
			var p: Vector3 = info["pos"]
			var c: Vector3 = info["color"]
			_light_pos[index] = Vector4(p.x, p.y, p.z, float(info["weight"]))
			_light_col[index] = Vector4(c.x, c.y, c.z, float(info["spread"]))
		else:
			_light_pos[index] = Vector4.ZERO
			_light_col[index] = Vector4.ZERO
	_volume_material.set_shader_parameter("light_pos", _light_pos)
	_volume_material.set_shader_parameter("light_col", _light_col)
	_volume_material.set_shader_parameter("time", _sim.time)


func _capture_lights() -> Array:
	var result: Array = []
	for info in _sim.lights():
		var p: Vector3 = info["pos"]
		var c: Vector3 = info["color"]
		result.append({
			"pos": [p.x, p.y, p.z],
			"color": [c.x, c.y, c.z],
			"weight": float(info["weight"]),
			"spread": float(info["spread"]),
		})
	return result
