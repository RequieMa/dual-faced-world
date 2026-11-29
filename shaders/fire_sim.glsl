#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(rgba16f, set = 0, binding = 0) uniform image3D vel_in;
layout(rgba16f, set = 0, binding = 1) uniform image3D state_in;
layout(rgba16f, set = 0, binding = 2) uniform image3D vel_out;
layout(rgba16f, set = 0, binding = 3) uniform image3D state_out;
layout(set = 0, binding = 4) uniform Params {
	vec4 p0; // dt, time, radius, intensity
	vec4 p1; // source xyz
} P;

float hash31(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash31(i), hash31(i + vec3(1,0,0)), f.x),
		mix(hash31(i + vec3(0,1,0)), hash31(i + vec3(1,1,0)), f.x), f.y);
	float b = mix(mix(hash31(i + vec3(0,0,1)), hash31(i + vec3(1,0,1)), f.x),
		mix(hash31(i + vec3(0,1,1)), hash31(i + vec3(1,1,1)), f.x), f.y);
	return mix(a, b, f.z);
}

float fbm3(vec3 p) {
	float v = 0.0;
	float a = 0.55;
	for (int i = 0; i < 3; i++) {
		v += noise3(p) * a;
		p = p * 2.03 + vec3(13.0, 7.0, 11.0);
		a *= 0.5;
	}
	return v;
}

vec4 sample_state(vec3 p, ivec3 dims) {
	vec3 gp = clamp(p * vec3(dims) - 0.5, vec3(0.0), vec3(dims - 1));
	ivec3 i = ivec3(floor(gp));
	vec3 f = fract(gp);
	ivec3 i1 = min(i + ivec3(1), dims - 1);
	vec4 a = imageLoad(state_in, clamp(i, ivec3(0), dims - 1));
	vec4 b = imageLoad(state_in, ivec3(i1.x, i.y, i.z));
	vec4 c = imageLoad(state_in, ivec3(i.x, i1.y, i.z));
	vec4 d = imageLoad(state_in, ivec3(i1.x, i1.y, i.z));
	vec4 e = imageLoad(state_in, ivec3(i.x, i.y, i1.z));
	vec4 g = imageLoad(state_in, ivec3(i1.x, i.y, i1.z));
	vec4 h = imageLoad(state_in, ivec3(i.x, i1.y, i1.z));
	vec4 k = imageLoad(state_in, i1);
	return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

vec4 sample_vel(vec3 p, ivec3 dims) {
	vec3 gp = clamp(p * vec3(dims) - 0.5, vec3(0.0), vec3(dims - 1));
	ivec3 i = ivec3(floor(gp));
	vec3 f = fract(gp);
	ivec3 i1 = min(i + ivec3(1), dims - 1);
	vec4 a = imageLoad(vel_in, clamp(i, ivec3(0), dims - 1));
	vec4 b = imageLoad(vel_in, ivec3(i1.x, i.y, i.z));
	vec4 c = imageLoad(vel_in, ivec3(i.x, i1.y, i.z));
	vec4 d = imageLoad(vel_in, ivec3(i1.x, i1.y, i.z));
	vec4 e = imageLoad(vel_in, ivec3(i.x, i.y, i1.z));
	vec4 g = imageLoad(vel_in, ivec3(i1.x, i.y, i1.z));
	vec4 h = imageLoad(vel_in, ivec3(i.x, i1.y, i1.z));
	vec4 k = imageLoad(vel_in, i1);
	return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

void main() {
	ivec3 dims = imageSize(state_in);
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, dims))) {
		return;
	}
	vec3 uvw = (vec3(id) + 0.5) / vec3(dims);
	float dt = P.p0.x;
	float time = P.p0.y;
	float radius = P.p0.z;
	float intensity = P.p0.w;
	vec3 source = P.p1.xyz;

	vec4 state0 = imageLoad(state_in, id);
	vec3 v = sample_vel(uvw, dims).xyz;
	float h = clamp(uvw.y / 0.92, 0.0, 1.0);
	float n = fbm3(vec3(uvw.x * 7.0, uvw.y * 4.0 - time * 2.2, uvw.z * 7.0));

	// Buoyancy + large-scale turbulence + vorticity confinement + damping.
	float temperature = state0.r;
	v.y += (0.35 + temperature * 1.4) * dt;
	v.x += (n - 0.5) * 0.55 * dt;
	v.z += (fbm3(vec3(uvw.z * 6.0, uvw.y * 3.0 - time * 1.7, uvw.x * 6.0)) - 0.5) * 0.55 * dt;
	// Tongues converge as they rise, plus a little lateral sway.
	v.x += (source.x - uvw.x) * 0.85 * h * dt;
	v.z += (source.z - uvw.z) * 0.85 * h * dt;
	// Rotational flow at the base and stronger, larger-scale sway above.
	vec2 rel = uvw.xz - source.xz;
	float swirl = exp(-length(rel) * 3.0);
	v.x += -rel.y * swirl * 3.0 * dt;
	v.z += rel.x * swirl * 3.0 * dt;
	v.x += sin(uvw.y * 5.0 - time * 1.3 + uvw.z * 11.0) * 0.55 * h * dt;
	v.z += cos(uvw.y * 4.0 + time * 1.1 + uvw.x * 10.0) * 0.55 * h * dt;

	// Curl and vorticity confinement (omega = curl(v), N = grad |omega|).
	ivec3 xl = max(id - ivec3(1,0,0), ivec3(0));
	ivec3 xr = min(id + ivec3(1,0,0), dims - 1);
	ivec3 yd = max(id - ivec3(0,1,0), ivec3(0));
	ivec3 yu = min(id + ivec3(0,1,0), dims - 1);
	ivec3 zb = max(id - ivec3(0,0,1), ivec3(0));
	ivec3 zf = min(id + ivec3(0,0,1), dims - 1);
	vec3 vxl = imageLoad(vel_in, xl).xyz;
	vec3 vxr = imageLoad(vel_in, xr).xyz;
	vec3 vyd = imageLoad(vel_in, yd).xyz;
	vec3 vyu = imageLoad(vel_in, yu).xyz;
	vec3 vzb = imageLoad(vel_in, zb).xyz;
	vec3 vzf = imageLoad(vel_in, zf).xyz;
	vec3 omega = vec3(
		(vyu.z - vyd.z) * 0.5 - (vzf.y - vzb.y) * 0.5,
		(vzf.x - vzb.x) * 0.5 - (vxr.z - vxl.z) * 0.5,
		(vxr.y - vxl.y) * 0.5 - (vyu.x - vyd.x) * 0.5);
	vec3 nGrad = normalize(vec3(
		length(omega) - length(vec3(0.0)),
		length(omega) - length(vec3(0.0)),
		length(omega) - length(vec3(0.0))) + vec3(1e-5));
	v += cross(nGrad, omega) * 0.018;
	v *= 0.985;
	v = clamp(v, vec3(-1.5), vec3(1.5));

	vec3 prev = uvw - v * dt;
	vec4 s = sample_state(prev, dims);
	// alpha tracks gas age (seconds); reset at the source.
	s.a = min(s.a + dt, 8.0);

	// A ring of vents under the logs, each slightly offset and animated,
	// so the flame base is wide and the tongues merge instead of three jets.
	float source_r = 0.058 + 0.014 * sin(time * 2.3);
	float source_mask = 0.0;
	for (int i = 0; i < 9; i++) {
		float a = time * 0.18 + float(i) * 0.897;
		float rr = 0.205 + 0.040 * sin(time * 0.9 + float(i) * 1.7);
		vec2 center = source.xz + vec2(cos(a), sin(a)) * rr;
		float m = 1.0 - smoothstep(source_r * 0.24, source_r, length(uvw.xz - center));
		source_mask = max(source_mask, m);
	}
	source_mask *= 1.0 - smoothstep(0.02, 0.20, uvw.y);
	s.z = max(s.z, source_mask * 0.82 * intensity);
	s.x = max(s.x, source_mask * 0.62 * intensity);
	s.y = max(s.y, source_mask * (0.18 + 0.20 * n) * intensity);
	if (source_mask > 0.08) {
		s.a = 0.0;
	}
	v.y += source_mask * 0.45 * dt;

	float burn = min(s.z, 0.55) * (1.0 - exp(-dt * 3.2));
	s.z = max(s.z - burn, 0.0);
	s.x += burn * 0.22;
	s.y += burn * 0.11;
	s.x -= s.x * dt * 0.10;
	s.y *= exp(-dt * 0.055);
	s.z *= exp(-dt * 0.22);

	vec3 edge = min(uvw, 1.0 - uvw);
	float fade = smoothstep(0.0, 0.08, edge.x) * smoothstep(0.0, 0.08, edge.z);
	fade *= smoothstep(0.0, 0.02, uvw.y);
	s *= fade;
	imageStore(state_out, id, s);
	imageStore(vel_out, id, vec4(v, 0.0));
}


