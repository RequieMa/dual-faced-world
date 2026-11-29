#[compute]
#version 450
// One-time generation of the tileable 3D noise texture: three independent fbm gradient noise
// channels + one Worley-ish cell noise. Port of src/noise.js.

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

const int N = 64;

layout(rgba16f, set = 0, binding = 0) uniform image3D outT;
layout(set = 0, binding = 1) uniform NoiseParams { vec4 a; } NP;   // a.x = seed

uvec3 pcg3d(uvec3 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	return v;
}

vec3 hash3f(ivec3 p) {
	return vec3(pcg3d(uvec3(p))) * (1.0 / 4294967295.0);
}

ivec3 wrap3(ivec3 c, int per) {
	return ((c % per) + per) % per;
}

vec3 grad(ivec3 c, int per, int ch) {
	int seed = int(NP.a.x);
	vec3 h = hash3f(wrap3(c, per) + ivec3(ch * 1013 + seed, ch * 7919, ch * 104729));
	return normalize(h * 2.0 - 1.0 + vec3(1e-5));
}

float tnoise(vec3 p, int per, int ch) {
	ivec3 i = ivec3(floor(p));
	vec3 f = fract(p);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float acc[8];
	for (int k = 0; k < 8; k++) {
		ivec3 o = ivec3(k & 1, (k >> 1) & 1, (k >> 2) & 1);
		acc[k] = dot(grad(i + o, per, ch), f - vec3(o));
	}
	float x0 = mix(acc[0], acc[1], u.x);
	float x1 = mix(acc[2], acc[3], u.x);
	float x2 = mix(acc[4], acc[5], u.x);
	float x3 = mix(acc[6], acc[7], u.x);
	return mix(mix(x0, x1, u.y), mix(x2, x3, u.y), u.z);
}

float tfbm(vec3 p01, int ch) {
	float s = 0.0;
	float a = 0.5;
	int per = 4;
	for (int o = 0; o < 5; o++) {
		s += a * tnoise(p01 * float(per), per, ch);
		per *= 2;
		a *= 0.5;
	}
	return s * 1.5;
}

float worley(vec3 p01, int per) {
	vec3 p = p01 * float(per);
	ivec3 i = ivec3(floor(p));
	vec3 f = fract(p);
	float d = 9.0;
	for (int k = 0; k < 27; k++) {
		ivec3 o = ivec3(k % 3 - 1, (k / 3) % 3 - 1, k / 9 - 1);
		vec3 h = hash3f(wrap3(i + o, per) + ivec3(77, 33, int(NP.a.x)));
		d = min(d, length(vec3(o) + h - f));
	}
	return d;
}

void main() {
	uvec3 id = gl_GlobalInvocationID;
	if (any(greaterThanEqual(id, uvec3(N)))) {
		return;
	}
	vec3 p = (vec3(id) + 0.5) / float(N);
	float a = tfbm(p, 0);
	float b = tfbm(p, 1);
	float c = tfbm(p, 2);
	float w = 0.65 * worley(p, 8) + 0.35 * worley(p, 16);
	imageStore(outT, ivec3(id), vec4(a * 0.5 + 0.5, b * 0.5 + 0.5, c * 0.5 + 0.5, clamp(w, 0.0, 1.0)));
}
