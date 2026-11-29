extends Node3D
## 参考 3d(1).html 的独立演示：一片程序化小树林空地 + 一只蜜袋鼯。
##
## 运行 scenes/demo_squirrel.tscn（F6）。
## 鼠标移动 = 爬过去；点击远处 = 跳起滑翔；拖动 = 转视角；滚轮 = 缩放；
## 空格 = 骨骼；R = 换一只。

const GENOME := preload("res://scripts/creature/glider_genome.gd")
const CREATURE := preload("res://scripts/creature/glider_creature.gd")
const TOON_SHADER := preload("res://shaders/creature_toon.gdshader")
const OUTLINE_SHADER := preload("res://shaders/anime_outline.gdshader")
const GRID_SHADER := preload("res://shaders/creature_grove_grid.gdshader")

const AREA := 4.2
const SKY := Color("#e7dfd1")
const GROUND := Color("#d6c8b0")
const GRID := Color("#b5a184")
const LEAF := Color("#9bb07a")
const LEAF2 := Color("#7f9a63")
const TRUNK := Color("#9a7458")
const ROCK := Color("#b9b0a3")
const CAPTION := "Catmull-Rom 动态管道 · 3D 跟随链 + 两骨 IK · Coons 翼膜 · 三阶 Toon + 反向外壳描边"

var squirrel
var seed_value := 1
var show_bones := false
var target := Vector3(0.0, 0.0, -0.5)

var camera: Camera3D
var yaw := 0.55
var pitch_c := 0.78
var dist_c := 6.5
var focus := Vector3(0.0, 0.3, 0.0)

var _last_input := -1.0e9
var _wander_at := 0.0
var _drag := false
var _left_down := false
var _drag_origin := Vector2.ZERO
var _seed_label: Label
var _bones_button: Button
var _ui_font: Font
## 树冠的粗略包围球，用来在镜头拉远时把相机推出来（参考没有做，但会钻进树冠）。
var _canopies: Array = []


func _ready() -> void:
	_ui_font = _system_font()
	_build_environment()
	_build_ground()
	_build_grove()
	_build_light()
	_build_camera()
	_build_hud()
	_spawn(1, Vector3(0.0, 0.0, 0.6), -PI * 0.5)


func _process(delta: float) -> void:
	if squirrel == null:
		return
	# 参考把 dt 钳在 0.05；大 hitch 时不让整副骨架瞬移。
	delta = minf(delta, 0.05)
	var now := Time.get_ticks_msec()
	# 无人操作时随机游走，偶尔自己滑翔一次（参考里的 wander）。
	if now - _last_input > 5000.0 and now > _wander_at:
		_wander_at = now + 5000.0 + randf() * 5000.0
		var point := _random_point()
		if point.distance_to(squirrel.pos) > 2.4 and randf() < 0.4:
			squirrel.takeoff(point)
		target = point

	squirrel.tick(delta, target)

	var mid_index := clampi(int(squirrel.n_seg / 2), 0, maxi(squirrel.sp.size() - 1, 0))
	if squirrel.sp.size() > 0:
		var mid: Vector3 = squirrel.sp[mid_index]
		focus = focus.lerp(Vector3(mid.x, 0.25 + mid.y * 0.6, mid.z),
			_damp(0.06, delta * 60.0))
	var offset := Vector3(cos(pitch_c) * sin(yaw), sin(pitch_c), cos(pitch_c) * cos(yaw)) * dist_c
	offset = _avoid_canopies(focus, offset)
	camera.position = focus + offset
	camera.look_at(focus, Vector3.UP)


## 相机若落进树冠包围球里，就沿视线往回缩，直到退出来。
func _avoid_canopies(center: Vector3, offset: Vector3) -> Vector3:
	for attempt in 6:
		var probe := center + offset
		var blocked := false
		for canopy in _canopies:
			if probe.distance_to(canopy["center"]) < float(canopy["radius"]):
				offset *= 0.8
				blocked = true
				break
		if not blocked:
			return offset
	return offset


# --- 输入 -------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT:
			# 自己跟踪按下状态：比 Input.is_mouse_button_pressed 更稳（松开事件在窗外也能收到），
			# 顺带让拖动逻辑可以 headless 测试。
			_left_down = button.pressed
			if button.pressed:
				_drag_origin = button.position
				_drag = false
			else:
				if not _drag:
					var ground = _ground_at(button.position)
					if ground != null:
						_glide_to(ground)
				_drag = false
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_UP:
			dist_c = clampf(dist_c * exp(-0.12), 1.8, 12.0)
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			dist_c = clampf(dist_c * exp(0.12), 1.8, 12.0)
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		# 兜底：窗口外松开 / 失焦时 release 可能收不到，按键掩码已经说明是悬停了。
		# 只在引擎自己也不认为左键按下时才自愈，避免把某些后端 mask=0 的真实拖动清掉。
		if _left_down and (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0 \
				and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_left_down = false
			_drag = false
		if _left_down:
			if not _drag and motion.position.distance_to(_drag_origin) > 6.0:
				_drag = true
			if _drag:
				yaw -= motion.relative.x * 0.006
				pitch_c = clampf(pitch_c + motion.relative.y * 0.004, 0.2, 1.35)
				return
		if not _drag:
			var ground = _ground_at(motion.position)
			if ground != null:
				target = _keep_in(ground)
				_last_input = Time.get_ticks_msec()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if key.keycode == KEY_SPACE:
			_toggle_bones()
			get_viewport().set_input_as_handled()
		elif key.keycode == KEY_R:
			_regenerate()


func _notification(what: int) -> void:
	# 窗口/应用失焦时可能收不到 release；清掉拖动状态，否则之后的悬停会被当成拖动。
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_left_down = false
		_drag = false


func _ground_at(screen_position: Vector2) -> Variant:
	if camera == null:
		return null
	var origin := camera.project_ray_origin(screen_position)
	var direction := camera.project_ray_normal(screen_position)
	if absf(direction.y) < 1e-5:
		return null
	var distance := -origin.y / direction.y
	if distance <= 0.0:
		return null
	return origin + direction * distance


func _keep_in(point: Vector3) -> Vector3:
	var flat := Vector2(point.x, point.z)
	var length := flat.length()
	if length > AREA:
		flat *= AREA / length
	return Vector3(flat.x, 0.0, flat.y)


func _random_point() -> Vector3:
	var angle := randf() * TAU
	var radius := sqrt(randf()) * AREA * 0.9
	return Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)


func _glide_to(point: Vector3) -> void:
	var clamped := _keep_in(point)
	if clamped.distance_to(squirrel.pos) > 1.2:
		squirrel.takeoff(clamped)
	target = clamped
	_last_input = Time.get_ticks_msec()


# --- 换个体 -----------------------------------------------------------------

func _spawn(genome_seed: int, spawn_position: Vector3, spawn_angle: float) -> void:
	var genome = GENOME.new(genome_seed)
	seed_value = genome_seed
	squirrel = CREATURE.new()
	squirrel.name = "GliderCreature"
	add_child(squirrel)
	squirrel.setup(genome, spawn_position, spawn_angle)
	squirrel.set_bones_visible(show_bones)
	if _seed_label != null:
		_seed_label.text = "#%d %s" % [genome_seed, genome.palette_name]


func _regenerate() -> void:
	if squirrel == null:
		return
	var previous = squirrel
	var next_seed := 1 + randi() % 99999
	_spawn(next_seed, previous.pos, previous.ang)
	squirrel.set_bones_visible(show_bones)
	previous.queue_free()


func _toggle_bones() -> void:
	show_bones = not show_bones
	if squirrel != null:
		squirrel.set_bones_visible(show_bones)
	if _bones_button != null:
		_bones_button.set_pressed_no_signal(show_bones)


# --- 场景搭建 ---------------------------------------------------------------

func _build_environment() -> void:
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = SKY
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#d9cfbd")
	environment.ambient_light_energy = 0.30
	# 参考的 three.js 默认不做 tone mapping，这里用 LINEAR 才对得上它的原色。
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_light_color = SKY
	environment.fog_depth_begin = 9.0
	environment.fog_depth_end = 34.0
	environment.fog_density = 1.0
	environment.fog_sky_affect = 0.0
	world.environment = environment
	add_child(world)


func _build_ground() -> void:
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var disc := PlaneMesh.new()
	disc.size = Vector2(60.0, 60.0)
	ground.mesh = disc
	var material := StandardMaterial3D.new()
	material.albedo_color = GROUND
	material.roughness = 1.0
	material.metallic = 0.0
	ground.material_override = material
	add_child(ground)

	var grid := MeshInstance3D.new()
	grid.name = "Grid"
	var grid_plane := PlaneMesh.new()
	grid_plane.size = Vector2(9.0, 9.0)
	grid.mesh = grid_plane
	var grid_material := ShaderMaterial.new()
	grid_material.shader = GRID_SHADER
	grid_material.set_shader_parameter("line_color", Color(GRID.r, GRID.g, GRID.b, 0.45))
	grid_material.set_shader_parameter("cell_size", 0.5)
	grid.material_override = grid_material
	grid.position.y = 0.003
	add_child(grid)


func _build_grove() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var trunk_material := _scenery_material(TRUNK, 0.02)
	var leaf_materials := [_scenery_material(LEAF, 0.018), _scenery_material(LEAF2, 0.018)]
	var rock_material := _scenery_material(ROCK, 0.016)

	for i in 11:
		var angle := float(i) / 11.0 * TAU + rng.randf() * 0.4
		# 参考就是 6~12m；镜头钻进树冠交给 _avoid_canopies 处理。
		var radius := 6.0 + rng.randf() * 6.0
		var height := 2.4 + rng.randf() * 2.4
		var bend := (rng.randf() - 0.5) * 0.5
		var trunk := MeshInstance3D.new()
		trunk.name = "Trunk"
		trunk.mesh = _trunk_mesh(0.07 + rng.randf() * 0.05, 0.16 + rng.randf() * 0.08,
			height, bend)
		trunk.material_override = trunk_material
		trunk.position = Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		trunk.rotation.y = rng.randf() * TAU
		add_child(trunk)

		var blobs := 3 + int(rng.randf() * 3.0)
		for k in blobs:
			var blob := MeshInstance3D.new()
			blob.name = "Foliage"
			var blob_size := 0.55 + rng.randf() * 0.55
			blob.mesh = _blob_mesh(blob_size, rng, 0.22)
			blob.material_override = leaf_materials[0 if rng.randf() < 0.5 else 1]
			blob.position = trunk.position + Vector3(bend + (rng.randf() - 0.5) * 1.1,
				height - 0.1 + rng.randf() * 0.7, (rng.randf() - 0.5) * 1.1)
			add_child(blob)
			_canopies.append({"center": blob.position, "radius": blob_size * 1.15})

	for i in 9:
		var angle := rng.randf() * TAU
		var radius := 4.8 + rng.randf() * 6.0
		var size := 0.18 + rng.randf() * 0.3
		var rock := MeshInstance3D.new()
		rock.name = "Rock"
		rock.mesh = _blob_mesh(size, rng, 0.3)
		rock.material_override = rock_material
		rock.scale = Vector3(1.0, 0.6, 1.0)
		rock.position = Vector3(cos(angle) * radius, size * 0.25, sin(angle) * radius)
		rock.rotation.y = rng.randf() * TAU
		add_child(rock)

	_build_grass(rng)


func _build_grass(rng: RandomNumberGenerator) -> void:
	var blade := CylinderMesh.new()
	blade.top_radius = 0.0
	blade.bottom_radius = 0.025
	blade.height = 0.22
	blade.radial_segments = 4
	blade.rings = 1
	# 参考用 cone.translate(0,.11,0) 把圆锥底边挪到 y=0；CylinderMesh 的原点在中心。
	var blade_base := 0.11
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = blade
	multimesh.instance_count = 210
	var count := 0
	for i in 70:
		var angle := rng.randf() * TAU
		var radius := 2.2 + rng.randf() * 9.0
		var center := Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		for k in 3:
			var scale_factor := 0.7 + rng.randf() * 0.7
			var basis := Basis(Vector3.RIGHT, (rng.randf() - 0.5) * 0.6)
			basis = Basis(Vector3.UP, rng.randf() * TAU) * basis
			basis = basis * Basis(Vector3.BACK, (rng.randf() - 0.5) * 0.6)
			basis = basis.scaled(Vector3.ONE * scale_factor)
			var offset := Vector3((rng.randf() - 0.5) * 0.12, blade_base * scale_factor,
				(rng.randf() - 0.5) * 0.12)
			multimesh.set_instance_transform(count, Transform3D(basis, center + offset))
			# 实例色同样走线性管线，sRGB 直塞会发白。
			multimesh.set_instance_color(count, LEAF2.lerp(LEAF, rng.randf()).srgb_to_linear())
			count += 1
	var grass := MultiMeshInstance3D.new()
	grass.name = "Grass"
	grass.multimesh = multimesh
	# 参考的草用的是同一套 toon 材质（不加描边，210 根一起画一次）。
	grass.material_override = _toon_flat(Color.WHITE)
	grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(grass)


func _build_light() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-52.0, -38.0, 0.0)
	sun.light_color = Color("#fff6ea")
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 26.0
	sun.shadow_bias = 0.02
	sun.shadow_normal_bias = 1.0
	add_child(sun)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "OrbitCamera"
	camera.fov = 40.0
	camera.near = 0.05
	camera.far = 120.0
	add_child(camera)
	camera.current = true
	camera.position = focus + Vector3(cos(pitch_c) * sin(yaw), sin(pitch_c),
		cos(pitch_c) * cos(yaw)) * dist_c
	camera.look_at(focus, Vector3.UP)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	var panel := VBoxContainer.new()
	panel.position = Vector2(18.0, 16.0)
	panel.add_theme_constant_override("separation", 4)
	layer.add_child(panel)
	var title := Label.new()
	title.text = "3D 程序化蜜袋鼯（Godot 复刻）"
	title.add_theme_font_override("font", _ui_font)
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color("#2f241d"))
	panel.add_child(title)
	var hint := Label.new()
	hint.text = "移动鼠标：爬过去 · 点击远处：跳起滑翔 · 拖动：转视角 · 滚轮：缩放\n空格：骨骼 · R：换一只"
	hint.add_theme_font_override("font", _ui_font)
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", Color("#7b6a5d"))
	panel.add_child(hint)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 16)
	bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	layer.add_child(bar)
	_seed_label = Label.new()
	_seed_label.text = "#1 奶茶"
	_seed_label.add_theme_font_override("font", _ui_font)
	_seed_label.add_theme_font_size_override("font_size", 12)
	_seed_label.add_theme_color_override("font_color", Color("#7b6a5d"))
	_seed_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(_seed_label)
	var regen := _hud_button("换一只")
	regen.pressed.connect(_regenerate)
	bar.add_child(regen)
	var glide := _hud_button("随机滑翔")
	glide.pressed.connect(_random_glide)
	bar.add_child(glide)
	_bones_button = _hud_button("显示骨骼")
	_bones_button.toggle_mode = true
	_bones_button.toggled.connect(func(pressed: bool) -> void:
		show_bones = pressed
		if squirrel != null:
			squirrel.set_bones_visible(pressed))
	bar.add_child(_bones_button)

	var caption := Label.new()
	caption.text = " " + CAPTION + " "
	caption.add_theme_font_override("font", _ui_font)
	caption.add_theme_font_size_override("font_size", 12)
	caption.add_theme_color_override("font_color", Color("#f6ede2"))
	caption.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	caption.add_theme_constant_override("shadow_offset_y", 1)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# 参考这里是一条深色半透明 pill，否则浅色地面上的白字看不清。
	var pill := StyleBoxFlat.new()
	pill.bg_color = Color(36 / 255.0, 27 / 255.0, 22 / 255.0, 0.78)
	pill.set_corner_radius_all(3)
	pill.content_margin_left = 12.0
	pill.content_margin_right = 12.0
	pill.content_margin_top = 4.0
	pill.content_margin_bottom = 4.0
	caption.add_theme_stylebox_override("normal", pill)
	caption.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM,
		Control.PRESET_MODE_MINSIZE, 22)
	layer.add_child(caption)


func _random_glide() -> void:
	var point := _random_point()
	var guard := 0
	while point.distance_to(squirrel.pos) < 2.6 and guard < 30:
		point = _random_point()
		guard += 1
	_glide_to(point)


func _hud_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_override("font", _ui_font)
	button.add_theme_font_size_override("font_size", 12)
	return button


func _system_font() -> Font:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "PingFang SC",
		"Noto Sans CJK SC", "Source Han Sans", "sans-serif"])
	return font


# --- 网格工具 ---------------------------------------------------------------

func _scenery_material(color: Color, outline_width: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = TOON_SHADER
	material.set_shader_parameter("tint", color)
	var hull := ShaderMaterial.new()
	hull.shader = OUTLINE_SHADER
	hull.set_shader_parameter("outline_width", outline_width)
	hull.set_shader_parameter("outline_color", Color("#3b2a21"))
	material.next_pass = hull
	return material


## 只有三阶 toon、不描边（草这种大量小物件用）。
func _toon_flat(color: Color) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = TOON_SHADER
	material.set_shader_parameter("tint", color)
	return material


func _trunk_mesh(top_radius: float, bottom_radius: float, height: float,
		bend: float) -> ArrayMesh:
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = top_radius
	cylinder.bottom_radius = bottom_radius
	cylinder.height = height
	cylinder.radial_segments = 9
	cylinder.rings = 6
	var source := cylinder.get_mesh_arrays()
	var source_verts: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
	var source_indices: PackedInt32Array = source[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 顶点按高度沿 x 弯一下，模仿参考里被 sin 弯过的树干。
	for vertex in source_verts:
		var local_y := vertex.y + height * 0.5
		var offset := sin(local_y / height * PI * 0.9) * bend
		st.add_vertex(Vector3(vertex.x + offset, local_y, vertex.z))
	for index in source_indices:
		st.add_index(index)
	st.generate_normals()
	return st.commit()


func _blob_mesh(size: float, rng: RandomNumberGenerator, jitter: float) -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = size
	sphere.height = size * 2.0
	sphere.radial_segments = 9
	sphere.rings = 6
	var source := sphere.get_mesh_arrays()
	var source_verts: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
	var source_indices: PackedInt32Array = source[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 参考里树冠/石头是 flatShading：关掉平滑组。
	st.set_smooth_group(-1)
	var cache := {}
	for vertex in source_verts:
		var key := "%.3f,%.3f,%.3f" % [vertex.x, vertex.y, vertex.z]
		if not cache.has(key):
			cache[key] = Vector3(1.0 + (rng.randf() - 0.5) * jitter,
				1.0 + (rng.randf() - 0.5) * jitter, 1.0 + (rng.randf() - 0.5) * jitter)
		var scale_vector: Vector3 = cache[key]
		st.add_vertex(vertex * scale_vector)
	for index in source_indices:
		st.add_index(index)
	st.generate_normals()
	return st.commit()


func _damp(rate: float, k: float) -> float:
	return 1.0 - pow(1.0 - rate, k)
