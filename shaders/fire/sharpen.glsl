#[compute]
#version 450
// First-order inverse of the [1 4 1]/6 B-spline kernel along each axis (Sigg & Hadwiger style
// prefilter), so cubic B-spline sampling of the flame field approaches interpolation.
// Port of src/renderer.js pSharpen.

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform SharpenParams { vec4 a; } S;   // a.x = sharpening amount
layout(rgba16f, set = 0, binding = 1) uniform image3D sIn;
layout(rgba16f, set = 0, binding = 2) uniform image3D sOut;

void main() {
	ivec3 dims = imageSize(sIn);
	ivec3 c = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(c, dims))) {
		return;
	}
	ivec3 hi = dims - 1;
	vec4 s = imageLoad(sIn, c);
	vec4 n = vec4(0.0);
	vec4 lo = s;
	vec4 up = s;
	for (int k = 0; k < 6; k++) {
		ivec3 o = ivec3(k == 0 ? -1 : (k == 1 ? 1 : 0),
			k == 2 ? -1 : (k == 3 ? 1 : 0),
			k == 4 ? -1 : (k == 5 ? 1 : 0));
		vec4 v = imageLoad(sIn, clamp(c + o, ivec3(0), hi));
		n += v;
		lo = min(lo, v);
		up = max(up, v);
	}
	// clamped to the local range: edges steepen but peaks are never raised
	imageStore(sOut, c, clamp(s + S.a.x * (s - n / 6.0), lo, up));
}
