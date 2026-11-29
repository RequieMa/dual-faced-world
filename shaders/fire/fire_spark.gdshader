shader_type spatial;
// Burning spark/ember streak: per-instance colour carries temperature (COLOR.r) and flicker
// (COLOR.g); the CPU stretches the billboard along the screen-space velocity.
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;

uniform sampler2D blackbody_lut : filter_nearest, repeat_disable;
uniform vec2 bb_range = vec2(400.0, 3000.0);
uniform float bb_n = 256.0;
uniform float spark_k = 12.0;

varying float v_temp;
varying float v_flick;

vec3 bb_sample(float T) {
	float x = clamp((T - bb_range.x) / (bb_range.y - bb_range.x), 0.0, 1.0) * (bb_n - 1.0);
	int i = int(floor(x));
	float f = fract(x);
	vec3 a = texelFetch(blackbody_lut, ivec2(i, 0), 0).rgb;
	vec3 b = texelFetch(blackbody_lut, ivec2(min(i + 1, int(bb_n) - 1), 0), 0).rgb;
	return mix(a, b, f);
}

void vertex() {
	v_temp = COLOR.r * 2000.0;
	v_flick = COLOR.g;
}

void fragment() {
	float across = exp(-pow((UV.y - 0.5) * 2.0, 2.0) * 4.0);
	float along = smoothstep(0.0, 0.2, UV.x) * smoothstep(1.0, 0.8, UV.x);
	ALBEDO = bb_sample(v_temp) * across * along * v_flick * spark_k;
}
