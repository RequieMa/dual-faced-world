#[compute]
#version 450
// Red-black Gauss-Seidel pressure smoother. Cell-centred, Dirichlet sides/top (p=0, open entrainment),
// Neumann floor. Port of src/sim.js pSmooth.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Lvl { vec4 p0; vec4 p1; } L;
layout(r32f, set = 0, binding = 1) uniform image3D p;
layout(r32f, set = 0, binding = 2) uniform image3D b;

void main() {
	ivec3 n = ivec3(int(L.p0.x), int(L.p0.y), int(L.p0.z));
	float h = L.p0.w;
	ivec3 gid = ivec3(gl_GlobalInvocationID);
	int x = gid.x * 2 + ((gid.y + gid.z + int(L.p1.x)) & 1);
	if (x >= n.x || gid.y >= n.y || gid.z >= n.z) {
		return;
	}
	ivec3 c = ivec3(x, gid.y, gid.z);
	// open sides/top: p = 0 on the boundary face (ghost = -p), floor: Neumann (ghost = p)
	float sum = 0.0;
	float diag = 6.0;
	if (x > 0) {
		sum += imageLoad(p, c - ivec3(1, 0, 0)).x;
	} else {
		diag += 1.0;
	}
	if (x < n.x - 1) {
		sum += imageLoad(p, c + ivec3(1, 0, 0)).x;
	} else {
		diag += 1.0;
	}
	if (c.z > 0) {
		sum += imageLoad(p, c - ivec3(0, 0, 1)).x;
	} else {
		diag += 1.0;
	}
	if (c.z < n.z - 1) {
		sum += imageLoad(p, c + ivec3(0, 0, 1)).x;
	} else {
		diag += 1.0;
	}
	if (c.y > 0) {
		sum += imageLoad(p, c - ivec3(0, 1, 0)).x;
	} else {
		diag -= 1.0;
	}
	if (c.y < n.y - 1) {
		sum += imageLoad(p, c + ivec3(0, 1, 0)).x;
	} else {
		diag += 1.0;
	}
	imageStore(p, c, vec4((sum - h * h * imageLoad(b, c).x) / diag, 0.0, 0.0, 0.0));
}
