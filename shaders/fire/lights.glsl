#[compute]
#version 450
// Fire-light extraction: one workgroup per height band. Weighted by soot emission luminance
// (blackbody LUT, soot row), centroid + second moment -> finite-size spherical emitter, temporal
// low-pass and flicker compression. Port of src/renderer.js pLights.

layout(local_size_x = 256) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D sT;
layout(rgba32f, set = 0, binding = 2) uniform image2D bbT;
layout(set = 0, binding = 3) uniform LutParams { vec4 a; } LUT;
layout(std430, set = 0, binding = 4) buffer Lights { vec4 data[]; } lights;
layout(std430, set = 0, binding = 5) buffer LState { vec4 data[]; } lstate;

shared vec4 accP[256];
shared vec4 accC[256];

const int N = 8;

vec3 bbRow(float T, int row) {
	float x = clamp((T - LUT.a.x) / (LUT.a.y - LUT.a.x), 0.0, 1.0) * (LUT.a.z - 1.0);
	int i = int(floor(x));
	float f = fract(x);
	vec3 a = imageLoad(bbT, ivec2(i, row)).rgb;
	vec3 b = imageLoad(bbT, ivec2(min(i + 1, int(LUT.a.z) - 1), row)).rgb;
	return mix(a, b, f);
}

void main() {
	ivec3 n = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	float dx = P.p0.w;
	float tempScale = P.p15.z;
	float sootEmit = P.p15.y;
	float emitK = P.p15.w;
	float lightDt = P.p15.x;
	float flickerK = LUT.a.w;
	ivec3 dims = n;
	int bandH = n.y / N;
	int y0 = int(gl_WorkGroupID.x) * bandH;
	uint li = gl_LocalInvocationIndex;
	vec4 P0 = vec4(0.0);
	vec4 C = vec4(0.0);
	int hx = n.x / 2;
	int hz = n.z / 2;
	int hy = bandH / 2;
	int total = hx * hy * hz;
	for (int i = int(li); i < total; i += 256) {
		int ix = (i % hx) * 2;
		int iy = ((i / hx) % hy) * 2 + y0;
		int iz = (i / (hx * hy)) * 2;
		vec4 s = imageLoad(sT, ivec3(ix, iy, iz));
		float T = 293.0 + s.x * tempScale;
		if (T < 700.0) {
			continue;
		}
		vec3 e = s.z * sootEmit * bbRow(T, 1) * emitK;
		float w = dot(e, vec3(0.2126, 0.7152, 0.0722));
		vec3 pos = vec3(P.p2.x, P.p2.y, P.p2.z) + (vec3(float(ix), float(iy), float(iz)) + 1.0) * dx;
		P0 += vec4(pos * w, w);
		C += vec4(e, dot(pos, pos) * w);
	}
	accP[li] = P0;
	accC[li] = C;
	memoryBarrierShared();
	barrier();
	for (uint s = 128u; s > 0u; s >>= 1u) {
		if (li < s) {
			accP[li] += accP[li + s];
			accC[li] += accC[li + s];
		}
		memoryBarrierShared();
		barrier();
	}
	if (li == 0u) {
		float w = accP[0].w;
		vec3 cen = (w > 1e-6) ? accP[0].xyz / w
			: vec3(0.0, (float(y0) + float(bandH) * 0.5) * dx, 0.0);
		float spread = (w > 1e-6) ? max(accC[0].w / w - dot(cen, cen), 0.0) : 0.04;
		vec3 J = accC[0].rgb * (float(n.x * bandH * n.z) / float(total)) * dx * dx * dx;
		int k = int(gl_WorkGroupID.x);
		vec4 sp = lstate.data[k];
		vec4 sc = lstate.data[N + k];
		vec4 sm = lstate.data[2 * N + k];
		if (lightDt < 0.0 || sm.w <= 0.0) {
			sp = vec4(cen, spread);
			sc = vec4(J, 0.0);
			sm = vec4(J, 1.0);
		} else {
			float a = 1.0 - exp(-lightDt / 0.08);
			float ap = 1.0 - exp(-lightDt / 0.15);
			float am = 1.0 - exp(-lightDt / 1.5);
			sp = mix(sp, vec4(cen, spread), ap);
			sc = vec4(mix(sc.rgb, J, a), 0.0);
			sm = vec4(mix(sm.rgb, J, am), 1.0);
		}
		lstate.data[k] = sp;
		lstate.data[N + k] = sc;
		lstate.data[2 * N + k] = sm;
		vec3 lum = vec3(0.2126, 0.7152, 0.0722);
		float ratio = dot(sc.rgb, lum) / max(dot(sm.rgb, lum), 1e-9);
		vec3 Jc = sc.rgb * pow(max(ratio, 1e-4), flickerK - 1.0);
		// gate on the smoothed output, not the raw weight
		float wl = dot(Jc, lum);
		bool on = wl > 1e-3 * dot(sm.rgb, lum) && wl > 0.0;
		lights.data[k * 2] = vec4(sp.xyz, on ? wl : 0.0);
		lights.data[k * 2 + 1] = vec4(on ? Jc : vec3(0.0), sp.w);
	}
}
