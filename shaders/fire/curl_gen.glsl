#[compute]
#version 450
// Curl of the (r,g,b) vector potential of the noise texture, baked once (periodic central
// differences). Port of src/noise.js makeCurlTexture.

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

const int N = 64;

layout(rgba16f, set = 0, binding = 0) uniform image3D srcT;
layout(rgba16f, set = 0, binding = 1) uniform image3D outT;

vec3 L(ivec3 c) {
	ivec3 q = ((c % N) + N) % N;
	return imageLoad(srcT, q).xyz * 2.0 - 1.0;
}

void main() {
	uvec3 id = gl_GlobalInvocationID;
	if (any(greaterThanEqual(id, uvec3(N)))) {
		return;
	}
	ivec3 c = ivec3(id);
	vec3 dx = L(c + ivec3(1, 0, 0)) - L(c - ivec3(1, 0, 0));
	vec3 dy = L(c + ivec3(0, 1, 0)) - L(c - ivec3(0, 1, 0));
	vec3 dz = L(c + ivec3(0, 0, 1)) - L(c - ivec3(0, 0, 1));
	vec3 curl = vec3(dy.z - dz.y, dz.x - dx.z, dx.y - dy.x) * (float(N) * 0.5);
	imageStore(outT, c, vec4(curl, length(curl)));
}
