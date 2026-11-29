#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(rgba16f, set = 0, binding = 0) uniform image3D pressure_in;
layout(rgba16f, set = 0, binding = 1) uniform image3D divergence;
layout(rgba16f, set = 0, binding = 2) uniform image3D pressure_out;

void main() {
	ivec3 dims = imageSize(pressure_in);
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
	float sum = imageLoad(pressure_in, l).x + imageLoad(pressure_in, r).x
		+ imageLoad(pressure_in, d).x + imageLoad(pressure_in, u).x
		+ imageLoad(pressure_in, b).x + imageLoad(pressure_in, f).x;
	float div = imageLoad(divergence, id).x;
	float p = (sum - div) / 6.0;
	imageStore(pressure_out, id, vec4(p, 0.0, 0.0, 0.0));
}
