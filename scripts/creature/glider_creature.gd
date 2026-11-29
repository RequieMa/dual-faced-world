extends Node3D
## 参考 3d(1).html 的蜜袋鼯：骨架每帧推进，网格每帧按骨架重扫（CPU 蒙皮）。
##
## 与参考一一对应的部分：
## - 脊柱：3D 跟随链 + 每关节弯折锥（滑翔时更硬）；
## - 尾巴：向目标姿态阻尼松弛（地面 S 波 / 空中舵面 / 静止卷尾）；
## - 腿：落点 + 对角步态 + 解析两骨 IK，空中换成展开姿态；
## - 身体 + 尾巴是**同一根** Catmull-Rom 管道，头是挤压球，耳是叶面，翼膜是 Coons 面片。
##
## 坐标系约定：内部骨架用世界坐标（跟随链要靠头部移动产生拖尾），
## 写网格时统一减去 origin(地面位置)，所以节点自身可以自由移动。

const Genome := preload("res://scripts/creature/glider_genome.gd")
const DynTube := preload("res://scripts/creature/dyn_tube.gd")
const TOON_SHADER := preload("res://shaders/creature_toon.gdshader")
const OUTLINE_SHADER := preload("res://shaders/anime_outline.gdshader")

const WALK_Y := 0.13
const BODY_RINGS := 72
const BODY_SIDES := 18
const LIMB_RINGS := 10
const LIMB_SIDES := 8
const MEMB_U := 12
const MEMB_V := 7
const RIM_SIDES := 5
const RIM_RADIUS := 0.0055
const OUTLINE_WIDTH := 0.007
const BONE_COLOR := Color("#c9705a")


## 一条腿的全部状态（参考里的 legs[i] 对象）。
class Leg:
	var front := 1
	var side := 1
	var idx := 0
	var grp := 0
	var a0 := 0.18
	var b0 := 0.18
	var a := 0.18
	var b := 0.18
	var stepping := false
	var has_walk := false
	var st := 0.0
	var dur := 10.0
	var lift := 0.0
	var root := Vector3.ZERO
	var joint := Vector3.ZERO
	var end := Vector3.ZERO
	var foot := Vector3.ZERO
	var rest := Vector3.ZERO
	var walk := Vector3.ZERO
	var from_point := Vector3.ZERO
	var to_point := Vector3.ZERO


## 一片翼膜（左右各一）。
class Membrane:
	var side := 1
	var mesh := ArrayMesh.new()
	var instance: MeshInstance3D
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var edge: Array[Vector3] = []
	var rim
	var rim_centers := PackedVector3Array()
	var rim_rx := PackedFloat32Array()


var genome
var palette_name := ""
var seed := 1

# --- 配方（从 genome 缓存，避免热循环里反复读对象） ---
var fur := Color.WHITE
var shade := Color.WHITE
var pink := Color.WHITE
var line := Color.BLACK
var eye_color := Color.BLACK
var belly := Color.WHITE
var stripe := Color.TRANSPARENT
var has_stripe := false
var n_seg := 8
var tail_n := 19
var n_pts := 28
var neck := 0.11
var _seg_len := 0.1
var _body_w := 0.24
var _tail_w := 0.42
var _tail_seg := 0.066
var _head_r := 0.19
var _memb_scale := 1.0

# --- 运动状态 ---
var pos := Vector3.ZERO
var y := WALK_Y
var ang := 0.0
var pitch := 0.0
var speed := 0.0
var ang_vel := 0.0
var vel := Vector3.ZERO
var g_raw := 0.0
var gA := 0.0
var gliding := false
var glide_t := 0.0
var glide_target := Vector3.ZERO
var hmax := 1.0
var bank := 0.0
var look := 0.0
var still := 0.0
var curl := 0.0
var curl_side := 1
var t := 0.0
var blink_t := 2.0
var blink := 0.0
var ear_tw := [0.0, 0.0]
var fwd := Vector3.FORWARD
## 视觉朝向（对 fwd 做一点时间阻尼）：头不会瞬间拧过去，身体也就不会一节节追。
var body_fwd := Vector3.FORWARD
var origin := Vector3.ZERO
## 节点所在的地面高度（父节点单位）：geometry 的 y=0 对应这个高度。
var base_height := 0.0
## 描边宽度（模型空间）。整体缩放后要按 1/scale 放大才能保持世界尺寸。
var outline_width := OUTLINE_WIDTH
## 脚掌所在局部高度：贴地时 0，被行为驱动飞起来时跟着身体走。
var foot_y := 0.0
var bones_visible := false

# --- 骨架 ---
var head := Vector3.ZERO
var sp: Array[Vector3] = []
var dirs: Array[Vector3] = []
var sn: Array[Vector3] = []
var sb: Array[Vector3] = []
var tail: Array[Vector3] = []
var legs: Array[Leg] = []

# --- 网格 ---
var body_tube
var body_instance: MeshInstance3D
var head_group: Node3D
var head_mesh: ArrayMesh
var eyes: Array[Node3D] = []
var ears: Array[Node3D] = []
var limbs: Array = []
var limb_centers: Array[PackedVector3Array] = []
var limb_rx: Array[PackedFloat32Array] = []
var hands: Array[Node3D] = []
var membranes: Array[Membrane] = []
var bones_instance: MeshInstance3D
var bones_mesh := ArrayMesh.new()

var _body_centers := PackedVector3Array()
var _body_rx := PackedFloat32Array()
var _body_ry := PackedFloat32Array()
var _chain := PackedVector3Array()


func setup(p_genome, start_pos: Vector3, start_ang: float) -> void:
	genome = p_genome
	seed = int(p_genome.seed)
	palette_name = p_genome.palette_name
	fur = p_genome.fur
	shade = p_genome.shade
	pink = p_genome.pink
	line = p_genome.line
	eye_color = p_genome.eye_color
	belly = fur.lerp(Color.WHITE, 0.5)
	stripe = p_genome.stripe
	has_stripe = p_genome.has_stripe
	n_seg = p_genome.n_seg
	tail_n = p_genome.tail_n
	n_pts = 1 + n_seg + tail_n
	neck = p_genome.head_r * 0.6
	_seg_len = p_genome.seg_len
	_body_w = p_genome.body_w
	_tail_w = p_genome.tail_w
	_tail_seg = p_genome.tail_seg
	_head_r = p_genome.head_r
	_memb_scale = p_genome.memb

	pos = Vector3(start_pos.x, 0.0, start_pos.z)
	y = WALK_Y
	ang = start_ang
	speed = 0.0
	gliding = false
	gA = 0.0
	g_raw = 0.0
	t = randf() * 10.0

	# 初始骨架：从头部沿朝向排一条直线（参考 constructor 里做的一样）。
	var forward := Vector3(cos(ang), 0.0, sin(ang))
	body_fwd = forward
	head = Vector3(pos.x, WALK_Y, pos.z)
	sp.clear()
	dirs.clear()
	sn.clear()
	sb.clear()
	tail.clear()
	var point := head - forward * neck
	for i in n_seg:
		sp.append(point)
		dirs.append(forward)
		sn.append(Vector3.UP)
		sb.append(Vector3.RIGHT)
		point -= forward * _seg_len
	for j in tail_n:
		point -= forward * _tail_seg
		tail.append(Vector3(point.x, 0.03, point.z))

	_build_legs_state()
	_build_nodes()
	tick(1.0 / 60.0, pos)


## 主循环：推进骨架 → 重建网格。target 是地面上的目标点。
func tick(delta: float, target: Vector3) -> void:
	if delta <= 0.0:
		return
	foot_y = 0.0
	_step_motion(delta, target)
	_pose_and_rebuild(delta)


## 由外部行为驱动（主场景里的飞鼠）：位置/朝向/高度/滑翔权重全部由调用方给，
## 这里只推进骨架和网格，不做自己的转向与前进。
## parent_pos 是父节点坐标系里的地面位置；ground_height 是这个父节点里「地面」的 y；
## height 是脊柱离该地面的高度（局部单位，节点缩放会再乘上去）。
func tick_driven(delta: float, parent_pos: Vector3, heading: float, ground_height: float,
		height: float, glide_wanted: float, speed_in: float) -> void:
	if delta <= 0.0:
		return
	var k := delta * 60.0
	var previous_y := y
	var previous_ang := ang
	pos = Vector3(parent_pos.x, 0.0, parent_pos.z)
	base_height = ground_height
	ang = wrapf(heading, -PI, PI)
	ang_vel = wrapf(ang - previous_ang, -PI, PI) / delta
	speed = maxf(speed_in, 0.0)
	vel = Vector3(cos(ang) * speed, 0.0, sin(ang) * speed)
	y = maxf(height, WALK_Y * 0.5)
	gliding = glide_wanted > 0.5
	g_raw = clampf(lerpf(g_raw, clampf(glide_wanted, 0.0, 1.0), damp(0.2, k)), 0.0, 1.0)
	gA = smoothstep(0.0, 1.0, g_raw)
	# 脚踩在身体下方：贴地时就是地面，飞起来/爬墙时跟着身体走，不会拉到地面。
	foot_y = maxf(0.0, y - WALK_Y)
	var vy := (y - previous_y) / delta
	pitch = lerpf(pitch, clampf(atan2(vy, maxf(0.4, speed)), -0.5, 0.6), damp(0.12, k))
	head = Vector3(pos.x, y, pos.z)
	bank = lerpf(bank, clampf(ang_vel * 0.28, -0.65, 0.65) * gA, damp(0.1, k))
	t += delta
	still = still + delta if (speed < 0.08 and gA < 0.2) else 0.0
	if still > 1.6 and curl < 0.02:
		curl_side = -1 if randf() < 0.5 else 1
	curl = lerpf(curl, 1.0 if still > 1.6 else 0.0, damp(0.025, k))
	look = lerpf(look, 0.0, damp(0.08, k))
	fwd = Vector3(cos(ang) * cos(pitch), sin(pitch), sin(ang) * cos(pitch))
	_damp_body_forward(k)
	_pose_and_rebuild(delta)


## 身体/头部用的朝向做一点时间阻尼，快掉头时不再"头先甩、身体一节节追"。
func _damp_body_forward(k: float) -> void:
	var blended := body_fwd.lerp(fwd, damp(0.35, k))
	if blended.length_squared() < 1e-6:
		body_fwd = fwd
	else:
		body_fwd = blended.normalized()


func _pose_and_rebuild(delta: float) -> void:
	_step_spine(delta)
	_step_tail(delta)
	_step_legs(delta)
	_step_performance(delta)
	_rebuild()


func takeoff(point: Vector3) -> void:
	var distance := Vector2(point.x - pos.x, point.z - pos.z).length()
	gliding = true
	glide_t = 0.0
	glide_target = point
	hmax = clampf(distance * 0.42, 0.7, 2.6)
	speed = maxf(speed, 1.6)


func set_bones_visible(visible_now: bool) -> void:
	bones_visible = visible_now
	if bones_instance != null:
		bones_instance.visible = visible_now


# --- 运动 -------------------------------------------------------------------

func _step_motion(delta: float, target: Vector3) -> void:
	var k := delta * 60.0
	t += delta
	var goal := glide_target if gliding else target
	var dx := goal.x - pos.x
	var dz := goal.z - pos.z
	var distance := sqrt(dx * dx + dz * dz)
	var was_gliding := gliding
	var delta_angle := wrapf(atan2(dz, dx) - ang, -PI, PI)

	var want := 0.0
	if gliding:
		glide_t += delta
		want = clampf(distance * 1.1, 1.4, 3.4) * (1.0 - 0.45 * minf(1.0, absf(delta_angle) / PI))
		if (distance < 0.35 and y < WALK_Y + 0.25) or glide_t > 9.0:
			gliding = false
			speed *= 0.45
	else:
		want = 0.0 if distance < 0.12 else minf(1.35, (distance - 0.12) * 2.2 + 0.25)
		if absf(delta_angle) > 1.3:
			want *= 0.3

	var turn := (2.4 + 2.4 * (1.0 - speed / 3.4)) * delta if was_gliding else 5.1 * delta
	var previous_ang := ang
	if distance > 0.12 or was_gliding:
		ang += clampf(delta_angle, -turn, turn)
	ang_vel = wrapf(ang - previous_ang, -PI, PI) / delta

	speed = lerpf(speed, want, damp(0.05 if was_gliding else 0.12, k))
	vel = Vector3(cos(ang) * speed, 0.0, sin(ang) * speed)
	pos += vel * delta

	g_raw = clampf(g_raw + (0.1 if gliding else -0.05) * k, 0.0, 1.0)
	gA = smoothstep(0.0, 1.0, g_raw)
	bank = lerpf(bank, clampf(ang_vel * 0.28, -0.65, 0.65) * gA, damp(0.1, k))

	# 高度：先跳起来，再沿滑翔坡度靠近落点。
	var previous_y := y
	var want_y := WALK_Y
	if gliding:
		want_y = WALK_Y + minf(hmax, maxf(0.0, distance - 0.2) * 0.55)
	var climb_rate := 0.09 if (gliding and y < want_y) else 0.06
	y = lerpf(y, want_y, damp(climb_rate, k))
	var vy := (y - previous_y) / delta
	pitch = lerpf(pitch, clampf(atan2(vy, maxf(0.4, speed)), -0.5, 0.6), damp(0.12, k))
	head = Vector3(pos.x, y, pos.z)

	# 闲置表演：静止久了就卷尾巴。
	still = still + delta if (speed < 0.08 and not was_gliding) else 0.0
	if still > 1.6 and curl < 0.02:
		curl_side = -1 if randf() < 0.5 else 1
	curl = lerpf(curl, 1.0 if still > 1.6 else 0.0, damp(0.025, k))
	var look_target := 0.0
	if still > 0.8:
		look_target = 0.45 * sin(t * 0.8) + 0.2 * sin(t * 2.1)
	else:
		look_target = clampf(delta_angle, -0.6, 0.6) * 0.5 * (1.0 - gA)
	look = lerpf(look, look_target, damp(0.08, k))

	fwd = Vector3(cos(ang) * cos(pitch), sin(pitch), sin(ang) * cos(pitch))
	_damp_body_forward(k)


func _step_spine(delta: float) -> void:
	var k := delta * 60.0
	var max_bend := lerpf(0.42, 0.14, gA)
	var previous := head
	var previous_dir := body_fwd if body_fwd.length_squared() > 1e-6 else fwd
	for i in n_seg:
		var length := neck if i == 0 else _seg_len
		var dir := previous - sp[i]
		if dir.length_squared() < 1e-12:
			dir = previous_dir
		dir = dir.normalized()
		# 每节方向再做一点时间平滑：弯折和回正是连续传下去的，不会一格一格跳。
		if dirs[i].length_squared() > 1e-6:
			var smoothed := dir.lerp(dirs[i], damp(0.30, k))
			if smoothed.length_squared() > 1e-6:
				dir = smoothed.normalized()
		var angle := previous_dir.angle_to(dir)
		if angle > max_bend:
			var axis := previous_dir.cross(dir)
			if axis.length_squared() < 1e-10:
				axis = Vector3.UP
			dir = previous_dir.rotated(axis.normalized(), max_bend)
		var point := previous + dir * -length
		if not gliding:
			point.y = maxf(point.y, WALK_Y * 0.85)
		sp[i] = point
		dirs[i] = dir
		var frame := _frame_at(dir, bank)
		sn[i] = frame[0]
		sb[i] = frame[1]
		previous = point
		previous_dir = dir


func _step_tail(delta: float) -> void:
	var k := delta * 60.0
	var bend_limit := lerpf(0.3, 0.1, gA)
	var previous := sp[n_seg - 1]
	var previous_dir := dirs[n_seg - 1]
	var prev_dir_yaw_axis := Vector3.UP
	for j in tail_n:
		var s := float(j) / float(maxi(tail_n - 1, 1))
		var point := tail[j]
		var yaw := (1.0 - gA) * 0.055 * sin(t * 1.5 - j * 0.28) \
			+ gA * 0.03 * sin(t * 4.0 - j * 0.35) \
			+ curl * float(curl_side) * (0.04 + 0.13 * s)
		var target_dir := previous_dir.rotated(prev_dir_yaw_axis, yaw)
		target_dir.y -= (1.0 - gA) * 0.1
		target_dir = target_dir.normalized()
		var dir := previous - point
		if dir.length_squared() < 1e-12:
			dir = target_dir
		dir = dir.normalized().lerp(target_dir, damp(0.035 + 0.08 * gA, k)).normalized()
		var angle := previous_dir.angle_to(dir)
		if angle > bend_limit:
			var axis := previous_dir.cross(dir)
			if axis.length_squared() < 1e-10:
				axis = Vector3.UP
			dir = previous_dir.rotated(axis.normalized(), bend_limit)
		var next_point := previous + dir * -_tail_seg
		var radius := _body_w * _tail_w * (1.0 - 0.78 * pow(s, 1.4)) + 0.006
		next_point.y = maxf(next_point.y, radius * 0.9)
		tail[j] = next_point
		previous = next_point
		previous_dir = dir


func _step_legs(delta: float) -> void:
	var k := delta * 60.0
	var tuck := lerpf(1.0, 0.72, curl)
	var stretch := 1.0 + 0.75 * gA
	for leg in legs:
		leg.a = leg.a0 * stretch
		leg.b = leg.b0 * stretch
		var reach := leg.a + leg.b
		var spine_point := sp[leg.idx]
		var dr := dirs[leg.idx]
		var normal := sn[leg.idx]
		var binormal := sb[leg.idx]
		var width_here := width(float(leg.idx) / float(maxi(n_seg - 1, 1)))
		leg.root = spine_point + normal * (float(leg.side) * width_here * 0.7) \
			+ binormal * (-width_here * 0.25)

		var forward_flat := Vector3(dr.x, 0.0, dr.z)
		if forward_flat.length_squared() < 1e-8:
			forward_flat = Vector3.FORWARD
		forward_flat = forward_flat.normalized()
		var normal_flat := Vector3(normal.x, 0.0, normal.z)
		if normal_flat.length_squared() < 1e-8:
			normal_flat = Vector3.RIGHT
		normal_flat = normal_flat.normalized()
		var forward_offset := reach * 0.46 if leg.front else -reach * 0.04
		leg.rest = leg.root + forward_flat * (forward_offset * tuck) \
			+ normal_flat * (float(leg.side) * reach * 0.6 * tuck)
		leg.rest.y = foot_y

		# 空中姿态：前肢朝前上方张开，后肢向后摊平，带一点扑动。
		var spread := 0.72 if leg.front else 2.55
		var flap := 0.03 * sin(t * 7.0 + (0.0 if leg.front else 1.2) + float(leg.side))
		var glide_dir := (dr * cos(spread) + normal * (float(leg.side) * sin(spread)) \
			+ binormal * 0.08).normalized()
		var glide_foot := leg.root + glide_dir * (reach * (0.97 + flap))

		if not leg.has_walk:
			leg.walk = leg.rest
			leg.has_walk = true
		if gA > 0.3:
			leg.walk = leg.rest + vel * 0.07
			leg.stepping = false
			leg.lift = 0.0
		elif leg.stepping:
			leg.to_point = leg.rest + vel * 0.12
			leg.st += k / maxf(leg.dur, 1.0)
			var eased := smoothstep(0.0, 1.0, minf(1.0, leg.st))
			leg.walk = leg.from_point.lerp(leg.to_point, eased)
			leg.lift = sin(PI * minf(1.0, leg.st))
			leg.walk.y = foot_y + leg.lift * 0.06
			if leg.st >= 1.0:
				leg.stepping = false
				leg.lift = 0.0
				leg.walk.y = foot_y
		else:
			var threshold := reach * 0.16 if speed < 0.08 else reach * 0.4
			var drift := Vector2(leg.walk.x - leg.rest.x, leg.walk.z - leg.rest.z).length()
			if drift > threshold and not _any_step(1 - leg.grp):
				for mate in legs:
					if mate.grp != leg.grp or mate.stepping:
						continue
					var mate_drift := Vector2(mate.walk.x - mate.rest.x,
						mate.walk.z - mate.rest.z).length()
					if mate == leg or mate_drift > reach * 0.12:
						mate.stepping = true
						mate.st = 0.0
						mate.from_point = mate.walk
						mate.dur = clampf(15.0 - speed * 5.0, 7.0, 15.0)

		leg.foot = leg.walk.lerp(glide_foot, gA)
		# 弯折平面：参考用 B*0.7 + N*0.3，膝盖会被顶到髋部上方、大腿埋进身体，
		# 外面只剩一截小腿。改成更"外压"的方向，膝盖落在髋与脚之间、且伸到身体轮廓外。
		var pole := dr * (-0.9 if leg.front else 0.9) + binormal * 0.25 \
			+ normal * (float(leg.side) * 0.7)
		_ik_two_bone(leg.root, leg.foot, leg.a, leg.b, pole, leg)


func _step_performance(delta: float) -> void:
	blink_t -= delta
	if blink_t <= 0.0:
		blink = 0.13
		blink_t = 2.2 + randf() * 4.0
	if blink > 0.0:
		blink -= delta
	for i in 2:
		if randf() < delta * 0.35:
			ear_tw[i] = 1.0
		ear_tw[i] = maxf(0.0, ear_tw[i] - delta * 3.0)


func width(tt: float) -> float:
	var shaped := _body_w * (0.6 + 0.4 * sin(PI * pow(clampf(tt, 0.0, 1.0), 0.75))) \
		+ _body_w * 0.1 * exp(-pow((tt - 0.82) / 0.13, 2.0))
	return shaped * (1.0 + 0.03 * sin(t * 2.3)) * (1.0 + 0.12 * g_raw)


## 解析两骨 IK：把脚夹到可达范围内，再用余弦定理求关节。
func _ik_two_bone(root: Vector3, target: Vector3, a: float, b: float, pole: Vector3,
		leg: Leg) -> void:
	var offset := target - root
	var distance := offset.length()
	var dir := offset / distance if distance > 1e-6 else Vector3.FORWARD
	distance = clampf(distance, absf(a - b) + 0.001, a + b - 0.001)
	leg.end = root + dir * distance
	var cos_angle := clampf((a * a + distance * distance - b * b) / (2.0 * a * distance),
		-1.0, 1.0)
	var sin_angle := sqrt(maxf(0.0, 1.0 - cos_angle * cos_angle))
	var pole_flat := pole - dir * pole.dot(dir)
	if pole_flat.length_squared() < 1e-8:
		pole_flat = Vector3.UP
	pole_flat = pole_flat.normalized()
	leg.joint = root + dir * (a * cos_angle) + pole_flat * (a * sin_angle)


func _any_step(group: int) -> bool:
	for leg in legs:
		if leg.grp == group and leg.stepping:
			return true
	return false


## 参考的 frameAt：N = UP x dir，B = dir x N，再绕 dir 滚 roll。
func _frame_at(dir: Vector3, roll: float) -> Array:
	var normal := Vector3.UP.cross(dir)
	if normal.length_squared() < 1e-8:
		normal = Vector3(0.0, 0.0, 1.0)
	normal = normal.normalized()
	var binormal := dir.cross(normal)
	if roll != 0.0:
		var cos_roll := cos(roll)
		var sin_roll := sin(roll)
		var rolled := normal * cos_roll + binormal * sin_roll
		binormal = binormal * cos_roll - normal * sin_roll
		normal = rolled
	return [normal, binormal]


func damp(rate: float, k: float) -> float:
	return 1.0 - pow(1.0 - rate, k)


# --- 网格重建 ---------------------------------------------------------------

func _rebuild() -> void:
	origin = Vector3(pos.x, base_height, pos.z)
	position = origin
	_rebuild_body()
	_rebuild_head()
	_rebuild_limbs()
	_rebuild_membranes()
	_rebuild_bones()


func _rebuild_body() -> void:
	_chain.resize(n_pts)
	_chain[0] = head
	for i in n_seg:
		_chain[1 + i] = sp[i]
	for j in tail_n:
		_chain[1 + n_seg + j] = tail[j]
	if _body_centers.size() != BODY_RINGS:
		_body_centers.resize(BODY_RINGS)
		_body_rx.resize(BODY_RINGS)
		_body_ry.resize(BODY_RINGS)
	var body_width := width(1.0)
	var flatten := lerpf(0.8, 0.5, gA)
	for r in BODY_RINGS:
		var u := float(r) / float(BODY_RINGS - 1)
		var center := _catmull_rom(_chain, u)
		_body_centers[r] = center
		var pi := u * float(n_pts - 1)
		var radius := 0.0
		if pi <= float(n_seg):
			radius = width(clampf((pi - 1.0) / float(maxi(n_seg - 1, 1)), 0.0, 1.0))
			_body_ry[r] = radius * flatten
		else:
			var s := (pi - float(n_seg)) / float(maxi(tail_n, 1))
			var tail_radius := _body_w * _tail_w * (1.0 - 0.78 * pow(s, 1.4)) + 0.006
			var blend := smoothstep(0.0, 1.0, clampf(s / 0.14, 0.0, 1.0))
			radius = lerpf(body_width, tail_radius, blend)
			_body_ry[r] = lerpf(body_width * flatten, tail_radius, blend)
		_body_rx[r] = radius
	_body_rx[BODY_RINGS - 1] *= 0.5
	_body_ry[BODY_RINGS - 1] *= 0.5
	body_tube.update(_body_centers, _body_rx, _body_ry, bank, origin)


func _rebuild_head() -> void:
	var forward := body_fwd.rotated(Vector3.UP, -look)
	var frame := _frame_at(forward, bank)
	var up: Vector3 = frame[1]
	head_group.position = head - origin
	head_group.basis = Basis(forward, up, forward.cross(up))
	for eye in eyes:
		eye.scale.y = 0.12 if blink > 0.0 else 1.0
	for i in ears.size():
		var ear := ears[i]
		var side := float(ear.get_meta("side", 1))
		var twitch: float = ear_tw[i]
		var tilt := side * (0.95 + 0.35 * gA)
		var pitch_ear := 0.25 + 0.7 * gA + 0.35 * sin(twitch * PI * 3.0) * twitch \
			+ 0.08 * sin(t * 0.9 + side)
		var roll_ear := 0.9 if side > 0.0 else PI - 0.9
		var rotation := Quaternion(Vector3.RIGHT, tilt)
		rotation = rotation * Quaternion(Vector3.BACK, pitch_ear)
		rotation = rotation * Quaternion(Vector3.UP, roll_ear)
		ear.quaternion = rotation


func _rebuild_limbs() -> void:
	for i in legs.size():
		var leg := legs[i]
		var curve := PackedVector3Array([leg.root, leg.joint, leg.end])
		var centers := limb_centers[i]
		for r in LIMB_RINGS:
			centers[r] = _catmull_rom(curve, float(r) / float(LIMB_RINGS - 1))
		limbs[i].update(centers, limb_rx[i], limb_rx[i], 0.0, origin)

		var hand := hands[i]
		var finger_dir := leg.end - leg.joint
		var up := Vector3.UP.lerp(sb[leg.idx], gA)
		if up.length_squared() < 1e-8:
			up = Vector3.UP
		up = up.normalized()
		finger_dir -= up * finger_dir.dot(up)
		if finger_dir.length_squared() < 1e-8:
			finger_dir = dirs[leg.idx]
		finger_dir = finger_dir.normalized()
		hand.position = leg.end + finger_dir * (_body_w * 0.08) - origin
		hand.basis = Basis(finger_dir, up, finger_dir.cross(up))
		hand.scale = Vector3.ONE * (1.0 + 0.3 * leg.lift)


func _rebuild_membranes() -> void:
	for membrane in membranes:
		var side := float(membrane.side)
		var front_leg: Leg = null
		var hind_leg: Leg = null
		for leg in legs:
			if leg.side == int(side):
				if leg.front:
					front_leg = leg
				else:
					hind_leg = leg
		if front_leg == null or hind_leg == null:
			continue
		var span := front_leg.end.distance_to(hind_leg.end)
		var inner: Array[Vector3] = []
		var outer: Array[Vector3] = []
		for i in MEMB_U:
			var u := float(i) / float(MEMB_U - 1)
			var spine_u := lerpf(float(front_leg.idx), float(hind_leg.idx), u)
			var i0 := mini(n_seg - 2, int(floor(spine_u)))
			var frac := spine_u - float(i0)
			var center := sp[i0].lerp(sp[i0 + 1], frac)
			var normal := sn[i0].lerp(sn[i0 + 1], frac).normalized()
			var binormal := sb[i0].lerp(sb[i0 + 1], frac).normalized()
			var width_here := width(spine_u / float(maxi(n_seg - 1, 1)))
			inner.append(center + normal * (side * width_here * 0.85) \
				+ binormal * (-width_here * 0.1))
			outer.append(front_leg.end.lerp(hind_leg.end, u))

		# 把内缘两端拉回肩/胯，消掉接缝。
		var fix_front := front_leg.root - inner[0]
		var fix_hind := hind_leg.root - inner[MEMB_U - 1]
		for i in MEMB_U:
			var u := float(i) / float(MEMB_U - 1)
			inner[i] += fix_front * (1.0 - u) + fix_hind * u
			var shrink := lerpf(0.35, 0.06, gA) * sin(PI * u)
			outer[i] = outer[i].lerp(inner[i], shrink)

		# Coons 曲面：两条边界曲线 + 前后肢曲线 - 四角双线性项。
		var p00 := front_leg.root
		var p10 := hind_leg.root
		var p01 := front_leg.end
		var p11 := hind_leg.end
		var arm_at := PackedVector3Array()
		var leg_at := PackedVector3Array()
		arm_at.resize(MEMB_V)
		leg_at.resize(MEMB_V)
		for j in MEMB_V:
			var v := float(j) / float(MEMB_V - 1)
			arm_at[j] = _quadratic(front_leg.root, front_leg.joint, front_leg.end, v)
			leg_at[j] = _quadratic(hind_leg.root, hind_leg.joint, hind_leg.end, v)

		var bank_local := 1.0 - side * bank * 0.6
		for i in MEMB_U:
			var u := float(i) / float(MEMB_U - 1)
			var spine_index := mini(n_seg - 1,
				int(round(lerpf(float(front_leg.idx), float(hind_leg.idx), u))))
			var billow_normal := sb[spine_index]
			for j in MEMB_V:
				var v := float(j) / float(MEMB_V - 1)
				var point := inner[i] * (1.0 - v) + outer[i] * v \
					+ arm_at[j] * (1.0 - u) + leg_at[j] * u \
					- p00 * ((1.0 - u) * (1.0 - v)) - p10 * (u * (1.0 - v)) \
					- p01 * ((1.0 - u) * v) - p11 * (u * v)
				var billow := span * _memb_scale \
					* (lerpf(-0.06, 0.12, gA) * bank_local \
					+ gA * 0.022 * sin(t * 10.0 + u * 7.0 - v * 3.0) * v) \
					* sin(PI * u) * sin(PI * v * 0.92 + 0.08)
				point += billow_normal * billow
				var index := i * MEMB_V + j
				membrane.verts[index] = point - origin
				if j == MEMB_V - 1:
					membrane.edge[i] = point

		# 解析法线：网格中心差分。
		for i in MEMB_U:
			for j in MEMB_V:
				var next_i := mini(i + 1, MEMB_U - 1) * MEMB_V + j
				var prev_i := maxi(i - 1, 0) * MEMB_V + j
				var next_j := i * MEMB_V + mini(j + 1, MEMB_V - 1)
				var prev_j := i * MEMB_V + maxi(j - 1, 0)
				var du := membrane.verts[next_i] - membrane.verts[prev_i]
				var dv := membrane.verts[next_j] - membrane.verts[prev_j]
				var normal := du.cross(dv)
				membrane.norms[i * MEMB_V + j] = normal.normalized() if \
					normal.length_squared() > 1e-12 else Vector3.UP
		_commit_grid(membrane)

		# 翼膜自由缘的深色细管。
		for i in MEMB_U:
			membrane.rim_centers[i] = membrane.edge[i]
		membrane.rim.update(membrane.rim_centers, membrane.rim_rx, membrane.rim_rx, 0.0,
			origin)


func _commit_grid(membrane: Membrane) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = membrane.verts
	arrays[Mesh.ARRAY_NORMAL] = membrane.norms
	arrays[Mesh.ARRAY_COLOR] = membrane.colors
	arrays[Mesh.ARRAY_INDEX] = membrane.indices
	membrane.mesh.clear_surfaces()
	membrane.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func _rebuild_bones() -> void:
	bones_instance.visible = bones_visible
	if not bones_visible:
		return
	var points := PackedVector3Array()
	points.resize(((n_pts - 1) + 8) * 2)
	var cursor := 0
	var chain := _chain
	for i in range(1, chain.size()):
		points[cursor] = chain[i - 1] - origin
		points[cursor + 1] = chain[i] - origin
		cursor += 2
	for leg in legs:
		points[cursor] = leg.root - origin
		points[cursor + 1] = leg.joint - origin
		cursor += 2
		points[cursor] = leg.joint - origin
		points[cursor + 1] = leg.end - origin
		cursor += 2
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	bones_mesh.clear_surfaces()
	bones_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)


# --- 静态几何 ---------------------------------------------------------------

func _build_legs_state() -> void:
	var front_index := 1
	var hind_index := n_seg - 2
	var half: float = genome.leg / 2.0
	legs.clear()
	var definitions := [
		[1, 1, front_index, 0],
		[1, -1, front_index, 1],
		[0, 1, hind_index, 1],
		[0, -1, hind_index, 0],
	]
	for definition in definitions:
		var leg := Leg.new()
		leg.front = int(definition[0])
		leg.side = int(definition[1])
		leg.idx = int(definition[2])
		leg.grp = int(definition[3])
		leg.a0 = half if leg.front == 1 else half * 1.1
		leg.b0 = half if leg.front == 1 else half * 1.12
		legs.append(leg)


func _build_nodes() -> void:
	# 身体 + 尾巴：一根管道
	body_tube = DynTube.new(BODY_RINGS, BODY_SIDES, Callable(self, "_body_color"))
	body_instance = MeshInstance3D.new()
	body_instance.name = "BodyTail"
	body_instance.mesh = body_tube.mesh
	body_instance.material_override = _toon_material()
	add_child(body_instance)

	# 头
	head_group = Node3D.new()
	head_group.name = "Head"
	add_child(head_group)
	head_mesh = _build_head_mesh()
	var head_instance := MeshInstance3D.new()
	head_instance.name = "HeadShell"
	head_instance.mesh = head_mesh
	head_instance.material_override = _toon_material()
	head_group.add_child(head_instance)

	# 眼：参考里眼球有 hullMat 描边壳，这里用带描边的 toon 材质；高光仍是纯白 unshaded。
	var eye_material := _toon_material(eye_color)
	var shine_material := _unshaded(Color.WHITE)
	for side in [1, -1]:
		var eye := Node3D.new()
		var radius: float = _head_r * 0.24 * genome.eye_scale
		eye.position = Vector3(0.4 * _head_r, 0.2 * _head_r, side * 0.66 * _head_r)
		var ball := MeshInstance3D.new()
		ball.mesh = _sphere_mesh(radius, 18, 14)
		ball.material_override = eye_material
		eye.add_child(ball)
		var shine := MeshInstance3D.new()
		shine.mesh = _sphere_mesh(radius * 0.28, 8, 6)
		shine.position = Vector3(radius * 0.5, radius * 0.62, side * radius * 0.45)
		shine.material_override = shine_material
		eye.add_child(shine)
		head_group.add_child(eye)
		eyes.append(eye)

	# 鼻子
	var nose := MeshInstance3D.new()
	var nose_mesh := _sphere_mesh(_head_r * 0.13, 12, 10)
	nose.mesh = nose_mesh
	nose.material_override = _toon_material(pink)
	nose.scale = Vector3(0.8, 0.9, 1.2)
	nose.position = Vector3(_head_r * (1.0 + 0.32 * genome.snout) * 0.9, 0.02 * _head_r, 0.0)
	head_group.add_child(nose)

	# 耳：双层叶面
	var ear_material := _toon_material(Color.WHITE, false, true)
	var length: float = _head_r * 1.05 * genome.ear
	var wide: float = _head_r * 0.62 * genome.ear
	var outer_mesh := _ear_mesh(length, wide, 1.0, fur, line.lerp(fur, 0.35))
	var inner_mesh := _ear_mesh(length * 0.78, wide * 0.7, 1.0, pink, pink)
	for side in [1, -1]:
		var ear := Node3D.new()
		ear.position = Vector3(-0.12 * _head_r, 0.5 * _head_r, side * 0.48 * _head_r)
		ear.set_meta("side", side)
		var outer := MeshInstance3D.new()
		outer.mesh = outer_mesh
		outer.material_override = ear_material
		ear.add_child(outer)
		var inner := MeshInstance3D.new()
		inner.mesh = inner_mesh
		inner.material_override = ear_material
		inner.position = Vector3(0.0, length * 0.08, 0.006)
		ear.add_child(inner)
		head_group.add_child(ear)
		ears.append(ear)

	# 四肢
	limbs.clear()
	limb_centers.clear()
	limb_rx.clear()
	for leg in legs:
		var thickness: float = _body_w * (0.3 if leg.front == 1 else 0.36)
		var tube = DynTube.new(LIMB_RINGS, LIMB_SIDES, Callable(self, "_limb_color"))
		var instance := MeshInstance3D.new()
		instance.name = "Limb"
		instance.mesh = tube.mesh
		instance.material_override = _toon_material()
		add_child(instance)
		limbs.append(tube)
		var centers := PackedVector3Array()
		centers.resize(LIMB_RINGS)
		limb_centers.append(centers)
		var radii := PackedFloat32Array()
		radii.resize(LIMB_RINGS)
		for i in LIMB_RINGS:
			radii[i] = lerpf(thickness, thickness * 0.6, float(i) / float(LIMB_RINGS - 1))
		limb_rx.append(radii)

	# 手/脚掌
	var paw_material := _toon_material(pink)
	var palm_mesh := _sphere_mesh(1.0, 12, 8)
	var finger_mesh := _sphere_mesh(1.0, 8, 6)
	for leg in legs:
		var hand := Node3D.new()
		hand.name = "Paw"
		var paw := _body_w * 0.17
		var palm := MeshInstance3D.new()
		palm.mesh = palm_mesh
		palm.material_override = paw_material
		palm.scale = Vector3(paw * 1.1, paw * 0.5, paw)
		hand.add_child(palm)
		for k in 5:
			var angle := (float(k) - 2.0) * 0.42
			var finger := MeshInstance3D.new()
			finger.mesh = finger_mesh
			finger.material_override = paw_material
			finger.scale = Vector3.ONE * (paw * 0.36)
			finger.position = Vector3(cos(angle) * paw * 1.25, 0.0, sin(angle) * paw * 1.25)
			hand.add_child(finger)
		add_child(hand)
		hands.append(hand)

	# 翼膜
	membranes.clear()
	var membrane_material := _toon_material(Color.WHITE, false, true)
	var membrane_color := fur.lerp(shade, 0.3)
	for side in [1, -1]:
		var membrane := Membrane.new()
		membrane.side = side
		membrane.verts.resize(MEMB_U * MEMB_V)
		membrane.norms.resize(MEMB_U * MEMB_V)
		membrane.colors.resize(MEMB_U * MEMB_V)
		membrane.edge.resize(MEMB_U)
		for i in MEMB_U:
			for j in MEMB_V:
				var tint := membrane_color.lerp(shade,
					(1.0 - float(j) / float(MEMB_V - 1)) * 0.55)
				# 顶点色走线性空间：这些 hex 是 sRGB，直接喂给管线会偏白。
				membrane.colors[i * MEMB_V + j] = tint.srgb_to_linear()
		# Godot 的绕序与参考相反，索引整体反过来写。
		var indices := PackedInt32Array()
		for i in MEMB_U - 1:
			for j in MEMB_V - 1:
				var a := i * MEMB_V + j
				var b := a + 1
				var c := a + MEMB_V
				var d := c + 1
				indices.append(a)
				indices.append(b)
				indices.append(c)
				indices.append(b)
				indices.append(d)
				indices.append(c)
		membrane.indices = indices
		var instance := MeshInstance3D.new()
		instance.name = "Patagium"
		instance.mesh = membrane.mesh
		instance.material_override = membrane_material
		add_child(instance)
		membrane.instance = instance
		membrane.rim = DynTube.new(MEMB_U, RIM_SIDES, Callable(self, "_rim_color"))
		membrane.rim_centers.resize(MEMB_U)
		membrane.rim_rx.resize(MEMB_U)
		for i in MEMB_U:
			membrane.rim_rx[i] = RIM_RADIUS
		var rim_instance := MeshInstance3D.new()
		rim_instance.name = "PatagiumEdge"
		rim_instance.mesh = membrane.rim.mesh
		rim_instance.material_override = _unshaded(line)
		rim_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(rim_instance)
		membranes.append(membrane)

	# 骨架叠加
	bones_instance = MeshInstance3D.new()
	bones_instance.name = "Skeleton"
	bones_instance.mesh = bones_mesh
	var bones_material := StandardMaterial3D.new()
	bones_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bones_material.albedo_color = BONE_COLOR
	bones_material.no_depth_test = true
	bones_instance.material_override = bones_material
	bones_instance.visible = bones_visible
	add_child(bones_instance)


func _body_color(u: float, theta: float) -> Color:
	var chain_param := u * float(n_pts - 1)
	var s := clampf((chain_param - float(n_seg)) / float(maxi(tail_n, 1)), 0.0, 1.0)
	var color := fur
	var down := sin(theta)
	if down < -0.15:
		color = color.lerp(belly, clampf((-down - 0.15) * 1.6, 0.0, 1.0))
	if has_stripe and s < 0.25 and absf(theta - PI * 0.5) < 0.2:
		color = color.lerp(stripe, 0.75)
	if s > 0.45:
		color = color.lerp(pink, clampf((s - 0.45) * 1.1, 0.0, 0.55))
	if absf(cos(theta)) > 0.85 and s <= 0.0:
		color = color.lerp(shade, 0.25)
	# 顶点色走线性空间：genome 里的 hex 是 sRGB，直接喂给管线会整体偏白。
	return color.srgb_to_linear()


func _limb_color(_u: float, theta: float) -> Color:
	var color := fur
	if sin(theta) < -0.3:
		color = color.lerp(belly, 0.4)
	return color.srgb_to_linear()


func _rim_color(_u: float, _theta: float) -> Color:
	return line.srgb_to_linear()


func _toon_material(tint_color: Color = Color.WHITE, outline: bool = true,
		two_sided: bool = false) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = TOON_SHADER
	material.set_shader_parameter("tint", tint_color)
	if two_sided:
		material.set_shader_parameter("two_sided", true)
	if outline:
		var hull := ShaderMaterial.new()
		hull.shader = OUTLINE_SHADER
		hull.set_shader_parameter("outline_width", outline_width)
		hull.set_shader_parameter("outline_color", Color(line.r, line.g, line.b, 1.0))
		material.next_pass = hull
	return material


func _unshaded(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


func _sphere_mesh(radius: float, radial_segments: int, rings_count: int) -> SphereMesh:
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = radial_segments
	sphere.rings = rings_count
	return sphere


func _build_head_mesh() -> ArrayMesh:
	var base := _sphere_mesh(_head_r, 30, 22)
	var source := base.get_mesh_arrays()
	var source_verts: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
	var source_indices: PackedInt32Array = source[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for vertex in source_verts:
		# 把球体 +Z 旋到 +X：吻部朝 +X，与头部基（X=前进）对齐。
		var x := vertex.z
		var up_axis := vertex.y
		var z := -vertex.x
		var front := maxf(0.0, x / _head_r)
		x *= (1.0 + 0.32 * genome.snout * front * front) if x > 0.0 else 0.92
		up_axis *= 0.86 - 0.28 * front * front
		z *= 1.0 - 0.3 * front * front
		var color := fur
		if up_axis < -0.2 * _head_r:
			color = color.lerp(belly, 0.8)
		if x > 0.6 * _head_r:
			color = color.lerp(belly, 0.35)
		if has_stripe and absf(z) < 0.11 * _head_r and up_axis > 0.0 and x < 0.75 * _head_r:
			color = color.lerp(stripe, 0.75)
		st.set_color(color.srgb_to_linear())
		st.add_vertex(Vector3(x, up_axis, z))
	for index in source_indices:
		st.add_index(index)
	st.generate_normals()
	return st.commit()


func _ear_mesh(length: float, wide: float, cup: float, color_a: Color,
		color_b: Color) -> ArrayMesh:
	var steps := 12
	var across := 8
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in steps + 1:
		var s := float(i) / float(steps)
		var half_width := wide * 0.5 * pow(maxf(0.0, sin(PI * (0.12 + 0.88 * s))), 0.7)
		for j in across + 1:
			var across_t := float(j) / float(across) * 2.0 - 1.0
			st.set_color(color_a.lerp(color_b,
				1.0 if absf(across_t) > 0.75 or s > 0.92 else 0.0).srgb_to_linear())
			st.add_vertex(Vector3(across_t * half_width, s * length,
				cup * wide * 0.35 * (1.0 - across_t * across_t)))
	for i in steps:
		for j in across:
			var a := i * (across + 1) + j
			var b := a + 1
			var c := a + across + 1
			var d := c + 1
			st.add_index(a)
			st.add_index(c)
			st.add_index(b)
			st.add_index(b)
			st.add_index(c)
			st.add_index(d)
	st.generate_normals()
	return st.commit()


# --- 数学 -------------------------------------------------------------------

## 均匀参数 Catmull-Rom（参考用 centripetal，我们的控制点间距够均匀）。
static func _catmull_rom(points: PackedVector3Array, param: float) -> Vector3:
	var count := points.size()
	if count == 0:
		return Vector3.ZERO
	if count == 1:
		return points[0]
	var scaled := clampf(param, 0.0, 1.0) * float(count - 1)
	var index := mini(int(floor(scaled)), count - 2)
	var local := scaled - float(index)
	var p0 := points[maxi(index - 1, 0)]
	var p1 := points[index]
	var p2 := points[index + 1]
	var p3 := points[mini(index + 2, count - 1)]
	var local2 := local * local
	var local3 := local2 * local
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * local
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * local2
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * local3)


static func _quadratic(a: Vector3, control: Vector3, b: Vector3, param: float) -> Vector3:
	var inverse := 1.0 - param
	return a * (inverse * inverse) + control * (2.0 * inverse * param) + b * (param * param)


# --- 供测试/演示使用 ---------------------------------------------------------

func body_vertex_count() -> int:
	return body_tube.vertex_count()


## 左右前肢末端的间距：滑翔时翼膜展开，这个值会明显变大。
func membrane_span() -> float:
	var left: Leg = null
	var right: Leg = null
	for leg in legs:
		if not leg.front:
			continue
		if leg.side > 0:
			left = leg
		else:
			right = leg
	if left == null or right == null:
		return 0.0
	return left.end.distance_to(right.end)


func bone_vertex_count() -> int:
	return ((n_pts - 1) + 8) * 2
