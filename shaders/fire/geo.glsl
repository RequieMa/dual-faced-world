#[compute]
#version 450
// Static emitter geometry from the log capsules: pyrolysis band, coal bed, solid mask, log SDF.
// Port of src/sim.js pGeo.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(std430, set = 0, binding = 1) buffer Logs { vec4 data[]; } logs;
layout(rgba16f, set = 0, binding = 2) uniform image3D geoOut;

float sdCapsule(vec3 p, vec3 a, vec3 b, float r) {
	vec3 pa = p - a;
	vec3 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h) - r;
}

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, dims))) {
		return;
	}
	float dx = P.p0.w;
	vec3 p = vec3(P.p2.x, P.p2.y, P.p2.z) + (vec3(id) + 0.5) * dx;
	int nl = int(P.p2.w);
	float dmin = 1e9;
	float band = 0.0;
	for (int i = 0; i < 16; i++) {
		if (i >= nl) {
			break;
		}
		vec4 A = logs.data[i * 2];
		vec4 B = logs.data[i * 2 + 1];
		float dd = sdCapsule(p, A.xyz, B.xyz, A.w);
		dd += A.w * 0.3 * (1.0 - smoothstep(0.0, 0.16, length(p.xz))) * B.w;
		dmin = min(dmin, dd);
		// pyrolysis band just outside the hot part of each log
		float bnd = 1.0 - smoothstep(0.0, 1.6 * dx, abs(dd - 0.6 * dx));
		float hot = B.w * (1.0 - smoothstep(P.p14.y, P.p14.z, length(p.xz)))
			* (1.0 - smoothstep(0.08, P.p14.w, p.y));
		band = max(band, bnd * hot);
	}
	// coal bed: shallow mound in the middle
	float r = length(p.xz);
	float bedH = 0.05 * (1.0 - smoothstep(0.0, P.p11.x, r)) + 0.02;
	float bed = (1.0 - smoothstep(0.0, 2.0 * dx, p.y - bedH))
		* (1.0 - smoothstep(P.p11.x * 0.6, P.p11.x * 1.15, r));
	float solid = (dmin < -0.5 * dx) ? 1.0 : 0.0;
	imageStore(geoOut, id, vec4(band, bed, solid, dmin));
}
