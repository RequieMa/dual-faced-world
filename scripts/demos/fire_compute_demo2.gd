extends Node3D
## GPU compute fire v2: velocity advection + divergence + Jacobi pressure + projection.
## 64^3, local RenderingDevice compute, shared main Texture3D for the volume pass.

const SIZE := 64
const GROUPS := Vector3i(8, 8, 16)
const SIM_SHADER := "res://shaders/fire_sim.glsl"
const DIV_SHADER := "res://shaders/fire_div.glsl"
const PRESSURE_SHADER := "res://shaders/fire_pressure.glsl"
const PROJECT_SHADER := "res://shaders/fire_project.glsl"
const CORRECT_SHADER := "res://shaders/fire_correct.glsl"
const S2_SHADER := "res://shaders/fire_s2.glsl"
const RESTRICT_SHADER := "res://shaders/fire_restrict.glsl"
const PROLONG_SHADER := "res://shaders/fire_prolong.glsl"
const COARSE := 32
const COARSE2 := 16
const COARSE_GROUPS := Vector3i(4, 4, 8)
const COARSE2_GROUPS := Vector3i(2, 2, 4)
const VOLUME_SHADER := preload("res://shaders/fire_compute_volume.gdshader")

var _main_rd: RenderingDevice
var _rd: RenderingDevice
var _sim_shader: RID
var _div_shader: RID
var _pressure_shader: RID
var _project_shader: RID
var _correct_shader: RID
var _s2_shader: RID
var _restrict_shader: RID
var _prolong_shader: RID
var _sim_pipeline: RID
var _div_pipeline: RID
var _pressure_pipeline: RID
var _project_pipeline: RID
var _correct_pipeline: RID
var _s2_pipeline: RID
var _restrict_pipeline: RID
var _prolong_pipeline: RID
var _param_buffer: RID
var _state_local: Array[RID] = []
var _state_main: Array[RID] = []
var _state_wrappers: Array[Texture3DRD] = []
var _s2_main: Array[RID] = []
var _s2_local: Array[RID] = []
var _s2_wrappers: Array[Texture3DRD] = []
var _velocity: Array[RID] = []
var _pressure: Array[RID] = []
var _pressure_coarse: Array[RID] = []
var _pressure_coarse2: Array[RID] = []
var _divergence: RID
var _divergence_coarse: RID
var _divergence_coarse2: RID
var _s2_current := 0
var _state_current := 0
var _velocity_current := 0
var _material: ShaderMaterial
var _time := 0.0
var _label: Label
var _light: OmniLight3D
var _ready_compute := false


func _ready() -> void:
	_build_scene()
	_init_compute()


func _build_scene() -> void:
	var world_env := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.018)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.10, 0.13, 0.18)
	env.ambient_light_energy = 0.10
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.glow_intensity = 1.0
	env.glow_bloom = 0.2
	env.glow_hdr_threshold = 0.6
	world_env.environment = env
	add_child(world_env)

	var floor := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12, 12)
	floor.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.035, 0.030, 0.026)
	mat.roughness = 1.0
	floor.material_override = mat
	add_child(floor)

	var wood_mat := ShaderMaterial.new()
	wood_mat.shader = preload("res://shaders/fire_wood.gdshader")
	for index in 4:
		var log := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.18
		mesh.bottom_radius = 0.22
		mesh.height = 2.5
		log.mesh = mesh
		log.material_override = wood_mat
		log.position = Vector3(0, 0.17 + index * 0.055, 0)
		log.rotation_degrees = Vector3(90, index * 47.0 + 12.0, 4.0 + index * 3.0)
		add_child(log)
	for index in 12:
		var angle := TAU * float(index) / 12.0
		var stone := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.20 + 0.035 * sin(index * 2.1)
		sphere.height = sphere.radius * 1.35
		stone.mesh = sphere
		var stone_mat := ShaderMaterial.new()
		stone_mat.shader = preload("res://shaders/fire_rock.gdshader")
		stone.material_override = stone_mat
		stone.position = Vector3(cos(angle) * 1.25, 0.16, sin(angle) * 1.25)
		add_child(stone)

	# Embers under the logs.
	for index in 14:
		var coal_angle := TAU * float(index) / 14.0 + 0.3
		var coal := MeshInstance3D.new()
		var coal_mesh := SphereMesh.new()
		coal_mesh.radius = 0.035 + 0.025 * (index % 3)
		coal_mesh.height = coal_mesh.radius * 0.7
		coal.mesh = coal_mesh
		var coal_mat := StandardMaterial3D.new()
		coal_mat.albedo_color = Color(0.16, 0.06, 0.025)
		coal_mat.emission_enabled = true
		coal_mat.emission = Color(1.0, 0.18, 0.015)
		coal_mat.emission_energy_multiplier = 3.0
		coal.material_override = coal_mat
		coal.position = Vector3(cos(coal_angle) * (0.12 + 0.05 * (index % 4)),
			0.055, sin(coal_angle) * (0.12 + 0.05 * (index % 4)))
		add_child(coal)

	var smoke := GPUParticles3D.new()
	smoke.amount = 12
	smoke.lifetime = 3.2
	smoke.position = Vector3(0, 1.45, 0)
	var smoke_process := ParticleProcessMaterial.new()
	smoke_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	smoke_process.emission_sphere_radius = 0.28
	smoke_process.direction = Vector3.UP
	smoke_process.spread = 18.0
	smoke_process.initial_velocity_min = 0.18
	smoke_process.initial_velocity_max = 0.45
	smoke_process.gravity = Vector3(0, 0.03, 0)
	smoke_process.scale_min = 0.45
	smoke_process.scale_max = 1.1
	smoke.process_material = smoke_process
	var smoke_mesh := QuadMesh.new()
	smoke_mesh.size = Vector2(0.42, 0.42)
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	smoke_mat.albedo_color = Color(0.055, 0.045, 0.038, 0.16)
	smoke_mesh.material = smoke_mat
	smoke.draw_pass_1 = smoke_mesh
	add_child(smoke)

	var sparks := GPUParticles3D.new()
	sparks.amount = 48
	sparks.lifetime = 1.6
	sparks.position = Vector3(0, 0.18, 0)
	var spark_process := ParticleProcessMaterial.new()
	spark_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	spark_process.emission_sphere_radius = 0.26
	spark_process.direction = Vector3.UP
	spark_process.spread = 35.0
	spark_process.initial_velocity_min = 0.7
	spark_process.initial_velocity_max = 1.9
	spark_process.gravity = Vector3(0, -0.35, 0)
	spark_process.scale_min = 0.5
	spark_process.scale_max = 1.4
	sparks.process_material = spark_process
	var spark_mesh := QuadMesh.new()
	spark_mesh.size = Vector2(0.028, 0.028)
	var spark_mat := StandardMaterial3D.new()
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spark_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	spark_mat.albedo_color = Color(1.0, 0.42, 0.08)
	spark_mat.emission_enabled = true
	spark_mat.emission = Color(1.0, 0.35, 0.02)
	spark_mat.emission_energy_multiplier = 3.0
	spark_mesh.material = spark_mat
	sparks.draw_pass_1 = spark_mesh
	add_child(sparks)

	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.38, 0.08)
	_light.light_energy = 4.0
	_light.omni_range = 5.0
	_light.shadow_enabled = true
	_light.position = Vector3(0, 1.1, 0)
	add_child(_light)

	_material = ShaderMaterial.new()
	_material.shader = VOLUME_SHADER
	var volume := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.9, 2.25, 1.9)
	volume.mesh = box
	volume.position = Vector3(0, 1.125, 0)
	volume.material_override = _material
	volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(volume)

	var camera := Camera3D.new()
	camera.position = Vector3(0, 1.20, 3.35)
	camera.fov = 50.0
	add_child(camera)
	camera.look_at(Vector3(0, 0.82, 0))

	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(20, 16)
	_label.add_theme_font_size_override("font_size", 17)
	_label.add_theme_color_override("font_color", Color(0.95, 0.75, 0.5))
	layer.add_child(_label)


func _init_compute() -> void:
	_main_rd = RenderingServer.get_rendering_device()
	_rd = RenderingServer.create_local_rendering_device()
	if _main_rd == null or _rd == null:
		push_error("RenderingDevice unavailable")
		return
	var sim := _compile(SIM_SHADER)
	var div := _compile(DIV_SHADER)
	var pressure := _compile(PRESSURE_SHADER)
	var project := _compile(PROJECT_SHADER)
	var correct := _compile(CORRECT_SHADER)
	var s2 := _compile(S2_SHADER)
	var restrict := _compile(RESTRICT_SHADER)
	var prolong := _compile(PROLONG_SHADER)
	if not sim.ok or not div.ok or not pressure.ok or not project.ok or not correct.ok or not s2.ok or not restrict.ok or not prolong.ok:
		push_error("compute shader compile failed")
		return
	_sim_shader = sim.shader
	_div_shader = div.shader
	_pressure_shader = pressure.shader
	_project_shader = project.shader
	_correct_shader = correct.shader
	_s2_shader = s2.shader
	_restrict_shader = restrict.shader
	_prolong_shader = prolong.shader
	_sim_pipeline = sim.pipeline
	_div_pipeline = div.pipeline
	_pressure_pipeline = pressure.pipeline
	_project_pipeline = project.pipeline
	_correct_pipeline = correct.pipeline
	_s2_pipeline = s2.pipeline
	_restrict_pipeline = restrict.pipeline
	_prolong_pipeline = prolong.pipeline
	_param_buffer = _rd.uniform_buffer_create(32, PackedByteArray())

	for i in 3:
		var main_tex := _main_rd.texture_create(_format(), RDTextureView.new(), [])
		_state_main.append(main_tex)
		_state_local.append(_share_to_local(main_tex))
		var wrapper := Texture3DRD.new()
		wrapper.texture_rd_rid = main_tex
		_state_wrappers.append(wrapper)
	for i in 2:
		_velocity.append(_local_texture())
		_pressure.append(_local_texture())
		_pressure_coarse.append(_local_texture_size(COARSE))
		_pressure_coarse2.append(_local_texture_size(COARSE2))
		var s2_main := _main_rd.texture_create(_format(), RDTextureView.new(), [])
		_s2_main.append(s2_main)
		_s2_local.append(_share_to_local(s2_main))
		var s2_wrapper := Texture3DRD.new()
		s2_wrapper.texture_rd_rid = s2_main
		_s2_wrappers.append(s2_wrapper)
	_divergence = _local_texture()
	_divergence_coarse = _local_texture_size(COARSE)
	_divergence_coarse2 = _local_texture_size(COARSE2)
	_material.set_shader_parameter("fire_state", _state_wrappers[0])
	_material.set_shader_parameter("fire_s2", _s2_wrappers[0])
	_material.set_shader_parameter("blackbody_lut", _make_blackbody_lut())
	_material.set_shader_parameter("intensity", 1.0)
	_ready_compute = true


func _compile(path: String) -> Dictionary:
	var source := RDShaderSource.new()
	source.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	var code := FileAccess.get_file_as_string(path)
	code = code.replace("#[compute]\r\n", "").replace("#[compute]\n", "")
	source.set_stage_source(RenderingDevice.SHADER_STAGE_COMPUTE, code)
	var spirv := _rd.shader_compile_spirv_from_source(source)
	if not String(spirv.compile_error_compute).is_empty():
		push_error("%s: %s" % [path, spirv.compile_error_compute])
		return {"ok": false}
	var shader := _rd.shader_create_from_spirv(spirv)
	var pipeline := _rd.compute_pipeline_create(shader)
	return {"ok": _rd.compute_pipeline_is_valid(pipeline), "shader": shader, "pipeline": pipeline}


func _format() -> RDTextureFormat:
	return _format_size(SIZE)


func _format_size(size: int) -> RDTextureFormat:
	var fmt := RDTextureFormat.new()
	fmt.width = size
	fmt.height = size
	fmt.depth = size
	fmt.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	fmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	fmt.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return fmt


func _local_texture() -> RID:
	return _rd.texture_create(_format(), RDTextureView.new(), [])


func _local_texture_size(size: int) -> RID:
	return _rd.texture_create(_format_size(size), RDTextureView.new(), [])


func _share_to_local(main_tex: RID) -> RID:
	var fmt := _format()
	var handle := _main_rd.get_driver_resource(RenderingDevice.DRIVER_RESOURCE_TEXTURE, main_tex, 0)
	return _rd.texture_create_from_extension(RenderingDevice.TEXTURE_TYPE_3D,
		fmt.format, 1, fmt.usage_bits, handle, SIZE, SIZE, SIZE, 1)


func _uniform_image(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(rid)
	return u


func _uniform_buffer(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


func _shader_of(pipeline: RID) -> RID:
	# pipelines are created from shaders; keep a map instead of asking the driver
	return pipeline


func _make_sim_set(vel_in: int, vel_out: int, state_in: int, state_out: int) -> RID:
	var u := [
		_uniform_image(0, _velocity[vel_in]),
		_uniform_image(1, _state_local[state_in]),
		_uniform_image(2, _velocity[vel_out]),
		_uniform_image(3, _state_local[state_out]),
		_uniform_buffer(4, _param_buffer),
	]
	return _rd.uniform_set_create(u, _sim_shader, 0)


func _sim_shader_rid() -> RID:
	return _sim_pipeline


func _make_div_set(vel: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _velocity[vel]), _uniform_image(1, _divergence)
	], _div_shader, 0)


func _make_pressure_set(src: int, dst: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _pressure[src]),
		_uniform_image(1, _divergence),
		_uniform_image(2, _pressure[dst])
	], _pressure_shader, 0)


func _make_restrict_set() -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _divergence),
		_uniform_image(1, _divergence_coarse)
	], _restrict_shader, 0)


func _make_restrict_set2() -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _divergence_coarse),
		_uniform_image(1, _divergence_coarse2)
	], _restrict_shader, 0)


func _make_pressure_coarse2_set(src: int, dst: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _pressure_coarse2[src]),
		_uniform_image(1, _divergence_coarse2),
		_uniform_image(2, _pressure_coarse2[dst])
	], _pressure_shader, 0)


func _make_prolong2_set(src: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _pressure_coarse2[src]),
		_uniform_image(1, _pressure_coarse[0])
	], _prolong_shader, 0)


func _make_pressure_coarse_set(src: int, dst: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _pressure_coarse[src]),
		_uniform_image(1, _divergence_coarse),
		_uniform_image(2, _pressure_coarse[dst])
	], _pressure_shader, 0)


func _make_prolong_set(src: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _pressure_coarse[src]),
		_uniform_image(1, _pressure[0])
	], _prolong_shader, 0)


func _make_project_set(vel_in: int, p: int, vel_out: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _velocity[vel_in]),
		_uniform_image(1, _pressure[p]),
		_uniform_image(2, _velocity[vel_out])
	], _project_shader, 0)


func _make_correct_set(orig: int, forward: int, vel: int, out: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _state_local[orig]),
		_uniform_image(1, _state_local[forward]),
		_uniform_image(2, _velocity[vel]),
		_uniform_image(3, _state_local[out])
	], _correct_shader, 0)


func _make_s2_set(state_idx: int, vel_idx: int, s2_in: int, s2_out: int) -> RID:
	return _rd.uniform_set_create([
		_uniform_image(0, _state_local[state_idx]),
		_uniform_image(1, _velocity[vel_idx]),
		_uniform_image(2, _s2_local[s2_in]),
		_uniform_image(3, _s2_local[s2_out]),
		_uniform_buffer(4, _param_buffer),
	], _s2_shader, 0)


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


func _run_pass(list: int, pipeline: RID, set: RID) -> void:
	_run_pass_groups(list, pipeline, set, GROUPS)


func _run_pass_groups(list: int, pipeline: RID, set: RID, groups: Vector3i) -> void:
	_rd.compute_list_bind_compute_pipeline(list, pipeline)
	_rd.compute_list_bind_uniform_set(list, set, 0)
	_rd.compute_list_dispatch(list, groups.x, groups.y, groups.z)
	_rd.compute_list_add_barrier(list)


func _process(delta: float) -> void:
	if not _ready_compute:
		return
	_time += delta
	var dt := minf(delta, 1.0 / 30.0)
	var params := PackedFloat32Array([dt, _time, 0.18, 1.0, 0.5, 0.10, 0.5, 0.0])
	_rd.buffer_update(_param_buffer, 0, 32, params.to_byte_array())

	var state_forward := (_state_current + 1) % 3
	var state_corrected := (state_forward + 1) % 3
	var vel_out := 1 - _velocity_current
	_rd.texture_clear(_pressure[0], Color(0, 0, 0, 0), 0, 1, 0, 1)
	_rd.texture_clear(_pressure_coarse[0], Color(0, 0, 0, 0), 0, 1, 0, 1)
	_rd.texture_clear(_pressure_coarse2[0], Color(0, 0, 0, 0), 0, 1, 0, 1)
	var list := _rd.compute_list_begin()
	_run_pass(list, _sim_pipeline,
		_make_sim_set(_velocity_current, vel_out, _state_current, state_forward))
	_run_pass(list, _correct_pipeline,
		_make_correct_set(_state_current, state_forward, vel_out, state_corrected))
	var s2_out := 1 - _s2_current
	_run_pass(list, _s2_pipeline, _make_s2_set(state_forward, vel_out, _s2_current, s2_out))
	_run_pass(list, _div_pipeline, _make_div_set(vel_out))
	# 3-level V-cycle: 64 -> 32 -> 16, solve, then prolong and smooth.
	_run_pass_groups(list, _restrict_pipeline, _make_restrict_set(), COARSE_GROUPS)
	_run_pass_groups(list, _restrict_pipeline, _make_restrict_set2(), COARSE2_GROUPS)
	var c2_src := 0
	var c2_dst := 1
	for i in 8:
		_run_pass_groups(list, _pressure_pipeline,
			_make_pressure_coarse2_set(c2_src, c2_dst), COARSE2_GROUPS)
		var tmp := c2_src
		c2_src = c2_dst
		c2_dst = tmp
	_run_pass_groups(list, _prolong_pipeline, _make_prolong2_set(c2_src), COARSE_GROUPS)
	var coarse_src := 0
	var coarse_dst := 1
	for i in 6:
		_run_pass_groups(list, _pressure_pipeline,
			_make_pressure_coarse_set(coarse_src, coarse_dst), COARSE_GROUPS)
		var tmp := coarse_src
		coarse_src = coarse_dst
		coarse_dst = tmp
	_run_pass(list, _prolong_pipeline, _make_prolong_set(coarse_src))
	var pressure_src := 0
	var pressure_dst := 1
	for i in 8:
		_run_pass(list, _pressure_pipeline, _make_pressure_set(pressure_src, pressure_dst))
		var tmp := pressure_src
		pressure_src = pressure_dst
		pressure_dst = tmp
	_run_pass(list, _project_pipeline,
		_make_project_set(vel_out, pressure_src, _velocity_current))
	_rd.compute_list_end()
	_rd.submit()
	_rd.sync()

	_state_current = state_corrected
	_s2_current = s2_out
	_material.set_shader_parameter("fire_state", _state_wrappers[_state_current])
	_material.set_shader_parameter("fire_s2", _s2_wrappers[_s2_current])
	if _label != null:
		_label.text = "GPU compute fire v2 | 64^3 | 3-level V-cycle | %.1fs" % _time
	if _light != null:
		_light.light_energy = 3.0 + sin(_time * 7.0) * 0.4










