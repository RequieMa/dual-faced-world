extends Node3D
## 轻量 3D 燃烧场 + 黑体辐射体积渲染 + 程序化火焰音频。
##
## 参考 procedural-fire 的结构：低分辨率 3D 标量场（温度/燃料/烟尘）、
## 浮力驱动的半拉格朗日平流、混合燃烧、黑体色温度 LUT 和 raymarch。
## 这里刻意把网格压缩到 20×24×20，并且只在 ~10Hz 更新，先把效果跑通，
## 后续可以换成 GPU compute / 更低分辨率来优化。

signal camera_threat_changed(camera_id: String, threatened: bool)

const FLAME_SHADER := preload("res://shaders/fire_flames.gdshader")
const GRID := Vector3i(24, 28, 24)
const BOX_MIN := Vector3(-20.0, 0.0, -30.0)
# 火场扩大后，机位抬高到 4m 左右；体积顶面仍低于机位，保证能看到火焰顶面。
const BOX_MAX := Vector3(-2.0, 6.0, -13.0)
const SOURCE := Vector3(-17.0, 0.18, -26.5)
const SIM_HZ := 8.0
const FIRE_START_RADIUS := 0.9
const FIRE_MAX_RADIUS := 20.0
const FIRE_GROWTH_PER_SEC := 0.06
const CAMERA_BURN_TIME := 20.0

const CAMERA_BURN_RADIUS := 0.45

# 2D 火线蔓延网格：空间上按燃料/风向各向异性，时间上由燃烧计时推进。
const SPREAD_GRID := Vector2i(48, 48)
const SPREAD_STEP_SECONDS := 0.30
const SPREAD_BURN_SECONDS := 8.0
## 火线点燃概率：基准 + 顺风加成。旧值 0.035/0.38，火头 ~0.3m/s；
## 现在整体压到约 1/3，同时把模拟步长放慢，避免 10 秒烧满舞台。
const SPREAD_RATE_BASE := 0.025
const SPREAD_RATE_WIND := 0.28

var age := 0.0
var radius := FIRE_START_RADIUS
var intensity := 0.0

var _spread_state := PackedByteArray()
var _spread_fuel := PackedFloat32Array()
var _spread_burn := PackedFloat32Array()
var _spread_image: Image = null
var _spread_texture: ImageTexture = null
var _spread_max_radius := FIRE_START_RADIUS
var _wind := Vector2(0.8, 0.6).normalized()

var _temp: PackedFloat32Array
var _fuel: PackedFloat32Array
var _soot: PackedFloat32Array
var _temp_next: PackedFloat32Array
var _fuel_next: PackedFloat32Array
var _soot_next: PackedFloat32Array
var _accum := 0.0
var _time := 0.0
var _texture: ImageTexture3D = null
var _blackbody_lut: ImageTexture = null
var _volume: MeshInstance3D = null
var _flames: Array[MeshInstance3D] = []
var _light: OmniLight3D = null
var _embers: GPUParticles3D = null
var _scorch: MeshInstance3D = null
var _no_go_zone: MeshInstance3D = null
var _no_go_material: ShaderMaterial = null
var _audio: AudioStreamPlayer3D = null
var _audio_stream: AudioStreamWAV = null
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 991
	_init_fields()
	_init_spread()
	_build_blackbody_lut()
	_build_texture()
	_build_volume()
	_build_audio()
	_update_texture()


func tick(delta: float) -> void:
	if delta <= 0.0:
		return
	age += delta
	intensity = clampf(age / 8.0, 0.15, 1.0)
	_tick_spread(delta)
	_accum += delta
	var steps := 0
	while _accum >= 1.0 / SIM_HZ and steps < 3:
		var dt := 1.0 / SIM_HZ
		_step(dt)
		_accum -= dt
		steps += 1
	if steps > 0:
		# 体积 shader 用程序化 FBM，不再每帧重建/上传 3D 纹理。
		_update_volume_uniforms()
		_update_audio()


## 火焰是否已经烧到某个机位（用于 20 秒曝光烧毁判定）。
func threatens_camera(camera_position: Vector3) -> bool:
	if age < 1.0:
		return false
	if not _burning_near_world(camera_position, CAMERA_BURN_RADIUS):
		return false
	return camera_position.y <= BOX_MAX.y + 0.8


func threatens_point(point: Vector3) -> bool:
	if age < 1.0:
		return false
	return _burning_near_world(point, 0.25) and point.y <= BOX_MAX.y + 0.8


## 给飞鼠的火焰敏感点：火心 + 扩张半径上的四个采样点。
func get_fire_points() -> Array[Vector3]:
	var points: Array[Vector3] = [SOURCE + Vector3(0, 0.35, 0)]
	for z in SPREAD_GRID.y:
		for x in SPREAD_GRID.x:
			if _spread_state[z * SPREAD_GRID.x + x] == 0:
				continue
			points.append(_spread_world(x, z) + Vector3(0, 0.35, 0))
			if points.size() >= 24:
				return points
	return points


func debug_stats() -> Dictionary:
	var max_temperature := 0.0
	var max_soot := 0.0
	var max_fuel := 0.0
	for index in _temp.size():
		max_temperature = maxf(max_temperature, _temp[index])
		max_soot = maxf(max_soot, _soot[index])
		max_fuel = maxf(max_fuel, _fuel[index])
	return {"temp": max_temperature, "soot": max_soot, "fuel": max_fuel}


func get_state() -> Dictionary:
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for z in SPREAD_GRID.y:
		for x in SPREAD_GRID.x:
			if _spread_state[z * SPREAD_GRID.x + x] == 0:
				continue
			var p := _spread_world(x, z)
			min_x = minf(min_x, p.x)
			max_x = maxf(max_x, p.x)
			min_z = minf(min_z, p.z)
			max_z = maxf(max_z, p.z)
	var extent := Vector2(maxf(max_x - min_x, 0.0), maxf(max_z - min_z, 0.0))
	return {
		"spread_extent": extent,
		"age": age,
		"radius": radius,
		"intensity": intensity,
		"source": SOURCE,
		"grid": GRID,
		"spread_grid": SPREAD_GRID,
		"spread_cells": _spread_state.count(1),
		"spread_max_radius": _spread_max_radius,
		"wind": _wind,
		"sim_hz": SIM_HZ,
	}


# --- 3D 场 ---------------------------------------------------------------------

func _init_fields() -> void:
	var count := GRID.x * GRID.y * GRID.z
	_temp = _make_field(count)
	_fuel = _make_field(count)
	_soot = _make_field(count)
	_temp_next = _make_field(count)
	_fuel_next = _make_field(count)
	_soot_next = _make_field(count)


func _make_field(count: int) -> PackedFloat32Array:
	var field := PackedFloat32Array()
	field.resize(count)
	return field


func _init_spread() -> void:
	var count := SPREAD_GRID.x * SPREAD_GRID.y
	_spread_state.resize(count)
	_spread_fuel.resize(count)
	_spread_burn.resize(count)
	for z in SPREAD_GRID.y:
		for x in SPREAD_GRID.x:
			var i := z * SPREAD_GRID.x + x
			_spread_state[i] = 0
			_spread_fuel[i] = _rng.randf_range(0.45, 1.0)
			_spread_burn[i] = 0.0
	var source_index := _spread_index_for_world(SOURCE)
	_spread_state[source_index] = 1
	_spread_burn[source_index] = SPREAD_BURN_SECONDS
	_spread_image = Image.create(SPREAD_GRID.x, SPREAD_GRID.y, false, Image.FORMAT_RGBA8)
	_spread_image.fill(Color(0, 0, 0, 0))
	_spread_texture = ImageTexture.create_from_image(_spread_image)


func _spread_index_for_world(point: Vector3) -> int:
	var u := clampf((point.x - BOX_MIN.x) / (BOX_MAX.x - BOX_MIN.x), 0.0, 0.9999)
	var v := clampf((point.z - BOX_MIN.z) / (BOX_MAX.z - BOX_MIN.z), 0.0, 0.9999)
	var x := int(u * SPREAD_GRID.x)
	var z := int(v * SPREAD_GRID.y)
	return z * SPREAD_GRID.x + x


func _spread_world(x: int, z: int) -> Vector3:
	var u := (float(x) + 0.5) / float(SPREAD_GRID.x)
	var v := (float(z) + 0.5) / float(SPREAD_GRID.y)
	return Vector3(lerpf(BOX_MIN.x, BOX_MAX.x, u), SOURCE.y,
		lerpf(BOX_MIN.z, BOX_MAX.z, v))


func _refresh_spread_texture() -> void:
	if _spread_image == null:
		return
	for z in SPREAD_GRID.y:
		for x in SPREAD_GRID.x:
			var state := _spread_state[z * SPREAD_GRID.x + x]
			var color := Color(0, 0, 0, 0)
			if state == 1:
				color = Color(1.0, 0.08, 0.02, 0.62)
			elif state == 2:
				color = Color(0.22, 0.02, 0.01, 0.24)
			_spread_image.set_pixel(x, z, color)
	_spread_texture.update(_spread_image)


func _tick_spread(delta: float) -> void:
	var step_count := clampi(ceili(delta / SPREAD_STEP_SECONDS), 1, 300)
	var step := minf(delta / float(step_count), SPREAD_STEP_SECONDS)
	var gust := 0.22 * sin(age * 0.11)
	_wind = Vector2(0.8, 0.6).rotated(gust).normalized()
	for step_index in step_count:
		var ignite: Array[int] = []
		for z in SPREAD_GRID.y:
			for x in SPREAD_GRID.x:
				var i := z * SPREAD_GRID.x + x
				if _spread_state[i] != 1:
					continue
				for dz in [-1, 0, 1]:
					for dx in [-1, 0, 1]:
						if dx == 0 and dz == 0:
							continue
						var nx: int = x + int(dx)
						var nz: int = z + int(dz)
						if nx < 0 or nz < 0 or nx >= SPREAD_GRID.x or nz >= SPREAD_GRID.y:
							continue
						var ni: int = nz * SPREAD_GRID.x + nx
						if _spread_state[ni] != 0:
							continue
						var direction := Vector2(float(dx), float(dz)).normalized()
						var alignment := maxf(direction.dot(_wind), 0.0)
						# 顺风头部快、侧翼中等、逆风尾部慢；燃料越多越容易接火。
						var rate := (SPREAD_RATE_BASE + SPREAD_RATE_WIND * alignment * alignment) \
							* _spread_fuel[ni] * 0.95
						if _rng.randf() < 1.0 - exp(-rate * step):
							ignite.append(ni)
				_spread_burn[i] = maxf(_spread_burn[i] - step, 0.0)
				if _spread_burn[i] <= 0.0:
					_spread_state[i] = 2
		for ni in ignite:
			if _spread_state[ni] == 0:
				_spread_state[ni] = 1
				_spread_burn[ni] = SPREAD_BURN_SECONDS * _rng.randf_range(0.8, 1.15)
	_spread_max_radius = FIRE_START_RADIUS
	for z in SPREAD_GRID.y:
		for x in SPREAD_GRID.x:
			if _spread_state[z * SPREAD_GRID.x + x] == 0:
				continue
			_spread_max_radius = maxf(_spread_max_radius,
				Vector2(_spread_world(x, z).x - SOURCE.x,
					_spread_world(x, z).z - SOURCE.z).length())
	radius = minf(FIRE_MAX_RADIUS, _spread_max_radius)
	_refresh_spread_texture()


func _burning_near_world(point: Vector3, extra_radius: float = 0.0) -> bool:
	if point.x < BOX_MIN.x or point.x > BOX_MAX.x \
			or point.z < BOX_MIN.z or point.z > BOX_MAX.z:
		return false
	var cx := _spread_index_for_world(point) % SPREAD_GRID.x
	var cz := _spread_index_for_world(point) / SPREAD_GRID.x
	var reach := 1 + int(ceil(extra_radius / 0.4))
	for dz in range(-reach, reach + 1):
		for dx in range(-reach, reach + 1):
			var x := cx + dx
			var z := cz + dz
			if x < 0 or z < 0 or x >= SPREAD_GRID.x or z >= SPREAD_GRID.y:
				continue
			if _spread_state[z * SPREAD_GRID.x + x] != 0:
				return true
	return false


func _index(x: int, y: int, z: int) -> int:
	return (z * GRID.y + y) * GRID.x + x


func _cell_position(x: int, y: int, z: int) -> Vector3:
	var cell := (BOX_MAX - BOX_MIN) / Vector3(GRID)
	return BOX_MIN + Vector3(x + 0.5, y + 0.5, z + 0.5) * cell


func _step(dt: float) -> void:
	_time += dt
	var cell := (BOX_MAX - BOX_MIN) / Vector3(GRID)
	var source_heat := 1050.0

	# Semi-Lagrangian advection with a cheap buoyant + curl-noise velocity.
	for z in GRID.z:
		for y in GRID.y:
			for x in GRID.x:
				var i := _index(x, y, z)
				var temperature := _temp[i]
				var wx := sin(float(y) * 0.7 + float(z) * 0.9 + age * 1.7) * 0.7
				var wz := cos(float(x) * 0.65 + float(z) * 0.4 - age * 1.1) * 0.7
				var wy := 0.65 + clampf((temperature - 293.0) / 900.0, 0.0, 2.4)
				var px := clampi(int(round(x - wx * dt / cell.x)), 0, GRID.x - 1)
				var py := clampi(int(round(y - wy * dt / cell.y)), 0, GRID.y - 1)
				var pz := clampi(int(round(z - wz * dt / cell.z)), 0, GRID.z - 1)
				var s := _index(px, py, pz)
				_temp_next[i] = _temp[s]
				_fuel_next[i] = _fuel[s]
				_soot_next[i] = _soot[s]

	# 火线注入：只在实际燃烧/烧过的 2D 火线网格位置生成 3D 热解区。
	for z in GRID.z:
		for y in GRID.y:
			for x in GRID.x:
				var p := _cell_position(x, y, z)
				if p.y > SOURCE.y + 0.9 or not _burning_near_world(p, 0.22):
					continue
				var i := _index(x, y, z)
				var flicker := 0.72 + 0.28 * sin(_time * 17.0 + p.x * 9.0 + p.z * 7.0)
				var heat := 0.85 + 0.15 * sin(p.x * 4.0 + p.z * 3.0 + _time * 2.0)
				_fuel_next[i] = maxf(_fuel_next[i], (0.60 + 0.25 * heat) * flicker)
				_temp_next[i] = maxf(_temp_next[i], source_heat + heat * 220.0)
				_soot_next[i] = maxf(_soot_next[i], 0.12 * flicker)

	# Mixing-limited burn, cooling and soot transport.
	for z in GRID.z:
		for y in GRID.y:
			for x in GRID.x:
				var i := _index(x, y, z)
				var fuel := _fuel_next[i]
				var burn := minf(fuel, 0.65) * (1.0 - exp(-dt * 2.4))
				_fuel_next[i] = maxf(fuel - burn, 0.0)
				var temperature := _temp_next[i]
				temperature += burn * 2100.0
				temperature -= (temperature - 293.0) * dt * 0.22
				temperature = maxf(temperature, 293.0)
				_temp_next[i] = temperature
				_soot_next[i] = maxf(_soot_next[i] + burn * 0.42, 0.0) * exp(-dt * 0.18)
				# No fire inside the solid floor.
				if y == 0 and _temp_next[i] < 500.0:
					_fuel_next[i] = 0.0
					_soot_next[i] = 0.0

	_temp = _temp_next
	_fuel = _fuel_next
	_soot = _soot_next
	_temp_next = _make_field(GRID.x * GRID.y * GRID.z)
	_fuel_next = _make_field(GRID.x * GRID.y * GRID.z)
	_soot_next = _make_field(GRID.x * GRID.y * GRID.z)


# --- 黑体 LUT / 体积纹理 --------------------------------------------------------

func _build_blackbody_lut() -> void:
	var image := Image.create(256, 2, false, Image.FORMAT_RGBA8)
	for i in 256:
		var temperature := lerpf(700.0, 3000.0, float(i) / 255.0)
		var color := _blackbody_color(temperature)
		image.set_pixel(i, 0, Color(color.r, color.g, color.b, 1.0))
		# 烟尘近似：温度低时比黑体略灰、略蓝，亮度略低。
		var soot := Color(color.r * 0.82 + 0.04, color.g * 0.88 + 0.03,
			color.b * 0.96 + 0.04, 1.0)
		image.set_pixel(i, 1, soot)
	_blackbody_lut = ImageTexture.create_from_image(image)


## sRGB 黑体近似（Tanner Helland / Neil Bartlett），避免把 CIE 全表塞进 shader。
func _blackbody_color(temperature: float) -> Color:
	var t := clampf(temperature, 700.0, 3000.0) / 100.0
	var r: float
	var g: float
	var b: float
	if t <= 66.0:
		r = 255.0
		g = 99.4708025861 * log(t) - 161.1195681661
		b = 0.0
	else:
		r = 329.698727446 * pow(t - 60.0, -0.1332047592)
		g = 288.1221695283 * pow(t - 60.0, -0.0755148492)
		b = 255.0
	if t >= 66.0:
		b = 255.0
	elif t <= 19.0:
		b = 0.0
	else:
		b = 138.5177312231 * log(t - 10.0) - 305.0447927307
	return Color(clampf(r, 0.0, 255.0) / 255.0, clampf(g, 0.0, 255.0) / 255.0,
		clampf(b, 0.0, 255.0) / 255.0, 1.0)


func _build_texture() -> void:
	var slices: Array[Image] = []
	for z in GRID.z:
		var image := Image.create(GRID.x, GRID.y, false, Image.FORMAT_RGBA8)
		slices.append(image)
	_texture = ImageTexture3D.new()
	_texture.create(Image.FORMAT_RGBA8, GRID.x, GRID.y, GRID.z, false, slices)


func _update_texture() -> void:
	if _texture == null:
		return
	# 可见火舌走交叉面片；体积层隐藏时不重建 20 张 3D 切片，避免无谓上传。
	if _volume != null and not _volume.visible:
		return
	var slices: Array[Image] = []
	for z in GRID.z:
		var image := Image.create(GRID.x, GRID.y, false, Image.FORMAT_RGBA8)
		for y in GRID.y:
			for x in GRID.x:
				var i := _index(x, y, z)
				var heat := clampf((_temp[i] - 293.0) / 2200.0, 0.0, 1.0)
				var soot := clampf(_soot[i], 0.0, 1.0)
				var fuel := clampf(_fuel[i], 0.0, 1.0)
				image.set_pixel(x, y, Color(heat, soot, fuel, 1.0))
		slices.append(image)
	_texture.update(slices)


# --- 视觉 / 音频 ---------------------------------------------------------------

func _build_volume() -> void:
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/procedural_fire.gdshader")
	material.set_shader_parameter("fire_tex", _texture)
	material.set_shader_parameter("blackbody_lut", _blackbody_lut)
	material.set_shader_parameter("box_min", BOX_MIN)
	material.set_shader_parameter("box_max", BOX_MAX)
	material.set_shader_parameter("source_pos", SOURCE)
	material.set_shader_parameter("fire_radius", FIRE_START_RADIUS)
	material.set_shader_parameter("fire_height", 2.0)
	material.set_shader_parameter("intensity", intensity)
	_volume = MeshInstance3D.new()
	_volume.name = "FireVolume"
	var box := BoxMesh.new()
	box.size = BOX_MAX - BOX_MIN
	_volume.mesh = box
	_volume.position = (BOX_MIN + BOX_MAX) * 0.5
	_volume.material_override = material
	_volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 参考 procedural-fire：真的用体积 raymarch 出火焰，而不是发光方盒。
	_volume.visible = true
	add_child(_volume)
	_build_flames()


func _build_flames() -> void:
	# 多层 billboard：主火舌 + 两侧偏移的小火舌，避免看到一根均匀的光柱。
	for index in 4:
		var flame := MeshInstance3D.new()
		flame.name = "Flame_%d" % index
		var quad := QuadMesh.new()
		quad.size = Vector2(1.5, 2.5)
		flame.mesh = quad
		var offsets := [Vector3(0, 0, 0), Vector3(-0.42, 0, 0.18),
			Vector3(0.42, 0, -0.18), Vector3(0.08, 0, 0.36)]
		flame.position = SOURCE + offsets[index] + Vector3(0, 1.25, 0)
		flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flame.visible = false
		var material := ShaderMaterial.new()
		material.shader = FLAME_SHADER
		material.set_shader_parameter("blackbody_lut", _blackbody_lut)
		material.set_shader_parameter("intensity", 0.0)
		material.set_shader_parameter("seed", float(index) * 3.1)
		flame.material_override = material
		add_child(flame)
		_flames.append(flame)
	# 火光：让舞台/幕布/地面被火焰照亮，而不是只看到一张贴片。
	_light = OmniLight3D.new()
	_light.name = "FireLight"
	_light.position = SOURCE + Vector3(0, 1.15, 0)
	_light.light_color = Color(1.0, 0.35, 0.08)
	_light.light_energy = 2.0
	_light.omni_range = 7.0
	add_child(_light)
	# 地面焦痕随火焰半径扩大，给“正在扩张”一个明确读数。
	_scorch = MeshInstance3D.new()
	_scorch.name = "FireScorch"
	var scorch_mesh := PlaneMesh.new()
	scorch_mesh.size = Vector2(1, 1)
	_scorch.mesh = scorch_mesh
	var scorch_mat := ShaderMaterial.new()
	scorch_mat.shader = preload("res://shaders/fire_scorch.gdshader")
	_scorch.material_override = scorch_mat
	_scorch.position = SOURCE + Vector3(0, 0.025, 0)
	add_child(_scorch)

	# 火焰不可进入区域：红色、带噪声边缘的地面禁区，和火半径同步扩张。
	_no_go_zone = MeshInstance3D.new()
	_no_go_zone.name = "FireNoGoZone"
	var zone_mesh := PlaneMesh.new()
	zone_mesh.size = Vector2(BOX_MAX.x - BOX_MIN.x, BOX_MAX.z - BOX_MIN.z)
	_no_go_zone.mesh = zone_mesh
	_no_go_zone.position = Vector3((BOX_MIN.x + BOX_MAX.x) * 0.5, 0.20,
		(BOX_MIN.z + BOX_MAX.z) * 0.5)
	_no_go_material = ShaderMaterial.new()
	_no_go_material.shader = preload("res://shaders/fire_no_go_zone.gdshader")
	_no_go_material.set_shader_parameter("spread_mask", _spread_texture)
	_no_go_material.set_shader_parameter("zone_time", age)
	_no_go_zone.material_override = _no_go_material
	_no_go_zone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_no_go_zone)
	_build_embers()


func _build_embers() -> void:
	_embers = GPUParticles3D.new()
	_embers.name = "FireEmbers"
	_embers.amount = 44
	_embers.lifetime = 1.4
	_embers.preprocess = 1.2
	_embers.position = SOURCE + Vector3(0, 0.5, 0)
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(0.45, 0.12, 0.45)
	process.direction = Vector3(0, 1, 0)
	process.spread = 18.0
	process.initial_velocity_min = 0.2
	process.initial_velocity_max = 0.9
	process.gravity = Vector3(0, 1.5, 0)
	process.scale_min = 0.5
	process.scale_max = 1.4
	process.color = Color(1.0, 0.35, 0.05)
	_embers.process_material = process
	var ember_mesh := SphereMesh.new()
	ember_mesh.radius = 0.022
	ember_mesh.height = 0.044
	var ember_material := StandardMaterial3D.new()
	ember_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ember_material.albedo_color = Color(1.0, 0.35, 0.05)
	ember_material.emission_enabled = true
	ember_material.emission = Color(1.0, 0.25, 0.02)
	ember_material.emission_energy_multiplier = 4.0
	ember_mesh.material = ember_material
	_embers.draw_pass_1 = ember_mesh
	add_child(_embers)


func _update_volume_uniforms() -> void:
	if _volume == null or _volume.material_override == null:
		return
	var material := _volume.material_override as ShaderMaterial
	material.set_shader_parameter("intensity", intensity)
	material.set_shader_parameter("source_pos", SOURCE)
	material.set_shader_parameter("fire_radius", maxf(radius, 0.35))
	material.set_shader_parameter("fire_height", minf(2.55, 1.8 + radius * 0.20))
	var flame_width := 0.9 + radius * 1.15
	var flame_height := 2.0 + radius * 0.85
	for index in _flames.size():
		var flame := _flames[index]
		if flame == null:
			continue
		var width_scale := 1.0 if index == 0 else (0.42 if index < 3 else 0.30)
		var height_scale := 1.0 if index == 0 else (0.66 if index < 3 else 0.48)
		flame.scale = Vector3(flame_width * width_scale,
			flame_height * height_scale / 2.5, 1.0)
		var offset := Vector3(0, 0, 0)
		if index > 0:
			offset = [Vector3(-0.42, 0, 0.18), Vector3(0.42, 0, -0.18),
				Vector3(0.08, 0, 0.36)][index - 1]
		flame.position = SOURCE + offset + Vector3(0, flame_height * height_scale * 0.5, 0)
		var flame_material := flame.material_override as ShaderMaterial
		var layer_intensity := 0.55 if index == 0 else 0.75
		flame_material.set_shader_parameter("intensity",
			intensity * layer_intensity * (0.82 + 0.18 * sin(age * 2.0 + index)))
	if _light != null:
		_light.light_energy = 1.5 + intensity * 3.0 + 0.5 * sin(age * 8.0)
		_light.omni_range = 5.0 + radius * 1.4
	if _embers != null:
		_embers.amount_ratio = clampf(0.25 + intensity * 0.75, 0.0, 1.0)
	if _scorch != null:
		_scorch.scale = Vector3(radius * 1.35, 1.0, radius * 1.35)
	if _no_go_material != null:
		_no_go_material.set_shader_parameter("zone_time", age)


func _build_audio() -> void:
	var samples := 22050
	var bytes := PackedByteArray()
	bytes.resize(samples * 2)
	var low := 0.0
	var crackle := 0.0
	for i in samples:
		var noise := _rng.randf_range(-1.0, 1.0)
		low = lerpf(low, noise, 0.035)
		if _rng.randf() < 0.0012:
			crackle = _rng.randf_range(0.25, 0.9)
		crackle *= 0.92
		var value := low * 0.55 + noise * 0.08 + crackle * (noise * 0.8 + low)
		value = clampf(value, -1.0, 1.0)
		var sample := int(value * 32767.0)
		bytes[i * 2] = sample & 0xFF
		bytes[i * 2 + 1] = (sample >> 8) & 0xFF
	_audio_stream = AudioStreamWAV.new()
	_audio_stream.format = AudioStreamWAV.FORMAT_16_BITS
	_audio_stream.mix_rate = samples
	_audio_stream.stereo = false
	_audio_stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	_audio_stream.loop_begin = 0
	_audio_stream.loop_end = samples
	_audio_stream.data = bytes
	_audio = AudioStreamPlayer3D.new()
	_audio.name = "FireAudio"
	_audio.stream = _audio_stream
	_audio.position = SOURCE + Vector3(0, 0.4, 0)
	_audio.unit_size = 4.0
	_audio.max_distance = 30.0
	_audio.volume_db = -22.0
	add_child(_audio)
	_audio.play()


func _update_audio() -> void:
	if _audio == null:
		return
	_audio.volume_db = lerpf(-22.0, -7.0, intensity)
	_audio.pitch_scale = 0.94 + intensity * 0.1
