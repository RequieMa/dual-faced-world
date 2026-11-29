shader_type spatial;
// Debug slice of the simulation state (x = T, y = soot, z = heat release, w = fuel).
render_mode unshaded, cull_disabled, depth_draw_never;

uniform sampler3D state_tex : filter_linear, repeat_disable;
uniform float slice_z = 0.5;

void fragment() {
	vec3 uvw = vec3(UV.x, 1.0 - UV.y, slice_z);
	vec4 s = texture(state_tex, uvw);
	float T = 293.0 + s.x * 1000.0;
	ALBEDO = vec3(clamp((T - 400.0) / 1600.0, 0.0, 1.0), clamp(s.z / 2.0, 0.0, 1.0),
		clamp(s.w * 4.0, 0.0, 1.0));
	ALPHA = 1.0;
}
