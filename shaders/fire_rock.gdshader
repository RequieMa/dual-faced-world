shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec3 rock_color : source_color = vec3(0.11, 0.10, 0.095);

float hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash(i), hash(i + vec3(1,0,0)), f.x),
		mix(hash(i + vec3(0,1,0)), hash(i + vec3(1,1,0)), f.x), f.y);
	float b = mix(mix(hash(i + vec3(0,0,1)), hash(i + vec3(1,0,1)), f.x),
		mix(hash(i + vec3(0,1,1)), hash(i + vec3(1,1,1)), f.x), f.y);
	return mix(a, b, f.z);
}

void vertex() {
	float n = noise(VERTEX * 7.0);
	VERTEX += NORMAL * (n - 0.5) * 0.06;
}

void fragment() {
	float n = noise(VERTEX * 9.0) * 0.6 + noise(VERTEX * 23.0) * 0.4;
	ALBEDO = rock_color * (0.65 + n * 0.7);
	ROUGHNESS = 0.96;
	SPECULAR = 0.1;
}
