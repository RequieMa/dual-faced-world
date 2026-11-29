shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec3 bark_color : source_color = vec3(0.035, 0.020, 0.012);
uniform vec3 ember_color : source_color = vec3(0.42, 0.075, 0.012);

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec2 uv = UV * vec2(4.0, 18.0);
	float grain = noise(uv) * 0.5 + noise(uv * 2.7 + 9.0) * 0.3;
	float crack = smoothstep(0.72, 0.98, noise(vec2(uv.x * 1.2, uv.y * 0.35 + 3.0)));
	vec3 col = bark_color * (0.55 + grain * 0.8);
	col = mix(col, vec3(0.005), crack * 0.7);
	ALBEDO = col;
	ROUGHNESS = 0.92;
	SPECULAR = 0.15;
	// A faint char glow on the underside, where the fire is.
	float glow = smoothstep(0.35, 0.0, UV.y);
	EMISSION = ember_color * glow * (0.25 + crack * 0.8) * 0.35;
}
