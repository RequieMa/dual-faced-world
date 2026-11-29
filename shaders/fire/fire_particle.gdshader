shader_type particles;
// Per-particle fluid advection: each ember samples the solver's velocity field (shared 3D
// texture), applies Stokes drag, gravity, buoyant plume extension above the box, cools with a
// blackbody colour, and is stretched into a streak along its own velocity.
uniform sampler3D vel_tex : filter_linear, repeat_disable;
uniform vec3 box_min = vec3(-0.6, 0.0, -0.6);
uniform vec3 box_size = vec3(1.2, 1.8, 1.2);
uniform float stokes = 0.4;
uniform float gravity = -1.2;
uniform float streak_gain = 0.02;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

vec3 bb_color(float T) {
	float x = clamp((T - 700.0) / 1000.0, 0.0, 1.0);
	vec3 a = vec3(0.55, 0.03, 0.0);
	vec3 b = vec3(1.0, 0.42, 0.07);
	vec3 c = vec3(1.0, 0.86, 0.52);
	return x < 0.5 ? mix(a, b, x * 2.0) : mix(b, c, (x - 0.5) * 2.0);
}

void start() {
	float s = float(INDEX);
	float a = hash11(s * 12.9898) * 6.2831853;
	float r = sqrt(hash11(s * 78.233)) * 0.22;
	vec3 pos = vec3(cos(a) * r, 0.08 + hash11(s * 37.719) * 0.08, sin(a) * r);
	float size_mm = 0.5 + hash11(s * 21.7) * 0.8;
	TRANSFORM = mat4(vec4(0.01, 0.0, 0.0, 0.0), vec4(0.0, 0.01, 0.0, 0.0),
		vec4(0.0, 0.0, 0.01, 0.0), vec4(pos, 1.0));
	VELOCITY = vec3((hash11(s * 3.1) - 0.5) * 0.6, 1.2 + hash11(s * 5.7) * 1.4,
		(hash11(s * 9.3) - 0.5) * 0.6);
	CUSTOM = vec4(1150.0 + hash11(s * 17.3) * 120.0, size_mm, 0.0, 0.0);
	COLOR = vec4(bb_color(CUSTOM.x), 1.0);
}

void process() {
	vec3 p = TRANSFORM[3].xyz;
	vec3 g = (p - box_min) / box_size;
	vec3 fluid = vec3(0.0);
	if (all(greaterThan(g, vec3(0.0))) && all(lessThan(g, vec3(1.0)))) {
		fluid = texture(vel_tex, g).xyz;
	} else if (g.y >= 1.0 && length(p.xz) < 0.5) {
		fluid = vec3(0.0, 1.5 / (1.0 + 0.8 * max(p.y - box_min.y, 0.0)), 0.0);
	}
	float tau = max(stokes * CUSTOM.y * CUSTOM.y, 0.03);
	VELOCITY += (fluid - VELOCITY) * (1.0 - exp(-DELTA / tau));
	VELOCITY.y += gravity * DELTA;
	p += VELOCITY * DELTA;
	float T = max(CUSTOM.x - 620.0 * DELTA, 700.0);
	CUSTOM.x = T;
	COLOR = vec4(bb_color(T) * smoothstep(760.0, 900.0, T), 1.0);
	vec3 f = normalize(VELOCITY + vec3(0.0, 1e-4, 0.0));
	vec3 up = abs(f.y) > 0.95 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 side = normalize(cross(f, up));
	vec3 up2 = cross(side, f);
	float w = 0.006;
	float len = clamp(length(VELOCITY) * streak_gain, 0.01, 0.09);
	TRANSFORM = mat4(vec4(side * w, 0.0), vec4(f * len, 0.0), vec4(up2 * w, 0.0), vec4(p, 1.0));
}
