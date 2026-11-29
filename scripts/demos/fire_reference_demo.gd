extends Node3D
## Procedural campfire reference port (Godot 4 / RenderingDevice).
## Rebuit from external-assets/_work/procedural-fire-reference: the GPU solver in scripts/fire/fire_sim.gd
## feeds a volumetric raymarch and 8 extracted fire lights, which light a fully procedural campfire
## (logs with glowing cracks, coal bed, ring stones, ash floor, embers). No textures or meshes authored.

const FireSimScript = preload("res://scripts/fire/fire_sim.gd")
const FireLayoutScript = preload("res://scripts/fire/fire_layout.gd")
const SURFACE_SHADER = preload("res://shaders/fire/fire_surface.gdshader")
const SPARK_SHADER = preload("res://shaders/fire/fire_spark.gdshader")
const VOLUME_SHADER = preload("res://shaders/fire/fire_volume.gdshader")
const SLICE_SHADER = preload("res://shaders/fire/fire_slice.gdshader")

const SIM_DT := 1.0 / 90.0
const DOMAIN := Vector3(1.2, 1.8, 1.2)
const RES := Vector3i(96, 144, 96)
const SPARK_COUNT := 256

var sim: RefCounted
var _layout: Dictionary
var _camera: Camera3D
var _volume_material: ShaderMaterial
var _surface_materials: Array[ShaderMaterial] = []
var _spark_material: ShaderMaterial
var _sparks_mesh: MultiMesh
var _embers: GPUParticles3D

var _label: Label
var _accum := 0.0
var _paused := false
var _yaw := 0.35
var _pitch := 0.16
var _dist := 1.75
var _target := Vector3(0.0, 0.55, 0.0)
var _dragging := false
var _light_pos := PackedVector4Array()
var _light_col := PackedVector4Array()
var _rng := RandomNumberGenerator.new()
var _burst := 0.0
var _gust := 0.0
var _capture_path := ""
var _capture_delay := 10.0
var _capture_debug := false
var _capture_refmode := false
var _slice: MeshInstance3D
var _volume: MeshInstance3D
var _scenery: Node3D
var _env: Environment
var _world_env: WorldEnvironment
var _sub: SubViewport
var _post_rect: TextureRect
var _capture_done := false


func _ready() -> void:
	var capture_flag := "res://.dsh/fire-capture/request.txt"
	if FileAccess.file_exists(capture_flag):
		var spec := FileAccess.get_file_as_string(capture_flag).strip_edges()
		if not spec.is_empty():
			_capture_debug = spec.contains("debug")
			_capture_refmode = spec.contains("volumeonly")
			_capture_path = spec.get_slice("|", 0)
	_layout = FireLayoutScript.build(7)
	_build_stage()
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		push_error("fire reference: no RenderingDevice (run with a real renderer, not --headless)")
		return
	sim = FireSimScript.new()
	sim.res = RES
	sim.size = DOMAIN
	sim.vcycles = 2
	if not sim.initialize(rd, FireLayoutScript.pack_logs(_layout["logs"]), 0):
		push_error("fire reference: simulation failed to initialise")
		sim = null
		return
	sim.set_params({"intensity": 0.65, "smolder": 0.05, "buoyancy": 40.0, "sootForm": 35.0})
	sim.prepare()
	_attach_simulation()
	_fill_light_arrays()
	_update_material_lights()
	_spawn_initial_sparks()


func _build_stage() -> void:
	_rng.seed = 20261129
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.004, 0.005, 0.009)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.25, 0.32, 0.5)
	env.ambient_light_energy = 0.03
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.glow_enabled = true
	env.glow_intensity = 1.0
	env.glow_bloom = 0.15
	env.glow_hdr_threshold = 0.65
	_world_env = WorldEnvironment.new()
	_world_env.environment = env
	add_child(_world_env)
	_env = env
	_scenery = Node3D.new()
	add_child(_scenery)

	_camera = Camera3D.new()
	_camera.fov = 40.0
	_camera.near = 0.02
	_camera.far = 30.0
	add_child(_camera)
	_camera.current = true
	_update_camera()

	# ground / ash floor
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8.0, 8.0)
	ground.mesh = plane
	ground.material_override = _surface_material(3)
	_scenery.add_child(ground)

	_build_logs()
	_build_coals()
	_build_stones()

	# volume box
	_volume_material = ShaderMaterial.new()
	_volume_material.shader = VOLUME_SHADER
	_volume_material.render_priority = -1
	_volume = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = DOMAIN
	_volume.mesh = box
	_volume.position = Vector3(0.0, DOMAIN.y * 0.5, 0.0)
	_volume.material_override = _volume_material
	_volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_volume)

	# debug slice (visible only in capture-debug mode)
	var slice_mat := ShaderMaterial.new()
	slice_mat.shader = SLICE_SHADER
	_slice = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(DOMAIN.x, DOMAIN.y)
	_slice.mesh = quad
	_slice.material_override = slice_mat
	_slice.position = Vector3(0.0, DOMAIN.y * 0.5, 0.61)
	_slice.visible = false
	add_child(_slice)

	_build_sparks()

	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(18, 12)
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color(0.92, 0.72, 0.48))
	layer.add_child(_label)
	_setup_camera_tonemap()


func _setup_camera_tonemap() -> void:
	_sub = SubViewport.new()
	_sub.size = Vector2i(1280, 720)
	_sub.use_hdr_2d = true
	_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_sub.msaa_3d = Viewport.MSAA_4X
	add_child(_sub)
	for n in [_world_env, _scenery, _camera, _volume, _slice]:
		n.reparent(_sub)
	var rect := TextureRect.new()
	rect.texture = _sub.get_texture()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/fire/fire_camera.gdshader")
	rect.material = mat
	var cl := CanvasLayer.new()
	cl.layer = -1
	add_child(cl)
	cl.add_child(rect)
	_post_rect = rect


func _surface_material(kind: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SURFACE_SHADER
	m.set_shader_parameter("kind", kind)
	m.set_shader_parameter("ambient", 0.02)
	m.set_shader_parameter("emit_k", 4.0)
	m.set_shader_parameter("fire_k", 0.005)
	m.set_shader_parameter("bb_n", 256.0)
	m.set_shader_parameter("bb_range", Vector2(400.0, 3000.0))
	_surface_materials.append(m)
	return m


func _mesh_instance(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	_scenery.add_child(mi)
	return mi


func _build_logs() -> void:
	var mat := _surface_material(0)
	for log in _layout["logs"]:
		var a: Vector3 = log["a"]
		var b: Vector3 = log["b"]
		var r: float = log["r"]
		var mid := (a + b) * 0.5
		var dir := (b - a).normalized()
		var length := a.distance_to(b)
		var mesh: Mesh
		var is_split: bool = FireLayoutScript.log_class(a, b, r) == 1
		if is_split and length > 0.3:
			var cyl := CylinderMesh.new()
			cyl.top_radius = r * 0.72
			cyl.bottom_radius = r * 0.95
			cyl.height = length + r * 0.8
			cyl.radial_segments = 7
			cyl.rings = 3
			mesh = cyl
		else:
			var cap := CapsuleMesh.new()
			cap.radius = r
			cap.height = maxf(length, r * 2.2)
			cap.radial_segments = 12
			cap.rings = 4
			mesh = cap
		var mi := _mesh_instance(mesh, mat)
		var q := Quaternion(Vector3.UP, dir)
		mi.transform = Transform3D(Basis(q), mid)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_coals() -> void:
	var mat := _surface_material(1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	for i in 110:
		var ang := rng.randf() * TAU
		var rad := sqrt(rng.randf()) * 0.40
		var s := 0.008 + rng.randf() * 0.022
		var sphere := SphereMesh.new()
		sphere.radius = s * (0.8 + rng.randf() * 0.5)
		sphere.height = sphere.radius * (0.5 + rng.randf() * 0.6)
		sphere.radial_segments = 6
		sphere.rings = 3
		var mi := _mesh_instance(sphere, mat)
		mi.position = Vector3(cos(ang) * rad, 0.012 + rng.randf() * 0.045, sin(ang) * rad)
		mi.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
		mi.scale = Vector3(1.0 + rng.randf() * 0.8, 1.0, 1.0 + rng.randf() * 0.8)
	# charred log chunks in the coals
	var chunk_mat := _surface_material(0)
	for i in 3:
		var chunk := CapsuleMesh.new()
		chunk.radius = 0.02 + i * 0.006
		chunk.height = 0.10 + i * 0.03
		chunk.radial_segments = 7
		var mi := _mesh_instance(chunk, chunk_mat)
		mi.position = Vector3(-0.10 + i * 0.10, 0.035, 0.03 - i * 0.05)
		mi.rotation = Vector3(0.0, 0.6 * i, PI * 0.5)


func _rock_mesh(index: int) -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 14
	sphere.rings = 8
	var arrays := sphere.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var noise := FastNoiseLite.new()
	noise.seed = 1000 + index * 37
	noise.frequency = 2.2
	noise.fractal_octaves = 3
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in verts.size():
		var v := verts[i]
		var d := 1.0 + 0.16 * noise.get_noise_3dv(v * 2.0) + 0.05 * noise.get_noise_3dv(v * 6.0)
		st.set_uv(uvs[i] if i < uvs.size() else Vector2.ZERO)
		st.add_vertex(v * d)
	for idx in indices:
		st.add_index(idx)
	st.generate_normals()
	return st.commit()


func _build_stones() -> void:
	var mat := _surface_material(2)
	var index := 0
	for stone in _layout["stones"]:
		var c: Vector3 = stone["c"]
		var e: Vector3 = stone["s"]
		var mi := _mesh_instance(_rock_mesh(index), mat)
		index += 1
		mi.position = c
		mi.rotation = Vector3(0.0, stone["rot"], 0.0)
		mi.scale = Vector3(e.x * 1.05, e.y * 0.95, e.z * 1.05)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_sparks() -> void:
	var ember_mat := ShaderMaterial.new()
	ember_mat.shader = load("res://shaders/fire/fire_ember.gdshader")
	ember_mat.render_priority = 1
	var quad := QuadMesh.new()
	quad.size = Vector2(0.018, 0.018)
	quad.material = ember_mat
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.12
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 14.0
	pm.initial_velocity_min = 1.0
	pm.initial_velocity_max = 2.0
	pm.gravity = Vector3(0.05, -0.8, 0.0)
	pm.damping_min = 0.4
	pm.damping_max = 1.0
	pm.scale_min = 0.4
	pm.scale_max = 0.9
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.0
	pm.turbulence_noise_scale = 3.0
	pm.turbulence_influence_min = 0.2
	pm.turbulence_influence_max = 0.6
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.9, 0.55, 1.0))
	grad.set_color(1, Color(0.25, 0.02, 0.0, 0.0))
	grad.add_point(0.35, Color(1.0, 0.5, 0.1, 0.95))
	grad.add_point(0.75, Color(0.55, 0.08, 0.01, 0.6))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	_embers = GPUParticles3D.new()
	_embers.amount = 90
	_embers.lifetime = 1.5
	_embers.preprocess = 2.0
	_embers.explosiveness = 0.08
	_embers.randomness = 0.8
	_embers.process_material = pm
	_embers.draw_pass_1 = quad
	_embers.position = Vector3(0.0, 0.16, 0.0)
	_embers.visibility_aabb = AABB(Vector3(-2.0, -1.0, -2.0), Vector3(4.0, 4.0, 4.0))
	_scenery.add_child(_embers)

func _attach_simulation() -> void:
	var m := _volume_material
	m.set_shader_parameter("state_tex", sim.sharp_state_texture())
	m.set_shader_parameter("s2_tex", sim.s2_texture())
	m.set_shader_parameter("curl_tex", sim.curl_texture())
	m.set_shader_parameter("blackbody_lut", sim.blackbody_texture())
	m.set_shader_parameter("box_min", sim.origin)
	m.set_shader_parameter("box_max", sim.origin + sim.size)
	m.set_shader_parameter("grid", Vector3(sim.res))
	m.set_shader_parameter("step_mul", 0.7)
	m.set_shader_parameter("soot_abs", 2.0)
	m.set_shader_parameter("soot_emit", 10.0)
	m.set_shader_parameter("emit_k", 4.0)
	m.set_shader_parameter("blue_k", 0.35)
	m.set_shader_parameter("smoke_scat", 0.02)
	m.set_shader_parameter("smoke_g", 0.5)
	m.set_shader_parameter("detail_amt", 0.6)
	m.set_shader_parameter("detail_freq", 3.2)
	m.set_shader_parameter("detail_speed", 0.9)
	m.set_shader_parameter("emit_temp_lo", 750.0)
	m.set_shader_parameter("exposure", 0.45)
	m.set_shader_parameter("soot_edge", 0.0)
	m.set_shader_parameter("max_steps", 640)
	m.set_shader_parameter("haze_k", 1.0)
	for mat in _surface_materials:
		mat.set_shader_parameter("blackbody_lut", sim.blackbody_texture())
	_slice.material_override.set_shader_parameter("state_tex", sim.state_texture())
	_slice.visible = _capture_debug
	_volume.visible = not _capture_debug
	if _capture_refmode:
		# A/B mode: the reference's own volume parameters (RP_DEFAULTS) and exposure, no scene.
		_scenery.visible = false
		_env.tonemap_exposure = 1.0
		m.set_shader_parameter("exposure", 15.0)
		m.set_shader_parameter("soot_abs", 4.0)
		m.set_shader_parameter("soot_emit", 10.0)
		m.set_shader_parameter("emit_k", 4.0)
		m.set_shader_parameter("blue_k", 0.05)
		m.set_shader_parameter("smoke_scat", 0.02)
		m.set_shader_parameter("detail_amt", 0.6)
		m.set_shader_parameter("detail_freq", 2.2)
		m.set_shader_parameter("detail_speed", 0.9)
		m.set_shader_parameter("soot_edge", 0.0)
		m.set_shader_parameter("emit_temp_lo", 900.0)


func _fill_light_arrays() -> void:
	_light_pos.resize(8)
	_light_col.resize(8)
	for i in 8:
		_light_pos[i] = Vector4.ZERO
		_light_col[i] = Vector4.ZERO


func _process(delta: float) -> void:
	if sim == null:
		return
	if not _paused:
		_accum += minf(delta, 0.1)
		var steps := 0
		while _accum >= SIM_DT and steps < 2:
			sim.step(SIM_DT)
			_accum -= SIM_DT
			steps += 1
		if steps > 0:
			_update_fire_lights()
			_update_material_lights()
		_update_sparks(delta)
	_update_camera()
	_volume_material.set_shader_parameter("time", sim.time)
	_label.text = "procedural fire | %s cells | t=%.1fs | 8 extracted lights | LMB orbit, wheel zoom, S/P/G" % [
		str(sim.res), sim.time]
	if not _capture_path.is_empty() and not _capture_done and sim.time >= _capture_delay:
		_capture_done = true
		var stats: Dictionary = sim.compute_stats()
		var mats := []
		for mat in _surface_materials:
			mats.append({"kind": mat.get_shader_parameter("kind"),
				"fire_k": mat.get_shader_parameter("fire_k"),
				"emit_k": mat.get_shader_parameter("emit_k")})
		stats["materials"] = mats
		stats["profile"] = sim.compute_profile()
		stats["light0"] = str(_light_col[0]) if _light_col.size() > 0 else "none"
		stats["spark_count"] = _embers.amount if _embers != null else 0
		var f := FileAccess.open("res://.dsh/fire-shots/stats.txt", FileAccess.WRITE)
		if f != null:
			f.store_string(str(stats))
			f.close()
		await RenderingServer.frame_post_draw
		var image := get_viewport().get_texture().get_image()
		image.save_png(_capture_path)
		print("fire capture saved: ", _capture_path)
		get_tree().quit()


func _update_fire_lights() -> void:
	var lights: Array = sim.lights()
	for i in 8:
		if i < lights.size() and float(lights[i]["weight"]) > 0.0:
			var p: Vector3 = lights[i]["pos"]
			var c: Vector3 = lights[i]["color"]
			_light_pos[i] = Vector4(p.x, p.y, p.z, float(lights[i]["weight"]))
			_light_col[i] = Vector4(c.x, c.y, c.z, float(lights[i]["spread"]))
		else:
			_light_pos[i] = Vector4.ZERO
			_light_col[i] = Vector4.ZERO


func _update_material_lights() -> void:
	for mat in _surface_materials:
		mat.set_shader_parameter("fire_light_pos", _light_pos)
		mat.set_shader_parameter("fire_light_col", _light_col)
		mat.set_shader_parameter("time", sim.time)
	_volume_material.set_shader_parameter("light_pos", _light_pos)
	_volume_material.set_shader_parameter("light_col", _light_col)


func _update_camera() -> void:
	var offset := Vector3(
		cos(_pitch) * sin(_yaw),
		sin(_pitch),
		cos(_pitch) * cos(_yaw)) * _dist
	_camera.global_position = _target + offset
	_camera.look_at(_target, Vector3.UP)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist = maxf(0.8, _dist * 0.92)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist = minf(6.0, _dist * 1.08)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * 0.005
		_pitch = clampf(_pitch + mm.relative.y * 0.004, -0.05, 1.2)
	elif event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.keycode == KEY_SPACE:
			_paused = not _paused
		elif key.keycode == KEY_S:
			_trigger("log-shift")
		elif key.keycode == KEY_P:
			_trigger("pop")
		elif key.keycode == KEY_G:
			_trigger("gust")


func _trigger(kind: String) -> void:
	if sim == null:
		return
	if kind == "gust":
		sim.set_params({"windX": 2.2, "gust": 1.0})
		_gust = 1.6
	elif kind == "log-shift":
		sim.set_params({"burstX": 0.05, "burstY": 0.10, "burstZ": 0.0, "burstAmt": 1.0})
		_burst = 0.25
		if _embers != null:
			_embers.restart()
	else:
		var a := _rng.randf() * TAU
		var rr := sqrt(_rng.randf()) * 0.18
		sim.set_params({"burstX": cos(a) * rr, "burstY": 0.12, "burstZ": sin(a) * rr, "burstAmt": 0.7})
		_burst = 0.12
		if _embers != null:
			_embers.restart()


func _spawn_initial_sparks() -> void:
	pass


func _update_sparks(dt: float) -> void:
	if _burst > 0.0:
		_burst -= dt
		if _burst <= 0.0 and sim != null:
			sim.set_params({"burstAmt": 0.0})
	if _gust > 0.0:
		_gust -= dt
		if _gust <= 0.0 and sim != null:
			sim.set_params({"windX": 0.0, "gust": 0.0})
	if sim == null or _embers == null:
		return
	# flow-coupled emission: the plume speed/direction comes from the simulation's velocity field
	var fluid: Vector3 = sim.velocity_at(Vector3(0.0, 0.5, 0.0))
	var pm := _embers.process_material as ParticleProcessMaterial
	if pm == null:
		return
	pm.direction = (Vector3(0.0, 1.0, 0.0) + fluid * 0.25).normalized()
	var speed := clampf(fluid.length(), 0.8, 4.0)
	pm.initial_velocity_min = speed * 0.6
	pm.initial_velocity_max = speed * 1.25