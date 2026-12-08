extends SceneTree
## Run with a native Forward+ RenderingDevice. Evaluate the exact transfer
## function included by the shipping material (no duplicate CPU reference).
## The closed-form expectations are analytic landmarks, not pixel thresholds.
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var rd := RenderingServer.create_local_rendering_device()
	if rd == null:
		printerr("No local RenderingDevice; optical transfer not tested.")
		quit(2)
		return
	var source := RDShaderSource.new()
	var include := preload("res://shaders/schwarzschild_transfer.gdshaderinc")
	source.source_compute = """#version 450
layout(local_size_x=1) in;
layout(set=0,binding=0,std430) buffer Data {float values[];} outdata;
""" + include.code + """
void main() {
	// At the Schwarzschild ISCO: g^2(face)=1/2, v/c=1/2.
	const float isco = 6.0/5.196152423;
	const float limb = 7.348469228/5.196152423; // r / sqrt(1-2/r), in shadow units
	outdata.values[0]=disk_bolometric_transfer(isco,0.0);
	outdata.values[1]=disk_bolometric_transfer(isco,limb);
	outdata.values[2]=disk_bolometric_transfer(isco,-limb);
	outdata.values[3]=disk_bolometric_transfer(2.0*isco,0.0);
	outdata.values[4]=disk_bolometric_transfer(isco,limb*12.0); // bounded proxy ray
}
"""
	var spv := rd.shader_compile_spirv_from_source(source)
	if not spv.compile_error_compute.is_empty():
		printerr(spv.compile_error_compute)
		rd.free()
		quit(1)
		return
	var shader := rd.shader_create_from_spirv(spv)
	var buffer := rd.storage_buffer_create(20)
	var binding := RDUniform.new()
	binding.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	binding.binding = 0
	binding.add_id(buffer)
	var uniforms := rd.uniform_set_create([binding], shader, 0)
	var pipeline := rd.compute_pipeline_create(shader)
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, pipeline)
	rd.compute_list_bind_uniform_set(list, uniforms, 0)
	rd.compute_list_dispatch(list,1,1,1)
	rd.compute_list_end()
	rd.submit()
	rd.sync()
	var values := rd.buffer_get_data(buffer).to_float32_array()
	var expected := PackedFloat32Array([0.25,4.0,4.0/81.0,0.5625,4.0])
	var ok := values.size() == expected.size()
	for i in mini(values.size(),expected.size()):
		ok = ok and absf(values[i]-expected[i]) < 0.0001
	for rid in [uniforms, pipeline, buffer, shader]:
		rd.free_rid(rid)
	rd.free()
	print("disk transfer (ISCO face/oncoming/receding, 2x ISCO face, invalid direction bounded): ", values)
	quit(0 if ok else 1)
