#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(rgba16f, set = 0, binding = 0) uniform image3D coarse;
layout(rgba16f, set = 0, binding = 1) uniform image3D fine;

void main() {
	ivec3 cd = imageSize(coarse);
	ivec3 fd = imageSize(fine);
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, fd))) {
		return;
	}
	// nearest coarse lookup; pressure is smooth enough at this level
	ivec3 cid = clamp(id / 2, ivec3(0), cd - 1);
	imageStore(fine, id, vec4(imageLoad(coarse, cid).x, 0.0, 0.0, 0.0));
}
