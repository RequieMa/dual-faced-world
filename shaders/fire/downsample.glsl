#[compute]
#version 450
// Coarse velocity field (4x4x4 box average) written to a storage buffer for the CPU sparks.
// Keeps the particle advection fluid-driven without per-frame texture readback.

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D velT;
layout(std430, set = 0, binding = 2) buffer VelBuf { vec4 data[]; } vel;

void main() {
	ivec3 dims = ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z));
	ivec3 small = ivec3((dims.x + 3) / 4, (dims.y + 3) / 4, (dims.z + 3) / 4);
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, small))) {
		return;
	}
	vec3 sum = vec3(0.0);
	for (int z = 0; z < 4; z++) {
		for (int y = 0; y < 4; y++) {
			for (int x = 0; x < 4; x++) {
				ivec3 c = clamp(id * 4 + ivec3(x, y, z), ivec3(0), dims - 1);
				sum += imageLoad(velT, c).xyz;
			}
		}
	}
	vel.data[id.z * small.x * small.y + id.y * small.x + id.x] = vec4(sum / 64.0, 0.0);
}
