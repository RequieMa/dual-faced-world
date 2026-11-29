#[compute]
#version 450
// Full-weighting restriction of the pressure residual to the next coarse level.
// Port of src/sim.js pRestrict (ghost rules: sides/top Dirichlet -p, floor Neumann +p).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Lvl { vec4 p0; vec4 p1; } L;
layout(r32f, set = 0, binding = 1) uniform image3D p;
layout(r32f, set = 0, binding = 2) uniform image3D b;
layout(r32f, set = 0, binding = 3) uniform image3D bcOut;
layout(r32f, set = 0, binding = 4) uniform image3D pcOut;

float ghostP(ivec3 c, ivec3 n, float me) {
	if (c.x < 0 || c.z < 0 || c.x >= n.x || c.z >= n.z || c.y >= n.y) {
		return -me;
	}
	if (c.y < 0) {
		return me;
	}
	return imageLoad(p, c).x;
}

void main() {
	ivec3 n = ivec3(int(L.p0.x), int(L.p0.y), int(L.p0.z));
	float h = L.p0.w;
	ivec3 cc = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(cc * 2, n))) {
		return;
	}
	float acc = 0.0;
	float ih2 = 1.0 / (h * h);
	for (int k = 0; k < 8; k++) {
		ivec3 c = cc * 2 + ivec3(k & 1, (k >> 1) & 1, (k >> 2) & 1);
		float me = imageLoad(p, c).x;
		float lap = (ghostP(c - ivec3(1, 0, 0), n, me) + ghostP(c + ivec3(1, 0, 0), n, me)
			+ ghostP(c - ivec3(0, 1, 0), n, me) + ghostP(c + ivec3(0, 1, 0), n, me)
			+ ghostP(c - ivec3(0, 0, 1), n, me) + ghostP(c + ivec3(0, 0, 1), n, me)
			- 6.0 * me) * ih2;
		acc += imageLoad(b, c).x - lap;
	}
	imageStore(bcOut, cc, vec4(acc * 0.125, 0.0, 0.0, 0.0));
	imageStore(pcOut, cc, vec4(0.0));
}
