#[compute]
#version 450
// One height-row of the reference's FIRE.profile(): centreline temperature, row maxima and soot/fuel.
// Used to validate the port against the reference's own numbers.

layout(local_size_x = 256) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(set = 0, binding = 1) uniform Row { vec4 a; } R;   // a.x = y row, a.y = row index
layout(rgba16f, set = 0, binding = 2) uniform image3D sT;
layout(rgba16f, set = 0, binding = 4) uniform image3D velT;
layout(std430, set = 0, binding = 3) buffer Prof { float v[]; } prof;

shared float sh[256];

void reduceSum(uint li, float x, int slot) {
	sh[li] = x;
	barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) {
		if (li < s) { sh[li] += sh[li + s]; }
		barrier();
	}
	if (li == 0u) { prof.v[slot] = sh[0]; }
	barrier();
}

void reduceMax(uint li, float x, int slot) {
	sh[li] = x;
	barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) {
		if (li < s) { sh[li] = max(sh[li], sh[li + s]); }
		barrier();
	}
	if (li == 0u) { prof.v[slot] = sh[0]; }
	barrier();
}

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	int y = int(R.a.x);
	int row = int(R.a.y);
	uint li = gl_LocalInvocationIndex;
	int n = dims.x * dims.z;
	float tcSum = 0.0;
	float tcCount = 0.0;
	float tmax = 0.0;
	float smax = 0.0;
	float fmax = 0.0;
	float uySum = 0.0;
	float hot = 0.0;
	for (int i = int(li); i < n; i += 256) {
		int x = i % dims.x;
		int z = i / dims.x;
		vec4 s = imageLoad(sT, ivec3(x, y, z));
		float T = 293.0 + s.x * 1000.0;
		tmax = max(tmax, T);
		smax = max(smax, s.z);
		fmax = max(fmax, s.y);
		hot += (T > 1000.0) ? 1.0 : 0.0;
		if (abs(x - dims.x / 2) < 3 && abs(z - dims.z / 2) < 3) {
			tcSum += T;
			tcCount += 1.0;
			uySum += imageLoad(velT, ivec3(x, y, z)).y;
		}
	}
	reduceSum(li, tcSum, row * 8 + 0);
	reduceSum(li, tcCount, row * 8 + 1);
	reduceMax(li, tmax, row * 8 + 2);
	reduceMax(li, smax, row * 8 + 3);
	reduceMax(li, fmax, row * 8 + 4);
	reduceSum(li, uySum, row * 8 + 5);
	reduceSum(li, hot, row * 8 + 6);
}
