shader_type spatial;
// Ember billboard for GPUParticles3D: particle colour (temperature ramp) with a radial falloff.
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

void fragment() {
	float d = length(UV * 2.0 - 1.0);
	float a = pow(max(1.0 - d, 0.0), 1.6);
	ALBEDO = COLOR.rgb * a * 3.0;
}
