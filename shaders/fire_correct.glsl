#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(rgba16f, set = 0, binding = 0) uniform image3D state_orig;
layout(rgba16f, set = 0, binding = 1) uniform image3D state_forward;
layout(rgba16f, set = 0, binding = 2) uniform image3D velocity;
layout(rgba16f, set = 0, binding = 3) uniform image3D state_out;

vec4 sample_state(vec3 p, ivec3 dims) {
	vec3 gp = clamp(p * vec3(dims) - 0.5, vec3(0.0), vec3(dims - 1));
	ivec3 i = ivec3(floor(gp));
	vec3 f = fract(gp);
	ivec3 i1 = min(i + ivec3(1), dims - 1);
	vec4 a = imageLoad(state_forward, clamp(i, ivec3(0), dims - 1));
	vec4 b = imageLoad(state_forward, ivec3(i1.x, i.y, i.z));
	vec4 c = imageLoad(state_forward, ivec3(i.x, i1.y, i.z));
	vec4 d = imageLoad(state_forward, ivec3(i1.x, i1.y, i.z));
	vec4 e = imageLoad(state_forward, ivec3(i.x, i.y, i1.z));
	vec4 g = imageLoad(state_forward, ivec3(i1.x, i.y, i1.z));
	vec4 h = imageLoad(state_forward, ivec3(i.x, i1.y, i1.z));
	vec4 k = imageLoad(state_forward, i1);
	return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

void main() {
	ivec3 dims = imageSize(state_forward);
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, dims))) {
		return;
	}
	vec3 uvw = (vec3(id) + 0.5) / vec3(dims);
	vec3 v = imageLoad(velocity, id).xyz;
	vec4 forward = imageLoad(state_forward, id);
	vec4 back = sample_state(uvw + v * 0.016666, dims);
	vec4 corr = forward + 0.5 * (imageLoad(state_orig, id) - back);
	corr.rgb = clamp(corr.rgb, vec3(0.0), vec3(1.5));
	corr.a = clamp(corr.a, 0.0, 8.0);
	imageStore(state_out, id, corr);
}
