#[compute]
#version 450
// Projection step: u -= grad p, zero inside solids, floor no-penetration. Port of src/sim.js pProject.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D velT;
layout(r32f, set = 0, binding = 2) uniform image3D pT;
layout(rgba16f, set = 0, binding = 3) uniform image3D geoT;
layout(rgba16f, set = 0, binding = 4) uniform image3D velOut;

float pr(ivec3 c, ivec3 dims, float me) {
	if (c.x < 0 || c.z < 0 || c.x >= dims.x || c.z >= dims.z || c.y >= dims.y) {
		return -me;
	}
	if (c.y < 0) {
		return me;
	}
	return imageLoad(pT, c).x;
}

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, dims))) {
		return;
	}
	float dx = P.p0.w;
	float me = imageLoad(pT, c).x;
	vec3 g = vec3(pr(c + ivec3(1, 0, 0), dims, me) - pr(c - ivec3(1, 0, 0), dims, me),
		pr(c + ivec3(0, 1, 0), dims, me) - pr(c - ivec3(0, 1, 0), dims, me),
		pr(c + ivec3(0, 0, 1), dims, me) - pr(c - ivec3(0, 0, 1), dims, me)) / (2.0 * dx);
	vec3 v = imageLoad(velT, c).xyz - g;
	if (imageLoad(geoT, c).b > 0.5) {
		v = vec3(0.0);
	}
	if (c.y == 0) {
		v.y = max(v.y, 0.0);
	}
	float vl = length(v);
	if (vl > 20.0 || isnan(vl)) {
		v = (vl > 20.0) ? v * 20.0 / vl : vec3(0.0);
	}
	imageStore(velOut, c, vec4(v, 0.0));
}
