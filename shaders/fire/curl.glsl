#[compute]
#version 450
// Vorticity (curl of the advected velocity), magnitude in .w. Port of src/sim.js pCurl.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D velT;
layout(rgba16f, set = 0, binding = 2) uniform image3D vortOut;

vec3 ld(vec3 c) {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	return imageLoad(velT, clamp(ivec3(c), ivec3(0), dims - 1)).xyz;
}

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, dims))) {
		return;
	}
	vec3 L = ld(vec3(c - ivec3(1, 0, 0)));
	vec3 R = ld(vec3(c + ivec3(1, 0, 0)));
	vec3 B = ld(vec3(c - ivec3(0, 1, 0)));
	vec3 T = ld(vec3(c + ivec3(0, 1, 0)));
	vec3 K = ld(vec3(c - ivec3(0, 0, 1)));
	vec3 F = ld(vec3(c + ivec3(0, 0, 1)));
	vec3 w = vec3((T.z - B.z) - (F.y - K.y),
		(F.x - K.x) - (R.z - L.z),
		(R.y - L.y) - (T.x - B.x)) * 0.5;
	imageStore(vortOut, c, vec4(w, length(w)));
}
