shader_type spatial;
// GPU compute 火焰 demo 的体积渲染：采样 compute 写出的 3D 温度/soot 纹理。
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform sampler3D fire_state : filter_linear, repeat_disable;
uniform sampler2D blackbody_lut : source_color, filter_linear, repeat_disable;
uniform vec3 box_min = vec3(-0.95, 0.0, -0.95);
uniform vec3 box_max = vec3(0.95, 2.25, 0.95);
uniform float intensity = 1.0;

void fragment() {
	vec3 world_frag = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 ro = CAMERA_POSITION_WORLD;
	vec3 rd = normalize(world_frag - ro);
	vec3 inv = 1.0 / rd;
	vec3 t0 = (box_min - ro) * inv;
	vec3 t1 = (box_max - ro) * inv;
	vec3 tmin = min(t0, t1);
	vec3 tmax = max(t0, t1);
	float enter = max(max(tmin.x, tmin.y), tmin.z);
	float exit = min(min(tmax.x, tmax.y), tmax.z);
	enter = max(enter, 0.0);
	if (exit <= enter) {
		discard;
	}

	const int STEPS = 72;
	float dt = (exit - enter) / float(STEPS);
	vec3 size = box_max - box_min;
	vec3 accum = vec3(0.0);
	float trans = 1.0;

	for (int i = 0; i < STEPS; i++) {
		vec3 p = ro + rd * (enter + (float(i) + 0.5) * dt);
		vec3 uvw = (p - box_min) / size;
		vec4 s = texture(fire_state, uvw);
		float heat = clamp(s.r, 0.0, 1.0);
		float soot = clamp(s.g, 0.0, 1.0);
		float fuel = clamp(s.b, 0.0, 1.0);
		float density = soot * 1.0 + fuel * 0.08;
		if (density < 0.002 || heat < 0.01) {
			continue;
		}
		vec3 color = texture(blackbody_lut, vec2(heat, 0.75)).rgb;
		float blue = exp(-uvw.y * 9.0) * (1.0 - smoothstep(0.05, 0.28, density)) * 0.35;
		vec3 emission = color * density * 3.4 * intensity + vec3(0.03, 0.18, 1.0) * blue;
		float sigma = density * 5.0;
		float a = 1.0 - exp(-sigma * dt);
		accum += emission * a * trans;
		trans *= 1.0 - a;
		if (trans < 0.01) {
			break;
		}
	}
	ALBEDO = accum;
	ALPHA = clamp(length(accum) * 2.5, 0.0, 1.0);
}
