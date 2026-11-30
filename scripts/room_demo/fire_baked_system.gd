extends "res://scripts/room_demo/fire_system.gd"
## 主场景的舞台火：玩法层完全沿用 fire_system.gd（2D 火线、灼烧判定、
## 机位烧毁、焦痕、禁区、音频、飞鼠火源点），视觉换成离线烘焙的 flipbook 小火片。
##
## 关键点：火焰不是固定大小的 billboard，而是按 `_spread_state` 的红色火线格点
## 铺小火片。active 格（state=1）给高火片，烧过的格（state=2）给矮的余烬火片，
## 所以火焰的 footprint / 疏密会跟着红线一起长，而不是一个固定方块。
##
## 烘焙产物（不入库，放在 external-assets/generated/）：
##   fire_flipbook.png  8×8 图集，每帧是参考 GPU 求解器 + 体积 raymarch 的最终画面；
##   fire_flipbook.json 每帧 8 个提取火光的位置/颜色/权重。
## 没有产物时自动回退旧 fire_system 的视觉。

const FLIPBOOK_SHADER := preload("res://shaders/fire_flipbook.gdshader")
const FLIPBOOK_TEXTURE := "res://external-assets/generated/fire_flipbook.png"
const LIGHT_DATA := "res://external-assets/generated/fire_flipbook.json"
const REF_FPS := 30.0
const MAX_CARDS := 32
const ACTIVE_CARD_HEIGHT := 1.30
const BURNED_CARD_HEIGHT := 0.42
const CARD_REFRESH_SECONDS := 0.20
const LIGHT_ENERGY_SCALE := 1.5
const LIGHT_RANGE := 7.0

var baked_ready := false
var frame_count := 0
var _card_root: Node3D
var _card_pool: Array[MeshInstance3D] = []
var _card_materials: Array[ShaderMaterial] = []
var _visible_cards := 0
var _light_root: Node3D
var _baked_lights: Array[OmniLight3D] = []
var _light_frames: Array = []
var _light_anchor := Vector3.ZERO
var _light_scale := 1.0
var _frame_clock := 0.0
var _frame_cursor := 0.0
var _refresh_accum := 0.0
var _card_rng := RandomNumberGenerator.new()


func _build_volume() -> void:
	super._build_volume()
	_build_baked_fire()


func _build_baked_fire() -> void:
	var image := Image.load_from_file(ProjectSettings.globalize_path(FLIPBOOK_TEXTURE))
	if image == null or image.is_empty():
		push_warning("StageFire: 缺少 flipbook 烘焙图，回退到旧火焰视觉")
		return
	var lights := _load_light_frames()
	if lights.is_empty():
		push_warning("StageFire: 缺少 flipbook 火光数据，回退到旧火焰视觉")
		return

	var texture := ImageTexture.create_from_image(image)
	frame_count = lights.size()
	_light_frames = lights
	_card_rng.seed = 20261130

	_card_root = Node3D.new()
	_card_root.name = "BakedFireCards"
	add_child(_card_root)
	for index in MAX_CARDS:
		var quad := QuadMesh.new()
		quad.size = Vector2.ONE
		var card := MeshInstance3D.new()
		card.name = "BakedFireCard_%d" % index
		card.mesh = quad
		card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		card.visible = false
		var material := ShaderMaterial.new()
		material.shader = FLIPBOOK_SHADER
		material.set_shader_parameter("flipbook", texture)
		material.set_shader_parameter("grid", Vector2(8.0, 8.0))
		material.set_shader_parameter("uv_scale", Vector2.ONE)
		material.set_shader_parameter("uv_offset", Vector2.ZERO)
		material.set_shader_parameter("frame", 0.0)
		material.set_shader_parameter("phase", float(_card_rng.randi_range(0, 63)))
		material.set_shader_parameter("intensity", 1.0)
		material.set_shader_parameter("tint", Color(1.0, 0.90, 0.80))
		card.material_override = material
		_card_root.add_child(card)
		_card_pool.append(card)
		_card_materials.append(material)

	_light_root = Node3D.new()
	_light_root.name = "BakedFireLights"
	add_child(_light_root)
	for index in 8:
		var light := OmniLight3D.new()
		light.name = "FireLight_%d" % index
		light.light_color = Color(1.0, 0.45, 0.16)
		light.light_energy = 0.0
		light.omni_range = LIGHT_RANGE
		light.shadow_enabled = false
		light.light_specular = 0.25
		_light_root.add_child(light)
		_baked_lights.append(light)

	for flame in _flames:
		flame.visible = false
		flame.queue_free()
	_flames.clear()
	baked_ready = true
	# 旧体积火不再需要。
	var legacy := find_child("FireVolume", true, false)
	if legacy != null:
		legacy.queue_free()
	_volume = _card_pool[0]
	_refresh_cards()
	_update_baked_lights()


func _load_light_frames() -> Array:
	if not FileAccess.file_exists(LIGHT_DATA):
		return []
	var file := FileAccess.open(LIGHT_DATA, FileAccess.READ)
	if file == null:
		return []
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		return []
	var frames = parsed.get("lights", [])
	if not frames is Array or frames.is_empty():
		return []
	return frames


func tick(delta: float) -> void:
	super.tick(delta)
	if not baked_ready:
		return
	_frame_clock += maxf(delta, 0.0)
	_frame_cursor = fmod(_frame_clock * REF_FPS, float(frame_count))
	for index in _visible_cards:
		_card_materials[index].set_shader_parameter("frame", _frame_cursor)
	_refresh_accum += maxf(delta, 0.0)
	if _refresh_accum >= CARD_REFRESH_SECONDS:
		_refresh_accum = 0.0
		_refresh_cards()
	_update_baked_lights()


func _update_volume_uniforms() -> void:
	if not baked_ready:
		super._update_volume_uniforms()
		return
	if _scorch != null:
		_scorch.scale = Vector3(radius * 1.35, 1.0, radius * 1.35)
	if _no_go_material != null:
		_no_go_material.set_shader_parameter("zone_time", age)
	if _embers != null:
		_embers.amount_ratio = clampf(0.25 + intensity * 0.75, 0.0, 1.0)
		_embers.position = _light_anchor + Vector3(0.0, 0.3, 0.0)
	if _light != null:
		_light.light_energy = 0.6 + intensity * 0.5
		_light.omni_range = 6.0 + radius * 0.8


## 从红色火线网格抽样，把火片铺到 state=1（active）和 state=2（烧过）的格子上。
func _refresh_cards() -> void:
	if not baked_ready:
		return
	var active_cells: Array[int] = []
	var burned_cells: Array[int] = []
	for z in SPREAD_GRID.y:
		for x in SPREAD_GRID.x:
			var index := z * SPREAD_GRID.x + x
			var state := _spread_state[index]
			if state == 1:
				active_cells.append(index)
			elif state == 2:
				burned_cells.append(index)

	var selected: Array[int] = []
	var active_budget := MAX_CARDS if active_cells.size() <= MAX_CARDS else int(MAX_CARDS * 0.8)
	_select_even(active_cells, active_budget, selected)
	_select_even(burned_cells, MAX_CARDS - selected.size(), selected)

	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for card_index in _card_pool.size():
		var card := _card_pool[card_index]
		if card_index >= selected.size():
			card.visible = false
			continue
		var cell_index := selected[card_index]
		var cell_x := cell_index % SPREAD_GRID.x
		var cell_z := cell_index / SPREAD_GRID.x
		var state := _spread_state[cell_index]
		var is_active := state == 1
		var base_height := ACTIVE_CARD_HEIGHT if is_active else BURNED_CARD_HEIGHT
		var height := base_height * (0.62 + 0.38 * intensity)
		var width := height
		var jitter := Vector2(_card_rng.randf_range(-0.16, 0.16),
			_card_rng.randf_range(-0.16, 0.16))
		var position := _spread_world(cell_x, cell_z) + Vector3(jitter.x, 0.0, jitter.y)
		card.position = Vector3(position.x, SOURCE.y + height * 0.5, position.z)
		var quad := card.mesh as QuadMesh
		quad.size = Vector2(width, height)
		card.visible = true
		_card_materials[card_index].set_shader_parameter("intensity",
			(0.95 if is_active else 0.24) * clampf(0.55 + intensity * 0.45, 0.0, 1.0))
		_card_materials[card_index].set_shader_parameter("tint",
			Color(1.0, 0.86, 0.72) if is_active else Color(0.85, 0.45, 0.28))
		min_x = minf(min_x, position.x)
		max_x = maxf(max_x, position.x)
		min_z = minf(min_z, position.z)
		max_z = maxf(max_z, position.z)
	_visible_cards = mini(selected.size(), _card_pool.size())
	_light_anchor = Vector3((min_x + max_x) * 0.5, SOURCE.y, (min_z + max_z) * 0.5)
	var extent := maxf(max_x - min_x, max_z - min_z)
	_light_scale = clampf(extent / 1.77, 0.7, 1.8)
	if _light_root != null:
		_light_root.position = _light_anchor


func _select_even(cells: Array[int], count: int, out_cells: Array[int]) -> void:
	if count <= 0 or cells.is_empty():
		return
	var step := maxf(1.0, float(cells.size()) / float(count))
	for slot in count:
		var index := clampi(int(floor(slot * step)), 0, cells.size() - 1)
		var cell := cells[index]
		if not out_cells.has(cell):
			out_cells.append(cell)


func _update_baked_lights() -> void:
	if _light_frames.is_empty() or _baked_lights.is_empty():
		return
	var base := int(floor(_frame_cursor)) % _light_frames.size()
	var next := (base + 1) % _light_frames.size()
	var blend: float = _frame_cursor - floor(_frame_cursor)
	var current: Array = _light_frames[base]
	var following: Array = _light_frames[next]
	for index in _baked_lights.size():
		var light := _baked_lights[index]
		var a: Dictionary = current[index] if index < current.size() else {}
		var b: Dictionary = following[index] if index < following.size() else a
		var weight := lerpf(float(a.get("weight", 0.0)), float(b.get("weight", 0.0)), blend)
		if weight <= 0.0:
			light.light_energy = 0.0
			continue
		var p := _lerp_vec3(a.get("pos", [0.0, 0.0, 0.0]),
			b.get("pos", [0.0, 0.0, 0.0]), blend)
		var c := _lerp_vec3(a.get("color", [1.0, 0.5, 0.2]),
			b.get("color", [1.0, 0.5, 0.2]), blend)
		light.position = p * _light_scale
		light.light_color = Color(c.x, c.y, c.z)
		light.light_energy = clampf(weight, 0.0, 1.5) * LIGHT_ENERGY_SCALE
		light.omni_range = (LIGHT_RANGE + weight * 4.0) * _light_scale


func _lerp_vec3(a, b, t: float) -> Vector3:
	var va := Vector3(float(a[0]), float(a[1]), float(a[2]))
	var vb := Vector3(float(b[0]), float(b[1]), float(b[2]))
	return va.lerp(vb, t)


func get_state() -> Dictionary:
	var state: Dictionary = super.get_state()
	state["renderer"] = "baked_flipbook" if baked_ready else "legacy_fallback"
	state["baked_ready"] = baked_ready
	state["baked_frames"] = frame_count
	state["fire_cards"] = _visible_cards
	state["light_scale"] = _light_scale
	return state
