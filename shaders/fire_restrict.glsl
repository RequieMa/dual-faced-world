#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(rgba16f, set = 0, binding = 0) uniform image3D fine;
layout(rgba16f, set = 0, binding = 1) uniform image3D coarse;

void main() {
	ivec3 cd = imageSize(coarse);
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, cd))) {
		return;
	}
	vec3 sum = vec3(0.0);
	for (int z = 0; z < 2; z++) {
		for (int y = 0; y < 2; y++) {
			for (int x = 0; x < 2; x++) {
				ivec3 f = id * 2 + ivec3(x, y, z);
				sum += imageLoad(fine, f).xyz;
			}
		}
	}
	imageStore(coarse, id, vec4(sum / 8.0, 0.0));
}
