package h2d.impl;

import hxd.BufferFormat;

@:allow(h2d.RenderContext)
@:allow(h2d.SpriteBatch)
@:allow(h2d.TileGroup)
@:allow(h2d.TileGroup.TileGroupBlock)
@:allow(h2d.impl.BatchDrawState)
@:allow(h3d.impl.MemoryManager)
class QuadInstances {
	#if nipa_measure_instance_uploads
	static var uploadedBytes = 0.;
	#end

	static inline var MIN_BATCH_SIZE = 8;
	static inline var COMPACT = 1;
	static inline var AFFINE = 2;
	static inline var INDEXED = 2;
	static inline var ARRAY = 4;
	static inline var NATIVE_INDEXED = 6;

	static inline function isAffine(mode:Int) return (mode & 1) == 0;
	static inline function isIndexed(mode:Int) return (mode > INDEXED && mode <= ARRAY) || isNativeIndexed(mode);
	static inline function isArray(mode:Int) return mode > ARRAY && mode <= NATIVE_INDEXED;
	static inline function isNativeIndexed(mode:Int) return mode > NATIVE_INDEXED;
	static inline function formatSlot(mode:Int) return (mode > ARRAY ? mode - INDEXED : mode) - 1;

	static final unitFormat = BufferFormat.make([{ name : "position", type : DVec2 }]);
	static final compactFormat = BufferFormat.make([
		{ name : "quadRect", type : DVec4 },
		{ name : "quadUV", type : DVec4 },
		{ name : "quadColor", type : DVec4 },
	]);
	static final affineFormat = BufferFormat.make([
		{ name : "quadRect", type : DVec4 },
		{ name : "quadUV", type : DVec4 },
		{ name : "quadColor", type : DVec4 },
		{ name : "quadBasis", type : DVec3 },
	]);

	static final formats = [compactFormat, affineFormat,
		compactFormat.append("quadTexture", DVec2),
		affineFormat.append("quadTexture", DVec2),
		compactFormat.append("quadNativeTexture", DVec4),
		affineFormat.append("quadNativeTexture", DVec4),
	];
	static final streamFormats = [for( format in formats ) MultiFormat.make([unitFormat, format])];

	var streams : Array<h3d.Buffer> = [null, null, null, null, null, null];
	var streamPositions : Array<Int> = [0, 0, 0, 0, 0, 0];
	var buffers : Array<h3d.Buffer> = [null, null];
	var commands = new h3d.impl.InstanceBuffer();
	var offset = 0;

	#if (hl && bael && gfx_vulkan)
	var mapped : Array<h3d.Buffer> = [null, null, null, null, null, null];
	#end

	function new() {}

	static inline function format(mode:Int) return formats[formatSlot(mode)];

	@:access(h2d.Tile)
	static inline function write(data:hxd.FloatBuffer, pos:Int, mode:Int, t:h2d.Tile, x:Float, y:Float,
			dx:Float, dy:Float, crossX:Float, crossY:Float, r:Float, g:Float, b:Float, a:Float, preserveAppearance = false) {
		var u0 = t.u0, v0 = t.v0, u1 = t.u3, v1 = t.v3;
		if( !isAffine(mode) ) {
			// the sign encodes the atlas orientation after normalizing the rectangle
			if( dx < 0 ) {
				x += dx;
				dx = -dx;
				if( t.rotated ) {
					v0 = t.v3;
					v1 = t.v0;
				} else {
					u0 = t.u3;
					u1 = t.u0;
				}
			}
			if( dy < 0 ) {
				y += dy;
				dy = -dy;
				if( t.rotated ) {
					u0 = t.u3;
					u1 = t.u0;
				} else {
					v0 = t.v3;
					v1 = t.v0;
				}
			}
			if( t.rotated ) dx = -dx;
		}

		#if hl
		final bytes = hl.Bytes.getArray(data.getNative());
		#end
		inline function emit(value:hxd.impl.Float32) {
			#if hl
			bytes.setF32(pos << 2, value);
			pos++;
			#else
			data[pos++] = value;
			#end
		}

		emit(x);
		emit(y);
		emit(dx);
		emit(dy);
		if( preserveAppearance ) {
			pos += 8;
		} else {
			emit(u0);
			emit(v0);
			emit(u1);
			emit(v1);
			emit(r);
			emit(g);
			emit(b);
			emit(a);
		}
		if( isAffine(mode) ) {
			emit(crossX);
			emit(crossY);
			emit(t.rotated ? 1. : 0.);
		}

		return pos;
	}

	static inline function writeHandle(data:hxd.FloatBuffer, pos:Int, mode:Int, handle:haxe.Int64) {
		if( isNativeIndexed(mode) ) {
			// each 16-bit part survives conversion through a float vertex attribute
			data[pos++] = handle.low & 0xFFFF;
			data[pos++] = handle.low >>> 16;
			data[pos++] = handle.high & 0xFFFF;
			data[pos++] = handle.high >>> 16;
		} else {
			data[pos++] = handle.low;
			data[pos++] = handle.high;
		}
		return pos;
	}

	function upload(engine:h3d.Engine, data:hxd.FloatBuffer, count:Int, mode:Int, start = 0) {
		var fmt = format(mode);
		var slot = formatSlot(mode);
		#if nipa_measure_instance_uploads
		uploadedBytes += count * fmt.strideBytes;
		#end

		#if (hl && bael && gfx_vulkan)
		var vulkan = Std.downcast(engine.driver, h3d.impl.driver.vulkan.VulkanDriver);
		if( vulkan != null ) {
			var view = mapped[slot];
			if( view == null ) mapped[slot] = view = new h3d.Buffer(0, fmt, [NoAlloc]);

			var byteOffset = @:privateAccess vulkan.uploadQuadInstances(view, data, start, count);
			bind(view, byteOffset);
			return;
		}
		#end

		var stream = streams[slot];
		var position = streamPositions[slot];
		if( stream == null || stream.isDisposed() || stream.vertices < count ) {
			var capacity = 256;
			while( capacity < count ) capacity <<= 1;
			if( stream != null ) stream.dispose();
			streams[slot] = stream = new h3d.Buffer(capacity, fmt, [Dynamic]);
			position = 0;
		} else if( position + count > stream.vertices ) {
			engine.driver.discardBuffer(stream);
			position = 0;
		}

		stream.uploadFloats(data, start * fmt.stride, count, position);
		streamPositions[slot] = position + count;
		bind(stream, position * fmt.strideBytes);
	}

	function bind(buffer:h3d.Buffer, byteOffset = 0) {
		offset = byteOffset;
		buffers[1] = buffer;
	}

	inline function draw(engine:h3d.Engine, mode:Int, start:Int, count:Int) {
		commands.setCommand(count, 6);
		drawCommands(engine, mode, commands, start);
	}

	function drawCommands(engine:h3d.Engine, mode:Int, args:h3d.impl.InstanceBuffer, start = 0) {
		buffers[0] = @:privateAccess engine.mem.get2DUnitQuad();
		var fmt = streamFormats[formatSlot(mode)];
		engine.renderInstancedStreams(fmt, buffers, engine.mem.getQuadIndexes(4), args,
			offset + start * format(mode).strideBytes);
	}

	static function uploadLimit(engine:h3d.Engine, count:Int) {
		#if (!macro && (gfx_opengl || (!gfx_vulkan && !gfx_dx11 && !gfx_dx12 && !gfx_metal)))
		// bound large GL updates so the driver can consume each chunk as it is uploaded
		if( count > 262144 && Std.isOfType(engine.driver, h3d.impl.driver.opengl.OpenGLDriver) )
			return 65536;
		#end
		return count;
	}

	function dispose() {
		for( stream in streams ) if( stream != null ) stream.dispose();
	}
}
