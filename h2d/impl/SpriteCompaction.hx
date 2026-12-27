package h2d.impl;

@:access(h2d.impl.QuadInstances)
@:access(h3d.impl.InstanceBuffer)
@:access(h3d.Buffer)
class SpriteCompaction {
	static inline var BLOCK_SHIFT = 8;
	static inline var BLOCK_SIZE = 1 << BLOCK_SHIFT;
	static final commandFormat = hxd.BufferFormat.make([{name:"", type:DVec4}, {name:"", type:DFloat}]);

	@:allow(h2d.SpriteBatch) final viewport = new h2d.col.Bounds();

	var shader = new CompactSprites();
	var link:hxsl.ShaderList;
	var output:h3d.Buffer;
	var arguments:h3d.Buffer;
	var commands = new h3d.impl.InstanceBuffer();

	public function new() {
		link = new hxsl.ShaderList(shader);
	}

	public static function supported(engine:h3d.Engine, count:Int) {
		var groups = (count + BLOCK_SIZE - 1) >> BLOCK_SHIFT;
		if( groups > 65535 ) return false;

		var driver = engine.driver;
		if( !driver.hasFeature(ComputeShaders) ) return false;

		#if (hl && bael && gfx_vulkan)
		var vk = Std.downcast(driver, h3d.impl.driver.vulkan.VulkanDriver);
		if( vk != null ) {
			@:privateAccess return vk.capabilities.drawIndirectFirstInstance && vk.capabilities.multiDrawIndirect &&
				groups <= vk.limits.maxComputeWorkGroupCount &&
				(vk.limits.maxDrawIndirectCount < 0 || vk.limits.maxDrawIndirectCount >= groups);
		}
		#end
		#if (hl && bael && gfx_dx12)
		return Std.isOfType(driver, h3d.impl.driver.dx12.DX12Driver);
		#else
		return false;
		#end
	}

	public function dispatch(ctx:h2d.RenderContext, source:h3d.Buffer, size:Int) {
		var groups = (size + BLOCK_SIZE - 1) >> BLOCK_SHIFT;

		if( output == null || output.isDisposed() || arguments.isDisposed() ||
			output.format != source.format || output.vertices < size ) {
			dispose();
			output = new h3d.Buffer(source.vertices, source.format, [ReadWriteBuffer]);
			arguments = new h3d.Buffer((source.vertices + BLOCK_SIZE - 1) >> BLOCK_SHIFT, commandFormat, [ReadWriteBuffer]);
		}

		shader.source = source;
		shader.destination = output;
		shader.arguments = arguments;
		shader.size = size;
		shader.affine = (source.format.stride & 1) != 0;
		shader.stride = source.format.stride;
		shader.viewport.set(viewport.xMin, viewport.yMin, viewport.xMax, viewport.yMax);

		commands.data = arguments.vbuf;
		commands.commandCount = groups;
		return ctx.compactSprites(link, groups);
	}

	public function draw(engine:h3d.Engine, stream:QuadInstances, mode:Int) {
		stream.bind(output);
		stream.drawCommands(engine, mode, commands);
	}

	public function dispose() {
		output?.dispose();
		arguments?.dispose();
		output = null;
		arguments = null;
		commands.data = null;
		shader.source = null;
		shader.destination = null;
		shader.arguments = null;
	}
}

private class CompactSprites extends hxsl.Shader {
	static var SRC = {
		@param var source : StorageBuffer<Float>;
		@param var destination : RWBuffer<Float>;
		@param var arguments : RWBuffer<Int>;
		@param var size : Int;
		@param var viewport : Vec4;
		@const var affine : Bool;
		@param var stride : Int;

		@shared var counts : Array<Int, 64>;
		@shared var totals : Array<Int, 8>;

		function main() {
			setLayout(64, 1, 1);
			var lane = computeVar.localInvocationIndex;
			var block = computeVar.workGroup.x;
			var base = block * 256;
			var first = base + lane * 4;
			var mask = 0;
			var count = 0;

			for( i in 0...4 ) {
				if( first + i < size ) {
					var pos = (first + i) * stride;
					var x = source[pos];
					var y = source[pos + 1];
					var dx = source[pos + 2];
					var dy = source[pos + 3];
					var cx = 0.;
					var cy = 0.;
					if( affine ) {
						cx = source[pos + 12];
						cy = source[pos + 13];
					} else {
						dx = abs(dx);
					}

					if( x + max(dx, 0.) + max(cx, 0.) >= viewport.x &&
						y + max(dy, 0.) + max(cy, 0.) >= viewport.y &&
						x + min(dx, 0.) + min(cx, 0.) <= viewport.z &&
						y + min(dy, 0.) + min(cy, 0.) <= viewport.w ) {
						mask = mask | (1 << i);
						count++;
					}
				}
			}

			// contiguous input ranges keep alpha order independent of wave scheduling
			counts[lane] = count;
			groupMemoryBarrier();
			var section = lane >> 3;
			if( (lane & 7) == 0 ) {
				var sum = 0;
				for( i in 0...8 ) sum += counts[lane + i];
				totals[section] = sum;
			}
			groupMemoryBarrier();

			var offset = base;
			for( i in 0...8 ) {
				if( i < section ) offset += totals[i];
				if( i < (lane & 7) ) offset += counts[section * 8 + i];
			}

			if( lane == 63 ) {
				var cmd = block * 5;
				arguments[cmd] = 6;
				arguments[cmd + 1] = offset + count - base;
				arguments[cmd + 2] = 0;
				arguments[cmd + 3] = 0;
				arguments[cmd + 4] = base;
			}

			for( i in 0...4 ) {
				if( (mask & (1 << i)) != 0 ) {
					for( j in 0...stride )
						destination[offset * stride + j] = source[(first + i) * stride + j];
					offset++;
				}
			}
		}
	};
}
