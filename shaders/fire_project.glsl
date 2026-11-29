#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(rgba16f, set = 0, binding = 0) uniform image3D velocity_in;
layout(rgba16f, set = 0, binding = 1) uniform image3D pressure;
layout(rgba16f, set = 0, binding = 2) uniform image3D velocity_out;

void main() {
	ivec3 dims = imageSize(velocity_in);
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
	vec3 v = imageLoad(velocity_in, id).xyz;
	vec3 grad = vec3(
		(imageLoad(pressure, r).x - imageLoad(pressure, l).x) * 0.5,
		(imageLoad(pressure, u).x - imageLoad(pressure, d).x) * 0.5,
		(imageLoad(pressure, f).x - imageLoad(pressure, b).x) * 0.5);
	v -= grad;
	imageStore(velocity_out, id, vec4(v, 0.0));
}
