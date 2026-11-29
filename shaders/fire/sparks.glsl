#[compute]
#version 450
// Burning sparks/embers: GPU particles carried by the fire's velocity field, Stokes drag, curl
// turbulence, burn-out and temperature. Port of the reference src/sparks.js update pass.
// Particle data lives in a 256x4 RGBA32F image shared with the renderer:
//   row0: position.xyz, age
//   row1: previous position.xyz, temperature (K)
//   row2: velocity.xyz, burn time left
//   row3: diameter (mm), seed, alive, flicker

layout(local_size_x = 256) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(set = 0, binding = 1) uniform SparkParams {
	vec4 a;   // dt, time, frame, seed
	vec4 b;   // spawn_count, burst x, burst y, burst z
	vec4 c;   // burst amount, intensity, bed radius, 0
} S;
layout(rgba32f, set = 0, binding = 2) uniform image3D parts;
layout(rgba16f, set = 0, binding = 3) uniform image3D velT;
layout(rgba16f, set = 0, binding = 4) uniform image3D curlT;

const int NOISE_N = 64;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

float rnd(int idx, int slot) {
	return hash11(float(idx) * 7919.0 + float(slot) * 104729.0 + S.a.z * 13.7 + S.a.w);
}

vec4 bilinearVel(vec3 c, ivec3 dims) {
	vec3 p = c - 0.5;
	ivec3 i0 = ivec3(floor(p));
	vec3 f = p - vec3(i0);
	ivec3 i1 = i0 + 1;
	i0 = clamp(i0, ivec3(0), dims - 1);
	i1 = clamp(i1, ivec3(0), dims - 1);
	vec4 a = imageLoad(velT, ivec3(i0.x, i0.y, i0.z));
	vec4 b = imageLoad(velT, ivec3(i1.x, i0.y, i0.z));
	vec4 c0 = imageLoad(velT, ivec3(i0.x, i1.y, i0.z));
	vec4 d = imageLoad(velT, ivec3(i1.x, i1.y, i0.z));
	vec4 e = imageLoad(velT, ivec3(i0.x, i0.y, i1.z));
	vec4 g = imageLoad(velT, ivec3(i1.x, i0.y, i1.z));
	vec4 h = imageLoad(velT, ivec3(i0.x, i1.y, i1.z));
	vec4 k = imageLoad(velT, ivec3(i1.x, i1.y, i1.z));
	return mix(mix(mix(a, b, f.x), mix(c0, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

vec4 sampleCurl(vec3 q) {
	vec3 p = q * float(NOISE_N) - 0.5;
	ivec3 i0 = ivec3(floor(p));
	vec3 f = p - vec3(i0);
	ivec3 i1 = i0 + 1;
	i0 = ((i0 % NOISE_N) + NOISE_N) % NOISE_N;
	i1 = ((i1 % NOISE_N) + NOISE_N) % NOISE_N;
	vec4 a = imageLoad(curlT, i0);
	vec4 b = imageLoad(curlT, ivec3(i1.x, i0.y, i0.z));
	vec4 c0 = imageLoad(curlT, ivec3(i0.x, i1.y, i0.z));
	vec4 d = imageLoad(curlT, ivec3(i1.x, i1.y, i0.z));
	vec4 e = imageLoad(curlT, ivec3(i0.x, i0.y, i1.z));
	vec4 g = imageLoad(curlT, ivec3(i1.x, i0.y, i1.z));
	vec4 h = imageLoad(curlT, ivec3(i0.x, i1.y, i1.z));
	vec4 k = imageLoad(curlT, ivec3(i1.x, i1.y, i1.z));
	return mix(mix(mix(a, b, f.x), mix(c0, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

vec3 fluidVel(vec3 pos, ivec3 dims, vec3 origin, float dx) {
	vec3 g = (pos - origin) / dx;
	if (any(lessThan(g, vec3(0.0))) || any(greaterThan(g, vec3(dims)))) {
		// above the box: continue the plume as a slowing column
		if (g.y > float(dims.y) && length(pos.xz) < 0.5) {
			float h = pos.y;
			return vec3(0.0, 1.6 / (1.0 + 0.8 * h), 0.0);
		}
		return vec3(0.0);
	}
	return bilinearVel(g, dims).xyz;
}

void main() {
	uint idx = gl_GlobalInvocationID.x;
	if (idx >= 256u) {
		return;
	}
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	vec3 origin = vec3(P.p2.x, P.p2.y, P.p2.z);
	float dx = P.p0.w;
	float dt = S.a.x;
	float time = S.a.y;
	vec4 p0 = imageLoad(parts, ivec3(int(idx), 0, 0));
	vec4 p1 = imageLoad(parts, ivec3(int(idx), 1, 0));
	vec4 p2 = imageLoad(parts, ivec3(int(idx), 2, 0));
	vec4 p3 = imageLoad(parts, ivec3(int(idx), 3, 0));
	bool alive = p3.z > 0.5;

	int spawnStart = int(S.c.w);
	int spawnCount = int(S.b.x);
	bool mine = spawnCount > 0 && ((int(idx) - spawnStart + 256) % 256) < spawnCount;
	if (mine) {
		// respawn: from the coal bed normally, or from the burst point when a pop fires
		float r1 = rnd(int(idx), 1);
		float r2 = rnd(int(idx), 2);
		float r3 = rnd(int(idx), 3);
		float r4 = rnd(int(idx), 4);
		vec3 pos;
		vec3 vel;
		if (S.c.x > 0.5 && r1 < S.c.x) {
			pos = vec3(S.b.y, S.b.z, S.b.w) + vec3(r2 - 0.5, r3 * 0.5, r4 - 0.5) * 0.08;
			vel = normalize(vec3(r2 - 0.5, 0.8 + r3, r4 - 0.5)) * (2.0 + r1 * 2.5);
		} else {
			float ang = r2 * 6.2831853;
			float rad = sqrt(r3) * 0.22;
			pos = vec3(cos(ang) * rad, 0.05 + r4 * 0.08, sin(ang) * rad);
			vel = vec3((r2 - 0.5) * 0.8, 0.9 + r3 * 1.2, (r4 - 0.5) * 0.8);
		}
		float size = 0.4 + r1 * 0.8;          // mm
		p0 = vec4(pos, 0.0);
		p1 = vec4(pos, 1120.0 + r2 * 130.0);
		p2 = vec4(vel, 1.2 + r3 * 1.4);
		p3 = vec4(size, r4, 1.0, 0.4 + r1 * 0.6);
		alive = true;
	}

	if (alive) {
		vec3 pos = p0.xyz;
		vec3 vel = p2.xyz;
		float age = p0.w + dt;
		float life = p2.w - dt;
		float d_mm = max(p3.x, 0.1);
		// Stokes response time tau = 0.4 s (d/1mm)^2
		float tau = max(0.4 * d_mm * d_mm, 0.02);
		vec3 fluid = fluidVel(pos, dims, origin, dx);
		vel += (fluid - vel) * (1.0 - exp(-dt / tau));
		vel.y -= 1.2 * dt;
		vec3 tq = pos * 1.5 + vec3(0.0, time * 0.6, 0.0);
		vel += sampleCurl(tq).xyz * 0.5 * dt;
		vec3 prev = pos;
		pos += vel * dt;
		float temp = p1.w;
		if (life <= 0.0) {
			temp = max(760.0, temp - 2600.0 * dt);
		}
		if (life <= -0.35 || temp < 760.0 || pos.y < 0.0 || length(pos.xz - origin.xz) > 1.0) {
			p3.z = 0.0;
			p3.w = 0.0;
		}
		p0 = vec4(pos, age);
		p1 = vec4(prev, temp);
		p2 = vec4(vel, life);
	}
	imageStore(parts, ivec3(int(idx), 0, 0), p0);
	imageStore(parts, ivec3(int(idx), 1, 0), p1);
	imageStore(parts, ivec3(int(idx), 2, 0), p2);
	imageStore(parts, ivec3(int(idx), 3, 0), p3);

}