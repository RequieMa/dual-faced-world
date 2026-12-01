extends Node3D
## 主 demo：第一人称控制室 + 两个小观察房间 + 4 路监控。
##
## 时间紧的 Scope 缩小版：
## - 控制室只做一间，椅子/监控台/滚动屏/锁门是占位 primitive；
## - 两个观察房间各 2 个摄像头（面对面），NPC 用 primitive + 视锥；
## - 摄像头停留 18s 过载、7s 冷却（把“几分钟”缩成 demo 可玩的秒数）；
## - 线索照片组合后给出固定门禁码 A-317，回到门口按 E 离开即 demo 完成。
##
## 纯逻辑（照片组合）在 photo_store.gd，NPC 行为在 npc_actor.gd，UI 在 room_ui.gd；
## 本脚本只负责装配 3D 场景、输入接线和 demo 流程。

const PHOTO_STORE_SCRIPT := preload("res://scripts/room_demo/photo_store.gd")
const NPC_SCRIPT := preload("res://scripts/room_demo/npc_actor.gd")
const PLAYER_SCRIPT := preload("res://scripts/room_demo/room_player.gd")
const UI_SCRIPT := preload("res://scripts/room_demo/room_ui.gd")
const MONITOR_UI_SCRIPT := preload("res://scripts/room_demo/monitor_ui.gd")
const SCROLL_UI_SCRIPT := preload("res://scripts/room_demo/scroll_screen_ui.gd")
const SQUIRREL_SCRIPT := preload("res://scripts/room_demo/flying_squirrel.gd")
const FIRE_SCRIPT := preload("res://scripts/room_demo/fire_baked_system.gd")
const NAV_GRID_SCRIPT := preload("res://scripts/room_demo/nav_grid.gd")
const FACELESS_SCRIPT := preload("res://scripts/room_demo/faceless_patrol.gd")
const LENS_SHADER := preload("res://shaders/lens_distortion.gdshader")
const LENS_STRENGTH := 0.045
const AVATAR_LOADER := preload("res://scripts/room_demo/avatar_loader.gd")
const HUMANOID_RIG_SCRIPT := preload("res://scripts/room_demo/humanoid_rig.gd")
const CAMERA_SESSION_SCRIPT := preload("res://scripts/camera/camera_session.gd")

const CHICKEN_GLB := "res://external-assets/generated/chicken.glb"
const SOYO_GLB := "res://external-assets/generated/soyo.glb"
const LUMINE_GLB := "res://external-assets/generated/lumine.glb"

const ROOM_HALF_WIDTH := 8.0
const ROOM_HALF_DEPTH := 6.0
const ROOM_HEIGHT := 3.4
const CHAIR_POS := Vector3(0, 0, -4.2)
const STAND_POS := Vector3(0, 0, -2.4)
const SCREEN_POS := Vector3(0, 1.55, -5.75)
const DOOR_POS := Vector3(0, 0, 6.0)
const DOOR_CODE := "A-317"
const CAMERA_DWELL := 45.0
const CAMERA_COOLDOWN := 8.0
const SIGNAL_RANGE := 22.0

## 墙上的物理屏幕（内容来自 SubViewport，不是 2D 覆盖层）。
const MONITOR_CENTER := Vector3(0, 1.55, -5.81)
# monitor_viewport 是 1280×800（1.6），QuadMesh 必须保持同样比例，避免画面横向拉伸。
const MONITOR_SIZE := Vector2(3.52, 2.2)
# Camera3D 比可见相机模型前移一点，避免镜头被自己的模型挡住。
const CAMERA_LENS_OFFSET := 0.35
# 激光发射器相对相机的局部位置：右侧/下方，略微在镜头前，投影到画面外。
const LASER_EMITTER_OFFSET := Vector3(0.32, -0.22, -0.16)
const LASER_BEAM_LIFETIME := 0.45

## 对应第一幕原型地图：
## C1 舞台全景、C2 舞台/后台门口、C3 后台主视角、C4 侧门。
## 机位仍贴墙装在接近天花板的位置，俯视房间。
const CAMERA_DEFS: Array[Dictionary] = [
	{"id": "C1", "view": "舞台全景", "pos": Vector3(-2.4, 5.7, -14.6), "look": Vector3(-12.0, 0.80, -24.0), "room": "A"},
	{"id": "C2", "view": "舞台横移", "pos": Vector3(-2.5, 5.5, -21.0), "look": Vector3(-15.0, 0.80, -22.0), "room": "A"},
	{"id": "C3", "view": "后台主视角", "pos": Vector3(0.7, 2.6, -15.2), "look": Vector3(9.0, 0.80, -22.0), "room": "B"},
	{"id": "C4", "view": "侧门", "pos": Vector3(7.0, 1.9, -12.6), "look": Vector3(7.0, 1.1, -10.3), "room": "B"},
]

const CLUE_DEFS: Array[Dictionary] = [
	# 舞台侧；后台侧藏在“道具堆 · 盲区”附近。
	{"id": "clue_a", "label": "半张门禁码", "position": Vector3(-7.8, 0.38, -19.0)},
	{"id": "clue_b", "label": "另半张门禁码", "position": Vector3(7.8, 0.38, -19.2)},
]
const STAGE_CLUE_MIN := Vector3(-13.6, 0.38, -26.0)
const STAGE_CLUE_MAX := Vector3(-3.0, 0.38, -14.2)
const BACKSTAGE_CLUE_MIN := Vector3(1.2, 0.38, -25.0)
const BACKSTAGE_CLUE_MAX := Vector3(13.8, 0.38, -15.2)
const CLUE_FIRE_CLEARANCE := 3.0
const FIRE_SOURCE_POS := Vector3(-17.0, 0.0, -26.5)
const NAV_MIN := Vector3(-19.5, 0.0, -29.0)
const NAV_MAX := Vector3(14.2, 0.0, 6.0)
## 火势扩大后 NPC/无面人的统一撤离点：舞台人员穿过右侧门洞退到后台深处。
const FIRE_SAFE_BACKSTAGE := Vector3(10.0, 0.0, -23.5)
const FIRE_START_DELAY := 20.0
const FACELESS_START_DELAY := 50.0
const PLAYER_MEET_POINT := Vector3(0.0, 0.0, 2.0)
## 无面人靠近时 NPC 会跑去这些“家具背面”的盲区；点位在 NPC 的
## 导航边界内，且不能被箱子/柜子占住（启动时用 nav_grid 校验）。
const STAGE_HIDE_SPOTS := [
	Vector3(-8.2, 0.0, -21.3),
	Vector3(-13.8, 0.0, -16.4),
]
const BACKSTAGE_HIDE_SPOTS := [
	Vector3(7.6, 0.0, -23.6),
	Vector3(12.5, 0.0, -23.6),
]

var player: CharacterBody3D = null
var npcs: Array[Node] = []
var squirrels: Array[Node] = []
var fire_system: Node3D = null
var nav_grid = null
var faceless_patrol: Node = null
var faceless_caught_count := 0
var npc_deaths := 0
var demo_failed := false
var feeds: Array[Dictionary] = []
var ui: CanvasLayer = null
var camera_session: Node = null
var photo_store = null
var monitor_viewport: SubViewport = null
var monitor_ui: Control = null
var scroll_viewport: SubViewport = null
var scroll_ui: Control = null
var monitor_mesh: MeshInstance3D = null
var _bad_end_layer: CanvasLayer = null
var _bad_end_label: Label = null

var selected_feed := ""
var door_unlocked := false
var demo_complete := false
var elapsed := 0.0
var fire_active := false
var faceless_active := false
var meet_started := false
var meet_complete := false
var _clues_collected: Dictionary = {}
var last_laser: Dictionary = {}

var _world: Node3D = null
var _clues: Array[Dictionary] = []
var _clue_by_id: Dictionary = {}
var _fire_exposure: Dictionary = {}
var _player_fire_time := 0.0
var _npc_fire_time: Dictionary = {}
var _fire_damaged := false
var _wet_blanket_hint := false
var _hintables: Array[Dictionary] = []
var _hint_photo_taken: Dictionary = {}
const FIRE_SAFE_POSITION := Vector3(-6.2, 0.0, -11.8)
const FIRE_ZONE_MAX_SECONDS := 5.0
const SAFE_EXIT_DISTANCE := 1.6
var _door: Node3D = null
var _door_body: StaticBody3D = null
var _door_material: StandardMaterial3D = null


func _ready() -> void:
	_build_environment()
	_world = Node3D.new()
	_world.name = "World"
	add_child(_world)
	_build_control_room()
	_build_observation_rooms()
	_build_nav_grid()
	_build_navigation_region()
	_build_fire_hazards()
	_build_clues()
	_build_squirrels()
	_build_fire()
	_build_camera_models()
	_build_player()
	_build_npcs()
	_build_faceless_patrol()
	_build_feed_viewports()
	_build_screens()
	_build_camera_session()
	_build_photo_store()
	_build_ui()
	_build_lens_distortion()
	_refresh_all_ui()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	ui.set_objective("坐上监控椅（F），用 4 路摄像头引导两个 NPC 找到线索")
	ui.set_prompt("WASD 走动 · 鼠标看 · 走到椅子旁按 F 坐下")


func _process(delta: float) -> void:
	tick(delta)


func tick(delta: float) -> void:
	if delta <= 0.0:
		return
	elapsed += delta
	if not fire_active and elapsed >= FIRE_START_DELAY:
		activate_fire()
	if not faceless_active and elapsed >= FACELESS_START_DELAY:
		activate_faceless()
	if photo_store != null:
		photo_store.tick(elapsed)
	if camera_session != null:
		camera_session.tick(delta)
	var npc_delta := minf(delta, 0.2)
	var faceless_point := Vector3.INF
	if faceless_active and faceless_patrol != null and is_instance_valid(faceless_patrol):
		faceless_point = faceless_patrol.global_position
	for npc in npcs:
		if is_instance_valid(npc):
			if fire_active and fire_system != null:
				npc.set_fire_sources(fire_system.get_fire_points())
			var threat_radius := 4.0
			if faceless_patrol != null:
				threat_radius = float(faceless_patrol.get_ring_radii()[2]) + 0.8
			npc.set_faceless_threat(faceless_point, threat_radius)
			npc.tick(npc_delta, _clues)
	for squirrel in squirrels:
		if is_instance_valid(squirrel):
			squirrel.tick(npc_delta)
	if faceless_active and faceless_patrol != null and is_instance_valid(faceless_patrol) and player != null:
		# 玩家坐在控制室时无面人仍然要巡逻；不能因为坐下就冻结整个观察区。
		faceless_patrol.tick(npc_delta)
	if fire_active and fire_system != null:
		fire_system.tick(delta)
		var fire_points: Array[Vector3] = fire_system.get_fire_points()
		set_fire_sources(fire_points)
		if faceless_patrol != null and is_instance_valid(faceless_patrol):
			faceless_patrol.set_fire_sources(fire_points)
		_update_fire_camera_exposure(delta)
		_update_fire_damage()
		_update_npc_fire_deaths()
	if monitor_ui != null and camera_session != null:
		monitor_ui.refresh_feed_states(camera_session)
		_update_dwell_ui()
	_update_scroll_drop_overlay()
	if not demo_complete and not demo_failed and meet_complete and door_unlocked \
			and player != null and player.global_position.z > DOOR_POS.z + 0.8:
		_complete()
	if player != null:
		player.tick_fire_protection(delta)
		if fire_active:
			_update_player_fire(delta)
	_update_hintable_photos()
	_update_npc_hazard_knowledge()
	_check_npc_meet()
	if player != null and not player.seated:
		var prompt := _hazard_prompt()
		if prompt.is_empty() and player.can_sit():
			prompt = "靠近椅子按 F 坐下"
		if prompt.is_empty() and player.is_fire_protected():
			prompt = "防火防护剩余 %.1f 秒" % player.fire_protection_time
		ui.set_prompt(prompt)


# --- 玩家 / 坐下 ---------------------------------------------------------------

func set_seated(value: bool) -> bool:
	if player == null:
		return false
	if value:
		if not player.try_sit():
			return false
		ui.set_prompt("")
		return true
	player.stand()
	return true


func _on_seat_changed(seated: bool) -> void:
	if seated:
		ui.show_seat()
		ui.set_objective("监控两个 NPC：右键激光 / S 截图 / 拖照片到滚动屏")
		ui.set_prompt("")
		if monitor_ui != null:
			monitor_ui.set_notice("已坐下：点画面放大 / 右键发激光")
	else:
		ui.hide_seat()
		close_feed()
		ui.set_objective("回到门口按 E 离开（先把门禁码照片拖入滚动屏并发送）")
		ui.set_prompt("")
		if monitor_ui != null:
			monitor_ui.refresh_feed_states(camera_session)


func _on_interaction(action: String) -> void:
	if action != "door":
		return
	if door_unlocked:
		_complete()
	else:
		ui.set_notification("门锁着：把门禁码照片拖到滚动屏，点击发送")


# --- 摄像头 -------------------------------------------------------------------

func select_feed(feed_id: String) -> bool:
	if camera_session == null:
		return false
	var snapshot: Dictionary = camera_session.get_state()
	if snapshot.get("burned", []).has(feed_id):
		ui.set_notification("%s 已烧毁，没有画面" % feed_id)
		return false
	if (snapshot.get("cooldowns", {}) as Dictionary).has(feed_id):
		ui.set_notification("%s 冷却中，暂时不能看" % feed_id)
		return false
	if not camera_session.enter(feed_id):
		ui.set_notification("%s 不可用（未知机位）" % feed_id)
		return false
	selected_feed = feed_id
	monitor_ui.set_selected(feed_id)
	ui.set_feed_zoomed(true)
	monitor_ui.refresh_feed_states(camera_session)
	monitor_ui.set_notice("正在看 %s" % feed_id)
	ui.set_notification("正在看 %s" % feed_id)
	return true


func close_feed() -> void:
	if selected_feed.is_empty():
		return
	camera_session.leave(selected_feed)
	selected_feed = ""
	ui.set_feed_zoomed(false)
	if monitor_ui != null:
		monitor_ui.set_selected("")
		monitor_ui.refresh_feed_states(camera_session)
		monitor_ui.set_notice("已退出放大画面")


func _build_camera_session() -> void:
	camera_session = CAMERA_SESSION_SCRIPT.new()
	camera_session.name = "CameraSession"
	add_child(camera_session)
	var cameras := {}
	for def in CAMERA_DEFS:
		cameras[String(def["id"])] = {"dwell": CAMERA_DWELL, "cooldown": CAMERA_COOLDOWN}
	camera_session.configure({"cameras": cameras})
	camera_session.overload_started.connect(_on_camera_overloaded)


func _on_camera_overloaded(camera_id: String) -> void:
	if selected_feed == camera_id:
		selected_feed = ""
		ui.set_feed_zoomed(false)
		monitor_ui.set_selected("")
	monitor_ui.set_notice("%s 停留过久，过载烧毁" % camera_id)
	ui.set_notification("%s 停留过久，过载烧毁" % camera_id)
	var feed := _feed_by_id(camera_id)
	if not feed.is_empty():
		_spawn_explosion(feed.get("camera").global_position)
	monitor_ui.refresh_feed_states(camera_session)


func _update_dwell_ui() -> void:
	if selected_feed.is_empty() or camera_session == null:
		return
	var state: Dictionary = camera_session.get_state()
	if String(state.get("current", "")) == selected_feed:
		monitor_ui.update_dwell(float(state.get("remain", 0.0)), CAMERA_DWELL)


# --- 激光 ---------------------------------------------------------------------

func fire_laser(feed_id: String, normalized: Vector2) -> Dictionary:
	last_laser = {}
	var feed := _feed_by_id(feed_id)
	if feed.is_empty():
		ui.set_notification("没有这个机位")
		return {}
	if camera_session == null or String(camera_session.get_state().get("current", "")) != feed_id:
		ui.set_notification("先放大 %s 才能发激光" % feed_id)
		return {}
	var camera: Camera3D = feed["camera"]
	var viewport: SubViewport = feed["viewport"]
	var screen_point := normalized * Vector2(viewport.size)
	# 先用 Camera3D 的 screen point 射线求准确命中点。
	var ray_origin: Vector3 = camera.global_position
	var ray_direction: Vector3 = camera.project_ray_normal(screen_point).normalized()
	var point := ray_origin + ray_direction * 14.0
	var query := PhysicsRayQueryParameters3D.create(ray_origin, ray_origin + ray_direction * 40.0)
	query.collision_mask = 0xFFFFFFFF
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		point = hit.position
	# 激光从相机右下方的发射器出发；起点在画面外，射线进入画面指向命中点。
	var origin: Vector3 = laser_start_position(camera)
	var direction: Vector3 = (point - origin).normalized()
	_spawn_beam(origin, point)
	var accepted: Array[String] = []
	for npc in npcs:
		if is_instance_valid(npc) and npc.receive_laser(origin, point):
			accepted.append(npc.npc_id)
	last_laser = {"origin": origin, "direction": direction, "point": point,
		"accepted": accepted, "feed": feed_id}
	var message := "激光没有引起注意（超出范围或莽撞 NPC 暂时不信了）"
	if not accepted.is_empty():
		message = "激光信号：%s 响应" % "、".join(accepted)
	monitor_ui.set_notice(message)
	ui.set_notification(message)
	return last_laser


## 激光发射器位置：相机局部右下方（画面外），不是镜头本身。
func laser_start_position(camera: Camera3D) -> Vector3:
	return camera.to_global(LASER_EMITTER_OFFSET)


func _spawn_beam(from: Vector3, to: Vector3) -> void:
	var total := from.distance_to(to)
	if total <= 0.05:
		return
	# 无厚度世界线：顶点是发射器和命中点，起点在画面外，本机位也能看到入画射线。
	var line_mesh := ImmediateMesh.new()
	var line_material := StandardMaterial3D.new()
	line_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line_material.albedo_color = Color(1.0, 0.08, 0.03)
	line_material.emission_enabled = true
	line_material.emission = Color(1.0, 0.04, 0.01)
	line_material.emission_energy_multiplier = 8.0
	line_mesh.surface_begin(Mesh.PRIMITIVE_LINES, line_material)
	# 世界线两个顶点：from 是发射器，to 是命中点；不要再加偏移。
	line_mesh.surface_add_vertex(from)
	line_mesh.surface_add_vertex(to)
	line_mesh.surface_end()
	var beam := MeshInstance3D.new()
	beam.name = "LaserBeam"
	beam.mesh = line_mesh
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.set_meta("from", from)
	beam.set_meta("to", to)
	add_child(beam)

	var impact_mesh := SphereMesh.new()
	impact_mesh.radius = 0.07
	impact_mesh.height = 0.14
	var impact := MeshInstance3D.new()
	impact.name = "LaserImpact"
	impact.mesh = impact_mesh
	impact.position = to
	impact.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var impact_material := StandardMaterial3D.new()
	impact_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	impact_material.albedo_color = Color(1.0, 0.12, 0.04)
	impact_material.emission_enabled = true
	impact_material.emission = Color(1.0, 0.05, 0.01)
	impact_material.emission_energy_multiplier = 5.0
	impact.material_override = impact_material
	add_child(impact)

	get_tree().create_timer(LASER_BEAM_LIFETIME).timeout.connect(func():
		beam.queue_free()
		impact.queue_free())


func _spawn_explosion(position: Vector3) -> void:
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.45, 0.15)
	light.light_energy = 8.0
	light.omni_range = 7.0
	light.position = position
	add_child(light)
	var flash := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.6
	sphere.height = 1.2
	flash.mesh = sphere
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 0.4, 0.1, 0.7)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.emission_enabled = true
	material.emission = Color(1.0, 0.3, 0.05)
	flash.material_override = material
	flash.position = position
	add_child(flash)
	var tween := create_tween().set_parallel(true)
	tween.tween_property(flash, "scale", Vector3(3.5, 3.5, 3.5), 0.5)
	tween.tween_property(light, "light_energy", 0.0, 0.6)
	tween.finished.connect(func():
		flash.queue_free()
		light.queue_free()
	)


# --- 照片 / 滚动屏 -------------------------------------------------------------

func _build_photo_store() -> void:
	photo_store = PHOTO_STORE_SCRIPT.new()
	photo_store.photos_changed.connect(_refresh_photos)
	photo_store.screen_changed.connect(_on_screen_changed)


func _on_clue_collected(clue_id: String, clue_position: Vector3) -> void:
	_clues_collected[clue_id] = true
	if _clues_collected.size() >= 2 and not meet_started:
		_start_npc_meet()
	if photo_store == null or photo_store.has_clue(clue_id):
		return
	var def: Dictionary = _clue_by_id.get(clue_id, {})
	var label := String(def.get("label", clue_id))
	var feed := _camera_that_sees(clue_position)
	var camera_id := String(feed.get("id", "C1"))
	var texture := _capture_feed_texture(feed)
	var photo_id: String = photo_store.add_photo("clue", label, camera_id, elapsed, {
		"clue_id": clue_id,
		"position": clue_position,
		"texture": texture,
	})
	_notify("NPC 拍到照片：%s" % label)
	_refresh_photos()
	_refresh_scroll_screen("照片已放入底部仓库，可拖到滚动屏。")
	if photo_id.is_empty():
		push_warning("线索照片创建失败: %s" % clue_id)


func capture_clue_photo(clue_id: String) -> String:
	var existing: Dictionary = photo_store.find_by_clue(clue_id)
	if not existing.is_empty():
		return String(existing["id"])
	var def: Dictionary = _clue_by_id.get(clue_id, {})
	if def.is_empty():
		return ""
	var clue_position: Vector3 = def.get("position", Vector3.ZERO)
	_on_clue_collected(clue_id, clue_position)
	return String(photo_store.find_by_clue(clue_id).get("id", ""))


func take_screenshot() -> String:
	if selected_feed.is_empty() or camera_session == null:
		_notify("先放大一路画面再按 S")
		return ""
	if String(camera_session.get_state().get("current", "")) != selected_feed:
		_notify("当前机位不在监控中")
		return ""
	var feed := _feed_by_id(selected_feed)
	if feed.is_empty():
		return ""
	var point := _raycast_feed_center(feed)
	var texture := _capture_feed_texture(feed)
	var photo_id: String = photo_store.add_photo("screenshot", "截图 %s" % selected_feed,
		selected_feed, elapsed, {
			"focus_point": point,
			"texture": texture,
		})
	_notify("已截图 %s，拖到滚动屏可让 NPC 去查看" % selected_feed)
	_refresh_scroll_screen("截图已放入底部仓库。")
	return photo_id


func drop_photo_to_screen(photo_id: String) -> Dictionary:
	if photo_store == null:
		return {}
	var result: Dictionary = photo_store.drop_to_screen(photo_id, elapsed)
	if not bool(result.get("accepted", false)):
		_notify(String(result.get("reason", "照片无法使用")))
	_refresh_scroll_screen(_scroll_status_text())
	return result


## 玩家点击滚动屏“发送”：把当前所有照片一次性提交。
func send_scroll_screen() -> Dictionary:
	if photo_store == null:
		return {}
	var result: Dictionary = photo_store.send_screen(elapsed)
	if not bool(result.get("accepted", false)):
		_notify(String(result.get("reason", "照片无法发送")))
		_refresh_scroll_screen(_scroll_status_text())
		return result
	if bool(result.get("combined", false)):
		unlock_door()
		_notify("滚动屏发送成功：门禁码 %s" % String(result.get("code", "")))
	elif String(result.get("hint", "")) == "wet_blanket":
		_wet_blanket_hint = true
		for npc in npcs:
			if is_instance_valid(npc):
				npc.learn_wet_blanket_recipe()
		_notify("滚动屏提示：打湿被子后披上，可坚持 30 秒；NPC 也学会了水+被子")
	elif bool(result.get("screenshot", false)):
		var point: Vector3 = result.get("focus_point", Vector3.ZERO)
		var accepted: Array[String] = []
		for npc in npcs:
			if is_instance_valid(npc) and npc.receive_signal(point):
				accepted.append(npc.npc_id)
		_notify("截图已发送：%s 前往查看" %
			("、".join(accepted) if not accepted.is_empty() else "没人响应"))
	_refresh_scroll_screen(_scroll_status_text())
	return result


func _refresh_scroll_screen(result_text: String = "") -> void:
	if scroll_ui == null or photo_store == null:
		return
	var text := result_text
	if text.is_empty():
		text = _scroll_status_text()
	scroll_ui.refresh(photo_store.photos, photo_store.screen_photo_ids, text)


func _on_screen_changed() -> void:
	_refresh_scroll_screen(_scroll_status_text())


func _scroll_status_text() -> String:
	if photo_store == null:
		return ""
	var text: String = photo_store.screen_status_text(elapsed)
	if text.is_empty():
		text = String(photo_store.last_result.get("reason", ""))
	return text


func _notify(message: String) -> void:
	ui.set_notification(message)
	if monitor_ui != null:
		monitor_ui.set_notice(message)


func _refresh_photos() -> void:
	if ui != null and photo_store != null:
		ui.refresh_photos(photo_store.photos)


# --- 门 / 结束 ----------------------------------------------------------------

func unlock_door() -> void:
	if door_unlocked:
		return
	door_unlocked = true
	if _door_material != null:
		_door_material.albedo_color = Color(0.3, 0.9, 0.55)
		_door_material.emission_enabled = true
		_door_material.emission = Color(0.2, 0.9, 0.45)
	if _door_body != null:
		_door_body.collision_layer = 0
		_door_body.collision_mask = 0
	if _door != null:
		var tween := create_tween()
		tween.tween_property(_door, "position:x", _door.position.x + 1.8, 0.6)
	ui.set_objective("门已解锁：走回门口按 E 离开")
	ui.set_notification("门禁码正确，门开了")
	demo_complete = false


func _complete() -> void:
	if demo_complete or demo_failed:
		return
	demo_complete = true
	if meet_complete:
		ui.show_complete("你带着两名 NPC 从房间前门逃出去了。")
	else:
		ui.show_complete("你逃出去了。")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if player != null and player.seated and not demo_complete:
		if _forward_mouse_to_monitor(event):
			get_viewport().set_input_as_handled()
			return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if player != null and player.seated \
			and (key.keycode == KEY_ESCAPE or key.keycode == KEY_BACKSPACE):
		if selected_feed.is_empty():
			set_seated(false)
		else:
			close_feed()
		get_viewport().set_input_as_handled()
		return
	if key.keycode == KEY_S and player != null and player.seated:
		take_screenshot()
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_E and player != null and not player.seated:
		if _try_hazard_interaction():
			get_viewport().set_input_as_handled()
	elif key.keycode == KEY_R and (demo_complete or demo_failed):
		get_tree().reload_current_scene()


## 把鼠标事件按 3D 大屏的命中点换算成 SubViewport 像素，转发给屏幕里的 UI。
## 屏幕后处理把 3D 画面向外弯过；鼠标射线前先反算回源画面坐标。
func lens_source_position(screen_position: Vector2) -> Vector2:
	var size := get_viewport().get_visible_rect().size
	if size.x <= 0.0 or size.y <= 0.0:
		return screen_position
	var uv := screen_position / size
	var p := uv - Vector2(0.5, 0.5)
	var warped := uv + p * (LENS_STRENGTH * p.length_squared())
	return warped * size


func _forward_mouse_to_monitor(event: InputEvent) -> bool:
	if monitor_viewport == null or player == null or player.camera == null:
		return false
	var mouse_position := Vector2.ZERO
	var motion := event as InputEventMouseMotion
	var button := event as InputEventMouseButton
	if motion != null:
		mouse_position = motion.position
	elif button != null:
		mouse_position = button.position
	else:
		return false
	mouse_position = lens_source_position(mouse_position)
	var camera: Camera3D = player.camera
	var from: Vector3 = camera.project_ray_origin(mouse_position)
	var direction: Vector3 = camera.project_ray_normal(mouse_position)
	var plane := Plane(Vector3(0, 0, 1), MONITOR_CENTER.z)
	var hit: Variant = plane.intersects_ray(from, direction)
	if not (hit is Vector3):
		return false
	var local: Vector3 = (hit as Vector3) - MONITOR_CENTER
	if absf(local.x) > MONITOR_SIZE.x * 0.5 or absf(local.y) > MONITOR_SIZE.y * 0.5:
		return false
	var uv := Vector2(local.x / MONITOR_SIZE.x + 0.5, 0.5 - local.y / MONITOR_SIZE.y)
	var pixel := Vector2(uv.x * float(monitor_viewport.size.x), uv.y * float(monitor_viewport.size.y))
	if motion != null:
		var forwarded := InputEventMouseMotion.new()
		forwarded.position = pixel
		forwarded.global_position = pixel
		forwarded.relative = motion.relative
		forwarded.button_mask = motion.button_mask
		monitor_viewport.push_input(forwarded, true)
	elif button != null:
		var forwarded := InputEventMouseButton.new()
		forwarded.position = pixel
		forwarded.global_position = pixel
		forwarded.button_index = button.button_index
		forwarded.pressed = button.pressed
		forwarded.double_click = button.double_click
		monitor_viewport.push_input(forwarded, true)
	return true


## 滚动屏是坐下后右上角的 2D 面板，不再投影 3D 屏幕；这里只控制显隐。
func _update_scroll_drop_overlay() -> void:
	if ui == null:
		return
	ui.set_scroll_drop_visible(player != null and player.seated and not demo_complete)


# --- 3D 装配 -----------------------------------------------------------------

func _build_environment() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.035, 0.04, 0.055)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.32, 0.36, 0.46)
	environment.ambient_light_energy = 0.72
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.glow_enabled = true
	environment.glow_intensity = 0.75
	environment.glow_strength = 1.0
	environment.glow_bloom = 0.15
	environment.glow_hdr_threshold = 0.65
	var world_env := WorldEnvironment.new()
	world_env.environment = environment
	add_child(world_env)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-55, -35, 0)
	key_light.light_energy = 1.0
	key_light.shadow_enabled = true
	add_child(key_light)

	_add_omni(Vector3(0, 3.0, 0), Color(0.75, 0.82, 1.0), 2.0, 12.0)
	_add_omni(Vector3(-4.5, 3.0, -3.0), Color(0.8, 0.86, 1.0), 1.8, 10.0)
	_add_omni(Vector3(4.5, 3.0, -3.0), Color(0.8, 0.86, 1.0), 1.8, 10.0)
	_add_omni(Vector3(0, 2.8, 4.0), Color(0.9, 0.88, 0.8), 1.3, 9.0)
	# 观察房间刻意更暗，NPC 主要靠自己的视锥/顶灯看局部。
	_add_omni(Vector3(-6, 2.75, -18), Color(1.0, 0.65, 0.38), 0.8, 9.0)
	_add_omni(Vector3(4.5, 2.75, -18), Color(0.82, 0.88, 1.0), 0.8, 9.0)
	# 后台扩大到 15×12 后补一盏背光，避免后半间全黑。
	_add_omni(Vector3(11.0, 2.75, -20.5), Color(0.78, 0.85, 1.0), 0.75, 10.0)
	_add_omni(Vector3(5.75, 2.55, -11.5), Color(0.9, 0.82, 0.68), 0.55, 6.0)


func _add_omni(position: Vector3, color: Color, energy: float, range_m: float) -> void:
	var light := OmniLight3D.new()
	light.position = position
	light.light_color = color
	light.light_energy = energy
	light.omni_range = range_m
	add_child(light)


func _build_control_room() -> void:
	var wall := Color(0.3, 0.33, 0.4)
	var trim := Color(0.16, 0.19, 0.25)
	var floor_color := Color(0.14, 0.16, 0.21)
	var w := ROOM_HALF_WIDTH
	var d := ROOM_HALF_DEPTH
	var h := ROOM_HEIGHT
	_add_box(_world, "ControlFloor", Vector3(w * 2.0, 0.12, d * 2.0), Vector3(0, -0.06, 0), floor_color)
	# 天花底面正好在 ROOM_HEIGHT（净高 3.4m），避免“标 3.4 实际 3.28”。
	_add_box(_world, "ControlCeiling", Vector3(w * 2.0, 0.12, d * 2.0), Vector3(0, h + 0.06, 0),
		Color(0.16, 0.18, 0.23))
	_add_box(_world, "ControlWallL", Vector3(0.16, h, d * 2.0), Vector3(-w, h * 0.5, 0), wall)
	_add_box(_world, "ControlWallR", Vector3(0.16, h, d * 2.0), Vector3(w, h * 0.5, 0), wall)
	# 后墙不再留检修通道；只在右侧留通“无面人房间”的门洞 x[5,6.5]。
	_add_box(_world, "ControlWallBackL", Vector3(13.0, h, 0.16), Vector3(-1.5, h * 0.5, -d), wall)
	_add_box(_world, "ControlWallBackR", Vector3(1.5, h, 0.16), Vector3(7.25, h * 0.5, -d), wall)
	_add_box(_world, "ControlWallBackDoorLintel", Vector3(1.5, h - 2.4, 0.16),
		Vector3(5.75, (h + 2.4) * 0.5, -d), wall)
	_add_box(_world, "ControlWallFrontL", Vector3(7.1, h, 0.16), Vector3(-4.45, h * 0.5, d), wall)
	_add_box(_world, "ControlWallFrontR", Vector3(7.1, h, 0.16), Vector3(4.45, h * 0.5, d), wall)
	# 门楣从门洞顶 2.4m 一直到天花底面 3.4m，不能留通缝。
	_add_box(_world, "ControlDoorLintel", Vector3(1.8, h - 2.4, 0.16), Vector3(0, (h + 2.4) * 0.5, d), wall)

	# 地台、地毯和侧面墙板，给大房间做出分区感。
	_add_box(_world, "FloorInlay", Vector3(9.0, 0.02, 4.4), Vector3(0, 0.01, 0.6),
		Color(0.10, 0.14, 0.2), false)
	_add_box(_world, "EntryMat", Vector3(2.2, 0.02, 1.4), Vector3(0, 0.01, 4.9),
		Color(0.09, 0.11, 0.15), false)
	for side in [-1, 1]:
		var side_name := "L" if side < 0 else "R"
		_add_box(_world, "WallPanel" + side_name, Vector3(0.04, 1.7, 9.6),
			Vector3(side * (w - 0.09), 1.55, 0), Color(0.2, 0.24, 0.31), false)
		_add_box(_world, "WallTrim" + side_name, Vector3(0.05, 0.08, 9.6),
			Vector3(side * (w - 0.1), 2.45, 0), Color(0.4, 0.56, 0.68), false)
		_add_box(_world, "ServerRack" + side_name, Vector3(0.8, 2.0, 3.2),
			Vector3(side * (w - 0.5), 1.0, -2.0), Color(0.11, 0.13, 0.18))
		_add_box(_world, "RackLight" + side_name, Vector3(0.04, 0.06, 2.6),
			Vector3(side * (w - 0.94), 1.65, -2.0), Color(0.2, 0.7, 1.0), false,
			Color(0.1, 0.5, 0.9))

	# 天花梁 + 顶部灯带，让房间有纵深。
	for index in 3:
		_add_box(_world, "CeilingBeam" + String.chr(65 + index), Vector3(w * 1.95, 0.14, 0.18),
			Vector3(0, h - 0.22, -3.0 + index * 3.0), trim, false)
	for side in [-1, 1]:
		var side_name := "A" if side < 0 else "B"
		_add_box(_world, "CeilingLight" + side_name, Vector3(2.4, 0.04, 1.1),
			Vector3(side * 3.4, h - 0.34, -2.4), Color(0.8, 0.9, 1.0), false,
			Color(0.5, 0.7, 1.0))

	# 监控台和侧台。
	_add_box(_world, "ConsoleDesk", Vector3(6.0, 0.4, 0.9), Vector3(0, 0.2, -5.0),
		Color(0.18, 0.21, 0.28))
	_add_box(_world, "ConsoleLip", Vector3(6.2, 0.05, 0.94), Vector3(0, 0.43, -5.0),
		Color(0.42, 0.58, 0.7), false)
	_add_box(_world, "ConsolePanel", Vector3(1.4, 0.28, 0.04), Vector3(-1.6, 0.26, -4.54),
		Color(0.1, 0.5, 0.75), false, Color(0.05, 0.3, 0.5))
	_add_box(_world, "SideConsoleL", Vector3(2.2, 0.75, 0.65), Vector3(-4.7, 0.375, -1.4),
		Color(0.17, 0.2, 0.26))
	_add_box(_world, "SideConsoleR", Vector3(2.2, 0.75, 0.65), Vector3(4.7, 0.375, -1.4),
		Color(0.17, 0.2, 0.26))

	# 立柱把大空间切成“入口 / 工作区 / 屏幕区”。
	_add_box(_world, "PillarL", Vector3(0.5, h, 0.5), Vector3(-6.2, h * 0.5, -3.6), trim)
	_add_box(_world, "PillarR", Vector3(0.5, h, 0.5), Vector3(6.2, h * 0.5, -3.6), trim)

	_add_box(_world, "MonitorBacking", Vector3(3.9, 2.4, 0.08), Vector3(0, 1.55, -5.92),
		Color(0.03, 0.04, 0.06), false)

	# 椅子：椅背朝门（+Z），人坐下后面向屏幕（-Z）。
	_add_box(_world, "ChairSeat", Vector3(0.9, 0.12, 0.9), Vector3(0, 0.55, CHAIR_POS.z),
		Color(0.18, 0.2, 0.26))
	_add_box(_world, "ChairBack", Vector3(0.9, 0.9, 0.12), Vector3(0, 1.0, CHAIR_POS.z + 0.42),
		Color(0.18, 0.2, 0.26))
	_add_box(_world, "ChairBase", Vector3(0.22, 0.55, 0.22), Vector3(0, 0.27, CHAIR_POS.z),
		Color(0.1, 0.11, 0.15))
	for side in [-1, 1]:
		_add_box(_world, "ChairArm" + ("L" if side < 0 else "R"),
			Vector3(0.08, 0.08, 0.7), Vector3(side * 0.48, 0.76, CHAIR_POS.z),
			Color(0.22, 0.25, 0.31))

	# 锁着的门。
	_door = Node3D.new()
	_door.name = "Door"
	_door.position = DOOR_POS
	_world.add_child(_door)
	var door_mesh := _add_box(_door, "DoorMesh", Vector3(1.7, 2.4, 0.14), Vector3(0, 1.2, 0),
		Color(0.42, 0.22, 0.18), false)
	_door_material = door_mesh.material_override as StandardMaterial3D
	_door_body = StaticBody3D.new()
	var door_shape := CollisionShape3D.new()
	var door_box := BoxShape3D.new()
	door_box.size = Vector3(1.7, 2.4, 0.14)
	door_shape.shape = door_box
	door_shape.position = Vector3(0, 1.2, 0)
	_door_body.add_child(door_shape)
	_door.add_child(_door_body)
	_add_box(_world, "DoorFrameL", Vector3(0.12, 2.4, 0.2), Vector3(-0.95, 1.2, d), trim)
	_add_box(_world, "DoorFrameR", Vector3(0.12, 2.4, 0.2), Vector3(0.95, 1.2, d), trim)
	# 门外留一小段落脚平台，避免玩家刚出门就踩空。
	_add_box(_world, "ExitLanding", Vector3(4.0, 0.12, 2.4), Vector3(0, -0.06, 7.2), floor_color)
	_add_label3d(_world, "LOCKED", Vector3(0, 2.55, 5.88), 24, Color(0.95, 0.5, 0.4))


## 按第一幕原型地图（舞台 / 后台 / 侧门）重建观察区。
## 玩家控制室不在这张图上：它仍在 z≈0；这里只改舞台、后台、连接通道和侧门。
func _build_observation_rooms() -> void:
	var wall := Color(0.26, 0.29, 0.36)
	var floor := Color(0.12, 0.14, 0.18)
	var ceiling := Color(0.14, 0.16, 0.2)

	# 舞台：x[-10,-2], z[-22,-14]
	# 舞台扩大到 13×14m、净高 4.6m，给 C1/C2 更大的空间体积。
	_add_box(_world, "RoomAFloor", Vector3(18, 0.12, 17), Vector3(-11, -0.06, -21.5), floor)
	_add_box(_world, "RoomACeiling", Vector3(18, 0.12, 17), Vector3(-11, 6.46, -21.5), ceiling)
	_add_box(_world, "RoomABack", Vector3(18, 6.4, 0.16), Vector3(-11, 3.2, -30), wall)
	# 舞台前墙也留出控制室检修通道的开口。
	_add_box(_world, "RoomAFrontL", Vector3(13, 6.4, 0.16), Vector3(-13.5, 3.2, -13), wall)
	_add_box(_world, "RoomAFrontR", Vector3(3.5, 6.4, 0.16), Vector3(-3.75, 3.2, -13), wall)
	# 旧检修通道口彻底封死，玩家房不再直通舞台。
	_add_box(_world, "RoomAFrontSeal", Vector3(1.5, 6.4, 0.16), Vector3(-6.25, 3.2, -13), wall)
	_add_box(_world, "RoomASide", Vector3(0.16, 6.4, 17), Vector3(-20, 3.2, -21.5), wall)
	# 舞台右墙开门洞 z[-19,-17]，接后台
	_add_box(_world, "StageRightBack", Vector3(0.16, 6.4, 11), Vector3(-2, 3.2, -24.5), wall)
	_add_box(_world, "StageRightFront", Vector3(0.16, 6.4, 4), Vector3(-2, 3.2, -15), wall)

	# 后台：x[-0.5,14.5], z[-26,-14]，15×12m；给 NPC/无面人留出巡逻和盲区空间。
	_add_box(_world, "RoomBFloor", Vector3(15, 0.12, 12), Vector3(7, -0.06, -20), floor)
	_add_box(_world, "RoomBCeiling", Vector3(15, 0.12, 12), Vector3(7, 3.06, -20), ceiling)
	_add_box(_world, "RoomBBack", Vector3(15, 3, 0.16), Vector3(7, 1.5, -26), wall)
	_add_box(_world, "RoomBSide", Vector3(0.16, 3, 12), Vector3(14.5, 1.5, -20), wall)
	# 后台左墙开门洞，接舞台
	_add_box(_world, "BackstageLeftBack", Vector3(0.16, 3, 7), Vector3(-0.5, 1.5, -22.5), wall)
	_add_box(_world, "BackstageLeftFront", Vector3(0.16, 3, 3), Vector3(-0.5, 1.5, -15.5), wall)
	# 后台前墙：中间留侧门通道 x[5,6.5]
	_add_box(_world, "RoomBFrontL", Vector3(5.5, 3, 0.16), Vector3(2.25, 1.5, -14), wall)
	_add_box(_world, "RoomBFrontR", Vector3(8, 3, 0.16), Vector3(10.5, 1.5, -14), wall)

	# 两个房间之间的窄通道 x[-2,-0.5], z[-19,-17]
	_add_box(_world, "RoomConnectorFloor", Vector3(1.5, 0.12, 2), Vector3(-1.25, -0.06, -18), floor)
	_add_box(_world, "RoomConnectorCeiling", Vector3(1.5, 0.12, 2), Vector3(-1.25, 3.06, -18), ceiling)
	_add_box(_world, "RoomConnectorBack", Vector3(1.5, 3, 0.16), Vector3(-1.25, 1.5, -19), wall)
	_add_box(_world, "RoomConnectorFront", Vector3(1.5, 3, 0.16), Vector3(-1.25, 1.5, -17), wall)

	# 侧门小房间：x[3.5,8], z[-13,-10]，通过后台前墙通道连接
	_add_box(_world, "SideRoomFloor", Vector3(4.5, 0.12, 3), Vector3(5.75, -0.06, -11.5), floor)
	_add_box(_world, "SideRoomCeiling", Vector3(4.5, 0.12, 3), Vector3(5.75, 3.06, -11.5), ceiling)
	_add_box(_world, "SideRoomLeft", Vector3(0.16, 3, 3), Vector3(3.5, 1.5, -11.5), wall)
	_add_box(_world, "SideRoomRight", Vector3(0.16, 3, 3), Vector3(8, 1.5, -11.5), wall)
	_add_box(_world, "SideRoomFrontL", Vector3(1.5, 3, 0.16), Vector3(4.25, 1.5, -10), wall)
	_add_box(_world, "SideRoomFrontR", Vector3(1.5, 3, 0.16), Vector3(7.25, 1.5, -10), wall)
	_add_box(_world, "SideRoomFrontLintel", Vector3(1.5, 0.66, 0.16), Vector3(5.75, 2.73, -10), wall)
	_add_box(_world, "SideRoomBackL", Vector3(1.5, 3, 0.16), Vector3(4.25, 1.5, -13), wall)
	_add_box(_world, "SideRoomBackR", Vector3(1.5, 3, 0.16), Vector3(7.25, 1.5, -13), wall)
	_add_box(_world, "SideConnectorFloor", Vector3(1.5, 0.12, 1), Vector3(5.75, -0.06, -13.5), floor)
	_add_box(_world, "SideConnectorCeiling", Vector3(1.5, 0.12, 1), Vector3(5.75, 3.06, -13.5), ceiling)
	_add_box(_world, "SideConnectorL", Vector3(0.16, 3, 1), Vector3(5, 1.5, -13.5), wall)
	_add_box(_world, "SideConnectorR", Vector3(0.16, 3, 1), Vector3(6.5, 1.5, -13.5), wall)

	# 无面人房间的门（通玩家房），常开。
	_add_label3d(_world, "无面人房间", Vector3(5.75, 2.85, -10.15), 24,
		Color(0.85, 0.45, 0.4))
	_add_label3d(_world, "舞台", Vector3(-6, 2.92, -21.7), 34, Color(0.95, 0.6, 0.35))
	_add_label3d(_world, "后台", Vector3(7, 2.92, -25.6), 34, Color(0.8, 0.85, 1.0))
	_add_label3d(_world, "道具堆 · 盲区", Vector3(9.8, 2.55, -23.4), 22, Color(0.7, 0.78, 0.9))

	# 无面人房间 → 玩家房的短走廊（x[5,6.5], z[-10,-6]）。
	_add_box(_world, "FacelessCorridorFloor", Vector3(1.5, 0.12, 4),
		Vector3(5.75, -0.06, -8), floor)
	_add_box(_world, "FacelessCorridorCeiling", Vector3(1.5, 0.12, 4),
		Vector3(5.75, 3.06, -8), ceiling)
	_add_box(_world, "FacelessCorridorL", Vector3(0.16, 3, 4),
		Vector3(5.0, 1.5, -8), wall)
	_add_box(_world, "FacelessCorridorR", Vector3(0.16, 3, 4),
		Vector3(6.5, 1.5, -8), wall)

	# 舞台：地台、幕布、大熊/起火点提示。
	_add_box(_world, "StagePlatform", Vector3(14.0, 0.18, 10.0), Vector3(-11.0, 0.09, -22.0),
		Color(0.22, 0.13, 0.13), false)
	_add_box(_world, "StageCurtain", Vector3(18.0, 5.2, 0.12), Vector3(-11.0, 2.6, -29.82),
		Color(0.32, 0.08, 0.08), false)
	_add_box(_world, "StageCurtainTop", Vector3(18.0, 0.25, 0.3), Vector3(-11.0, 5.35, -29.75),
		Color(0.24, 0.06, 0.06), false)
	_add_box(_world, "StageTruss", Vector3(18.0, 0.16, 0.16), Vector3(-11.0, 5.9, -16.5),
		Color(0.18, 0.18, 0.2), false)
	_add_box(_world, "StageTrussBack", Vector3(18.0, 0.16, 0.16), Vector3(-11.0, 5.9, -25.5),
		Color(0.18, 0.18, 0.2), false)
	_add_box(_world, "StageWingBackL", Vector3(0.12, 5.2, 3.0), Vector3(-19.7, 2.6, -24.5),
		Color(0.24, 0.05, 0.05), false)
	_add_box(_world, "StageWingBackR", Vector3(0.12, 5.2, 3.0), Vector3(-2.3, 2.6, -24.5),
		Color(0.24, 0.05, 0.05), false)
	for index in 3:
		var stage_light := SpotLight3D.new()
		stage_light.name = "StageSpot" + str(index)
		stage_light.position = Vector3(-16.0 + index * 5.0, 5.6, -18.0)
		stage_light.rotation_degrees = Vector3(-72.0, 0.0, 0.0)
		stage_light.light_color = Color(1.0, 0.78, 0.58)
		stage_light.light_energy = 2.4
		stage_light.spot_range = 14.0
		stage_light.spot_angle = 42.0
		stage_light.shadow_enabled = false
		_world.add_child(stage_light)
	var bear := MeshInstance3D.new()
	var bear_mesh := CapsuleMesh.new()
	bear_mesh.radius = 0.55
	bear_mesh.height = 1.4
	bear.mesh = bear_mesh
	bear.position = Vector3(-11.0, 0.7, -26.0)
	var bear_mat := StandardMaterial3D.new()
	bear_mat.albedo_color = Color(0.45, 0.27, 0.16)
	bear_mat.roughness = 0.9
	bear.material_override = bear_mat
	_world.add_child(bear)

	# 后台道具堆/盲区。
	_add_box(_world, "PropCrate1", Vector3(1.4, 1.2, 1.2), Vector3(7.8, 0.6, -21.0),
		Color(0.28, 0.24, 0.2))
	_add_box(_world, "PropCrate2", Vector3(1.0, 0.8, 1.0), Vector3(7.0, 0.4, -20.2),
		Color(0.24, 0.21, 0.18))
	_add_box(_world, "PropCrate3", Vector3(0.8, 1.5, 0.8), Vector3(8.6, 0.75, -20.4),
		Color(0.2, 0.2, 0.24))
	_add_box(_world, "PropCrate4", Vector3(1.4, 1.2, 1.2), Vector3(12.5, 0.6, -21.0),
		Color(0.26, 0.23, 0.2))

	# 挡线索/增加遮挡的家具（保留测试使用的 A/B 命名）。
	_add_box(_world, "CrateA", Vector3(1.3, 1.0, 1.3), Vector3(-8.2, 0.5, -20.2), Color(0.28, 0.25, 0.22))
	_add_box(_world, "DeskB", Vector3(1.6, 0.9, 1.0), Vector3(8.1, 0.45, -16.0), Color(0.24, 0.27, 0.33))
	_add_box(_world, "TableA", Vector3(2.4, 0.8, 1.2), Vector3(-3.0, 0.4, -15.4), Color(0.25, 0.23, 0.27))

	for room in ["A", "B"]:
		var is_stage: bool = room == "A"
		var center_x := -11.0 if is_stage else 7.0
		var side := -1.0 if is_stage else 1.0
		_add_box(_world, "Rug" + room, Vector3(13.0 if is_stage else 11.0, 0.02, 11.0),
			Vector3(center_x, 0.01, -20.0), Color(0.18, 0.17, 0.22), false)
		_add_box(_world, "Shelf" + room, Vector3(0.6, 2.2, 4.0),
			Vector3(center_x + side * (5.6 if is_stage else 6.5), 1.1, -18.0),
			Color(0.3, 0.25, 0.2))
		_add_box(_world, "Sofa" + room, Vector3(2.8, 0.8, 1.0),
			Vector3(center_x + side * 2.8, 0.4, -15.2), Color(0.22, 0.27, 0.34))
		_add_box(_world, "Cabinet" + room, Vector3(1.4, 1.8, 0.7),
			Vector3(center_x - side * (5.2 if is_stage else 4.0), 0.9, -24.0),
			Color(0.2, 0.23, 0.29))
		_add_box(_world, "Planter" + room, Vector3(0.5, 0.7, 0.5),
			Vector3(center_x - side * (5.6 if is_stage else 4.6), 0.35, -14.0),
			Color(0.16, 0.28, 0.22))
		_add_box(_world, "RoomPanel" + room, Vector3(0.04, 1.8, 7.0),
			Vector3(center_x + side * (6.42 if is_stage else 7.42), 1.8, -20.0),
			Color(0.3, 0.33, 0.4), false)


func _build_nav_grid() -> void:
	var obstacles: Array[Rect2] = NAV_GRID_SCRIPT.collect_obstacles(_world, NAV_MIN, NAV_MAX)
	nav_grid = NAV_GRID_SCRIPT.new()
	nav_grid.build(NAV_MIN, NAV_MAX, obstacles)


func _build_navigation_region() -> void:
	# 无面人的可行走区域只包含舞台/后台，不包含玩家控制室。
	var nav := NavigationMesh.new()
	nav.vertices = PackedVector3Array([
		Vector3(-19.0, 0, -29.0), Vector3(-2.0, 0, -29.0),
		Vector3(-2.0, 0, -14.0), Vector3(-19.0, 0, -14.0),
		Vector3(-0.5, 0, -25.8), Vector3(14.2, 0, -25.8),
		Vector3(14.2, 0, -14.5), Vector3(-0.5, 0, -14.5),
		Vector3(-2.0, 0, -18.8), Vector3(-0.5, 0, -18.8),
		Vector3(-0.5, 0, -17.2), Vector3(-2.0, 0, -17.2),
		Vector3(3.5, 0, -13.0), Vector3(8.0, 0, -13.0),
		Vector3(8.0, 0, -10.0), Vector3(3.5, 0, -10.0),
		Vector3(5.0, 0, -10.0), Vector3(6.5, 0, -10.0),
		Vector3(6.5, 0, -6.0), Vector3(5.0, 0, -6.0),
		Vector3(-8.0, 0, -6.0), Vector3(8.0, 0, -6.0),
		Vector3(8.0, 0, 6.0), Vector3(-8.0, 0, 6.0),
	])
	nav.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	nav.add_polygon(PackedInt32Array([4, 5, 6, 7]))
	nav.add_polygon(PackedInt32Array([8, 9, 10, 11]))
	nav.add_polygon(PackedInt32Array([12, 13, 14, 15]))
	nav.add_polygon(PackedInt32Array([16, 17, 18, 19]))
	nav.add_polygon(PackedInt32Array([20, 21, 22, 23]))
	var region := NavigationRegion3D.new()
	region.name = "FacelessNavRegion"
	region.navigation_mesh = nav
	_world.add_child(region)


func _build_fire_hazards() -> void:
	# 水桶：控制室和后台各一个；玩家靠近按 E 打湿自己（5 秒）。
	_add_hintable("water_control", "water", "水桶", Vector3(-6.4, 0.22, -2.2), true)
	_add_hintable("water_back", "water", "水桶", Vector3(1.4, 0.22, -16.4), true)
	# 被子：后台道具堆旁、但不在摄像盲区死角里；靠近按 E 可披上（30 秒）。
	_add_hintable("blanket", "blanket", "湿被子", Vector3(8.2, 0.16, -20.2), false)


func _add_hintable(id: String, kind: String, label: String, position: Vector3, is_bucket: bool) -> void:
	var node := Node3D.new()
	node.name = "Hazard_" + id
	node.position = position
	_world.add_child(node)
	var mesh := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.roughness = 0.82
	if is_bucket:
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = 0.24
		cylinder.bottom_radius = 0.20
		cylinder.height = 0.38
		mesh.mesh = cylinder
		material.albedo_color = Color(0.22, 0.55, 0.72)
		var water := MeshInstance3D.new()
		var water_mesh := CylinderMesh.new()
		water_mesh.top_radius = 0.20
		water_mesh.bottom_radius = 0.20
		water_mesh.height = 0.03
		water.mesh = water_mesh
		water.position.y = 0.18
		var water_mat := StandardMaterial3D.new()
		water_mat.albedo_color = Color(0.18, 0.6, 0.8)
		water_mat.emission_enabled = true
		water_mat.emission = Color(0.05, 0.25, 0.4)
		water.material_override = water_mat
		node.add_child(water)
	else:
		var box := BoxMesh.new()
		box.size = Vector3(0.85, 0.08, 0.65)
		mesh.mesh = box
		material.albedo_color = Color(0.62, 0.68, 0.72)
	mesh.material_override = material
	node.add_child(mesh)
	_add_label3d(_world, label, position + Vector3(0, 0.55, 0), 20,
		Color(0.55, 0.9, 1.0) if is_bucket else Color(0.85, 0.9, 0.95))
	_hintables.append({
		"id": id,
		"kind": kind,
		"label": label,
		"position": position,
		"node": node,
	})


func _roll_clue_positions(seed_value: int = -1) -> Array[Vector3]:
	var rng := RandomNumberGenerator.new()
	if seed_value >= 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	# 随机点必须落在开阔可通行的锚点附近，避免生成在道具/墙里导致 NPC 看不见。
	var stage_anchors := [
		Vector3(-16.0, 0.38, -18.0), Vector3(-5.0, 0.38, -18.0),
		Vector3(-16.0, 0.38, -26.0), Vector3(-5.0, 0.38, -26.0),
		Vector3(-16.0, 0.38, -22.0), Vector3(-5.0, 0.38, -22.0),
	]
	var backstage_anchors := [
		Vector3(2.0, 0.38, -19.5), Vector3(7.8, 0.38, -19.2),
		Vector3(2.0, 0.38, -15.5), Vector3(5.0, 0.38, -18.0),
	]
	var result: Array[Vector3] = []
	var stage_index := rng.randi_range(0, stage_anchors.size() - 1)
	var stage_pos: Vector3 = stage_anchors[stage_index]
	stage_pos.x += rng.randf_range(-0.5, 0.5)
	stage_pos.z += rng.randf_range(-0.5, 0.5)
	var fire_distance := Vector2(stage_pos.x - FIRE_SOURCE_POS.x,
		stage_pos.z - FIRE_SOURCE_POS.z).length()
	if fire_distance < CLUE_FIRE_CLEARANCE:
		stage_pos = Vector3(-5.0, 0.38, -23.0)
	result.append(stage_pos)
	var back_index := rng.randi_range(0, backstage_anchors.size() - 1)
	var backstage_pos: Vector3 = backstage_anchors[back_index]
	backstage_pos.x += rng.randf_range(-0.4, 0.4)
	backstage_pos.z += rng.randf_range(-0.4, 0.4)
	if backstage_pos.distance_to(result[0]) < 2.0:
		backstage_pos = Vector3(7.8, 0.38, -19.2)
	result.append(backstage_pos)
	return result


## 供调试/测试重新抽一次通关道具位置；不改变线索节点上的其他状态。
func reroll_clue_positions(seed_value: int = -1) -> void:
	var positions := _roll_clue_positions(seed_value)
	for index in mini(positions.size(), _clues.size()):
		var clue: Dictionary = _clues[index]
		clue["position"] = positions[index]
		var node = clue.get("node")
		if node is Node3D:
			(node as Node3D).global_position = positions[index]
		_clue_by_id[String(clue["id"])] = clue


func _build_clues() -> void:
	var clue_positions := _roll_clue_positions()
	for index in CLUE_DEFS.size():
		var def: Dictionary = CLUE_DEFS[index]
		var clue_id := String(def["id"])
		var position: Vector3 = clue_positions[index]
		var node := Node3D.new()
		node.name = "Clue_" + clue_id
		node.position = position
		_world.add_child(node)
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.34, 0.3, 0.34)
		mesh.mesh = box
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.95, 0.75, 0.25)
		material.emission_enabled = true
		material.emission = Color(0.8, 0.55, 0.1)
		material.emission_energy_multiplier = 1.6
		mesh.material_override = material
		node.add_child(mesh)
		var label := Label3D.new()
		label.text = "?"
		label.font_size = 42
		label.position.y = 0.55
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.modulate = Color(1.0, 0.9, 0.45)
		node.add_child(label)

		var body := StaticBody3D.new()
		# 线索是可拾取物，不参与人物/视线碰撞；否则 NPC 的射线会命中线索自身。
		body.collision_layer = 0
		body.collision_mask = 0
		var shape := CollisionShape3D.new()
		var box_shape := BoxShape3D.new()
		box_shape.size = Vector3(0.5, 0.5, 0.5)
		shape.shape = box_shape
		body.add_child(shape)
		node.add_child(body)

		var clue := {
			"id": clue_id,
			"label": String(def["label"]),
			"position": position,
			"collected": false,
			"node": node,
		}
		_clues.append(clue)
		_clue_by_id[clue_id] = clue


func _build_squirrels() -> void:
	var carryables: Array[Node3D] = []
	for clue in _clues:
		var clue_node = clue.get("node")
		if clue_node is Node3D:
			carryables.append(clue_node)
	var defs := [
		{"name": "SquirrelStage", "min": Vector3(-19.0, 0, -29.0),
			"max": Vector3(-3.0, 5.2, -14.2), "seed": 11},
		{"name": "SquirrelBackstage", "min": Vector3(-0.2, 0, -25.5),
			"max": Vector3(14.0, 2.7, -14.4), "seed": 23},
	]
	for def in defs:
		var squirrel := SQUIRREL_SCRIPT.new()
		squirrel.name = String(def["name"])
		_world.add_child(squirrel)
		squirrel.setup(def["min"], def["max"], int(def["seed"]), carryables)
		squirrel.item_dropped.connect(_on_squirrel_item_dropped)
		squirrels.append(squirrel)


func _build_fire() -> void:
	fire_system = FIRE_SCRIPT.new()
	fire_system.name = "StageFire"
	_world.add_child(fire_system)
	fire_system.visible = false
	# 火焰 20 秒后才出现；出现前不向 NPC/飞鼠暴露火点。
	var no_fire: Array[Vector3] = []
	set_fire_sources(no_fire)


func _update_fire_camera_exposure(delta: float) -> void:
	if camera_session == null or fire_system == null:
		return
	for feed in feeds:
		var camera_id := String(feed.get("id", ""))
		if camera_session.is_burned(camera_id):
			continue
		var camera: Camera3D = feed.get("camera")
		if camera == null:
			continue
		if fire_system.threatens_camera(camera.global_position):
			var exposure := float(_fire_exposure.get(camera_id, 0.0)) + delta
			_fire_exposure[camera_id] = exposure
			if exposure >= 20.0 and camera_session.force_burn(camera_id):
				_fire_exposure.erase(camera_id)
				_notify("%s 被火焰持续烧灼 20 秒，过载爆炸" % camera_id)
		else:
			_fire_exposure[camera_id] = maxf(float(_fire_exposure.get(camera_id, 0.0)) - delta * 2.0, 0.0)


func _update_player_fire(delta: float = 5.0) -> void:
	if fire_system == null or player == null:
		return
	if not fire_system.threatens_point(player.global_position):
		_player_fire_time = 0.0
		return
	if player.is_fire_protected():
		_player_fire_time = 0.0
		return
	_player_fire_time += maxf(delta, 0.0)
	if _player_fire_time < FIRE_ZONE_MAX_SECONDS:
		if delta > 0.0:
			ui.set_prompt("火焰灼烧 %.1f / %.0f 秒" % [_player_fire_time, FIRE_ZONE_MAX_SECONDS])
		return
	_player_fire_time = 0.0
	player.global_position = FIRE_SAFE_POSITION
	_notify("在火焰禁区停留超过 5 秒，被灼伤退回安全区")


func _update_npc_fire(delta: float) -> void:
	if fire_system == null:
		return
	for npc in npcs:
		if not is_instance_valid(npc):
			continue
		var key := String(npc.name)
		var inside: bool = fire_system.threatens_point(npc.global_position)
		var exposed := float(_npc_fire_time.get(key, 0.0))
		exposed = maxf(0.0, exposed + (delta if inside else -delta * 1.5))
		_npc_fire_time[key] = exposed
		if exposed < FIRE_ZONE_MAX_SECONDS:
			continue
		_npc_fire_time[key] = 0.0
		var exit_point := Vector3(-4.5, 0.0, -14.3) if npc == npcs[0] \
			else Vector3(8.5, 0.0, -15.4)
		npc.global_position = exit_point
		npc.velocity = Vector3.ZERO
		_notify("%s 在火焰禁区停留过久，被迫撤离" % String(npc.get("npc_id")))


func _update_npc_hazard_knowledge() -> void:
	for hint in _hintables:
		var kind := String(hint.get("kind", ""))
		if kind != "water" and kind != "blanket":
			continue
		var position: Vector3 = hint.get("position", Vector3.ZERO)
		for npc in npcs:
			if not is_instance_valid(npc) or not npc.is_alive():
				continue
			if npc.global_position.distance_to(position) > 1.7:
				continue
			if kind == "water":
				npc.remember_water(position)
			else:
				npc.remember_blanket(position)


func _update_hintable_photos() -> void:
	if photo_store == null:
		return
	for hint in _hintables:
		var hint_id := String(hint.get("id", ""))
		if bool(_hint_photo_taken.get(hint_id, false)):
			continue
		for npc in npcs:
			if not is_instance_valid(npc):
				continue
			if npc.global_position.distance_to(hint["position"]) > 1.3:
				continue
			var feed := _camera_that_sees(hint["position"])
			var camera_id := String(feed.get("id", "C3"))
			photo_store.add_photo(String(hint["kind"]), String(hint["label"]),
				camera_id, elapsed, {"hint_id": hint_id})
			_hint_photo_taken[hint_id] = true
			_notify("NPC 拍到了：%s" % String(hint["label"]))
			_refresh_photos()
			_refresh_scroll_screen("照片已放入底部仓库，可拖到滚动屏。")
			break


func _hazard_prompt() -> String:
	if player == null:
		return ""
	for hint in _hintables:
		if player.global_position.distance_to(hint["position"]) > 1.5:
			continue
		if String(hint["kind"]) == "water":
			return "水桶：NPC 经过时会记住"
		return "按 E 披上湿被子（30 秒防火）"
	return ""


func _try_hazard_interaction() -> bool:
	if player == null:
		return false
	for hint in _hintables:
		if player.global_position.distance_to(hint["position"]) > 1.5:
			continue
		if String(hint["kind"]) == "water":
			_notify("水桶留给 NPC：他们经过时会记住，冲火前会来打湿")
		else:
			player.apply_wet_blanket(30.0)
			_notify("已披上湿被子：最多在火场坚持 30 秒")
		return true
	return false


func _update_fire_damage() -> void:
	if _fire_damaged or fire_system == null or fire_system.radius < 3.0:
		return
	_fire_damaged = true
	# 舞台区域被火吞没：幕布/地台/道具变焦黑。
	for node_name in ["StagePlatform", "StageCurtain", "StageCurtainTop", "CrateA", "PropCrate1"]:
		var node := _world.find_child(node_name, true, false) as MeshInstance3D
		if node == null:
			continue
		var material := node.material_override as StandardMaterial3D
		if material != null:
			node.material_override = material.duplicate()
			(node.material_override as StandardMaterial3D).albedo_color = Color(0.035, 0.028, 0.024)
	_notify("舞台区域被火焰吞没，机位开始过载")


func _on_squirrel_item_dropped(item: Node3D, drop_position: Vector3) -> void:
	for clue in _clues:
		if clue.get("node") == item:
			clue["position"] = drop_position
			_clue_by_id[String(clue["id"])] = clue
			return


## 给未来场景的火焰区域预留接口：每个火焰点会让附近的飞鼠加速逃离。
func set_fire_sources(points: Array[Vector3]) -> void:
	for squirrel in squirrels:
		if is_instance_valid(squirrel):
			squirrel.set_fire_sources(points)


func _build_camera_models() -> void:
	for def in CAMERA_DEFS:
		var camera_id := String(def["id"])
		var position: Vector3 = def["pos"]
		var look: Vector3 = def["look"]
		var holder := Node3D.new()
		holder.name = "CameraModel_" + camera_id
		holder.position = position
		_world.add_child(holder)
		holder.look_at(look, Vector3.UP)
		var body := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.34, 0.24, 0.5)
		body.mesh = box
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.12, 0.15, 0.18)
		material.metallic = 0.7
		material.roughness = 0.35
		body.material_override = material
		holder.add_child(body)
		var lens := MeshInstance3D.new()
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = 0.11
		cylinder.bottom_radius = 0.11
		cylinder.height = 0.16
		lens.mesh = cylinder
		lens.rotation_degrees.x = 90
		lens.position = Vector3(0, 0, -0.32)
		var lens_mat := StandardMaterial3D.new()
		lens_mat.albedo_color = Color(0.1, 0.75, 0.9)
		lens_mat.emission_enabled = true
		lens_mat.emission = Color(0.1, 0.7, 0.9)
		lens.material_override = lens_mat
		holder.add_child(lens)
		_add_label3d(_world, "%s · %s" % [camera_id, String(def.get("view", ""))],
			position + Vector3(0, 0.22, 0), 24, Color(0.4, 0.85, 1.0))


func _build_feed_viewports() -> void:
	for def in CAMERA_DEFS:
		var camera_id := String(def["id"])
		var viewport := SubViewport.new()
		viewport.name = "Feed_" + camera_id
		viewport.size = Vector2i(480, 270)
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		viewport.own_world_3d = false
		add_child(viewport)
		var camera := Camera3D.new()
		camera.name = "FeedCamera_" + camera_id
		# 广角监控镜头 + canvas_item 鱼眼 shader；fov 太窄时鱼眼畸变会不明显。
		camera.fov = 84.0
		camera.near = 0.05
		camera.current = true
		var position: Vector3 = def["pos"]
		var look: Vector3 = def["look"]
		# 机位稍微探出摄像头模型，避免画面里塞满自己的镜头；偏移不要太大，否则会失去高位俯拍角度。
		camera.position = position + (look - position).normalized() * CAMERA_LENS_OFFSET
		viewport.add_child(camera)
		camera.look_at(look, Vector3.UP)
		feeds.append({
			"id": camera_id,
			"viewport": viewport,
			"camera": camera,
			"room": String(def["room"]),
		})


func _build_screens() -> void:
	monitor_viewport = SubViewport.new()
	monitor_viewport.name = "MonitorViewport"
	monitor_viewport.size = Vector2i(1280, 800)
	monitor_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(monitor_viewport)
	monitor_ui = MONITOR_UI_SCRIPT.new()
	monitor_viewport.add_child(monitor_ui)
	monitor_ui.setup()
	monitor_ui.refresh_feeds(feeds)
	monitor_ui.feed_clicked.connect(select_feed)
	monitor_ui.close_feed_requested.connect(close_feed)
	monitor_ui.laser_requested.connect(fire_laser)
	monitor_mesh = _make_screen_mesh("MonitorScreen", MONITOR_CENTER, MONITOR_SIZE,
		monitor_viewport.get_texture())

	scroll_viewport = SubViewport.new()
	scroll_viewport.name = "ScrollViewport"
	scroll_viewport.size = Vector2i(640, 270)
	scroll_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(scroll_viewport)
	scroll_ui = SCROLL_UI_SCRIPT.new()
	scroll_viewport.add_child(scroll_ui)
	scroll_ui.setup()
	_refresh_scroll_screen()


func _make_screen_mesh(screen_name: String, center: Vector3, screen_size: Vector2,
		texture: Texture2D) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = screen_name
	var quad := QuadMesh.new()
	quad.size = screen_size
	mesh_instance.mesh = quad
	var material := StandardMaterial3D.new()
	material.albedo_texture = texture
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	mesh_instance.material_override = material
	mesh_instance.position = center
	_world.add_child(mesh_instance)
	return mesh_instance


func _build_player() -> void:
	player = PLAYER_SCRIPT.new()
	player.name = "Player"
	_world.add_child(player)
	player.global_position = Vector3(1.2, 0, -1.8)
	player.configure(CHAIR_POS, STAND_POS, SCREEN_POS, DOOR_POS)
	player.seat_changed.connect(_on_seat_changed)
	player.interaction.connect(_on_interaction)
	var lumine := AVATAR_LOADER.load_avatar(LUMINE_GLB, 1.60, 180.0)
	if lumine != null:
		player.attach_avatar(lumine)


func _build_npcs() -> void:
	# 每个 NPC 只在自己房间的“安全内圈”里巡逻，避免穿过门洞后贴着墙走或面壁。
	var stage_waypoints := [
		Vector3(-12.5, 0, -24.5), Vector3(-4.0, 0, -27.0),
		Vector3(-17.0, 0, -15.0), Vector3(-4.0, 0, -15.0),
		Vector3(-11.0, 0, -21.5),
	]
	var backstage_waypoints := [
		Vector3(2.0, 0, -20.0), Vector3(12.0, 0, -20.0),
		Vector3(2.0, 0, -16.0), Vector3(12.0, 0, -16.0),
		Vector3(7.0, 0, -22.0), Vector3(7.0, 0, -18.0),
	]
	var reckless = NPC_SCRIPT.new()
	reckless.name = "NpcReckless"
	reckless.configure("reckless", "reckless", Vector3(-7.0, 0, -18.5), stage_waypoints)
	_world.add_child(reckless)
	reckless.set_navigation_bounds(Vector3(-19, 0, -29), Vector3(-3, 0, -14))
	reckless.set_nav_grid(nav_grid)
	reckless.set_hide_spots(STAGE_HIDE_SPOTS)
	# 固定跑向舞台右侧门洞附近，避免在火里左右换目标打转。
	reckless.set_fire_escape_target(FIRE_SAFE_BACKSTAGE)
	reckless.clue_collected.connect(_on_clue_collected)
	var chicken := AVATAR_LOADER.load_avatar(CHICKEN_GLB, 1.72, 180.0)
	if chicken != null:
		reckless.attach_avatar(chicken)
	npcs.append(reckless)
	var cautious = NPC_SCRIPT.new()
	cautious.name = "NpcCautious"
	cautious.configure("cautious", "cautious", Vector3(6.0, 0, -18.5), backstage_waypoints)
	_world.add_child(cautious)
	cautious.set_navigation_bounds(Vector3(-0.5, 0, -26), Vector3(14.5, 0, -14))
	cautious.set_nav_grid(nav_grid)
	cautious.set_hide_spots(BACKSTAGE_HIDE_SPOTS)
	cautious.set_fire_escape_target(FIRE_SAFE_BACKSTAGE)
	cautious.clue_collected.connect(_on_clue_collected)
	var soyo := AVATAR_LOADER.load_avatar(SOYO_GLB, 1.72, 180.0)
	if soyo != null:
		cautious.attach_avatar(soyo)
		# 原版 Mixamo 动作只重定向到了 Lumine/Bip001；这里用 MMD→humanoid
		# 映射把同一套动作实时转给 Soyo 的 MMD 身体骨架。
		var rig := HUMANOID_RIG_SCRIPT.new()
		rig.name = "SoyoHumanoidRig"
		_world.add_child(rig)
		if rig.setup():
			cautious.attach_humanoid_rig(rig)
		else:
			rig.queue_free()
	npcs.append(cautious)
	for npc in npcs:
		npc.died.connect(_on_npc_died)


func _build_faceless_patrol() -> void:
	faceless_patrol = FACELESS_SCRIPT.new()
	faceless_patrol.name = "FacelessPatrol"
	_world.add_child(faceless_patrol)
	faceless_patrol.visible = false
	faceless_patrol.collision_layer = 0
	faceless_patrol.collision_mask = 0
	var patrol_points := [
		Vector3(5.75, 0, -11.5), Vector3(0.0, 0, 2.0),
		Vector3(11.0, 0, -18.0), Vector3(12.5, 0, -17.0),
		Vector3(8.0, 0, -16.0), Vector3(6.0, 0, -21.0),
		Vector3(2.0, 0, -18.0), Vector3(-1.0, 0, -18.0),
		Vector3(-4.0, 0, -18.0), Vector3(-7.0, 0, -21.0),
		Vector3(-14.0, 0, -26.0), Vector3(-17.0, 0, -20.0),
		Vector3(-15.0, 0, -15.0), Vector3(-8.0, 0, -16.0),
		Vector3(-2.5, 0, -18.0), Vector3(6.0, 0, -20.0),
	]
	faceless_patrol.set_navigation_bounds(Vector3(-19.5, 0, -29.0), Vector3(14.2, 0, 6.0))
	faceless_patrol.set_nav_grid(nav_grid)
	faceless_patrol.set_npc_targets(npcs)
	faceless_patrol.set_fire_escape_target(FIRE_SAFE_BACKSTAGE)
	if fire_system != null:
		faceless_patrol.set_fire_sources(fire_system.get_fire_points())
	faceless_patrol.setup(patrol_points, player)
	faceless_patrol.player_caught.connect(_on_faceless_caught)
	faceless_patrol.npc_caught.connect(_on_faceless_caught_npc)


## 火焰在开局 20 秒后才出现；出现前不 tick、不暴露火点、不伤害。
func activate_fire() -> void:
	if fire_active:
		return
	fire_active = true
	if fire_system != null:
		fire_system.visible = true
		set_fire_sources(fire_system.get_fire_points())
	_notify("舞台起火了！")


## 无面人在开局 50 秒后才出现；出现前隐藏且无碰撞。
func activate_faceless() -> void:
	if faceless_active:
		return
	faceless_active = true
	if faceless_patrol != null and is_instance_valid(faceless_patrol):
		faceless_patrol.visible = true
		faceless_patrol.collision_layer = 1
		faceless_patrol.collision_mask = 1
	_notify("无面人出现了！")


func _start_npc_meet() -> void:
	if meet_started:
		return
	meet_started = true
	for npc in npcs:
		if is_instance_valid(npc) and npc.is_alive():
			npc.start_meet(PLAYER_MEET_POINT)
	_notify("两名 NPC 拿到道具，正从无面人房间的门来汇合")
	ui.set_objective("等 NPC 从后门过来汇合")


func _check_npc_meet() -> void:
	if not meet_started or meet_complete:
		return
	var alive_count := 0
	var arrived := 0
	for npc in npcs:
		if not is_instance_valid(npc) or not npc.is_alive():
			continue
		alive_count += 1
		if bool(npc.meet_arrived):
			arrived += 1
	if alive_count >= 2 and arrived >= 2:
		meet_complete = true
		unlock_door()
		_notify("NPC 汇合了！从前门逃出去")
		ui.set_objective("NPC 已汇合：从房间前门逃出")


func _on_faceless_caught() -> void:
	faceless_caught_count += 1
	_notify("无面人抓到了你：退回安全区")
	if player != null:
		player.global_position = Vector3(1.2, 0, -1.8)
		player.velocity = Vector3.ZERO
	if faceless_patrol != null and is_instance_valid(faceless_patrol):
		faceless_patrol.reset_patrol()


func _on_faceless_caught_npc(npc: Node3D) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	npc.die("faceless")


func _on_npc_died(npc: Node3D, cause: String) -> void:
	if npc == null or not is_instance_valid(npc):
		return
	npc_deaths += 1
	var label: String = String(npc.get("npc_id"))
	var cause_label := "火焰" if cause == "fire" else "无面人"
	_notify("%s 被%s杀死了" % [label, cause_label])
	if npc_deaths >= npcs.size() and not demo_failed:
		_fail_bad_end()


func _update_npc_fire_deaths() -> void:
	if fire_system == null:
		return
	for npc in npcs:
		if not is_instance_valid(npc) or not npc.is_alive():
			continue
		if npc.is_wet():
			continue
		if fire_system.threatens_point(npc.global_position):
			npc.die("fire")


func _fail_bad_end() -> void:
	if demo_failed:
		return
	demo_failed = true
	_show_bad_end()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _show_bad_end() -> void:
	if _bad_end_layer == null:
		_bad_end_layer = CanvasLayer.new()
		_bad_end_layer.name = "BadEnd"
		_bad_end_layer.layer = 80
		add_child(_bad_end_layer)
		var bg := ColorRect.new()
		bg.color = Color(0.035, 0.0, 0.0, 0.9)
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_bad_end_layer.add_child(bg)
		var center := CenterContainer.new()
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_bad_end_layer.add_child(center)
		var box := VBoxContainer.new()
		box.alignment = BoxContainer.ALIGNMENT_CENTER
		box.add_theme_constant_override("separation", 18)
		center.add_child(box)
		var title := Label.new()
		title.text = "BAD END"
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.add_theme_font_size_override("font_size", 76)
		title.add_theme_color_override("font_color", Color(1.0, 0.22, 0.18))
		box.add_child(title)
		_bad_end_label = Label.new()
		_bad_end_label.text = "两名 NPC 都已死亡\n监控室再也等不到他们回来。"
		_bad_end_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_bad_end_label.add_theme_font_size_override("font_size", 26)
		_bad_end_label.add_theme_color_override("font_color", Color(0.95, 0.82, 0.78))
		box.add_child(_bad_end_label)
		var hint := Label.new()
		hint.text = "按 R 重新开始"
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hint.add_theme_font_size_override("font_size", 20)
		hint.add_theme_color_override("font_color", Color(0.8, 0.65, 0.6))
		box.add_child(hint)
	_bad_end_layer.visible = true


func _build_ui() -> void:
	ui = UI_SCRIPT.new()
	ui.name = "RoomUI"
	add_child(ui)
	ui.setup()
	ui.photo_dropped.connect(drop_photo_to_screen)
	ui.scroll_send_requested.connect(send_scroll_screen)
	ui.close_feed_requested.connect(close_feed)
	if scroll_viewport != null:
		ui.set_scroll_texture(scroll_viewport.get_texture())


## 第一人称镜头畸变：layer 0 在 3D 之上、HUD layer 1 之下。
func _build_lens_distortion() -> void:
	var layer := CanvasLayer.new()
	layer.name = "LensDistortion"
	layer.layer = 0
	add_child(layer)
	var rect := ColorRect.new()
	rect.name = "LensRect"
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = LENS_SHADER
	material.set_shader_parameter("strength", LENS_STRENGTH)
	rect.material = material
	layer.add_child(rect)


func _refresh_all_ui() -> void:
	if ui == null:
		return
	if monitor_ui != null:
		monitor_ui.refresh_feeds(feeds)
		if camera_session != null:
			monitor_ui.refresh_feed_states(camera_session)
	if photo_store != null:
		ui.refresh_photos(photo_store.photos)
		_refresh_scroll_screen()


# --- 工具 ---------------------------------------------------------------------

func _add_box(parent: Node3D, box_name: String, size: Vector3, position: Vector3,
		color: Color, collision: bool = true, emission: Color = Color.TRANSPARENT) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = box_name
	var box := BoxMesh.new()
	box.size = size
	mesh_instance.mesh = box
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.82
	if emission.a > 0.0:
		material.emission_enabled = true
		material.emission = emission
		material.emission_energy_multiplier = 1.4
	mesh_instance.material_override = material
	mesh_instance.position = position
	parent.add_child(mesh_instance)
	if collision:
		var body := StaticBody3D.new()
		body.name = box_name + "Body"
		body.position = position
		var shape := CollisionShape3D.new()
		var box_shape := BoxShape3D.new()
		box_shape.size = size
		shape.shape = box_shape
		body.add_child(shape)
		parent.add_child(body)
	return mesh_instance


func _add_label3d(parent: Node3D, text: String, position: Vector3, size: int, color: Color) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font_size = size
	label.position = position
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = color
	parent.add_child(label)
	return label


func _feed_by_id(feed_id: String) -> Dictionary:
	for feed in feeds:
		if String(feed.get("id", "")) == feed_id:
			return feed
	return {}


func _camera_that_sees(point: Vector3) -> Dictionary:
	for feed in feeds:
		var camera: Camera3D = feed["camera"]
		if camera.is_position_in_frustum(point):
			return feed
	return feeds[0] if not feeds.is_empty() else {}


func _capture_feed_texture(feed: Dictionary) -> Texture2D:
	if feed.is_empty():
		return _placeholder_texture("无画面", Color(0.1, 0.12, 0.16))
	if DisplayServer.get_name() == "headless":
		return _placeholder_texture(String(feed.get("id", "截图")), Color(0.15, 0.25, 0.35))
	var viewport: SubViewport = feed["viewport"]
	var viewport_texture: Texture2D = viewport.get_texture()
	if viewport_texture == null:
		return _placeholder_texture(String(feed.get("id", "截图")), Color(0.15, 0.25, 0.35))
	var image: Image = viewport_texture.get_image()
	if image == null or image.is_empty():
		return _placeholder_texture(String(feed.get("id", "截图")), Color(0.15, 0.25, 0.35))
	image.resize(320, 180, Image.INTERPOLATE_BILINEAR)
	return ImageTexture.create_from_image(image)


func _placeholder_texture(text: String, color: Color) -> Texture2D:
	var image := Image.create(320, 180, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _raycast_feed_center(feed: Dictionary) -> Vector3:
	if feed.is_empty():
		return Vector3.ZERO
	var camera: Camera3D = feed["camera"]
	var viewport: SubViewport = feed["viewport"]
	var center := Vector2(viewport.size) * 0.5
	var origin := camera.project_ray_origin(center)
	var direction := camera.project_ray_normal(center)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * 40.0)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return origin + direction * 14.0
	return hit.position


func get_state() -> Dictionary:
	return {
		"seated": player.seated if player != null else false,
		"selected_feed": selected_feed,
		"camera": camera_session.get_state() if camera_session != null else {},
		"photos": photo_store.photos.size() if photo_store != null else 0,
		"door_unlocked": door_unlocked,
		"complete": demo_complete,
		"fire_active": fire_active,
		"faceless_active": faceless_active,
		"meet_started": meet_started,
		"meet_complete": meet_complete,
		"failed": demo_failed,
		"npc_deaths": npc_deaths,
		"npcs": npcs.map(func(npc): return npc.get_state()),
	}
