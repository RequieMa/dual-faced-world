shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

uniform float zone_radius = 1.8;
uniform float zone_size = 30.0;
uniform float zone_time = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec2 local = (UV - vec2(0.5)) * zone_size;
	float radius = length(local);
	float angle = atan(local.y, local.x);
	// 火焰边界是不规则的：用角向噪声扭曲禁区边缘。
	float wobble = 0.88 + 0.12 * noise2(vec2(angle * 2.2 + zone_time * 0.18,
		zone_time * 0.25));
	float edge = zone_radius * wobble;
	float fill = 1.0 - smoothstep(edge - 0.45, edge, radius);
	float rim = 1.0 - smoothstep(edge - 0.16, edge, radius);
	ALBEDO = mix(vec3(0.75, 0.02, 0.01), vec3(1.0, 0.12, 0.03), rim);
	ALPHA = fill * 0.20 + rim * 0.42;
}
