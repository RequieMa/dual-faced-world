shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler2D spread_mask : filter_linear, repeat_disable;
uniform float zone_time = 0.0;

void fragment() {
	vec4 mask = texture(spread_mask, UV);
	float active = mask.a;
	// 火线网格本身就是不规则形状；加一点边缘闪烁避免禁区像静态贴图。
	float flicker = 0.82 + 0.18 * sin(zone_time * 3.0 + UV.x * 40.0 + UV.y * 29.0);
	ALBEDO = mix(vec3(0.55, 0.02, 0.01), vec3(1.0, 0.16, 0.03), active);
	ALPHA = clamp(active * flicker * 0.55, 0.0, 0.42);
}
