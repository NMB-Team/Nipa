package h2d.impl;

import h3d.Indexes;
import h3d.Buffer;

/**
	Automates buffer segmentation when rendering 2D geometry with multiple unique textures.

	Compatible instanced quads can share a draw across texture changes. Other geometry is drawn in consecutive texture runs.

	Depending on geometry type, vertex count should be in groups of 4 vertices per quad or 3 indices per triangle.
**/
class BatchDrawState {

	/**
		Current active texture of the BatchDrawState.
		Represents the most recent texture that was set with `setTile` or `setTexture`.
		Always null after state initialization or after `clear` call.
	**/
	public var currentTexture(get, never) : h3d.mat.Texture;
	/**
		A total amount of vertices added to the BatchDrawState.
	**/
	public var totalCount(default, null) : Int;

	var head : StateEntry;
	var tail : StateEntry;
	var indexedBuffer:Buffer;
	var indexedDirty = true;
	var indexedDirtySlots:Array<Int> = [];
	var indexedDirtyBreaks = 0;
	var indexedUploadRanges:Array<Int> = [];
	var packedMode = 0;
	var arrayTexture:h3d.mat.TextureArray;
	var arrayTextureBytes = 0.;
	var arrayTextures:Array<h3d.mat.Texture> = [];
	var arrayRevisions:Array<Float> = [];
	var arrayLayers:Map<h3d.mat.Texture, Int> = [];
	var indexedTextures:Array<h3d.mat.Texture>;
	var indexedHandles:Array<h3d.mat.TextureHandle> = [];
	var indexedHandleMap:Map<h3d.mat.Texture, h3d.mat.TextureHandle> = [];

	/**
		Create a new BatchDrawState instance.
	**/
	public function new() {
		this.head = this.tail = new StateEntry(null);
		this.totalCount = 0;
	}

	/**
		Switches currently active texture to one in the given `tile` if it differs and splits the render state.
		@param tile A Tile containing a texture that should be used for the next set of vertices. Does nothing if `null`.
	**/
	public inline function setTile( tile : h2d.Tile ) {
		if ( tile != null ) setTexture(tile.getTexture());
	}

	/**
		Switches currently active texture to the given `texture` if it differs and splits the render state.
		@param texture The texture that should be used for the next set of vertices. Does nothing if `null`.
	**/
	public function setTexture( texture : h3d.mat.Texture ) {
		if ( texture != null ) {
			if ( tail.texture == null ) tail.texture = texture;
			else if ( tail.texture != texture ) {
				var cur = tail;
				if ( cur.count == 0 ) cur.set(texture);
				else if ( cur.next == null ) cur.next = tail = new StateEntry(texture);
				else tail = cur.next.set(texture);
			}
		}
	}

	/**
		Add vertices to the state using currently active texture.
		Should be called when rendering buffers add more data in order to properly render the geometry.
		@param count The amount of vertices to add.
	**/
	public inline function add( count : Int ) {
		tail.count += count;
		totalCount += count;
		indexedDirty = true;
		indexedTextures = null;
	}

	/**
		Resets the BatchDrawState by removing all texture references and zeroing vertex counter.
	**/
	public function clear() {
		var state = head;
		do {
			state.texture = null;
			state = state.next;
		} while ( state != null );
		tail = head;
		tail.count = 0;
		totalCount = 0;
		indexedTextures = null;
		indexedDirty = true;
		indexedHandles.resize(0);
		indexedHandleMap.clear();
	}

	/**
		Renders given buffer as a set of quads. Buffer data should be in groups of 4 vertices per quad.
		@param ctx The render context which performs the rendering. Rendering object should call `h2d.RenderContext.beginDrawBatchState` before calling `drawQuads`.
		@param buffer The quad buffer used to render the state.
		@param offset An optional starting offset of the buffer to render in triangles (2 per quad).
		@param length An optional maximum limit of triangles to render.

		When `offset` and `length` are not provided or are default values, slightly faster rendering routine is used.
	**/
	public function drawQuads( ctx : RenderContext, buffer : Buffer, offset = 0, length = -1 ) {
		var state = head;
		var last = tail.next;
		var engine = ctx.engine;
		var stateLen : Int;
		inline function toQuads( count : Int ) return count >> 1;

		if ( offset == 0 && length == -1 ) {
			// Skip extra logic when not restraining rendering
			do {
				ctx.swapTexture(state.texture);
				stateLen = toQuads(state.count);
				engine.renderQuadBuffer(buffer, offset, stateLen);
				offset += stateLen;
				state = state.next;
			} while ( state != last );
		} else {
			var end = length < 0 ? toQuads(totalCount) : offset + length;
			var cursor = 0;
			while( state != last && cursor < end ) {
				var next = cursor + toQuads(state.count);
				var startTri = hxd.Math.imax(offset, cursor);
				var endTri = hxd.Math.imin(end, next);
				if( endTri > startTri ) {
					ctx.swapTexture(state.texture);
					engine.renderQuadBuffer(buffer, startTri, endTri - startTri);
				}

				cursor = next;
				state = state.next;
			}
		}
	}

	/**
		Renders given indices as a set of triangles. Index data should be in groups of 3 vertices per quad.
		@param ctx The render context which performs the rendering. Rendering object should call `h2d.RenderContext.beginDrawBatchState` before calling `drawQuads`.
		@param buffer The vertex buffer used to render the state.
		@param indices Vertex indices used to render the state.
		@param offset An optional starting offset of the buffer to render in triangles.
		@param length An optional maximum limit of triangles to render.

		When `offset` and `length` are not provided or are default values, slightly faster rendering routine is used.
	**/
	public function drawIndexed( ctx : RenderContext, buffer : Buffer, indices : Indexes, offset : Int = 0, length : Int = -1 ) {
		var state = head;
		var last = tail.next;
		var engine = ctx.engine;
		var stateLen : Int;
		inline function toTris( count : Int ) return Std.int(count / 3);

		if ( offset == 0 && length == -1 ) {
			// Skip extra logic when not restraining rendering
			do {
				ctx.swapTexture(state.texture);
				stateLen = toTris(state.count);
				engine.renderIndexed(buffer, indices, offset, stateLen);
				offset += stateLen;
				state = state.next;
			} while ( state != last );
		} else {
			if ( length == -1 ) length = toTris(totalCount);
			var caret = 0;
			do {
				stateLen = toTris(state.count);
				if ( caret + stateLen >= offset ) {
					var stateMin = offset >= caret ? offset : caret;
					var stateLen = length > stateLen ? stateLen : length;
					ctx.swapTexture(state.texture);
					engine.renderIndexed(buffer, indices, stateMin, stateLen);
					length -= stateLen;
					if ( length == 0 ) break;
				}
				caret += stateLen;
				state = state.next;
			} while ( state != last );
		}
	}


	@:allow(h2d.SpriteBatch)
	function drawInstanceRuns(ctx:RenderContext, stream:QuadInstances, mode:Int, selected:Array<Int>, ends:Array<Int>) {
		var state = head;
		var last = tail.next;
		var from = 0;
		var run = 0;
		var stateEnd = 0;

		while( state != last ) {
			stateEnd += state.count >> 2;
			if( from < stateEnd ) {
				ctx.swapTexture(state.texture);
				while( from < stateEnd ) {
					var to = hxd.Math.imin(stateEnd, ends[run]);
					stream.draw(ctx.engine, mode, selected[from], to - from);
					from = to;
					if( from == ends[run] ) run++;
				}
			}

			state = state.next;
		}
	}

	@:allow(h2d.SpriteBatch)
	@:allow(h2d.TileGroup)
	function drawInstances(ctx:RenderContext, stream:QuadInstances, mode:Int, ?data:hxd.FloatBuffer, start = 0, end = -1) {
		var cursor = 0;
		var state = head;
		var last = tail.next;
		if( end < 0 ) end = totalCount >> 2;

		var limit = data == null ? end : QuadInstances.uploadLimit(ctx.engine, end);
		var uploadStart = 0;
		var uploadEnd = end;
		if( data != null ) {
			uploadEnd = limit;
			stream.upload(ctx.engine, data, uploadEnd, mode);
		}

		while( state != last && cursor < end ) {
			var next = cursor + (state.count >> 2);
			var from = hxd.Math.imax(start, cursor);
			var to = hxd.Math.imin(end, next);
			if( from < to ) {
				ctx.swapTexture(state.texture);
				while( from < to ) {
					if( from == uploadEnd ) {
						uploadStart = uploadEnd;
						uploadEnd = hxd.Math.imin(end, uploadStart + limit);
						stream.upload(ctx.engine, data, uploadEnd - uploadStart, mode, uploadStart);
					}

					var length = hxd.Math.imin(to, uploadEnd) - from;
					stream.draw(ctx.engine, mode, from - uploadStart, length);
					from += length;
				}
			}

			cursor = next;
			state = state.next;
		}
	}

	@:allow(h2d.SpriteBatch)
	@:allow(h2d.TileGroup)
	@:allow(h2d.TileGroup.TileGroupBlock)
	function disposeIndexed() {
		releaseTextureArray();
		arrayTextures.resize(0);
		arrayRevisions.resize(0);
		arrayLayers.clear();

		if( indexedBuffer != null ) indexedBuffer.dispose();
		indexedBuffer = null;
		indexedDirtySlots.resize(0);
		indexedHandles.resize(0);
		indexedHandleMap.clear();
	}

	@:allow(h2d.SpriteBatch)
	inline function invalidateIndexedSlot(slot:Int, hasTexture:Bool) {
		if( indexedBuffer != null && !indexedDirty ) {
			final pending = indexedDirtySlots.length;
			if( pending == 0 )
				indexedDirtyBreaks = 0;
			else if( slot != indexedDirtySlots[pending - 1] + 1 )
				indexedDirtyBreaks++;

			// limit fragmented transfers while allowing large sequential edits
			if( !hasTexture || indexedDirtyBreaks >= 1024 || pending >= (indexedBuffer.vertices >> 2) )
				indexedDirty = true;
			else
				indexedDirtySlots.push(slot);
		}
	}

	@:allow(h2d.SpriteBatch)
	@:allow(h2d.TileGroup.TileGroupBlock)
	@:access(h2d.SpriteBatch.BatchElement)
	function drawTexturedInstances(ctx:RenderContext, obj:Drawable, mode:Int,
			records:hxd.FloatBuffer, selected:Array<Int>, start:Int, end:Int, ?elements:Array<h2d.SpriteBatch.BatchElement>,
			?compaction:SpriteCompaction):Int {
		if( head == tail ) {
			if( indexedBuffer != null ) disposeIndexed();
			return 0;
		}
		var bindless = ctx.supportsIndexedTextures();
		if( indexedTextures == null ) {
			final limit = bindless ? 0x7FFFFFFF : ctx.engine.driver.textureArrayBatchLimit();
			indexedTextures = [];
			arrayLayers.clear();
			final seen:Map<h3d.mat.Texture, Bool> = [];
			var entry = head;
			while( entry != tail.next ) {
				final texture = entry.texture;
				if( texture == null ) {
					indexedTextures = null;
					return 0;
				}
				if( !seen.exists(texture) ) {
					seen.set(texture, true);
					indexedTextures.push(texture);
					if( indexedTextures.length > limit ) {
						indexedTextures.resize(0);
						break;
					}
				}

				entry = entry.next;
			}
		}

		indexedHandles.resize(0);
		if( bindless ) {
			for( texture in indexedTextures ) {
				final handle = ctx.indexedTextureHandle(obj, texture);
				if( handle == null ) {
					bindless = false;
					break;
				}
				if( indexedHandleMap.get(texture) != handle ) {
					indexedDirty = true;
					indexedHandleMap.set(texture, handle);
				}

				indexedHandles.push(handle);
			}
		}

		if( !bindless && !prepareTextureArray(ctx.engine) ) {
			disposeIndexed();
			return 0;
		}

		final textureMode = !bindless ? QuadInstances.ARRAY
			: ctx.engine.driver.usesNativeIndexed2DHandles() ? QuadInstances.NATIVE_INDEXED : QuadInstances.INDEXED;
		final indexedMode = mode + textureMode;
		final format = QuadInstances.format(indexedMode);
		final rebuild = indexedDirty || packedMode != indexedMode || indexedBuffer == null || indexedBuffer.isDisposed() ||
			indexedBuffer.format != format || (indexedDirtySlots.length != 0 && selected != null);
		if( rebuild ) {
			final count = totalCount >> 2;
			final fromStride = QuadInstances.format(mode).stride;
			final data = @:privateAccess ctx.instanceScratch;
			data.grow(count * format.stride);
			#if hl
			final sourceBytes = hl.Bytes.getArray(records.getNative());
			final destBytes = hl.Bytes.getArray(data.getNative());
			#end
			var entry = head;
			var index = 0;
			var dest = 0;
			while( entry != tail.next ) {
				final handle = bindless ? indexedHandleMap.get(entry.texture).handle : haxe.Int64.ofInt(arrayLayers.get(entry.texture));
				final limit = index + (entry.count >> 2);
				while( index < limit ) {
					final from = (selected == null ? index : selected[index]) * fromStride;
					#if hl
					destBytes.blit(dest << 2, sourceBytes, from << 2, fromStride << 2);
					#else
					for( field in 0...fromStride ) data[dest + field] = records[from + field];
					#end
					dest += fromStride;
					dest = QuadInstances.writeHandle(data, dest, indexedMode, handle);
					index++;
				}

				entry = entry.next;
			}

			if( indexedBuffer == null || indexedBuffer.isDisposed() || indexedBuffer.format != format || indexedBuffer.vertices < count ) {
				if( indexedBuffer != null ) indexedBuffer.dispose();
				indexedBuffer = new Buffer(count, format, [Dynamic]);
			} else {
				ctx.engine.driver.discardBuffer(indexedBuffer);
			}
			indexedBuffer.uploadFloats(data, 0, count);
			#if nipa_measure_instance_uploads
			QuadInstances.uploadedBytes += count * format.strideBytes;
			#end
			indexedDirty = false;
			packedMode = indexedMode;
			indexedDirtySlots.resize(0);
		} else if( indexedDirtySlots.length != 0 ) {
			uploadChangedInstances(ctx, indexedMode, mode, records, elements);
		}

		if( compaction != null && !compaction.dispatch(ctx, indexedBuffer, end) )
			return 0;

		@:privateAccess ctx.prepareBatch(obj, indexedMode, false);
		if( bindless ) {
			ctx.beforeDraw();
			ctx.engine.driver.selectIndexed2DHandles(indexedHandles);
		} else {
			ctx.swapTexture(arrayTexture);
		}
		final stream = @:privateAccess ctx.quadInstances;
		if( compaction == null ) {
			stream.bind(indexedBuffer);
			stream.draw(ctx.engine, indexedMode, start, end - start);
		} else {
			compaction.draw(ctx.engine, stream, indexedMode);
		}
		return indexedMode;
	}

	@:access(h2d.SpriteBatch.BatchElement)
	function uploadChangedInstances(ctx:RenderContext, indexedMode:Int, mode:Int, records:hxd.FloatBuffer,
			elements:Array<h2d.SpriteBatch.BatchElement>) {
		final data = @:privateAccess ctx.instanceScratch;
		final fromStride = QuadInstances.format(mode).stride;
		final stride = QuadInstances.format(indexedMode).stride;
		final bindless = QuadInstances.isIndexed(indexedMode);
		if( indexedDirtyBreaks != 0 ) indexedDirtySlots.sort((a, b) -> a - b);
		data.grow((indexedDirtySlots[indexedDirtySlots.length - 1] + 1) * stride);
		indexedUploadRanges.resize(0);

		var start = indexedDirtySlots[0];
		var end = start;
		for( slot in indexedDirtySlots ) {
			if( slot < end ) continue;
			if( slot != end ) {
				indexedUploadRanges.push(start);
				indexedUploadRanges.push(end);
				start = slot;
			}

			final source = slot * fromStride;
			final dest = slot * stride;
			for( field in 0...fromStride ) data[dest + field] = records[source + field];

			final texture = elements[slot].t.getTexture();
			final handle = bindless ? indexedHandleMap.get(texture).handle : haxe.Int64.ofInt(arrayLayers.get(texture));
			QuadInstances.writeHandle(data, dest + fromStride, indexedMode, handle);
			end = slot + 1;
		}
		indexedUploadRanges.push(start);
		indexedUploadRanges.push(end);

		#if (hl && bael && gfx_vulkan)
		final vulkan = Std.downcast(ctx.engine.driver, h3d.impl.driver.vulkan.VulkanDriver);
		if( vulkan != null && indexedUploadRanges.length > 2 ) {
			@:privateAccess vulkan.uploadQuadInstanceRanges(indexedBuffer, data, indexedUploadRanges);
			#if nipa_measure_instance_uploads
			for( i in 0...(indexedUploadRanges.length >> 1) )
				QuadInstances.uploadedBytes += (indexedUploadRanges[(i << 1) + 1] - indexedUploadRanges[i << 1]) * stride * 4;
			#end
			indexedDirtySlots.resize(0);
			return;
		}
		#end

		for( i in 0...(indexedUploadRanges.length >> 1) ) {
			final start = indexedUploadRanges[i << 1];
			final length = indexedUploadRanges[(i << 1) + 1] - start;
			indexedBuffer.uploadFloats(data, start * stride, length, start);
			#if nipa_measure_instance_uploads
			QuadInstances.uploadedBytes += length * stride * 4;
			#end
		}
		indexedDirtySlots.resize(0);
	}

	@:access(h3d.mat.Texture)
	function releaseTextureArray() {
		if( arrayTexture == null ) return;
		arrayTexture.mem.textureArrayBatchBytes -= arrayTextureBytes;
		arrayTexture.dispose();
		arrayTexture = null;
		arrayTextureBytes = 0.;
	}

	@:access(h3d.mat.Texture)
	function prepareTextureArray(engine:h3d.Engine):Bool {
		final driver = engine.driver;
		final count = indexedTextures.length;
		if( count < 2 || count > driver.textureArrayBatchLimit() ) return false;

		final first = indexedTextures[0];
		final width = first.width;
		final height = first.height;
		final levels = first.mipLevels;
		final format = first.format;
		if( !driver.supportsArrayBatchFormat(format) ) return false;

		// only mirror textures whose entire mip chain can be copied without conversion
		final samplerBits = first.bits & ~(h3d.mat.Texture.filter_mask | h3d.mat.Texture.wrap_mask);
		for( texture in indexedTextures ) {
			if( texture.t == null || texture.width != width || texture.height != height || texture.format != format ||
				texture.customMipLevels > 0 || texture.mipLevels != levels || texture.residentMip != 0 ||
				texture.startingMip != 0 || texture.slice != 0 || !texture.flags.has(WasCleared) ||
				texture.flags.has(Target) || texture.flags.has(Writable) || texture.flags.has(Dynamic) ||
				texture.flags.has(Loading) || texture.flags.has(Streamed) || texture.flags.has(Cube) ||
				texture.flags.has(IsArray) || texture.flags.has(Is3D) ||
				(texture.bits & ~(h3d.mat.Texture.filter_mask | h3d.mat.Texture.wrap_mask)) != samplerBits )
				return false;
			texture.lastFrame = hxd.Timer.frameCount;
		}

		if( arrayTexture == null || arrayTexture.isDisposed() || arrayTexture.width != width ||
			arrayTexture.height != height || arrayTexture.format != format || arrayTexture.mipLevels != levels ||
			arrayTexture.layerCount < count ) {
			var bytes = 0.;
			for( mip in 0...levels )
				bytes += hxd.Math.imax(1, width >> mip) * 1. * hxd.Math.imax(1, height >> mip) * 4 * count;
			if( bytes > 32 * 1024 * 1024 || engine.mem.textureArrayBatchBytes - arrayTextureBytes + bytes > 128 * 1024 * 1024 )
				return false;

			releaseTextureArray();
			final flags:Array<h3d.mat.Data.TextureFlags> = levels > 1 ? [MipMapped, ManualMipMapGen] : [];
			arrayTexture = new h3d.mat.TextureArray(width, height, count, flags, format);
			arrayTextureBytes = bytes;
			engine.mem.textureArrayBatchBytes += bytes;
			arrayTextures.resize(0);
			arrayRevisions.resize(0);
		}

		arrayTexture.loadBits(samplerBits);
		for( layer in 0...count ) {
			final texture = indexedTextures[layer];
			if( arrayTextures[layer] != texture || arrayRevisions[layer] != texture.arrayBatchRevision ) {
				driver.copyTextureToArrayLayer(texture, arrayTexture, layer);
				arrayTextures[layer] = texture;
				arrayRevisions[layer] = texture.arrayBatchRevision;
			}
			if( arrayLayers.get(texture) != layer ) arrayLayers.set(texture, layer);
		}
		arrayTextures.resize(count);
		arrayRevisions.resize(count);

		return true;
	}

	inline function get_currentTexture() return tail.texture;

}

private class StateEntry {

	/**
		Texture associated with draw state instance.
	**/
	public var texture : h3d.mat.Texture;
	/**
		A size of batch state.
	**/
	public var count : Int;


	public var next:StateEntry;

	public function new( texture : h3d.mat.Texture ) {
		this.texture = texture;
		this.count = 0;
	}

	public function set( texture : h3d.mat.Texture ) : StateEntry {
		this.texture = texture;
		this.count = 0;
		return this;
	}

}