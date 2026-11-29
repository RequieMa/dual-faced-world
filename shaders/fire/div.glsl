#[compute]
#version 450
// Divergence minus the expansion target (vel.w = phi). Port of src/sim.js pDiv.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D velT;
layout(r32f, set = 0, binding = 2) uniform image3D rhsOut;

vec4 ld(ivec3 c, ivec3 dims) { return imageLoad(velT, clamp(c, ivec3(0), dims - 1)); }

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, dims))) {
		return;
	}
	float dx = P.p0.w;
	vec4 me = imageLoad(velT, c);
	float L = ld(c - ivec3(1, 0, 0), dims).x;
	float R = ld(c + ivec3(1, 0, 0), dims).x;
	float B = ld(c - ivec3(0, 1, 0), dims).y;
	float T = ld(c + ivec3(0, 1, 0), dims).y;
	float K = ld(c - ivec3(0, 0, 1), dims).z;
	float F = ld(c + ivec3(0, 0, 1), dims).z;
	if (c.y == 0) {
		B = -me.y;   // solid floor
	}
	float div = ((R - L) + (T - B) + (F - K)) / (2.0 * dx) - me.w;
	imageStore(rhsOut, c, vec4(div, 0.0, 0.0, 0.0));
}
