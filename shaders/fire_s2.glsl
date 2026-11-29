#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

// r = smoke density, g = CO, b = gas age, a = unburned products
layout(rgba16f, set = 0, binding = 0) uniform image3D state;
layout(rgba16f, set = 0, binding = 1) uniform image3D velocity;
layout(rgba16f, set = 0, binding = 2) uniform image3D s2_in;
layout(rgba16f, set = 0, binding = 3) uniform image3D s2_out;

layout(set = 0, binding = 4) uniform Params {
	vec4 p0;
	vec4 p1;
} P;

vec4 sample_s2(vec3 p, ivec3 dims) {
	vec3 gp = clamp(p * vec3(dims) - 0.5, vec3(0.0), vec3(dims - 1));
	ivec3 i = ivec3(floor(gp));
	vec3 f = fract(gp);
	ivec3 i1 = min(i + ivec3(1), dims - 1);
	vec4 a = imageLoad(s2_in, clamp(i, ivec3(0), dims - 1));
	vec4 b = imageLoad(s2_in, ivec3(i1.x, i.y, i.z));
	vec4 c = imageLoad(s2_in, ivec3(i.x, i1.y, i.z));
	vec4 d = imageLoad(s2_in, ivec3(i1.x, i1.y, i.z));
	vec4 e = imageLoad(s2_in, ivec3(i.x, i.y, i1.z));
	vec4 g = imageLoad(s2_in, ivec3(i1.x, i.y, i1.z));
	vec4 h = imageLoad(s2_in, ivec3(i.x, i1.y, i1.z));
	vec4 k = imageLoad(s2_in, i1);
	return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

void main() {
	ivec3 dims = imageSize(state);
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, dims))) {
		return;
	}
	vec3 uvw = (vec3(id) + 0.5) / vec3(dims);
	float dt = P.p0.x;
	vec3 vel = imageLoad(velocity, id).xyz;
	vec4 st = imageLoad(state, id);
	vec4 s2 = sample_s2(uvw - vel * dt, dims);
	s2.b = min(s2.b + dt, 12.0);

	// Sooty products form where fuel burns.
	float burn = clamp(st.b, 0.0, 1.0) * (1.0 - exp(-dt * 2.4));
	s2.r = max(s2.r, burn * 0.65);
	s2.g = max(s2.g, burn * 0.20);
	s2.a = max(s2.a, burn * 0.35);

	// Smoke rises and slowly dissipates; CO oxidizes.
	s2.r *= exp(-dt * 0.045);
	s2.g *= exp(-dt * 0.22);
	s2.a *= exp(-dt * 0.10);
	vec3 edge = min(uvw, 1.0 - uvw);
	float fade = smoothstep(0.0, 0.08, edge.x) * smoothstep(0.0, 0.08, edge.z);
	s2 *= fade;
	imageStore(s2_out, id, s2);
}
