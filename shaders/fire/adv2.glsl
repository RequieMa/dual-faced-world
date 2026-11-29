#[compute]
#version 450
// MacCormack advection, pass 2: reverse advection of the forward result + Selle 2008 min/max clamp.
// Port of src/sim.js pAdv2.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D velT;
layout(rgba16f, set = 0, binding = 2) uniform image3D sT;
layout(rgba16f, set = 0, binding = 3) uniform image3D s2T;
layout(rgba16f, set = 0, binding = 4) uniform image3D velHat;
layout(rgba16f, set = 0, binding = 5) uniform image3D sHat;
layout(rgba16f, set = 0, binding = 6) uniform image3D s2Hat;
layout(rgba16f, set = 0, binding = 7) uniform image3D velOut;
layout(rgba16f, set = 0, binding = 8) uniform image3D sOut;
layout(rgba16f, set = 0, binding = 9) uniform image3D s2Out;

vec4 sampleVel(vec3 c, ivec3 dims) {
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

vec4 sampleS(vec3 c, ivec3 dims) {
	vec3 p = c - 0.5;
	ivec3 i0 = ivec3(floor(p));
	vec3 f = p - vec3(i0);
	ivec3 i1 = i0 + 1;
	i0 = clamp(i0, ivec3(0), dims - 1);
	i1 = clamp(i1, ivec3(0), dims - 1);
	vec4 a = imageLoad(sT, ivec3(i0.x, i0.y, i0.z));
	vec4 b = imageLoad(sT, ivec3(i1.x, i0.y, i0.z));
	vec4 c0 = imageLoad(sT, ivec3(i0.x, i1.y, i0.z));
	vec4 d = imageLoad(sT, ivec3(i1.x, i1.y, i0.z));
	vec4 e = imageLoad(sT, ivec3(i0.x, i0.y, i1.z));
	vec4 g = imageLoad(sT, ivec3(i1.x, i0.y, i1.z));
	vec4 h = imageLoad(sT, ivec3(i0.x, i1.y, i1.z));
	vec4 k = imageLoad(sT, ivec3(i1.x, i1.y, i1.z));
	return mix(mix(mix(a, b, f.x), mix(c0, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

vec4 sampleS2(vec3 c, ivec3 dims) {
	vec3 p = c - 0.5;
	ivec3 i0 = ivec3(floor(p));
	vec3 f = p - vec3(i0);
	ivec3 i1 = i0 + 1;
	i0 = clamp(i0, ivec3(0), dims - 1);
	i1 = clamp(i1, ivec3(0), dims - 1);
	vec4 a = imageLoad(s2T, ivec3(i0.x, i0.y, i0.z));
	vec4 b = imageLoad(s2T, ivec3(i1.x, i0.y, i0.z));
	vec4 c0 = imageLoad(s2T, ivec3(i0.x, i1.y, i0.z));
	vec4 d = imageLoad(s2T, ivec3(i1.x, i1.y, i0.z));
	vec4 e = imageLoad(s2T, ivec3(i0.x, i0.y, i1.z));
	vec4 g = imageLoad(s2T, ivec3(i1.x, i0.y, i1.z));
	vec4 h = imageLoad(s2T, ivec3(i0.x, i1.y, i1.z));
	vec4 k = imageLoad(s2T, ivec3(i1.x, i1.y, i1.z));
	return mix(mix(mix(a, b, f.x), mix(c0, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

float outsideFade(vec3 c, ivec3 dims) {
	float lo = min(c.x, c.z);
	float hi = max(c.x - float(dims.x), max(c.y - float(dims.y), c.z - float(dims.z)));
	return clamp(1.0 - max(-lo, hi), 0.0, 1.0);
}

vec3 backtrace(vec3 c, float dt, ivec3 dims, float dx) {
	vec3 v0 = sampleVel(c, dims).xyz;
	vec3 mid = c - 0.5 * dt * v0 / dx;
	vec3 v1 = sampleVel(mid, dims).xyz;
	return c - dt * v1 / dx;
}

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, dims))) {
		return;
	}
	float dx = P.p0.w;
	float dt = P.p1.x;
	vec3 c = vec3(id) + 0.5;
	vec3 v = imageLoad(velT, id).xyz;
	// reverse advection of the forward result
	vec3 fw = c + dt * v / dx;
	vec3 vH = imageLoad(velHat, id).xyz;
	vec4 sH = imageLoad(sHat, id);
	vec4 s2H = imageLoad(s2Hat, id);
	vec3 vN = vH + 0.5 * (v - sampleVel(fw, dims).xyz);
	vec4 sN = sH + 0.5 * (imageLoad(sT, id) - sampleS(fw, dims));
	vec4 s2N = s2H + 0.5 * (imageLoad(s2T, id) - sampleS2(fw, dims));
	// clamp to the range of the source stencil at the backtraced point (Selle et al. 2008)
	vec3 b = backtrace(c, dt, dims, dx) - 0.5;
	ivec3 b0 = ivec3(floor(b));
	vec3 vmn = vec3(1e9); vec3 vmx = vec3(-1e9);
	vec4 smn = vec4(1e9); vec4 smx = vec4(-1e9);
	vec4 tmn = vec4(1e9); vec4 tmx = vec4(-1e9);
	for (int k = 0; k < 8; k++) {
		ivec3 q = clamp(b0 + ivec3(k & 1, (k >> 1) & 1, (k >> 2) & 1), ivec3(0), dims - 1);
		vec3 vv = imageLoad(velT, q).xyz;
		vec4 ss = imageLoad(sT, q);
		vec4 tt = imageLoad(s2T, q);
		vmn = min(vmn, vv); vmx = max(vmx, vv);
		smn = min(smn, ss); smx = max(smx, ss);
		tmn = min(tmn, tt); tmx = max(tmx, tt);
	}
	if (outsideFade(b + 0.5, dims) < 1.0) {
		vN = vH; sN = sH; s2N = s2H;
	}
	vN = clamp(vN, min(vmn, vH), max(vmx, vH));
	sN = clamp(sN, min(smn, sH), max(smx, sH));
	s2N = clamp(s2N, min(tmn, s2H), max(tmx, s2H));
	imageStore(velOut, id, vec4(vN, 0.0));
	imageStore(sOut, id, max(sN, vec4(0.0)));
	imageStore(s2Out, id, max(s2N, vec4(0.0)));
}
