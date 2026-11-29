#[compute]
#version 450
// Sources + combustion + soot + cooling + forces + boundaries.
// Direct port of src/sim.js pForces (mixing-limited burning, age-gated soot, soot oxidation,
// soot radiative cooling, McCaffrey-calibrated buoyancy, vorticity confinement, rising curl-noise
// turbulence, hot-gas viscosity, laminar flame base, sponge/open boundaries).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;

layout(set = 0, binding = 0) uniform Params {
	vec4 p0; vec4 p1; vec4 p2; vec4 p3;
	vec4 p4; vec4 p5; vec4 p6; vec4 p7;
	vec4 p8; vec4 p9; vec4 p10; vec4 p11;
	vec4 p12; vec4 p13; vec4 p14; vec4 p15;
} P;
layout(rgba16f, set = 0, binding = 1) uniform image3D velT;
layout(rgba16f, set = 0, binding = 2) uniform image3D sT;
layout(rgba16f, set = 0, binding = 3) uniform image3D s2T;
layout(rgba16f, set = 0, binding = 4) uniform image3D vortT;
layout(rgba16f, set = 0, binding = 5) uniform image3D noiseT;
layout(rgba16f, set = 0, binding = 6) uniform image3D curlT;
layout(rgba16f, set = 0, binding = 7) uniform image3D geoT;
layout(rgba16f, set = 0, binding = 8) uniform image3D velOut;
layout(rgba16f, set = 0, binding = 9) uniform image3D sOut;
layout(rgba16f, set = 0, binding = 10) uniform image3D s2Out;

const int NOISE_N = 64;

ivec3 dimsFromParams() { return ivec3(int(P.p0.x), int(P.p0.y), int(P.p0.z)); }

vec4 ldVel(ivec3 c, ivec3 dims) { return imageLoad(velT, clamp(c, ivec3(0), dims - 1)); }
vec4 ldVort(ivec3 c, ivec3 dims) { return imageLoad(vortT, clamp(c, ivec3(0), dims - 1)); }

// Tileable trilinear fetch of the generated noise texture (normalised coords, repeat).
vec4 sampleNoiseRep(vec3 q) {
	vec3 p = q * float(NOISE_N) - 0.5;
	ivec3 i0 = ivec3(floor(p));
	vec3 f = p - vec3(i0);
	ivec3 i1 = i0 + 1;
	i0 = ((i0 % NOISE_N) + NOISE_N) % NOISE_N;
	i1 = ((i1 % NOISE_N) + NOISE_N) % NOISE_N;
	vec4 a = imageLoad(noiseT, i0);
	vec4 b = imageLoad(noiseT, ivec3(i1.x, i0.y, i0.z));
	vec4 c0 = imageLoad(noiseT, ivec3(i0.x, i1.y, i0.z));
	vec4 d = imageLoad(noiseT, ivec3(i1.x, i1.y, i0.z));
	vec4 e = imageLoad(noiseT, ivec3(i0.x, i0.y, i1.z));
	vec4 g = imageLoad(noiseT, ivec3(i1.x, i0.y, i1.z));
	vec4 h = imageLoad(noiseT, ivec3(i0.x, i1.y, i1.z));
	vec4 k = imageLoad(noiseT, ivec3(i1.x, i1.y, i1.z));
	return mix(mix(mix(a, b, f.x), mix(c0, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

vec4 sampleCurlRep(vec3 q) {
	vec3 p = q * float(NOISE_N) - 0.5;
	ivec3 i0 = ivec3(floor(p));
	vec3 f = p - vec3(i0);
	ivec3 i1 = i0 + 1;
	i0 = ((i0 % NOISE_N) + NOISE_N) % NOISE_N;
	i1 = ((i1 % NOISE_N) + NOISE_N) % NOISE_N;
	vec4 a = imageLoad(curlT, i0);
	vec4 b = imageLoad(curlT, ivec3(i1.x, i0.y, i0.z));
	vec4 c0 = imageLoad(curlT, ivec3(i0.x, i1.y, i0.z));
	vec4 d = imageLoad(curlT, ivec3(i1.x, i1.y, i0.z));
	vec4 e = imageLoad(curlT, ivec3(i0.x, i0.y, i1.z));
	vec4 g = imageLoad(curlT, ivec3(i1.x, i0.y, i1.z));
	vec4 h = imageLoad(curlT, ivec3(i0.x, i1.y, i1.z));
	vec4 k = imageLoad(curlT, ivec3(i1.x, i1.y, i1.z));
	return mix(mix(mix(a, b, f.x), mix(c0, d, f.x), f.y),
		mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}
vec4 noise4(vec3 q) { return sampleNoiseRep(q) * 2.0 - 1.0; }

void main() {
	ivec3 dims = dimsFromParams();
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, dims))) {
		return;
	}
	vec3 dimsf = vec3(dims);
	float dx = P.p0.w;
	float dt = P.p1.x;
	float time = P.p1.y;
	float seed = P.p1.w;
	vec3 p = vec3(P.p2.x, P.p2.y, P.p2.z) + (vec3(id) + 0.5) * dx;

	vec3 v = imageLoad(velT, id).xyz;
	vec4 s = imageLoad(sT, id);
	vec4 s2 = imageLoad(s2T, id);
	vec4 geo = imageLoad(geoT, id);
	float I = P.p10.z;

	// ---- sources: pyrolysis on the hot log surfaces + the coal bed.
	// A static anchor field picks the strongest gas release spots (distinct tongues, dark gaps);
	// a finer slow noise (patch lifetimes 3-5 s) modulates each spot.
	float src = 0.0;
	float anchor = 0.0;
	if (geo.r > 0.001) {
		vec3 qa = p * P.p13.z + vec3(seed * 0.37, 0.0, 0.11);
		anchor = smoothstep(-0.05, 0.25, noise4(qa).z);
		vec3 qn = p * (P.p4.y * 0.06) + vec3(seed * 0.131, 0.0, time * P.p4.z);
		float pulse = smoothstep(P.p4.w - 0.25, P.p4.w + 0.25, noise4(qn).x);
		// srcFloor < 0 acts as a cut-off: wood between anchors releases no flaming gas
		src = clamp(geo.r * P.p11.y * (P.p13.w + P.p14.x * anchor) * mix(0.55, 1.0, pulse) * 1.2, 0.0, 1.0) * I;
		src *= 1.0 - geo.b;   // no gas release inside the solid wood
	}
	float srcW = min(src, 1.0);
	float bedHot = geo.g;
	float bed = geo.g * clamp(I * 1.4, 0.3, 1.0);
	// CO over the coals burns in small separate flamelets, not as a uniform blue sheet
	if (bed > 0.001) {
		vec3 qb = p * 2.4 + vec3(0.17, -time * 0.12, time * 0.05);
		bed *= smoothstep(0.0, 0.3, noise4(qb).y);
	}
	s.y = max(s.y, src * P.p3.x);
	s.y = max(s.y, bed * P.p3.y);
	s.x = max(s.x, src * P.p3.z);
	s.x = max(s.x, bedHot * P.p3.w);
	float srcAll = max(srcW, bed);
	// tag where the fuel came from: char-bed CO vs. wood pyrolysis gas
	s2.w = mix(s2.w, 1.0, bed * (1.0 - srcW));
	s2.w = mix(s2.w, 0.0, srcW);
	// fuel-gas age weighted by Z = fuel + products, so entrained air carries no weight
	s2.y = s2.y * (1.0 - srcAll);
	// pyrolysis gas is fuel + inert (steam, CO2): no oxygen inside the source -> a diffusion flame
	s2.x = max(s2.x, (1.0 - s.y) * srcW);
	s2.x = max(s2.x, (1.0 - s.y) * bed * 0.6);
	float wsrc = 1.0 - pow(1.0 - clamp(srcW + bed * 0.4, 0.0, 1.0) * 0.5, dt * 90.0);
	v.y = mix(v.y, max(v.y, P.p4.x), wsrc);   // weak outflow
	// smouldering, non-flaming wood gives off a little organic smoke
	s2.z += geo.r * (1.0 - anchor) * P.p12.z * dt * I;

	// burst (log shift / resin pop): a puff of hot, near-stoichiometric gas
	if (P.p12.y > 0.0) {
		float bd = length(p - vec3(P.p11.z, P.p11.w, P.p12.x));
		float bw = clamp(exp(-bd * bd / 0.006) * P.p12.y, 0.0, 1.0);
		s.y = max(s.y, 0.17 * bw);
		s.x = max(s.x, 0.9 * bw);
		s2.x *= 1.0 - bw;
		s2.w *= 1.0 - bw;
		s2.y = max(s2.y, 0.05 * bw * clamp(s.y + s2.x, 0.0, 1.0));
	}
	float ageF = s2.y / max(s.y + s2.x, 1e-4);

	// ---- mixing-limited combustion (fast chemistry)
	float T0 = 293.0 + 1000.0 * s.x;
	float o = clamp(1.0 - s.y - s2.x, 0.0, 1.0);
	float ign = smoothstep(P.p5.x - 50.0, P.p5.x + 50.0, T0);
	float bBurn = min(s.y, o / P.p5.z) * (1.0 - exp(-P.p5.y * ign * dt));
	s.y -= bBurn;
	s2.x = min(s2.x + (1.0 + P.p5.z) * bBurn, 1.0);
	float dT = min(P.p5.w * bBurn, max(2100.0 - T0, 0.0));
	float T = T0 + dT;
	float q = dT / dt;
	float phi = (geo.b > 0.5) ? 0.0 : min(P.p6.x * q / T, 60.0);

	// ---- soot: forms in hot, fuel-rich, aged gas; oxidised where hot and oxygen is available
	ageF = min(ageF + dt, 4.0);
	s.z += P.p6.y * bBurn * smoothstep(0.015, 0.05, ageF) * smoothstep(1000.0, 1400.0, T) * (1.0 - s2.w);
	s.z *= exp(-P.p6.z * (0.25 + o) * smoothstep(1100.0, 1400.0, T) * dt);
	// tail burnout: soot mixed into air at 850-1100 K still oxidises
	s.z *= exp(-P.p6.z * 0.5 * o * smoothstep(850.0, 1100.0, T) * (1.0 - smoothstep(1100.0, 1300.0, T)) * dt);
	s.z *= exp(-P.p7.y * dt);

	// ---- cooling: soot radiation (optically thin, attenuated) + unresolved entrainment
	float th = T * 0.001;
	T -= min(P.p6.w * 970.0 * s.z * th * th * (th * th * th * th - 0.00737), 6000.0) * dt;
	float notBurning = 1.0 - smoothstep(500.0, 5000.0, q);
	T = 293.0 + max(T - 293.0, 0.0) * exp(-P.p7.x * notBurning * dt);
	s.x = (T - 293.0) * 0.001;
	s.w = q * 1e-4;
	s.y *= exp(-P.p8.x * dt);
	s2.x *= exp(-P.p7.w * dt);
	s2.z *= exp(-P.p7.z * dt);
	s2.y = ageF * clamp(s.y + s2.x, 0.0, 1.0);

	// ---- buoyancy: a = beta g (T - Tamb) / Tamb
	v.y += P.p8.y * s.x * dt;

	// ---- hot-gas viscosity (explicit Laplacian, diffusion number capped at 0.15)
	if (P.p13.x > 0.0) {
		vec3 lapV = ldVel(id + ivec3(1, 0, 0), dims).xyz + ldVel(id - ivec3(1, 0, 0), dims).xyz
			+ ldVel(id + ivec3(0, 1, 0), dims).xyz + ldVel(id - ivec3(0, 1, 0), dims).xyz
			+ ldVel(id + ivec3(0, 0, 1), dims).xyz + ldVel(id - ivec3(0, 0, 1), dims).xyz
			- 6.0 * imageLoad(velT, id).xyz;
		float nu = P.p13.x * 1.5e-5 * pow(max(T, 293.0) / 293.0, 1.7);
		v += min(nu * dt / (dx * dx), 0.15) * lapV;
	}
	// laminar flame base: young fuel-derived gas gets no confinement and no sub-grid noise
	float lam = (P.p13.y > 0.0) ? smoothstep(0.5 * P.p13.y, max(P.p13.y, 1e-3), ageF) : 1.0;

	// ---- vorticity confinement, gated to the tongue/plume region and away from the source
	vec3 w = imageLoad(vortT, id).xyz;
	vec3 g = vec3(ldVort(id + ivec3(1, 0, 0), dims).w - ldVort(id - ivec3(1, 0, 0), dims).w,
		ldVort(id + ivec3(0, 1, 0), dims).w - ldVort(id - ivec3(0, 1, 0), dims).w,
		ldVort(id + ivec3(0, 0, 1), dims).w - ldVort(id - ivec3(0, 0, 1), dims).w);
	float gl = length(g);
	if (gl > 1e-6) {
		float gate = smoothstep(450.0, 900.0, T) * (1.0 - srcAll) * smoothstep(0.02, 0.08, p.y) * lam;
		v += P.p8.z * gate * cross(g / gl, w) * dt;
	}

	// ---- sub-grid turbulence: rising, evolving curl noise gated by heat release and temperature
	vec3 tq = (p - vec3(0.0, time * P.p9.y, 0.0)) * P.p9.x + vec3(0.0, 0.0, time * P.p9.z);
	vec3 cn = sampleCurlRep(tq).xyz;
	float tgate = max(smoothstep(500.0, 1100.0, T), smoothstep(0.0, 3.0, s.w)) * (1.0 - srcAll)
		* mix(0.6, 1.8, smoothstep(0.2, 0.75, p.y)) * lam;
	v += cn * (P.p8.w / 12.0) * tgate * dt * 10.0;

	// ---- wind above the logs
	float windK = smoothstep(0.05, 0.5, p.y) * (1.0 + P.p10.y);
	v.x += (P.p9.w * windK - v.x) * dt * 0.35 * windK;
	v.z += (P.p10.x * windK - v.z) * dt * 0.35 * windK;
	v *= exp(-P.p10.w * dt);

	// ---- solids & sponge layers (sides relax to the ambient wind, top fades scalars)
	if (geo.b > 0.5) {
		v = vec3(0.0);
		s.y = 0.0;
		s2.y = 0.0;
	}
	vec3 fp = vec3(id) + 0.5;
	float side = min(min(fp.x, dimsf.x - fp.x), min(fp.z, dimsf.z - fp.z));
	float sp = (1.0 - smoothstep(0.0, 5.0, side)) * P.p12.w;
	vec2 wSide = vec2(P.p9.w, P.p10.x) * smoothstep(0.03, 0.4, p.y);
	float ks = 1.0 - pow(1.0 - 0.15 * clamp(sp, 0.0, 1.0), dt * 90.0);
	v.x = mix(v.x, wSide.x, ks);
	v.z = mix(v.z, wSide.y, ks);
	float top = smoothstep(dimsf.y - 10.0, dimsf.y, fp.y);
	float kt = pow(1.0 - 0.1 * top, dt * 90.0);
	s.z *= kt;
	s2.z *= kt;

	float vl = length(v);
	if (vl > 15.0) {
		v *= 15.0 / vl;
	}
	if (any(isnan(v)) || any(isnan(s)) || any(isnan(s2))) {
		v = vec3(0.0);
		s = vec4(0.0);
		s2 = vec4(0.0);
	}
	imageStore(velOut, id, vec4(v, phi));
	imageStore(sOut, id, s);
	imageStore(s2Out, id, s2);
}
