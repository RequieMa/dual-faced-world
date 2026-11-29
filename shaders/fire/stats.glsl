#[compute]
#version 450
// Physics validation readout: integral heat release (kW), mean/max temperature, soot peak and hot-cell
// count over the whole volume. Port of the reference's FIRE.profile() diagnostics (src/main.js).

layout(local_size_x = 256) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D sT;
layout(rgba16f, set = 0, binding = 3) uniform image3D velT;
layout(std430, set = 0, binding = 2) buffer Stats { float v[]; } stats;

shared float sh[256];

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	float dx = P.p0.w;
	float V = dx * dx * dx;
	uint li = gl_LocalInvocationIndex;
	int total = dims.x * dims.y * dims.z;
	float Tsum = 0.0;
	float sootSum = 0.0;
	float fuelSum = 0.0;
	float qSum = 0.0;
	float Tmax = 0.0;
	float sootMax = 0.0;
	float qMax = 0.0;
	float hot = 0.0;
	float Q = 0.0;
	float absDiv = 0.0;
	float maxDiv = 0.0;
	float coldCount = 0.0;
	float spdSum = 0.0;
	float spdMax = 0.0;
	float vySum = 0.0;
	float vyMax = 0.0;
	for (int i = int(li); i < total; i += 256) {
		int x = i % dims.x;
		int y = (i / dims.x) % dims.y;
		int z = i / (dims.x * dims.y);
		vec4 s = imageLoad(sT, ivec3(x, y, z));
		float T = 293.0 + s.x * 1000.0;
		float q = s.w * 1e4;
		Tsum += T;
		sootSum += s.z;
		fuelSum += s.y;
		qSum += q;
		Tmax = max(Tmax, T);
		sootMax = max(sootMax, s.z);
		qMax = max(qMax, q);
		hot += (T > 1000.0) ? 1.0 : 0.0;
		Q += 354800.0 * q / max(T, 293.0) * V;
		vec3 vl = imageLoad(velT, ivec3(max(x - 1, 0), y, z)).xyz;
		vec3 vr = imageLoad(velT, ivec3(min(x + 1, dims.x - 1), y, z)).xyz;
		vec3 vb = imageLoad(velT, ivec3(x, max(y - 1, 0), z)).xyz;
		vec3 vt = imageLoad(velT, ivec3(x, min(y + 1, dims.y - 1), z)).xyz;
		vec3 vk = imageLoad(velT, ivec3(x, y, max(z - 1, 0))).xyz;
		vec3 vf = imageLoad(velT, ivec3(x, y, min(z + 1, dims.z - 1))).xyz;
		float dv = ((vr.x - vl.x) + (vt.y - vb.y) + (vf.z - vk.z)) / (2.0 * dx);
		vec3 vc = imageLoad(velT, ivec3(x, y, z)).xyz;
		float spd = length(vc);
		spdSum += spd;
		spdMax = max(spdMax, spd);
		vySum += vc.y;
		vyMax = max(vyMax, vc.y);
		if (T < 400.0) { absDiv += abs(dv); maxDiv = max(maxDiv, abs(dv)); coldCount += 1.0; }
	}
	// sums
	sh[li] = Tsum; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[0] = sh[0]; }
	barrier();
	sh[li] = sootSum; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[1] = sh[0]; }
	barrier();
	sh[li] = fuelSum; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[2] = sh[0]; }
	barrier();
	sh[li] = qSum; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[3] = sh[0]; }
	barrier();
	// maxima
	sh[li] = Tmax; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] = max(sh[li], sh[li + s]); } barrier(); }
	if (li == 0u) { stats.v[4] = sh[0]; }
	barrier();
	sh[li] = sootMax; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] = max(sh[li], sh[li + s]); } barrier(); }
	if (li == 0u) { stats.v[5] = sh[0]; }
	barrier();
	sh[li] = qMax; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] = max(sh[li], sh[li + s]); } barrier(); }
	if (li == 0u) { stats.v[6] = sh[0]; }
	barrier();
	sh[li] = hot; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[7] = sh[0]; }
	barrier();
	sh[li] = Q; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[8] = sh[0]; stats.v[9] = float(total); }
	barrier();
	sh[li] = absDiv; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[10] = sh[0]; }
	barrier();
	sh[li] = maxDiv; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] = max(sh[li], sh[li + s]); } barrier(); }
	if (li == 0u) { stats.v[11] = sh[0]; }
	barrier();
	sh[li] = coldCount; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[12] = sh[0]; }
	barrier();
	sh[li] = spdSum; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[13] = sh[0]; }
	barrier();
	sh[li] = spdMax; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] = max(sh[li], sh[li + s]); } barrier(); }
	if (li == 0u) { stats.v[14] = sh[0]; }
	barrier();
	sh[li] = vySum; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] += sh[li + s]; } barrier(); }
	if (li == 0u) { stats.v[15] = sh[0]; }
	barrier();
	sh[li] = vyMax; barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) { if (li < s) { sh[li] = max(sh[li], sh[li + s]); } barrier(); }
	if (li == 0u) { stats.v[16] = sh[0]; }
}
