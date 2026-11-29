extends Node3D
## Godot RenderingDevice GPU compute 闁诲浚鍋嗛崝?demo闁?## 64^3 闁?state 缂佹儳婀遍幃濠囨晬濮?婵炴挴鏅涚€规娊鏁嶇€?soot闁挎稑鐣?fuel闁挎稒鐭瀘mpute 闁稿纰嶇敮瑙勬交?闁绘洖鍟伴崕鎶芥晬?## 闁告劕绉堕弫?volume shader 濞?72 婵?raymarch + 濮掓稒鍨崇紞?LUT 婵炴挸寮堕悡瀣Υ?
const SIZE := 64
const GROUPS := Vector3i(8, 8, 16)
const COMPUTE_SHADER := "res://shaders/fire_compute.glsl"
const VOLUME_SHADER := preload("res://shaders/fire_compute_volume.gdshader")

var _main_rd: RenderingDevice
var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _param_buffer: RID
var _texture_rids: Array[RID] = []
var _main_texture_rids: Array[RID] = []
var _texture_wrappers: Array[Texture3DRD] = []
var _uniform_sets: Array[RID] = []
var _current := 0
var _material: ShaderMaterial
var _time := 0.0
var _label: Label
var _light: OmniLight3D


func _ready() -> void:
	_build_scene()
	_init_compute()


func _build_scene() -> void:
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.018)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.22, 0.28, 0.38)
	env.ambient_light_energy = 0.25
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 1.0
	env.glow_bloom = 0.2
	env.glow_hdr_threshold = 0.6
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var floor := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12, 12)
	floor.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.09, 0.08, 0.075)
	mat.roughness = 1.0
	floor.material_override = mat
	add_child(floor)

	# Campfire logs and stones.
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.075, 0.045, 0.03)
	wood_mat.roughness = 1.0
	for index in 4:
		var log := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.13
		mesh.bottom_radius = 0.16
		mesh.height = 2.1
		log.mesh = mesh
		log.material_override = wood_mat
		log.position = Vector3(0, 0.16, 0)
		log.rotation_degrees = Vector3(90, index * 45.0, 10.0)
		add_child(log)
	for index in 12:
		var angle := TAU * float(index) / 12.0
		var stone := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.20 + 0.035 * sin(index * 2.1)
		sphere.height = sphere.radius * 1.35
		stone.mesh = sphere
		var stone_mat := StandardMaterial3D.new()
		stone_mat.albedo_color = Color(0.18, 0.17, 0.16)
		stone_mat.roughness = 1.0
		stone.material_override = stone_mat
		stone.position = Vector3(cos(angle) * 1.25, 0.16, sin(angle) * 1.25)
		add_child(stone)

	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.38, 0.08)
	_light.light_energy = 4.0
	_light.omni_range = 6.0
	_light.position = Vector3(0, 1.1, 0)
	add_child(_light)

	_material = ShaderMaterial.new()
	_material.shader = VOLUME_SHADER
	add_child(_make_volume_mesh())

	var camera := Camera3D.new()
	camera.position = Vector3(0, 1.35, 3.3)
	camera.fov = 42.0
	add_child(camera)
	camera.look_at(Vector3(0, 0.95, 0))

	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(20, 16)
	_label.add_theme_font_size_override("font_size", 17)
	_label.add_theme_color_override("font_color", Color(0.95, 0.75, 0.5))
	layer.add_child(_label)


func _make_volume_mesh() -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.9, 2.25, 1.9)
	var instance := MeshInstance3D.new()
	instance.name = "FireVolume"
	instance.mesh = mesh
	instance.position = Vector3(0, 1.125, 0)
	instance.material_override = _material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance


func _init_compute() -> void:
	_main_rd = RenderingServer.get_rendering_device()
	if _main_rd == null:
		push_error("RenderingDevice unavailable")
		return
	# 主渲染设备不能 submit/sync；用 local RD 做 compute，并共享主设备纹理。
	_rd = RenderingServer.create_local_rendering_device()
	if _rd == null:
		push_error("Local RenderingDevice unavailable")
		return
	var source := RDShaderSource.new()
	source.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	var source_code := FileAccess.get_file_as_string(COMPUTE_SHADER)
	# Strip the resource-import marker; the stage is set explicitly below.
	source_code = source_code.replace("#[compute]\n", "")
	source.set_stage_source(RenderingDevice.SHADER_STAGE_COMPUTE, source_code)
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if not String(spirv.compile_error_compute).is_empty():
		push_error("compute shader compile failed: %s" % spirv.compile_error_compute)
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)
	if not _rd.compute_pipeline_is_valid(_pipeline):
		push_error("compute pipeline invalid")
		return
	_param_buffer = _rd.uniform_buffer_create(32, PackedByteArray())
	for i in 2:
		var main_tex := _create_main_state_texture()
		_main_texture_rids.append(main_tex)
		_texture_rids.append(_share_texture_to_local(main_tex))
		var wrapper := Texture3DRD.new()
		wrapper.texture_rd_rid = main_tex
		_texture_wrappers.append(wrapper)
	for i in 2:
		_uniform_sets.append(_make_uniform_set(i, 1 - i))
	_material.set_shader_parameter("fire_state", _texture_wrappers[0])
	_material.set_shader_parameter("blackbody_lut", _make_blackbody_lut())
	_material.set_shader_parameter("intensity", 1.0)


func _state_texture_format() -> RDTextureFormat:
	var fmt := RDTextureFormat.new()
	fmt.width = SIZE
	fmt.height = SIZE
	fmt.depth = SIZE
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	fmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	return fmt


func _create_main_state_texture() -> RID:
	return _main_rd.texture_create(_state_texture_format(), RDTextureView.new(), [])


func _share_texture_to_local(main_tex: RID) -> RID:
	var fmt := _state_texture_format()
	var handle := _main_rd.get_driver_resource(RenderingDevice.DRIVER_RESOURCE_TEXTURE, main_tex, 0)
	return _rd.texture_create_from_extension(RenderingDevice.TEXTURE_TYPE_3D,
		fmt.format, 1, fmt.usage_bits, handle, SIZE, SIZE, SIZE, 1)


func _make_uniform_set(input_index: int, output_index: int) -> RID:
	var u_in := RDUniform.new()
	u_in.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u_in.binding = 0
	u_in.add_id(_texture_rids[input_index])
	var u_out := RDUniform.new()
	u_out.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u_out.binding = 1
	u_out.add_id(_texture_rids[output_index])
	var u_params := RDUniform.new()
	u_params.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u_params.binding = 2
	u_params.add_id(_param_buffer)
	return _rd.uniform_set_create([u_in, u_out, u_params], _shader, 0)


func _make_blackbody_lut() -> ImageTexture:
	var image := Image.create(256, 2, false, Image.FORMAT_RGBA8)
	for i in 256:
		var t := lerpf(700.0, 3000.0, float(i) / 255.0)
		var c := _blackbody(t)
		image.set_pixel(i, 0, c)
		image.set_pixel(i, 1, Color(c.r * 0.84 + 0.03, c.g * 0.9 + 0.02, c.b + 0.04, 1.0))
	return ImageTexture.create_from_image(image)


func _blackbody(t: float) -> Color:
	var x := clampf(t, 700.0, 3000.0) / 100.0
	var r := 255.0
	var g := 99.4708025861 * log(x) - 161.1195681661
	var b := 0.0
	if x > 66.0:
		r = 329.698727446 * pow(x - 60.0, -0.1332047592)
		g = 288.1221695283 * pow(x - 60.0, -0.0755148492)
		b = 255.0
	elif x > 19.0:
		b = 138.5177312231 * log(x - 10.0) - 305.0447927307
	return Color(clampf(r, 0, 255) / 255.0, clampf(g, 0, 255) / 255.0,
		clampf(b, 0, 255) / 255.0)


func _process(delta: float) -> void:
	if _rd == null or not _rd.compute_pipeline_is_valid(_pipeline):
		return
	_time += delta
	var dt := minf(delta, 1.0 / 30.0)
	var params := PackedFloat32Array([dt, _time, 0.18, 1.0, 0.5, 0.10, 0.5, 0.0])
	_rd.buffer_update(_param_buffer, 0, 32, params.to_byte_array())
	var compute_list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(compute_list, _pipeline)
	_rd.compute_list_bind_uniform_set(compute_list, _uniform_sets[_current], 0)
	_rd.compute_list_dispatch(compute_list, GROUPS.x, GROUPS.y, GROUPS.z)
	_rd.compute_list_end()
	_rd.submit()
	_rd.sync()
	_current = 1 - _current
	_material.set_shader_parameter("fire_state", _texture_wrappers[_current])
	if _label != null:
		_label.text = "GPU compute fire  |  64椴? |  %d steps  |  %.1fs" % [72, _time]
	if _light != null:
		_light.light_energy = 3.0 + sin(_time * 7.0) * 0.4




