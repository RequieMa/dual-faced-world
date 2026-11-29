#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(rgba16f, set = 0, binding = 0) uniform image3D velocity;
layout(rgba16f, set = 0, binding = 1) uniform image3D divergence;

void main() {
	ivec3 dims = imageSize(velocity);
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, dims))) {
		return;
	}
	ivec3 l = max(id - ivec3(1, 0, 0), ivec3(0));
	ivec3 r = min(id + ivec3(1, 0, 0), dims - 1);
	ivec3 d = max(id - ivec3(0, 1, 0), ivec3(0));
	ivec3 u = min(id + ivec3(0, 1, 0), dims - 1);
	ivec3 b = max(id - ivec3(0, 0, 1), ivec3(0));
	ivec3 f = min(id + ivec3(0, 0, 1), dims - 1);
	float vx = (imageLoad(velocity, r).x - imageLoad(velocity, l).x) * 0.5;
	float vy = (imageLoad(velocity, u).y - imageLoad(velocity, d).y) * 0.5;
	float vz = (imageLoad(velocity, f).z - imageLoad(velocity, b).z) * 0.5;
	imageStore(divergence, id, vec4(vx + vy + vz, 0.0, 0.0, 0.0));
}
