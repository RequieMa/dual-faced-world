class_name FireSim
extends RefCounted
## GPU fire solver, a Godot RenderingDevice port of the reference procedural-fire project.
##
## The compute runs on a local RenderingDevice; the flame/soot textures and the blackbody LUT are
## created on the renderer's device and shared in as texture extensions, so the scene shaders can
## sample them directly (Godot's supported compute-on-renderer-textures pattern).
##
## Fields (RGBA16F 3D textures, as in src/sim.js):
##   vel  : xyz velocity (m/s), w = target divergence phi (1/s)
##   S    : x theta = (T-293)/1000, y fuel, z soot (ppm), w heat-release q (1e4 K/s)
##   S2   : x combustion products, y gas age (s), z organic smoke, w CO fraction of the fuel
##   vort : curl(vel), w = |curl|
##   geo  : r pyrolysis band, g coal bed, b solid, a log SDF
## Step: MacCormack advection -> curl -> sources/combustion/forces -> divergence ->
##       multigrid V-cycle Poisson -> projection.  Light extraction runs once per step.

const SHADER_DIR := "res://shaders/fire/"
const NOISE_N := 64
const LIGHT_N := 8
const SPARK_N := 256
const FireColorScript = preload("res://scripts/fire/fire_color.gd")

# SIM_DEFAULTS of src/sim.js (same physical calibration).
const DEFAULTS := {
	"fuelSrc": 0.13, "bedFuel": 0.16, "srcTemp": 0.75, "bedTemp": 0.82,
	"srcVel": 0.25, "srcFreq": 35.0, "srcSpeed": 0.06, "srcThresh": 0.0,
	"ignT": 550.0, "kMix": 30.0, "rs": 4.7, "heatOut": 7700.0, "expansion": 0.7,
	"sootForm": 25.0, "sootOx": 30.0, "radCool": 0.25,
	"coolRate": 3.0, "sootDissip": 0.4, "smokeDissip": 0.3, "vitDecay": 1.5, "fuelDissip": 0.3,
	"buoyancy": 26.8, "vortEps": 8.0, "turbAmp": 0.8, "turbFreq": 1.5, "turbRise": 1.5,
	"turbEvolve": 0.6, "windX": 0.0, "windZ": 0.0, "gust": 0.0, "intensity": 1.0,
	"velDissip": 0.05, "bedRadius": 0.22, "logSrc": 1.0, "burstX": 0.0, "burstY": 0.0,
	"burstZ": 0.0, "burstAmt": 0.0, "smolder": 0.02, "sponge": 1.0, "visc": 0.0,
	"lamAge": 0.0, "anchorFreq": 1.6, "srcFloor": 0.25, "anchorGain": 0.95,
	"hotR0": 0.12, "hotR1": 0.45, "hotY1": 0.5, "seed": 0.0,
}

var rd: RenderingDevice          # local compute device
var _main_rd: RenderingDevice    # renderer device (texture sharing only)
var res: Vector3i = Vector3i(80, 120, 80)
var size: Vector3 = Vector3(1.2, 1.8, 1.2)
var dx: float = 0.015
var origin: Vector3 = Vector3(-0.6, 0.0, -0.6)
var params: Dictionary = DEFAULTS.duplicate(true)
var time: float = 0.0
var frame: int = 0
var vcycles: int = 2

var _shaders: Dictionary = {}
var _pipelines: Dictionary = {}
var _sets: Dictionary = {}
var _params_buf: RID
var _params_data := PackedFloat32Array()
var _noise_uniform: RID
var _sharpen_buf: RID

# shared with the renderer: local bindings + main-device RIDs (+ wrappers)
var _s_local: RID
var _s2_local: RID
var _s_sharp_local: RID
var _curl_local: RID
var _bb_local: RID
var _spark_main: RID
var _spark_local: RID
var _spark_wrapper: Texture3DRD
var _spark_params_buf: RID
var _spark_carry := 0.0
var _spark_cursor := 0
var _spark_burst_q := 0.0
var _vel_buf: RID
var _vel_small := Vector3i.ZERO
var _vel_data := PackedFloat32Array()
var _s_main: RID
var _s2_main: RID
var _s_sharp_main: RID
var _curl_main: RID
var _bb_main: RID

var _vel_local: RID
var _vel_main: RID
var _vel_wrapper: Texture3DRD
var _vel_x: RID
var _vel_y: RID
var _s_x: RID
var _s_y: RID
var _s2_x: RID
var _s2_y: RID
var _vort: RID
var _geo: RID
var _noise: RID

var _s_wrapper: Texture3DRD
var _s_sharp_wrapper: Texture3DRD
var _s2_wrapper: Texture3DRD
var _curl_wrapper: Texture3DRD
var _bb_wrapper: Texture2DRD

var _stats_buf: RID
var _profile_buf: RID
var _row_buf: RID
var _lights_buf: RID
var _lstate_buf: RID
var _lut_buf: RID
var _log_buf: RID
var _lights: Array = []

var _levels: Array = []      # { dims: Vector3i, h: float, p: RID, b: RID, u: [RID, RID] }
var _coarse_iters: int = 16
var _geo_ready := false
var _last_light_time := -1.0
var _ready := false


func initialize(main_rd: RenderingDevice, logs: PackedFloat32Array, seed_value: int = 0) -> bool:
	_main_rd = main_rd
	if _main_rd == null:
		return false
	rd = RenderingServer.create_local_rendering_device()
	if rd == null:
		push_error("fire: could not create a local RenderingDevice")
		return false
	params["seed"] = float(seed_value)
	dx = size.x / float(res.x)
	origin = Vector3(-size.x * 0.5, 0.0, -size.z * 0.5)
	_params_data.resize(64)

	_compile_all()
	if _shaders.is_empty():
		return false
	_build_levels()
	_create_textures()
	_create_buffers(logs)
	_create_sets()
	_ready = true
	return true


func _compile_all() -> void:
	var names := ["geo", "adv1", "adv2", "curl", "forces", "div", "smooth", "restrict",
		"prolong", "project", "lights", "sharpen", "noise_gen", "curl_gen", "stats", "profile", "sparks", "downsample"]
	for name in names:
		var path: String = SHADER_DIR + String(name) + ".glsl"
		var compiled := _compile_shader(path)
		if compiled.is_empty():
			push_error("fire: failed to compile " + path)
			_shaders.clear()
			return
		_shaders[name] = compiled["shader"]
		_pipelines[name] = compiled["pipeline"]


func _compile_shader(path: String) -> Dictionary:
	var source := RDShaderSource.new()
	source.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	var code := FileAccess.get_file_as_string(path)
	if code.is_empty():
		push_error("fire: missing shader " + path)
		return {}
	code = code.replace("#[compute]\r\n", "").replace("#[compute]\n", "")
	source.set_stage_source(RenderingDevice.SHADER_STAGE_COMPUTE, code)
	var spirv := rd.shader_compile_spirv_from_source(source)
	if not String(spirv.compile_error_compute).is_empty():
		push_error("fire: %s: %s" % [path, spirv.compile_error_compute])
		return {}
	var shader := rd.shader_create_from_spirv(spirv)
	var pipeline := rd.compute_pipeline_create(shader)
	if not rd.compute_pipeline_is_valid(pipeline):
		push_error("fire: invalid pipeline " + path)
		return {}
	return {"shader": shader, "pipeline": pipeline}


func _build_levels() -> void:
	_levels.clear()
	var dims := res
	var h := dx
	while true:
		_levels.append({"dims": dims, "h": h})
		if dims.x % 2 != 0 or dims.y % 2 != 0 or dims.z % 2 != 0 or mini(dims.x, mini(dims.y, dims.z)) <= 6:
			break
		dims = Vector3i(dims.x / 2, dims.y / 2, dims.z / 2)
		h *= 2.0
	var coarse: Vector3i = _levels[_levels.size() - 1]["dims"]
	var mu := (cos(PI / float(coarse.x)) + cos(PI / float(2 * coarse.y)) + cos(PI / float(coarse.z))) / 3.0
	_coarse_iters = clampi(int(ceil(log(0.05) / log(mu * mu))), 8, 64)


func _format3d(format: int, dims: Vector3i) -> RDTextureFormat:
	var f := RDTextureFormat.new()
	f.width = dims.x
	f.height = dims.y
	f.depth = dims.z
	f.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	f.format = format
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return f


func _local_tex3d(format: int, dims: Vector3i) -> RID:
	return rd.texture_create(_format3d(format, dims), RDTextureView.new(), [])


func _shared_tex3d(format: int, dims: Vector3i) -> Array:
	var f := _format3d(format, dims)
	var main := _main_rd.texture_create(f, RDTextureView.new(), [])
	var handle := _main_rd.get_driver_resource(RenderingDevice.DRIVER_RESOURCE_TEXTURE, main, 0)
	var local := rd.texture_create_from_extension(RenderingDevice.TEXTURE_TYPE_3D, format, 1,
		f.usage_bits, handle, dims.x, dims.y, dims.z, 1)
	return [main, local]


func _create_textures() -> void:
	var rgba := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	var r32 := RenderingDevice.DATA_FORMAT_R32_SFLOAT
	var rgba32 := RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT

	var s_pair := _shared_tex3d(rgba, res)
	_s_main = s_pair[0]
	_s_local = s_pair[1]
	var s2_pair := _shared_tex3d(rgba, res)
	_s2_main = s2_pair[0]
	_s2_local = s2_pair[1]
	var sharp_pair := _shared_tex3d(rgba, res)
	_s_sharp_main = sharp_pair[0]
	_s_sharp_local = sharp_pair[1]
	var curl_pair := _shared_tex3d(rgba, Vector3i(NOISE_N, NOISE_N, NOISE_N))
	_curl_main = curl_pair[0]
	_curl_local = curl_pair[1]

	var vel_pair := _shared_tex3d(rgba, res)
	_vel_main = vel_pair[0]
	_vel_local = vel_pair[1]
	_vel_x = _local_tex3d(rgba, res)
	_vel_y = _local_tex3d(rgba, res)
	_s_x = _local_tex3d(rgba, res)
	_s_y = _local_tex3d(rgba, res)
	_s2_x = _local_tex3d(rgba, res)
	_s2_y = _local_tex3d(rgba, res)
	_vort = _local_tex3d(rgba, res)
	_geo = _local_tex3d(rgba, res)
	_noise = _local_tex3d(rgba, Vector3i(NOISE_N, NOISE_N, NOISE_N))
	for level in _levels:
		level["p"] = _local_tex3d(r32, level["dims"])
		level["b"] = _local_tex3d(r32, level["dims"])
		var u0 := rd.uniform_buffer_create(32, _zero_bytes(32))
		var u1 := rd.uniform_buffer_create(32, _zero_bytes(32))
		var d: Vector3i = level["dims"]
		var h: float = level["h"]
		rd.buffer_update(u0, 0, 32, PackedFloat32Array([d.x, d.y, d.z, h, 0, 0, 0, 0]).to_byte_array())
		rd.buffer_update(u1, 0, 32, PackedFloat32Array([d.x, d.y, d.z, h, 1, 0, 0, 0]).to_byte_array())
		level["u"] = [u0, u1]

	_s_wrapper = Texture3DRD.new()
	_s_wrapper.texture_rd_rid = _s_main
	_s_sharp_wrapper = Texture3DRD.new()
	_s_sharp_wrapper.texture_rd_rid = _s_sharp_main
	_s2_wrapper = Texture3DRD.new()
	_s2_wrapper.texture_rd_rid = _s2_main
	_curl_wrapper = Texture3DRD.new()
	_curl_wrapper.texture_rd_rid = _curl_main
	_vel_wrapper = Texture3DRD.new()
	_vel_wrapper.texture_rd_rid = _vel_main

	var lut := FireColorScript.blackbody_lut(256, 400.0, 3000.0, 5000.0)
	var f := RDTextureFormat.new()
	f.width = 256
	f.height = 2
	f.depth = 1
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	f.format = rgba32
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT \
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_bb_main = _main_rd.texture_create(f, RDTextureView.new(), [lut.get_data()])
	var bb_handle := _main_rd.get_driver_resource(RenderingDevice.DRIVER_RESOURCE_TEXTURE, _bb_main, 0)
	_bb_local = rd.texture_create_from_extension(RenderingDevice.TEXTURE_TYPE_2D, rgba32, 1,
		f.usage_bits, bb_handle, 256, 2, 1, 1)
	_bb_wrapper = Texture2DRD.new()
	_bb_wrapper.texture_rd_rid = _bb_main

	# spark particle data, shared with the renderer's vertex shader (256 quads, 3D texture so it
	# uses the same proven sharing path as the flame fields)
	var spark_pair := _shared_tex3d(rgba32, Vector3i(SPARK_N, 4, 1))
	_spark_main = spark_pair[0]
	_spark_local = spark_pair[1]
	_spark_wrapper = Texture3DRD.new()
	_spark_wrapper.texture_rd_rid = _spark_main


func _zero_bytes(n: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(n)
	return data


func _create_buffers(logs: PackedFloat32Array) -> void:
	_log_buf = rd.storage_buffer_create(logs.size() * 4, logs.to_byte_array())
	_lights_buf = rd.storage_buffer_create(LIGHT_N * 2 * 16, _zero_bytes(LIGHT_N * 2 * 16))
	_lstate_buf = rd.storage_buffer_create(LIGHT_N * 3 * 16, _zero_bytes(LIGHT_N * 3 * 16))
	_lut_buf = rd.uniform_buffer_create(16, _zero_bytes(16))
	rd.buffer_update(_lut_buf, 0, 16, PackedFloat32Array([400.0, 3000.0, 256.0, 0.35]).to_byte_array())
	_params_buf = rd.uniform_buffer_create(256, _zero_bytes(256))
	_noise_uniform = rd.uniform_buffer_create(16, _zero_bytes(16))
	rd.buffer_update(_noise_uniform, 0, 16, PackedFloat32Array([float(params.get("seed", 0.0)), 0, 0, 0]).to_byte_array())
	_stats_buf = rd.storage_buffer_create(80, _zero_bytes(80))
	_profile_buf = rd.storage_buffer_create(2048, _zero_bytes(2048))
	_row_buf = rd.uniform_buffer_create(16, _zero_bytes(16))
	_spark_params_buf = rd.uniform_buffer_create(48, _zero_bytes(48))
	_vel_small = Vector3i((res.x + 3) / 4, (res.y + 3) / 4, (res.z + 3) / 4)
	_vel_buf = rd.storage_buffer_create(_vel_small.x * _vel_small.y * _vel_small.z * 16,
		_zero_bytes(_vel_small.x * _vel_small.y * _vel_small.z * 16))
	_sharpen_buf = rd.uniform_buffer_create(16, _zero_bytes(16))
	rd.buffer_update(_sharpen_buf, 0, 16, PackedFloat32Array([0.55, 0.0, 0.0, 0.0]).to_byte_array())


func _image(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(rid)
	return u


func _uniform_buffer(binding: int, rid: RID, type: int = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	u.add_id(rid)
	return u


func _create_sets() -> void:
	_sets["adv1"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _vel_local), _image(2, _s_local), _image(3, _s2_local),
		_image(4, _vel_x), _image(5, _s_x), _image(6, _s2_x)], _shaders["adv1"], 0)
	_sets["adv2"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _vel_local), _image(2, _s_local), _image(3, _s2_local),
		_image(4, _vel_x), _image(5, _s_x), _image(6, _s2_x),
		_image(7, _vel_y), _image(8, _s_y), _image(9, _s2_y)], _shaders["adv2"], 0)
	_sets["curl"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _vel_y), _image(2, _vort)], _shaders["curl"], 0)
	_sets["forces"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _vel_y), _image(2, _s_y), _image(3, _s2_y),
		_image(4, _vort), _image(5, _noise), _image(6, _curl_local), _image(7, _geo),
		_image(8, _vel_x), _image(9, _s_local), _image(10, _s2_local)], _shaders["forces"], 0)
	_sets["geo"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _uniform_buffer(1, _log_buf, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER),
		_image(2, _geo)], _shaders["geo"], 0)
	_sets["div"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _vel_x), _image(2, _levels[0]["b"])], _shaders["div"], 0)
	_sets["project"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _vel_x), _image(2, _levels[0]["p"]),
		_image(3, _geo), _image(4, _vel_local)], _shaders["project"], 0)
	_sets["lights"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _s_local), _image(2, _bb_local),
		_uniform_buffer(3, _lut_buf), _uniform_buffer(4, _lights_buf, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER),
		_uniform_buffer(5, _lstate_buf, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)], _shaders["lights"], 0)
	_sets["noise_gen"] = rd.uniform_set_create([
		_image(0, _noise), _uniform_buffer(1, _noise_uniform)], _shaders["noise_gen"], 0)
	_sets["curl_gen"] = rd.uniform_set_create([
		_image(0, _noise), _image(1, _curl_local)], _shaders["curl_gen"], 0)
	_sets["stats"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _s_local), _image(3, _vel_local),
		_uniform_buffer(2, _stats_buf, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)], _shaders["stats"], 0)
	_sets["profile"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _uniform_buffer(1, _row_buf), _image(2, _s_local),
		_image(4, _vel_local),
		_uniform_buffer(3, _profile_buf, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)], _shaders["profile"], 0)
	_sets["sharpen"] = rd.uniform_set_create([
		_uniform_buffer(0, _sharpen_buf), _image(1, _s_local), _image(2, _s_sharp_local)], _shaders["sharpen"], 0)
	_sets["sparks"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _uniform_buffer(1, _spark_params_buf),
		_image(2, _spark_local), _image(3, _vel_local), _image(4, _curl_local)], _shaders["sparks"], 0)
	_sets["downsample"] = rd.uniform_set_create([
		_uniform_buffer(0, _params_buf), _image(1, _vel_local),
		_uniform_buffer(2, _vel_buf, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)], _shaders["downsample"], 0)

	_sets["smooth"] = []
	_sets["restrict"] = []
	_sets["prolong"] = []
	for i in _levels.size():
		var level: Dictionary = _levels[i]
		var smooth_sets: Array = []
		for color in 2:
			smooth_sets.append(rd.uniform_set_create([
				_uniform_buffer(0, level["u"][color]), _image(1, level["p"]), _image(2, level["b"])],
				_shaders["smooth"], 0))
		_sets["smooth"].append(smooth_sets)
		if i + 1 < _levels.size():
			var coarse: Dictionary = _levels[i + 1]
			_sets["restrict"].append(rd.uniform_set_create([
				_uniform_buffer(0, level["u"][0]), _image(1, level["p"]), _image(2, level["b"]),
				_image(3, coarse["b"]), _image(4, coarse["p"])], _shaders["restrict"], 0))
			_sets["prolong"].append(rd.uniform_set_create([
				_uniform_buffer(0, level["u"][0]), _image(1, level["p"]), _image(2, coarse["p"])],
				_shaders["prolong"], 0))


func _groups(dims: Vector3i) -> Vector3i:
	return Vector3i(ceili(dims.x / 8.0), ceili(dims.y / 8.0), ceili(dims.z / 4.0))


func _dispatch(list: int, name: String, set: RID, dims: Vector3i) -> void:
	rd.compute_list_bind_compute_pipeline(list, _pipelines[name])
	rd.compute_list_bind_uniform_set(list, set, 0)
	var g := _groups(dims)
	rd.compute_list_dispatch(list, g.x, g.y, g.z)
	rd.compute_list_add_barrier(list)


func _dispatch_groups(list: int, name: String, set: RID, groups: Vector3i) -> void:
	rd.compute_list_bind_compute_pipeline(list, _pipelines[name])
	rd.compute_list_bind_uniform_set(list, set, 0)
	rd.compute_list_dispatch(list, groups.x, groups.y, groups.z)
	rd.compute_list_add_barrier(list)


func _write_params(dt: float, light_dt: float) -> void:
	var p := params
	var a := _params_data
	a[0] = res.x; a[1] = res.y; a[2] = res.z; a[3] = dx
	a[4] = dt; a[5] = time; a[6] = float(frame); a[7] = float(p.get("seed", 0.0))
	a[8] = origin.x; a[9] = origin.y; a[10] = origin.z; a[11] = 16.0
	a[12] = p["fuelSrc"]; a[13] = p["bedFuel"]; a[14] = p["srcTemp"]; a[15] = p["bedTemp"]
	a[16] = p["srcVel"]; a[17] = p["srcFreq"]; a[18] = p["srcSpeed"]; a[19] = p["srcThresh"]
	a[20] = p["ignT"]; a[21] = p["kMix"]; a[22] = p["rs"]; a[23] = p["heatOut"]
	a[24] = p["expansion"]; a[25] = p["sootForm"]; a[26] = p["sootOx"]; a[27] = p["radCool"]
	a[28] = p["coolRate"]; a[29] = p["sootDissip"]; a[30] = p["smokeDissip"]; a[31] = p["vitDecay"]
	a[32] = p["fuelDissip"]; a[33] = p["buoyancy"]; a[34] = p["vortEps"]; a[35] = p["turbAmp"]
	a[36] = p["turbFreq"]; a[37] = p["turbRise"]; a[38] = p["turbEvolve"]; a[39] = p["windX"]
	a[40] = p["windZ"]; a[41] = p["gust"]; a[42] = p["intensity"]; a[43] = p["velDissip"]
	a[44] = p["bedRadius"]; a[45] = p["logSrc"]; a[46] = p["burstX"]; a[47] = p["burstY"]
	a[48] = p["burstZ"]; a[49] = p["burstAmt"]; a[50] = p["smolder"]; a[51] = p["sponge"]
	a[52] = p["visc"]; a[53] = p["lamAge"]; a[54] = p["anchorFreq"]; a[55] = p["srcFloor"]
	a[56] = p["anchorGain"]; a[57] = p["hotR0"]; a[58] = p["hotR1"]; a[59] = p["hotY1"]
	a[60] = light_dt; a[61] = 10.0; a[62] = 1000.0; a[63] = 4.0
	rd.buffer_update(_params_buf, 0, 256, a.to_byte_array())


func _write_spark_params(dt: float) -> void:
	_spark_carry += 8.0 * dt
	var count := int(_spark_carry)
	_spark_carry -= float(count)
	var burst := 0.0
	if _spark_burst_q > 0.0:
		burst = minf(_spark_burst_q, 32.0)
		count += int(burst)
		_spark_burst_q = maxf(_spark_burst_q - burst, 0.0)
	count = mini(count, SPARK_N)
	var start := _spark_cursor
	_spark_cursor = (_spark_cursor + count) % SPARK_N
	rd.buffer_update(_spark_params_buf, 0, 48, PackedFloat32Array([
		dt, time, float(frame), float(params.get("seed", 0.0)),
		float(count), float(params.get("burstX", 0.0)), float(params.get("burstY", 0.0)),
		float(params.get("burstZ", 0.0)),
		1.0 if burst > 0.0 else 0.0, float(params.get("intensity", 1.0)),
		float(params.get("bedRadius", 0.22)), float(start),
	]).to_byte_array())


func burst_sparks(n: int) -> void:
	_spark_burst_q = minf(_spark_burst_q + float(n), 128.0)


func _generate_noise() -> void:
	var n := int(NOISE_N / 4)
	var list := rd.compute_list_begin()
	_dispatch_groups(list, "noise_gen", _sets["noise_gen"], Vector3i(n, n, n))
	_dispatch_groups(list, "curl_gen", _sets["curl_gen"], Vector3i(n, n, n))
	rd.compute_list_end()
	rd.submit()
	rd.sync()


func prepare() -> void:
	if not _ready:
		return
	_generate_noise()
	_reset_fields()


func _reset_fields() -> void:
	for tex in [_vel_local, _vel_x, _vel_y, _s_local, _s_x, _s_y, _s2_local, _s2_x, _s2_y, _vort, _s_sharp_local, _spark_local]:
		rd.texture_clear(tex, Color(0, 0, 0, 0), 0, 1, 0, 1)
	_spark_carry = 0.0
	_spark_cursor = 0
	_spark_burst_q = 0.0
	_geo_ready = false
	time = 0.0
	frame = 0
	_last_light_time = -1.0


func reset() -> void:
	_reset_fields()
	rd.buffer_update(_lights_buf, 0, LIGHT_N * 2 * 16, _zero_bytes(LIGHT_N * 2 * 16))
	rd.buffer_update(_lstate_buf, 0, LIGHT_N * 3 * 16, _zero_bytes(LIGHT_N * 3 * 16))
	_lights.clear()


func is_ready() -> bool:
	return _ready


func state_texture() -> Texture3DRD:
	return _s_wrapper


func sharp_state_texture() -> Texture3DRD:
	return _s_sharp_wrapper


func s2_texture() -> Texture3DRD:
	return _s2_wrapper


func curl_texture() -> Texture3DRD:
	return _curl_wrapper


func velocity_texture() -> Texture3DRD:
	return _vel_wrapper


func blackbody_texture() -> Texture2DRD:
	return _bb_wrapper


func spark_texture() -> Texture3DRD:
	return _spark_wrapper


func lights() -> Array:
	return _lights


func light_count() -> int:
	return _lights.size()


func set_params(values: Dictionary) -> void:
	for key in values:
		params[key] = values[key]


func step(dt: float) -> void:
	if not _ready:
		return
	var light_dt := -1.0
	if not (_last_light_time < 0.0) and time >= _last_light_time and time - _last_light_time <= 0.5:
		light_dt = time - _last_light_time
	_last_light_time = time
	_write_params(dt, light_dt)
	var list := rd.compute_list_begin()
	if not _geo_ready:
		_dispatch(list, "geo", _sets["geo"], res)
		_geo_ready = true
	_dispatch(list, "adv1", _sets["adv1"], res)
	_dispatch(list, "adv2", _sets["adv2"], res)
	_dispatch(list, "curl", _sets["curl"], res)
	_dispatch(list, "forces", _sets["forces"], res)
	_dispatch_groups(list, "sharpen", _sets["sharpen"],
		Vector3i(ceili(res.x / 4.0), ceili(res.y / 4.0), ceili(res.z / 4.0)))
	_dispatch(list, "div", _sets["div"], res)
	for cycle in vcycles:
		_vcycle(list)
	_dispatch(list, "project", _sets["project"], res)
	_dispatch_groups(list, "downsample", _sets["downsample"],
		Vector3i(ceili(_vel_small.x / 4.0), ceili(_vel_small.y / 4.0), ceili(_vel_small.z / 4.0)))
	# light extraction (one workgroup per height band)
	rd.compute_list_bind_compute_pipeline(list, _pipelines["lights"])
	rd.compute_list_bind_uniform_set(list, _sets["lights"], 0)
	rd.compute_list_dispatch(list, LIGHT_N, 1, 1)
	rd.compute_list_add_barrier(list)
	rd.compute_list_end()
	rd.submit()
	rd.sync()
	time += dt
	frame += 1
	_read_lights()
	_read_velocity()


func _vcycle(list: int) -> void:
	var n := _levels.size()
	for i in n - 1:
		_smooth(list, i, 2)
		_dispatch(list, "restrict", _sets["restrict"][i], _levels[i + 1]["dims"])
	_smooth(list, n - 1, _coarse_iters)
	for i in range(n - 2, -1, -1):
		_dispatch(list, "prolong", _sets["prolong"][i], _levels[i]["dims"])
		_smooth(list, i, 2)


func _smooth(list: int, level: int, iterations: int) -> void:
	var dims: Vector3i = _levels[level]["dims"]
	var groups := Vector3i(ceili(dims.x / 2.0 / 8.0), ceili(dims.y / 8.0), ceili(dims.z / 4.0))
	for k in iterations:
		for color in 2:
			rd.compute_list_bind_compute_pipeline(list, _pipelines["smooth"])
			rd.compute_list_bind_uniform_set(list, _sets["smooth"][level][color], 0)
			rd.compute_list_dispatch(list, groups.x, groups.y, groups.z)
			rd.compute_list_add_barrier(list)


func compute_stats() -> Dictionary:
	if not _ready:
		return {}
	_write_params(0.0, -1.0)
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, _pipelines["stats"])
	rd.compute_list_bind_uniform_set(list, _sets["stats"], 0)
	rd.compute_list_dispatch(list, 1, 1, 1)
	rd.compute_list_end()
	rd.submit()
	rd.sync()
	var d := rd.buffer_get_data(_stats_buf).to_float32_array()
	var n := maxf(d[9], 1.0)
	return {
		"Q_kW": d[8] / 1000.0,
		"meanT": d[0] / n,
		"maxT": d[4],
		"sootMean": d[1] / n,
		"sootMax": d[5],
		"qMax": d[6],
		"hotCells": d[7],
		"meanAbsDiv": d[10] / maxf(d[12], 1.0),
		"maxAbsDiv": d[11],
		"coldCells": d[12],
		"meanSpeed": d[13] / n,
		"maxSpeed": d[14],
		"meanVy": d[15] / n,
		"maxVy": d[16],
		"cells": int(d[9]),
	}

func compute_profile() -> Array:
	if not _ready:
		return []
	_write_params(0.0, -1.0)
	var row_count := int(ceil(float(res.y) / 4.0))
	for r in row_count:
		rd.buffer_update(_row_buf, 0, 16, PackedFloat32Array([r * 4, r, 0, 0]).to_byte_array())
		var list := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(list, _pipelines["profile"])
		rd.compute_list_bind_uniform_set(list, _sets["profile"], 0)
		rd.compute_list_dispatch(list, 1, 1, 1)
		rd.compute_list_end()
		rd.submit()
		rd.sync()
	var d := rd.buffer_get_data(_profile_buf).to_float32_array()
	var rows := []
	for r in row_count:
		var b := r * 8
		var tc := d[b] / maxf(d[b + 1], 1.0)
		rows.append({
			"h": (r * 4 + 0.5) * dx,
			"Tc": tc,
			"Tmax": d[b + 2],
			"soot": d[b + 3],
			"fuel": d[b + 4],
			"uy": d[b + 5] / maxf(d[b + 1], 1.0),
			"hot": d[b + 6],
		})
	return rows


func _read_velocity() -> void:
	_vel_data = rd.buffer_get_data(_vel_buf).to_float32_array()


## Trilinear sample of the coarse velocity field (4x4x4 cells) at a world position.
func velocity_at(p: Vector3) -> Vector3:
	if _vel_data.size() < 4:
		return Vector3.ZERO
	var s := _vel_small
	var c := (p - origin) / (dx * 4.0) - Vector3(0.5, 0.5, 0.5)
	var i0 := Vector3i(floor(c.x), floor(c.y), floor(c.z))
	var f := c - Vector3(i0)
	var acc := Vector3.ZERO
	for k in 8:
		var xb := (k & 1) != 0
		var yb := (k & 2) != 0
		var zb := (k & 4) != 0
		var cc := Vector3i(
			clampi(i0.x + (1 if xb else 0), 0, s.x - 1),
			clampi(i0.y + (1 if yb else 0), 0, s.y - 1),
			clampi(i0.z + (1 if zb else 0), 0, s.z - 1))
		var w := (f.x if xb else 1.0 - f.x) * (f.y if yb else 1.0 - f.y) * (f.z if zb else 1.0 - f.z)
		var o := ((cc.z * s.y + cc.y) * s.x + cc.x) * 4
		acc += Vector3(_vel_data[o], _vel_data[o + 1], _vel_data[o + 2]) * w
	return acc


func _read_lights() -> void:
	var bytes := rd.buffer_get_data(_lights_buf)
	var data := bytes.to_float32_array()
	_lights.clear()
	for i in LIGHT_N:
		var o := i * 8
		var weight := data[o + 3]
		var color := Vector3(data[o + 4], data[o + 5], data[o + 6])
		var spread := data[o + 7]
		_lights.append({
			"pos": Vector3(data[o], data[o + 1], data[o + 2]),
			"weight": weight,
			"color": color,
			"spread": spread,
		})


