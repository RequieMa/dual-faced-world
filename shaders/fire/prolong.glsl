#[compute]
#version 450
// Trilinear prolongation + correction of the fine pressure (mirrored boundary signs).
// Port of src/sim.js pProlong.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Lvl { vec4 p0; vec4 p1; } L;
layout(r32f, set = 0, binding = 1) uniform image3D p;
layout(r32f, set = 0, binding = 2) uniform image3D pc;

void main() {
	ivec3 n = ivec3(int(L.p0.x), int(L.p0.y), int(L.p0.z));
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, n))) {
		return;
	}
	ivec3 nc = n / 2;
	vec3 g = (vec3(c) + 0.5) * 0.5 - 0.5;
	ivec3 g0 = ivec3(floor(g));
	vec3 f = g - vec3(g0);
	float acc = 0.0;
	for (int k = 0; k < 8; k++) {
		ivec3 o = ivec3(k & 1, (k >> 1) & 1, (k >> 2) & 1);
		ivec3 q = g0 + o;
		// mirror at the boundary faces: odd (Dirichlet) on sides/top, even (Neumann) at the floor
		float val = imageLoad(pc, clamp(q, ivec3(0), nc - 1)).x;
		if (q.x < 0 || q.x >= nc.x) { val = -val; }
		if (q.z < 0 || q.z >= nc.z) { val = -val; }
		if (q.y >= nc.y) { val = -val; }
		vec3 wv = mix(1.0 - f, f, vec3(o));
		acc += val * wv.x * wv.y * wv.z;
	}
	imageStore(p, c, vec4(imageLoad(p, c).x + acc, 0.0, 0.0, 0.0));
}
