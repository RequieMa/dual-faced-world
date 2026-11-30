shader_type spatial;
// 离线烘焙火焰的运行时采样器：3 层 billboard 播放同一张 8×8 flipbook。
// 烘焙图已经包含参考求解器的体积积分 + 黑体色 + tonemap，所以这里只做
// 查表、加法混合和轻微的分层相位差，不再跑任何燃烧计算。
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D flipbook : filter_linear, repeat_disable;
uniform vec2 grid = vec2(8.0, 8.0);
uniform float frame = 0.0;
uniform float phase = 0.0;
uniform float intensity = 1.0;
uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform vec2 uv_offset = vec2(0.0, 0.0);
uniform float edge_fade = 0.08;

void vertex() {
	// 摄像机朝向的 billboard，同时保留节点自身的世界位置与缩放。
	vec3 world_scale = vec3(
		length(MODEL_MATRIX[0].xyz),
		length(MODEL_MATRIX[1].xyz),
		length(MODEL_MATRIX[2].xyz));
	mat4 billboard = mat4(
		vec4(INV_VIEW_MATRIX[0].xyz, 0.0),
		vec4(INV_VIEW_MATRIX[1].xyz, 0.0),
		vec4(INV_VIEW_MATRIX[2].xyz, 0.0),
		vec4(MODEL_MATRIX[3].xyz, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * billboard;
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
		vec4(world_scale.x, 0.0, 0.0, 0.0),
		vec4(0.0, world_scale.y, 0.0, 0.0),
		vec4(0.0, 0.0, world_scale.z, 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
}

void fragment() {
	float total = grid.x * grid.y;
	float f = floor(mod(frame + phase, total));
	vec2 cell = vec2(mod(f, grid.x), floor(f / grid.x));
	vec2 local_uv = UV * uv_scale + uv_offset;
	vec2 atlas_uv = (local_uv + cell) / grid;
	vec3 fire = texture(flipbook, atlas_uv).rgb;

	// 图集边缘的软淡出，避免 billboard 四边在加法混合下出现硬边。
	vec2 d = abs(local_uv - 0.5) * 2.0;
	float fade = smoothstep(1.0, 1.0 - edge_fade, max(d.x, d.y));
	ALBEDO = fire * tint.rgb * intensity * fade;
	ALPHA = 1.0;
}
