package h3d.impl.driver;

#if (vulkan_cpu_diagnostics || dx12_cpu_diagnostics)
private enum abstract CpuPath(Int) to Int {
	var SameShader;
	var SameProgram;
	var ShaderChange;
	var GlslGeneration;
	var ShadercCompile;
	var GraphicsResources;
	var GraphicsPipelineLookup;
	var PipelineBind;
	var Descriptors;
	var DescriptorBind;
	var DescriptorUpdate;
	var BindlessSync;
	var FinishAndSubmit;
	var QueueSubmit;
	var QueuePresent;
	var NextFrame;
	var NextFrameBindlessSync;
	var ResourceChecks;
	var DynamicState;
	var ResourceUpload;
	var ConstantBinding;
	var ResourceTransitions;
	var TextureTableChecks;
	var BarrierRecording;
	var DescriptorFastHit;
	var DescriptorFastMiss;
	var DescriptorHitKey;
	var DescriptorHitMatch;
	var DescriptorMissKey;
	var DescriptorMissMatch;
}

@:allow(h3d.impl.driver.vulkan.VulkanDriver)
@:allow(h3d.impl.driver.dx12.DX12Driver)
@:allow(h3d.impl.driver.dx12.RootBindings)
@:allow(h3d.impl.driver.vulkan.shader.VulkanShaderCompilerService)
class DriverCpuDiagnostics {
	static final columns = [
		"same_shader", "same_program", "shader_change", "glsl_generation", "shaderc_compile",
		"graphics_resources", "graphics_pipeline_lookup", "pipeline_bind", "descriptors",
		"descriptor_bind", "descriptor_update", "bindless_sync", "finish_and_submit", "queue_submit",
		"queue_present", "next_frame", "next_frame_bindless_sync", "resource_checks", "dynamic_state",
		"resource_upload", "constant_binding", "resource_transitions", "texture_table_checks", "barrier_recording",
		"descriptor_fast_hit", "descriptor_fast_miss", "descriptor_hit_key", "descriptor_hit_match",
		"descriptor_miss_key", "descriptor_miss_match",
	];

	final counts = [for( _ in columns ) 0];
	final seconds = [for( _ in columns ) 0.];
	final output:sys.io.FileOutput;
	var frame = 0;

	function new(path:Null<String>) {
		output = path == null || path == "" ? null : sys.io.File.write(path, false);
		if( output != null ) {
			final header = [for( name in columns ) '${name}_count,${name}_ms'];
			output.writeString("present_frame," + header.join(",") + "\n");
		}
	}

	inline function start():Float {
		return output == null ? 0. : haxe.Timer.stamp();
	}

	inline function record(path:CpuPath, started:Float, count = 1) {
		if( output != null )
			add(path, haxe.Timer.stamp() - started, count);
	}

	inline function add(path:CpuPath, elapsed:Float, count:Int) {
		seconds[path] += elapsed;
		counts[path] += count;
	}

	function writeFrame() {
		if( output == null )
			return;

		final values = [Std.string(++frame)];
		for( index in 0...columns.length ) {
			values.push(Std.string(counts[index]));
			values.push(Std.string(seconds[index] * 1000.));
			counts[index] = 0;
			seconds[index] = 0.;
		}
		output.writeString(values.join(",") + "\n");
		if( frame % 60 == 0 )
			output.flush();
	}

	function close() {
		if( output != null )
			output.close();
	}
}
#end
