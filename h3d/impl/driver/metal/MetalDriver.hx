package h3d.impl.driver.metal;

#if (hl && bael && gfx_metal)

import h3d.impl.driver.Driver;
import h3d.impl.driver.Feature;
import h3d.impl.driver.GPUBuffer;
import h3d.impl.driver.RenderFlag;
import h3d.impl.driver.Texture;
import bael.metal.MetalNative;
import bael.metal.MetalNative.MetalHandle;

// Metal-specific helper classes following DirectX pattern
private class MetalShaderContext {
	public var shader : MetalHandle; // id<MTLFunction>
	public var globalsSize : Int;
	public var paramsSize : Int;
	public var texturesCount : Int;
	public var computeLayout:Array<Int>;
	public var bufferCount : Int;
	public var globals : hl.Bytes;
	public var params : hl.Bytes;
	public final globalsCache = new h3d.impl.driver.ShaderParamCache();
	public final paramsCache = new h3d.impl.driver.ShaderParamCache();
	public var globalsDirty = true;
	public var paramsDirty = true;
	public var texturesTypes : Array<hxsl.Ast.Type>;
	public var bufferTypes : Array<hxsl.Ast.BufferKind>; // Types of each buffer (Uniform, Storage, RW)
	#if debug
	public var debugSource : String;
	#end

	public function new(shader) {
		this.shader = shader;
		this.bufferTypes = [];
	}
}

private class CompiledMetalShader {
	public var id : Int; // RuntimeShader id for debugging
	public var vertex : MetalShaderContext;
	public var fragment : MetalShaderContext;
	public var format : hxd.BufferFormat;


	// Cache of pipeline states per buffer format stride
	public var pipelineCache : Map<Int, Map<Int, Map<Int, Map<Int, MetalHandle>>>>; // layout -> vertex format -> blending

	public function new() {
		pipelineCache = new Map();
	}
}


private typedef IndexedMetalTexture = {
	var texture:MetalHandle;
	var sampler:MetalHandle;
	var version:haxe.Int64;
	var encoder:Int;
}

class MetalDriver extends Driver {

	var window : hxd.Window;
	var initialized = false;
	final profileDetailed = Sys.getEnv("BAEL_METAL_PROFILE_DETAIL") != null;
	var profileSampling = false;

	// State management following established pattern
	var currentShader : CompiledMetalShader;
	var vertexBuffer:h3d.Buffer;
	var vertexBuffers:Array<h3d.Buffer>;
	var multiFormat:hxd.BufferFormat.MultiFormat;
	var currentCommandBuffer : MetalHandle;
	var currentRenderEncoder(default, set) : MetalHandle;
	var renderLayout:Int;
	var boundPipeline:MetalHandle;
	var boundConstantsShader:CompiledMetalShader;
	var boundMaterialBits = 0;
	var rightHandedCamera = false;
	var boundRightHandedWinding = false;
	var colorMask = 15;
	var cullAll = false;
	var defaultMaterialBound = false;
	final deferredMaterial = new h3d.mat.Pass("default");
	final deferredStencil = new h3d.mat.Stencil();
	var materialDeferred = false;
	var boundTextures:Array<MetalHandle> = [];
	var boundSamplers:Array<MetalHandle> = [];
	var vertexStreamOffset:Int;
	var boundStreamOffsets:Array<Int> = [];
	var boundVertexStreams:Array<MetalHandle> = [];

	function set_currentRenderEncoder(encoder:MetalHandle):MetalHandle {
		boundPipeline = null;
		boundConstantsShader = null;
		defaultMaterialBound = false;
		materialDeferred = true;
		boundRightHandedWinding = false;
		appliedScissorX = appliedScissorY = 0;
		appliedScissorWidth = appliedScissorHeight = -1;
		boundTextures.resize(0);
		boundSamplers.resize(0);
		boundVertexStreams.resize(0);
		boundStreamOffsets.resize(0);
		renderLayout = encoder == null ? 0 : MetalNative.render_layout_id();
		return currentRenderEncoder = encoder;
	}
	final initializedSubresources = new haxe.ds.ObjectMap<h3d.mat.Texture, Array<Bool>>();
	var currentTargets : Array<h3d.mat.Texture> = [];
	var targetPending = false;
	var appliedScissorX = 0;
	var appliedScissorY = 0;
	var appliedScissorWidth = -1;
	var appliedScissorHeight = -1;
	var scissorX = 0;
	var scissorY = 0;
	var scissorWidth = -1;
	var scissorHeight = -1;
	var currentTargetLayer : Int = 0;  // Current cube face / array slice for render target
	var currentDepthBinding:h3d.Engine.DepthBinding = ReadWrite;
	var currentTargetMipLevel : Int = 0;  // Current mip level for render target
	var frame : Int;
	var renderedToBackbuffer : Bool = false;  // Track if we got a drawable for backbuffer
	var offscreen = false;
	var drawableAttempted = false;
	final initialClearColor = new h3d.Vector4();
	var hasInitialClearColor = false;
	var initialClearDepth:Float;
	var initialClearStencil:Int;
	var vsync:Null<Bool>;
	var backbufferRenderPassCreated : Bool = false;  // Track if begin_render_pass was called this frame

	// Shader compilation and caching following DirectX pattern
	var shaders : Map<Int, CompiledMetalShader>;
	var shaderCompiler : hxsl.MetalOut;
	var currentRuntimeShader : hxsl.RuntimeShader;  // Keep reference to current runtime shader

	// Compute shader support
	var pendingComputeTextures : Array<h3d.mat.Texture> = [];
	var pendingComputeBuffers : Array<h3d.Buffer> = [];

	// Sampler state cache (similar to DirectX driver)
	var samplerStates : Map<Int, MetalHandle>;  // bits -> MTLSamplerState
	var indexed2DSupported = false;
	var textureArgumentTable:MetalHandle;
	var textureArgumentEncoder:MetalHandle;
	var textureArgumentEncoderId = 0;
	var indexed2DVersion:haxe.Int64 = 0;
	var indexed2DSamplers:Map<Int, Int> = [];
	var indexed2DSlots:Array<IndexedMetalTexture> = [];
	var indexed2DFree:Array<Int> = [];
	var indexed2DHandles:Map<h3d.mat.Texture, Map<Int, h3d.mat.TextureHandle>> = [];
	var indexed2DPending:Array<Int> = [];
	var indexed2DPendingTextures:Array<MetalHandle> = [];

	// Dummy white texture for shaders that expect a texture but don't use one
	var dummyWhiteTexture : MetalHandle = null;

	// Track if textures were bound in uploadShaderBuffers
	var texturesBound : Bool = false;

	// Current blend mode from selectMaterial (used when creating pipeline in draw)
	var currentBlendSrc : Int = 2;      // SrcAlpha
	var currentBlendDst : Int = 6;      // OneMinusSrcAlpha
	var currentBlendAlphaSrc : Int = 2; // SrcAlpha
	var currentBlendAlphaDst : Int = 6; // OneMinusSrcAlpha
	var currentBlendOp = 0;
	var currentBlendAlphaOp = 0;

	var defStencil : h3d.mat.Stencil;

	public function new() {
		shaders = new Map();
		shaderCompiler = new hxsl.MetalOut();
		samplerStates = new Map();
		defStencil = new h3d.mat.Stencil();  // Default: Always pass, Keep operations

		// Initialize Metal context - init() now returns void, so we check device availability instead
		MetalNative.init();

		if (!MetalNative.is_initialized()) {
			throw "Metal device not available";
		}

		indexed2DSupported = MetalNative.supports_texture_arguments();

		// Create 1x1 white texture for solid color rendering
		createDummyWhiteTexture();

		initialized = true;
	}

	function createDummyWhiteTexture() {
		// Create a 1x1 white texture (RGBA8 format)
		dummyWhiteTexture = MetalNative.create_texture(1, 1, 0, 1, false, false, 1);  // format=0 (RGBA8), usage=1 (shader read), no mipmaps, not cube, 1 layer
		if (dummyWhiteTexture != null) {
			// Upload white pixel data (255, 255, 255, 255)
			var whitePixel = new hl.Bytes(4);
			whitePixel[0] = 0xFF;  // R
			whitePixel[1] = 0xFF;  // G
			whitePixel[2] = 0xFF;  // B
			whitePixel[3] = 0xFF;  // A
			MetalNative.upload_texture_data(dummyWhiteTexture, whitePixel, 1, 1, 0, 0);  // level=0, slice=0
		}
	}

	override function getDriverName(details:Bool) {
		return "Metal" + (details ? " (Apple Metal API)" : "");
	}

	override function getRendererName(includeHardwareVersion:Bool = true):String {
		return @:privateAccess String.fromUTF8(MetalNative.device_name());
	}

	override function init(onCreate:Bool -> Void, forceSoftware = false) {
		window = hxd.Window.getInstance();

		if (!MetalNative.setup_window(window.platformWindow.nativeHandle)) {
			dispose();
			throw "Failed to set up Metal on the SDL window";
		}

		onCreate(false);
	}

	override function dispose() {
		if (!initialized) return;

		end();
		for (shader in shaders) {
			for (stage in [shader.vertex, shader.fragment]) {
				if (stage == null) continue;
				MetalNative.dispose_pipeline(stage.shader);
			}
			for (formats in shader.pipelineCache)
				for (blends in formats)
					for (masks in blends)
						for (pipeline in masks)
							MetalNative.dispose_pipeline(pipeline);
		}
		shaders.clear();
		for (sampler in samplerStates)
			MetalNative.dispose_sampler(sampler);
		samplerStates.clear();
		MetalNative.dispose_texture(dummyWhiteTexture);
		dummyWhiteTexture = null;

		MetalNative.shutdown();
		initialized = false;
	}

	override function isDisposed() {
		return !initialized;
	}

	override function begin(frame:Int) {
		beginCommands(frame, false);
		var synced = window.presentMode != Immediate;
		if (synced != vsync) {
			MetalNative.set_vsync(synced);
			vsync = synced;
		}
	}

	override function beginOffscreen(frame:Int) {
		beginCommands(frame, true);
	}

	function beginCommands(frame:Int, offscreen:Bool) {
		this.frame = frame;
		this.offscreen = offscreen;
		texturesBound = false;
		renderedToBackbuffer = false;
		backbufferRenderPassCreated = false;
		drawableAttempted = false;
		hasInitialClearColor = false;
		initialClearDepth = 1;
		initialClearStencil = 0;
		currentTargets = [];
		targetPending = false;
		resetScissor();
		currentDepthBinding = ReadWrite;
		if (currentCommandBuffer == null)
			currentCommandBuffer = MetalNative.create_command_buffer();
		profileSampling = profileDetailed && MetalNative.profile_sampling();
	}

	function openBackbuffer(?color:h3d.Vector4, ?depth:Float, ?stencil:Int) {
		if (offscreen || currentCommandBuffer == null || (drawableAttempted && !backbufferRenderPassCreated)) return;
		var first = !backbufferRenderPassCreated;
		drawableAttempted = true;
		if (first) {
			if (!hasInitialClearColor) {
				var background = h3d.Engine.getCurrent().backgroundColor;
				initialClearColor.setColor(background == null ? 0 : background);
			}
			color = initialClearColor;
			depth = initialClearDepth;
			stencil = initialClearStencil;
		}
		currentRenderEncoder = MetalNative.begin_render_pass(currentCommandBuffer, color != null,
			color == null ? 0 : color.r, color == null ? 0 : color.g,
			color == null ? 0 : color.b, color == null ? 0 : color.a,
			depth == null ? -1 : depth, stencil == null ? -1 : stencil & 255);
		if (currentRenderEncoder != null) {
			backbufferRenderPassCreated = true;
			renderedToBackbuffer = true;
			applyScissor();
		}
	}

	function closeEncoder(discardDepth = false) {
		textureArgumentEncoder = null;
		if (currentRenderEncoder != null) {
			MetalNative.end_encoding(currentRenderEncoder, discardDepth);
			currentRenderEncoder = null;
		}
	}

	function resetScissor() {
		scissorX = scissorY = 0;
		scissorWidth = scissorHeight = -1;
	}

	function applyScissor() {
		if (appliedScissorX == scissorX && appliedScissorY == scissorY &&
			appliedScissorWidth == scissorWidth && appliedScissorHeight == scissorHeight) return;
		MetalNative.set_scissor_rect(currentRenderEncoder, scissorX, scissorY, scissorWidth, scissorHeight);
		appliedScissorX = scissorX;
		appliedScissorY = scissorY;
		appliedScissorWidth = scissorWidth;
		appliedScissorHeight = scissorHeight;
	}

	function ensureRenderTarget():Bool {
		if (targetPending)
			openRenderTarget();
		else if (currentRenderEncoder == null && currentTargets.length == 0)
			openBackbuffer();
		return currentRenderEncoder != null;
	}

	function finishPendingTarget() {
		if (!targetPending) return;
		// Restoring an initialized color target without drawing does not require
		// a load/store pass. Keep implicit first clears and depth/MRT semantics.
		if (currentTargets.length == 1 && currentDepthBinding != DepthOnly) {
			var tex = currentTargets[0];
			if (tex.t != null && (currentDepthBinding == NotBound || tex.depthBuffer == null) &&
				hasTextureContent(tex, currentTargetLayer, currentTargetMipLevel)) {
				targetPending = false;
				return;
			}
		}
		openRenderTarget();
	}

	function openRenderTarget(?color:h3d.Vector4, ?depth:Float, ?stencil:Int) {
		if (currentDepthBinding == DepthOnly)
			reopenDepth(currentTargets[0], depth, stencil);
		else if (currentTargets.length == 1)
			openTextureTarget(currentTargets[0], color, depth, stencil);
		else
			openMultipleTargets(color, depth, stencil);
		targetPending = false;
	}

	override function end() {
		finishPendingTarget();
		if (!offscreen && !renderedToBackbuffer) {
			closeEncoder();
			resetScissor();
			openBackbuffer();
			closeEncoder(true);
		} else {
			closeEncoder(currentTargets.length == 0 && renderedToBackbuffer);
		}
		if (currentCommandBuffer == null) return;
		if (!offscreen && renderedToBackbuffer)
			MetalNative.commit_command_buffer(currentCommandBuffer);
		else
			MetalNative.commit_offscreen(currentCommandBuffer, false);
		currentCommandBuffer = null;
		renderedToBackbuffer = false;
		textureArgumentTable = null;
		for (index in indexed2DPending) {
			indexed2DSlots[index] = null;
			indexed2DFree.push(index);
		}
		indexed2DPending.resize(0);

		for (texture in indexed2DPendingTextures)
			MetalNative.dispose_texture(texture);
		indexed2DPendingTextures.resize(0);
	}

	override function clear(?color:h3d.Vector4, ?depth:Float, ?stencil:Int) {
		if (color == null && depth == null && stencil == null) return;
		if (currentTargets.length == 0) {
			if (offscreen) return;
			if (!backbufferRenderPassCreated) {
				if (color != null) {
					initialClearColor.load(color);
					hasInitialClearColor = true;
				}
				if (depth != null) initialClearDepth = depth;
				if (stencil != null) initialClearStencil = stencil;
			} else {
				closeEncoder();
				openBackbuffer(color, depth, stencil);
			}
			return;
		}
		if (!targetPending && currentRenderEncoder == null) return;
		closeEncoder();
		openRenderTarget(color, depth, stencil);
	}

	// Buffer management
	override function allocBuffer(b:h3d.Buffer):GPUBuffer {
		var size = b.vertices * b.format.strideBytes;
		var usage = getMetalBufferUsage(b);

		var metalBuffer:MetalHandle = MetalNative.create_buffer(size, usage);
		if (metalBuffer == null) {
			throw "Failed to allocate Metal buffer of size " + size;
		}

		// Return the native buffer handle (vdynamic* pointer treated as opaque handle)
		return metalBuffer;
	}

	override function discardBuffer(b:h3d.Buffer) {
		disposeBuffer(b);
	}

	override function disposeBuffer(b:h3d.Buffer) {
		if (b.vbuf != null) {
			MetalNative.dispose_buffer(b.vbuf);
			b.vbuf = null;
		}
	}

	// Texture management following established pattern
	override function allocTexture(t:h3d.mat.Texture):Texture {
		var format = getMetalTextureFormat(t.format);
		var usage = getMetalTextureUsage(t);
		var mipmapped = t.flags.has(MipMapped);
		var isCube = t.flags.has(Cube);

		var arrayLength = t.layerCount > 0 ? t.layerCount : 1;
		var metalTexture = MetalNative.create_texture(t.width, t.height, format, usage, mipmapped, isCube, arrayLength);
		if (metalTexture == null) {
			throw "Failed to allocate Metal texture " + t.width + "x" + t.height;
		}

		// Match OpenGL behavior: unset WasCleared flag on allocation
		// This ensures the texture will be cleared on first use as a render target
		t.flags.unset(WasCleared);
		t.lastFrame = frame;

		return metalTexture;
	}

	override function allocDepthBuffer(t:h3d.mat.Texture):Texture {
		// Metal handles depth textures the same way as color textures,
		// just with different pixel formats
		var format = getMetalTextureFormat(t.format);
		var usage = 2; // MTLTextureUsageRenderTarget
		var mipmapped = false; // Depth buffers typically don't use mipmaps
		var isCube = t.flags.has(Cube);

		var metalTexture = MetalNative.create_texture(t.width, t.height, format, usage, mipmapped, isCube, Std.int(Math.max(t.layerCount, 1)));
		if (metalTexture == null) {
			throw "Failed to allocate Metal depth buffer " + t.width + "x" + t.height;
		}

		t.flags.unset(WasCleared);

		return metalTexture;
	}

	override function disposeTexture(t:h3d.mat.Texture) {
		initializedSubresources.remove(t);
		if (t.t != null) {
			var metalTexture:MetalHandle = t.t;
			final handles = indexed2DHandles.get(t);
			if (handles != null) {
				indexed2DHandles.remove(t);
				if (currentCommandBuffer == null) {
					for (handle in handles) {
						indexed2DSlots[handle.handle.low] = null;
						indexed2DFree.push(handle.handle.low);
					}
					MetalNative.dispose_texture(metalTexture);
				} else {
					for (handle in handles) indexed2DPending.push(handle.handle.low);
					indexed2DPendingTextures.push(metalTexture);
				}
			} else {
				MetalNative.dispose_texture(metalTexture);
			}
			t.t = null;
		}
	}

	override function supportsIndexed2D() return indexed2DSupported;

	@:access(h3d.mat.Texture)
	override function getIndexed2DHandle(texture:h3d.mat.Texture):h3d.mat.TextureHandle {
		if (currentCommandBuffer == null || texture.startingMip != 0 || texture.residentMip != 0) return null;

		if (textureArgumentTable == null) {
			textureArgumentTable = MetalNative.acquire_texture_arguments(currentCommandBuffer);
			if (textureArgumentTable == null) return null;
		}

		final samplerBits = getSamplerBits(texture);
		var handles = indexed2DHandles.get(texture);
		final cached = handles == null ? null : handles.get(samplerBits);
		if (cached != null) {
			texture.lastFrame = frame;
			return cached;
		}

		if (indexed2DFree.length == 0 && indexed2DSlots.length >= 4096) return null;

		var samplerIndex = indexed2DSamplers.get(samplerBits);
		final sampler = getSamplerState(samplerBits);
		if (sampler == null) return null;
		if (samplerIndex == null) {
			samplerIndex = Lambda.count(indexed2DSamplers);
			if (samplerIndex >= 32) return null;
			indexed2DSamplers.set(samplerBits, samplerIndex);
		}

		final imageIndex = indexed2DFree.length == 0 ? indexed2DSlots.length : indexed2DFree.pop();
		final handle = @:privateAccess new h3d.mat.TextureHandle(texture, haxe.Int64.make(samplerIndex, imageIndex));
		indexed2DSlots[imageIndex] = {texture: texture.t, sampler: sampler, version: ++indexed2DVersion, encoder: -1};
		if (handles == null) {
			handles = [];
			indexed2DHandles.set(texture, handles);
		}
		handles.set(samplerBits, handle);
		texture.lastFrame = frame;
		return handle;
	}

	override function selectIndexed2DHandles(handles:Array<h3d.mat.TextureHandle>) {
		if (!ensureRenderTarget()) return;
		if (textureArgumentTable == null) {
			textureArgumentTable = MetalNative.acquire_texture_arguments(currentCommandBuffer);
			if (textureArgumentTable == null) throw "Failed to allocate Metal texture arguments";
		}
		if (textureArgumentEncoder != currentRenderEncoder) {
			MetalNative.bind_texture_arguments(currentRenderEncoder, textureArgumentTable);
			textureArgumentEncoder = currentRenderEncoder;
			textureArgumentEncoderId++;
		}

		for (handle in handles) {
			final slot = indexed2DSlots[handle.handle.low];
			if (slot.encoder == textureArgumentEncoderId) continue;

			MetalNative.use_texture_argument(currentRenderEncoder, textureArgumentTable,
				slot.texture, slot.sampler, handle.handle.low, handle.handle.high, slot.version);
			slot.encoder = textureArgumentEncoderId;
		}
	}

	inline function getSamplerBits(texture:h3d.mat.Texture) {
		return Type.enumIndex(texture.mipMap) | (Type.enumIndex(texture.filter) << 3) | (Type.enumIndex(texture.wrap) << 6);
	}

	function getSamplerState(bits:Int) {
		var sampler = samplerStates.get(bits);
		if (sampler == null) {
			final mip = bits & 7;
			final filter = (bits >> 3) & 7;
			final wrap = bits >> 6;
			final linear = filter == 0 ? 0 : 1;
			sampler = MetalNative.create_sampler_state(linear, linear, mip, wrap, wrap);
			if (sampler != null) samplerStates.set(bits, sampler);
		}
		return sampler;
	}

	override function generateMipMaps(texture:h3d.mat.Texture) {
		if (texture.t != null) {
			var metalTexture:MetalHandle = texture.t;
			MetalNative.generate_mipmaps(metalTexture);
			for (layer in 0...texture.layerCount)
				if (hasTextureContent(texture, layer, 0))
					for (mip in 1...texture.mipLevels)
						markTextureContent(texture, layer, mip);
		}
	}

	override function uploadTexturePixels(t:h3d.mat.Texture, pixels:hxd.Pixels, mipLevel:Int, side:Int) {
		if (t.t == null) {
			t.t = allocTexture(t);
		}

		var storageFormat = getStorageFormat(t.format);
		var upload = pixels;
		if (pixels.format != storageFormat || @:privateAccess pixels.stride != hxd.Pixels.calcStride(pixels.width, storageFormat)) {
			upload = pixels.clone();
			upload.convert(storageFormat);
		}

		var data:hl.Bytes = upload.bytes.getData();
		var uploaded = MetalNative.upload_texture_data(t.t, data.offset(upload.offset), upload.width, upload.height, mipLevel, side);
		if (upload != pixels) upload.dispose();
		if (!uploaded) throw "Failed to upload Metal texture " + t;

		markTextureContent(t, side, mipLevel);
	}

	override function uploadTextureBitmap(t:h3d.mat.Texture, bmp:hxd.BitmapData, mipLevel:Int, side:Int) {
		// Convert BitmapData to Pixels and use uploadTexturePixels
		var pixels = bmp.getPixels();
		uploadTexturePixels(t, pixels, mipLevel, side);
		pixels.dispose();
	}

	// Shader compilation following DirectX pattern with Metal integration
	override function selectShader(shader:hxsl.RuntimeShader):Bool {
		if (shader == null || currentRuntimeShader == shader) return false;

		var id = shader.id;
		var compiledShader = shaders.get(id);

		if (compiledShader == null) {
			compiledShader = compileShader(shader);
			if (compiledShader == null) return false;
			shaders.set(id, compiledShader);
		}

		currentShader = compiledShader;
		currentRuntimeShader = shader;
		if (shader.mode == Compute) {
			pendingComputeBuffers.resize(0);
			pendingComputeTextures.resize(0);
		}
		return true;
	}

	function compileShader(shader:hxsl.RuntimeShader):CompiledMetalShader {
		var compiled = new CompiledMetalShader();
		if (profileDetailed && shader.spec != null)
			Sys.println("metal-shader," + shader.id + "," + [for (instance in shader.spec.instances) instance.shader.data.name].join("+"));
		compiled.id = shader.id;

		// Check if this is a compute shader
		if (shader.mode == Compute) {
			return compileComputeShader(shader, compiled);
		}

		// Check if any vertex input variables have PerInstance qualifier
		// Also build the format from shader inputs
		var formatInputs:Array<hxd.BufferFormat.BufferInput> = [];
		if (shader.vertex != null && shader.vertex.data != null) {
			for (v in shader.vertex.data.vars) {
				if (v.kind == Input) {
					// Add to format (convert hxsl type to buffer format type)
					var dxType = hxd.BufferFormat.InputFormat.fromHXSL(v.type);
					formatInputs.push(new hxd.BufferFormat.BufferInput(v.name, dxType));
				}
			}
		}
		compiled.format = hxd.BufferFormat.make(formatInputs);

    // Compile vertex shader using hxsl.MetalOut
    if (shader.vertex != null && shader.vertex.data != null) {
      var vertexSource:String = null;
      try {
        vertexSource = shaderCompiler.run(shader.vertex.data);
      } catch(e:Dynamic) {
        throw "Vertex shader generation failed for shader id=" + shader.id + ": " + Std.string(e);
      }

      #if debug
			compiled.vertex = new MetalShaderContext(null);
			compiled.vertex.debugSource = vertexSource;
			#end

			var vertexShader = MetalNative.compile_shader(vertexSource, 0); // 0 = vertex
			if (vertexShader == null) {
				throw "Vertex shader compilation failed for shader id=" + shader.id;
			}

			compiled.vertex = new MetalShaderContext(vertexShader);
			compiled.vertex.globalsSize = shader.vertex.globalsSize;
			compiled.vertex.paramsSize = shader.vertex.paramsSize;
			compiled.vertex.texturesCount = shader.vertex.texturesCount;
			compiled.vertex.bufferCount = shader.vertex.bufferCount;
			if (shader.vertex.bufferCount > 0) {
				var bp = shader.vertex.buffers;
				while (bp != null) {
					var kind = switch (bp.type) {
						case TBuffer(_, _, k): k;
						default: hxsl.Ast.BufferKind.Uniform;
					};
					compiled.vertex.bufferTypes.push(kind);
					bp = bp.next;
				}
			}
		}

		// Compile fragment shader using hxsl.MetalOut
		if (shader.fragment != null && shader.fragment.data != null) {
			var fragmentSource = shaderCompiler.run(shader.fragment.data);

			#if debug
			if (compiled.fragment == null) compiled.fragment = new MetalShaderContext(null);
			compiled.fragment.debugSource = fragmentSource;
			#end

			var fragmentShader = MetalNative.compile_shader(fragmentSource, 1); // 1 = fragment
			if (fragmentShader == null) {
				throw "Fragment shader compilation failed for shader id=" + shader.id;
			}

			if (compiled.fragment == null) compiled.fragment = new MetalShaderContext(fragmentShader);
			else compiled.fragment.shader = fragmentShader;
			compiled.fragment.globalsSize = shader.fragment.globalsSize;
			compiled.fragment.paramsSize = shader.fragment.paramsSize;
			compiled.fragment.texturesCount = shader.fragment.texturesCount;
			compiled.fragment.bufferCount = shader.fragment.bufferCount;
			if (shader.fragment.bufferCount > 0) {
				var bp = shader.fragment.buffers;
				while (bp != null) {
					var kind = switch (bp.type) {
						case TBuffer(_, _, k): k;
						default: hxsl.Ast.BufferKind.Uniform;
					};
					compiled.fragment.bufferTypes.push(kind);
					bp = bp.next;
				}
			}
		}

		// Don't create pipeline here - it will be created lazily in draw() when we know the buffer format
		return compiled;
	}

	function compileComputeShader(shader:hxsl.RuntimeShader, compiled:CompiledMetalShader):CompiledMetalShader {
		// Compile compute shader using hxsl.MetalOut
		if (shader.compute == null || shader.compute.data == null) {
			throw "Compute shader data is null for shader id=" + shader.id;
		}

		var computeSource:String = null;
		try {
			computeSource = shaderCompiler.run(shader.compute.data);
		} catch(e:Dynamic) {
			throw "Compute shader generation failed for shader id=" + shader.id + ": " + Std.string(e);
		}

		#if debug
		compiled.vertex = new MetalShaderContext(null);
		compiled.vertex.debugSource = computeSource;
		#end

		// Compile compute shader (type 2 = compute)
		var computeFunction = MetalNative.compile_shader(computeSource, 2);
		if (computeFunction == null) {
			throw "Compute shader compilation failed for shader id=" + shader.id;
		}

		// Create compute pipeline state from the function
		var computePipeline = MetalNative.create_compute_pipeline_from_function(computeFunction);
		MetalNative.dispose_pipeline(computeFunction);
		if (computePipeline == null) {
			throw "Failed to create compute pipeline state for shader id=" + shader.id;
		}

		// Store pipeline in vertex slot (following RuntimeShader convention where compute aliases vertex)
		compiled.vertex = new MetalShaderContext(computePipeline);
		compiled.vertex.computeLayout = @:privateAccess shaderCompiler.computeLayout;
		compiled.vertex.globalsSize = shader.compute.globalsSize;
		compiled.vertex.paramsSize = shader.compute.paramsSize;
		compiled.vertex.texturesCount = shader.compute.texturesCount;

		// Set up buffer types for compute shader
		compiled.vertex.bufferCount = shader.compute.bufferCount;
		if (shader.compute.bufferCount > 0) {
			var bp = shader.compute.buffers;
			while (bp != null) {
				var kind = switch (bp.type) {
					case TBuffer(_, _, k): k;
					default: hxsl.Ast.BufferKind.Uniform;
				};
				compiled.vertex.bufferTypes.push(kind);
				bp = bp.next;
			}
		}

		return compiled;
	}

	// Helper functions following established patterns
	function getMetalBufferUsage(b:h3d.Buffer):Int {
		var usage = 0;
		if ((b.flags.has(Dynamic) || b.flags.has(IndexBuffer)) && !b.flags.has(ReadWriteBuffer) && !b.flags.has(UniformBuffer))
			usage |= 8; // Reusable shared vertex or index storage
		if (b.flags.has(UniformBuffer)) usage |= 2;
		if (b.flags.has(IndexBuffer)) usage |= 4;
		// Support for GPU-driven rendering: compute write + vertex read
		if (b.flags.has(ReadWriteBuffer)) usage |= 4; // BUFFER_FLAG_COMPUTE_WRITE
		// Add vertex read flag for all non-index, non-uniform buffers
		if (!b.flags.has(UniformBuffer) && !b.flags.has(IndexBuffer)) {
			usage |= 2; // BUFFER_FLAG_VERTEX_READ
		}
		return usage;
	}

	function getStorageFormat(format:h3d.mat.Data.TextureFormat):hxd.PixelFormat {
		return switch format {
			case RGB8, ARGB: RGBA;
			case RGB16F: RGBA16F;
			case RGB32F: RGBA32F;
			case RGB16U: RGBA16U;
			default: format;
		}
	}

	function getMetalTextureFormat(fmt:h3d.mat.Data.TextureFormat):Int {
		return switch(fmt) {
			case RGBA: 0; // MTLPixelFormatRGBA8Unorm
			case BGRA: 1; // MTLPixelFormatBGRA8Unorm
			case RGB8: 2; // MTLPixelFormatRGB8Unorm
			case RG8: 3; // MTLPixelFormatRG8Unorm
			case R8: 4; // MTLPixelFormatR8Unorm
			case RGBA16F: 5; // MTLPixelFormatRGBA16Float
			case RGBA32F: 6; // MTLPixelFormatRGBA32Float
			case Depth16: 7; // MTLPixelFormatDepth16Unorm
			case Depth24: 8; // MTLPixelFormatDepth32Float (Apple Silicon doesn't support Depth24)
			case Depth24Stencil8: 9; // MTLPixelFormatDepth32Float_Stencil8
			case Depth32: 10; // MTLPixelFormatDepth32Float
			case R16F: 11; // MTLPixelFormatR16Float
			case R32F: 12; // MTLPixelFormatR32Float
			case RG16F: 13; // MTLPixelFormatRG16Float
			case RG32F: 14; // MTLPixelFormatRG32Float
			case RGB16F: 15; // MTLPixelFormatRGBA16Float (use RGBA for RGB)
			case RGB32F: 16; // MTLPixelFormatRGBA32Float (use RGBA for RGB)
			case SRGB: 17; // MTLPixelFormatRGBA8Unorm_sRGB (use RGBA for RGB)
			case SRGB_ALPHA: 18; // MTLPixelFormatRGBA8Unorm_sRGB
			case RGB10A2: 19; // MTLPixelFormatRGB10A2Unorm
			case RG11B10UF: 20; // MTLPixelFormatRG11B10Float
			case R16U: 21; // MTLPixelFormatR16Unorm
			case RG16U: 22; // MTLPixelFormatRG16Unorm
			case RGB16U: 23; // MTLPixelFormatRGBA16Unorm (use RGBA for RGB)
			case RGBA16U: 24; // MTLPixelFormatRGBA16Unorm
			case ARGB: 0; // Map to RGBA8Unorm
			case S3TC(n): throw "Unsupported Metal texture compression: " + n;
			default: 0;
		};
	}

	function getMetalTextureUsage(t:h3d.mat.Texture):Int {
		var usage = 1; // MTLTextureUsageShaderRead
		if (t.flags.has(Target)) usage |= 2; // MTLTextureUsageRenderTarget
		if (t.flags.has(Writable)) usage |= 4; // MTLTextureUsageShaderWrite
		return usage;
	}

	function generateVertexDescriptor():String {
		var mapping = multiFormat == null
			? vertexBuffer.format.resolveMapping(currentShader.format)
			: multiFormat.resolveMapping(currentShader.format);
		var attributes = [];
		for (variable in currentRuntimeShader.vertex.data.vars) {
			if (variable.kind != Input) continue;
			var entry = mapping[attributes.length];
			var slot = entry.bufferIndex;
			if (slot >= hxsl.MetalOut.VERTEX_BUFFER_SLOTS)
				throw "Too many Metal vertex streams";
			var buffer = multiFormat == null ? vertexBuffer : vertexBuffers[slot];
			var divisor = 0;
			if (variable.qualifiers != null)
				for (qualifier in variable.qualifiers)
					switch (qualifier) {
						case PerInstance(value): divisor = value;
						default:
					}
			var components = switch (variable.type) {
				case TFloat: 1;
				case TInt: 5;
				case TVec(n, VFloat): n;
				case TBytes(4): 6;
				default: throw "Unsupported Metal vertex input " + variable.type;
			};
			attributes.push([components, entry.precision.toInt(), slot, divisor, entry.offset, buffer.format.strideBytes].join(":"));
		}
		return attributes.join(",");
	}

	function getOrCreatePipeline():MetalHandle {
		var format = multiFormat == null ? vertexBuffer.format.uid << 1 : (multiFormat.uid << 1) | 1;
		var blend = currentBlendSrc | (currentBlendDst << 4) | (currentBlendAlphaSrc << 8) |
			(currentBlendAlphaDst << 12) | (currentBlendOp << 16) | (currentBlendAlphaOp << 19);
		var formats = currentShader.pipelineCache.get(renderLayout);
		if (formats == null) {
			formats = new Map();
			currentShader.pipelineCache.set(renderLayout, formats);
		}
		var blends = formats.get(format);
		if (blends == null) {
			blends = new Map();
			formats.set(format, blends);
		}
		var masks = blends.get(blend);
		if (masks == null) {
			masks = new Map();
			blends.set(blend, masks);
		}
		var pipeline = masks.get(colorMask);
		if (pipeline != null) return pipeline;

		pipeline = MetalNative.create_render_pipeline(
			currentShader.vertex == null ? null : currentShader.vertex.shader,
			currentShader.fragment == null ? null : currentShader.fragment.shader,
			generateVertexDescriptor(),
			currentBlendSrc, currentBlendDst, currentBlendAlphaSrc, currentBlendAlphaDst,
			currentBlendOp, currentBlendAlphaOp, colorMask);
		if (pipeline == null) throw "Failed to create Metal pipeline for shader " + currentShader.id;
		masks.set(colorMask, pipeline);
		return pipeline;
	}

	override function selectBuffer(buffer:h3d.Buffer) {
		if (buffer.vbuf == null) buffer.vbuf = allocBuffer(buffer);
		vertexBuffer = buffer;
		multiFormat = null;
		vertexBuffers = null;
	}

	override function supportsInstanceStreamOffsets() return true;

	override function selectMultiBuffers(format:hxd.BufferFormat.MultiFormat, buffers:Array<h3d.Buffer>) {
		selectMultiBuffersOffset(format, buffers, 0);
	}

	override function selectMultiBuffersOffset(format:hxd.BufferFormat.MultiFormat, buffers:Array<h3d.Buffer>, lastStreamOffset:Int) {
		for (buffer in buffers)
			if (buffer.vbuf == null) buffer.vbuf = allocBuffer(buffer);
		multiFormat = format;
		vertexBuffers = buffers;
		vertexStreamOffset = lastStreamOffset;
		vertexBuffer = null;
	}

	function bindVertexStreams() {
		if (multiFormat == null) {
			bindVertexStream(0, vertexBuffer.vbuf);
		} else {
			for (slot => buffer in vertexBuffers)
				bindVertexStream(slot, buffer.vbuf, slot == vertexBuffers.length - 1 ? vertexStreamOffset : 0);
		}
	}

	function bindVertexStream(slot:Int, handle:MetalHandle, offset = 0) {
		if (boundVertexStreams[slot] == handle && boundStreamOffsets[slot] == offset) return;
		MetalNative.set_vertex_buffer(currentRenderEncoder, handle, offset, slot);
		boundStreamOffsets[slot] = offset;
		boundVertexStreams[slot] = handle;
	}

	function bindFragmentTexture(slot:Int, handle:MetalHandle) {
		if (boundTextures[slot] == handle) return;
		MetalNative.set_fragment_texture(currentRenderEncoder, handle, slot);
		boundTextures[slot] = handle;
	}

	override function uploadBufferData(b:h3d.Buffer, startVertex:Int, vertexCount:Int, buf:hxd.FloatBuffer, bufPos:Int) {
		if (b.vbuf == null) {
			b.vbuf = allocBuffer(b);
		}

		var strideBytes = b.format.strideBytes;
		var offsetBytes = startVertex * strideBytes;
		var sizeBytes = vertexCount * strideBytes;

		var uploadData = hl.Bytes.getArray(buf.getNative()).offset(bufPos * 4);

		// Upload data to Metal buffer
		updateBuffer(b, uploadData, sizeBytes, offsetBytes);
	}

	override function uploadBufferBytes(b:h3d.Buffer, startVertex:Int, vertexCount:Int, data:haxe.io.Bytes, dataStartBytes:Int) {
		if (b.vbuf == null) {
			b.vbuf = allocBuffer(b);
		}

		var strideBytes = b.format.strideBytes;
		var offsetBytes = startVertex * strideBytes;
		var sizeBytes = vertexCount * strideBytes;

		// Convert haxe.io.Bytes to hl.Bytes
		var hlBytes = @:privateAccess data.b;
		var uploadData = hlBytes.offset(dataStartBytes);

		// Upload data to Metal buffer
		updateBuffer(b, uploadData, sizeBytes, offsetBytes);
	}

	override function uploadIndexData(i:h3d.Buffer, startIndice:Int, indiceCount:Int, buf:hxd.IndexBuffer, bufPos:Int) {
		if (i.vbuf == null) {
			i.vbuf = allocBuffer(i);
		}

		// Calculate byte offset and size based on index format
		var bits = i.format.strideBytes >> 1; // strideBytes is 2 for 16-bit, 4 for 32-bit
		var offsetBytes = startIndice << bits; // startIndice * strideBytes
		var sizeBytes = indiceCount << bits; // indiceCount * strideBytes

		// Convert IndexBuffer to hl.Bytes
		var uploadData = hl.Bytes.getArray(buf.getNative()).offset(bufPos << bits);

		// Upload index data to Metal buffer
		updateBuffer(i, uploadData, sizeBytes, offsetBytes);
	}

	function updateBuffer(buffer:h3d.Buffer, data:hl.Bytes, size:Int, offset:Int) {
		var previous:MetalHandle = buffer.vbuf;
		// Storage buffers can contain data produced by the GPU. Their callers
		// retain the allocation and synchronize such writes explicitly.
		if (buffer.flags.has(ReadWriteBuffer)) {
			if (size != 0 && !MetalNative.upload_buffer_data(previous, data, size, offset))
				throw "Failed to update Metal storage buffer";
			return;
		}
		var updated = MetalNative.update_buffer(previous, data, size, offset);
		if (updated == null) throw "Failed to update Metal buffer";
		if (updated != previous) {
			buffer.vbuf = updated;
			MetalNative.dispose_buffer(previous);
		}
	}

	function bindConstants(stage:MetalShaderContext, slot:Int, vertex:Bool, force:Bool) {
		if (stage == null) return;
		if (stage.globalsSize > 0) {
			if (force || stage.globalsDirty) {
				if (vertex) MetalNative.set_vertex_bytes(currentRenderEncoder, stage.globals, stage.globalsSize << 4, slot);
				else MetalNative.set_fragment_bytes(currentRenderEncoder, stage.globals, stage.globalsSize << 4, slot);
				stage.globalsDirty = false;
			}
			slot++;
		}
		if (stage.paramsSize > 0 && (force || stage.paramsDirty)) {
			if (vertex) MetalNative.set_vertex_bytes(currentRenderEncoder, stage.params, stage.paramsSize << 4, slot);
			else MetalNative.set_fragment_bytes(currentRenderEncoder, stage.params, stage.paramsSize << 4, slot);
			stage.paramsDirty = false;
		}
	}

	function prepareDraw():Bool {
		if (materialDeferred) {
			if (!ensureRenderTarget()) return false;
			applyMaterial(deferredMaterial);
		}
		if (cullAll || currentShader == null || (vertexBuffer == null && vertexBuffers == null) || currentRuntimeShader == null)
			return false;
		if (!ensureRenderTarget()) return false;
		if (boundRightHandedWinding != rightHandedCamera) {
			MetalNative.set_right_handed_winding(currentRenderEncoder, rightHandedCamera);
			boundRightHandedWinding = rightHandedCamera;
		}

		if (profileSampling) MetalNative.profile_shader(currentShader.id);
		var pipeline = getOrCreatePipeline();
		if (boundPipeline != pipeline) {
			MetalNative.set_render_pipeline_state(currentRenderEncoder, pipeline);
			boundPipeline = pipeline;
		}

		if (currentShader.fragment != null && currentShader.fragment.texturesCount > 0 && !texturesBound && dummyWhiteTexture != null)
			bindFragmentTexture(0, dummyWhiteTexture);

		var shaderChanged = boundConstantsShader != currentShader;
		bindConstants(currentShader.vertex, hxsl.MetalOut.VERTEX_BUFFER_SLOTS, true, shaderChanged);
		bindConstants(currentShader.fragment, 0, false, shaderChanged);
		boundConstantsShader = currentShader;
		bindVertexStreams();
		return true;
	}

	override function draw(ibuf:h3d.Buffer, startIndex:Int, ntriangles:Int) {
		if (!prepareDraw()) return;
		if (ibuf == null) {
			MetalNative.draw_primitives(currentRenderEncoder, 3, startIndex, ntriangles * 3);
		} else {
			if (ibuf.vbuf == null) ibuf.vbuf = allocBuffer(ibuf);
			var stride = ibuf.format.strideBytes;
			MetalNative.draw_indexed_primitives(currentRenderEncoder, 3, ntriangles * 3,
				ibuf.vbuf, startIndex * stride, stride == 4 ? 1 : 0);
		}
	}

	override function drawIndexedBatch(ibuf:h3d.Buffer, ranges:hl.NativeArray<Int>, count:Int) {
		if (!prepareDraw()) return;
		if (ibuf.vbuf == null) ibuf.vbuf = allocBuffer(ibuf);
		if (!MetalNative.draw_indexed_ranges(currentRenderEncoder, ibuf.vbuf, ranges, count, ibuf.vertices, ibuf.format.strideBytes))
			throw "Invalid Metal indexed draw ranges";
	}

	override function drawInstanced(ibuf:h3d.Buffer, commands:h3d.impl.InstanceBuffer) {
		if (commands == null || commands.commandCount <= 0 || ibuf == null || !prepareDraw()) return;
		if (ibuf.vbuf == null) ibuf.vbuf = allocBuffer(ibuf);
		var stride = ibuf.format.strideBytes;
		MetalNative.draw_indexed_primitives_instanced(currentRenderEncoder, 3, commands.indexCount,
			ibuf.vbuf, commands.startIndex * stride, commands.commandCount, stride == 4 ? 1 : 0);
	}

	override function setRenderTarget(tex:Null<h3d.mat.Texture>, layer = 0, mipLevel = 0,
			depthBinding:h3d.Engine.DepthBinding = ReadWrite) {
		finishPendingTarget();
		closeEncoder();
		resetScissor();
		currentTargets = tex == null ? [] : [tex];
		currentTargetLayer = layer;
		currentTargetMipLevel = mipLevel;
		currentDepthBinding = depthBinding;

		if (tex == null && offscreen) return;
		if (currentCommandBuffer == null)
			currentCommandBuffer = MetalNative.create_command_buffer();
		targetPending = tex != null;
	}

	function hasTextureContent(tex:h3d.mat.Texture, layer:Int, mip:Int):Bool {
		if (!tex.flags.has(WasCleared)) return false;
		if (tex.layerCount == 1 && tex.mipLevels == 1) return true;
		var contents = initializedSubresources.get(tex);
		return contents != null && contents[layer * tex.mipLevels + mip] == true;
	}

	function markTextureContent(tex:h3d.mat.Texture, layer:Int, mip:Int) {
		if (tex.layerCount > 1 || tex.mipLevels > 1) {
			var contents = initializedSubresources.get(tex);
			if (contents == null || !tex.flags.has(WasCleared)) {
				contents = [];
				initializedSubresources.set(tex, contents);
			}
			contents[layer * tex.mipLevels + mip] = true;
		}
		tex.flags.set(WasCleared);
	}

	function stencilAction(depth:Null<h3d.mat.Texture>, value:Null<Int>, initialized:Bool):Int {
		if (depth == null || currentDepthBinding == ReadOnly) return -1;
		return value != null ? value & 255 : initialized ? -1 : 0;
	}

	function depthFor(tex:h3d.mat.Texture):Null<h3d.mat.Texture> {
		var depth = currentDepthBinding == NotBound ? null : tex.depthBuffer;
		if (depth != null) {
			depth.alloc();
			depth.lastFrame = frame;
		}
		return depth;
	}

	function openTextureTarget(tex:h3d.mat.Texture, ?color:h3d.Vector4, ?clearDepth:Float, ?stencil:Int) {
		tex.alloc();
		tex.lastFrame = frame;
		var hasColor = hasTextureContent(tex, currentTargetLayer, currentTargetMipLevel);
		var depth = depthFor(tex);
		var hasDepth = depth != null && hasTextureContent(depth, 0, 0);
		var depthAction = depth == null ? -1 : currentDepthBinding == ReadOnly ? 2 :
			clearDepth != null || !hasDepth ? 1 : 0;
		currentRenderEncoder = MetalNative.begin_texture_render_pass(
			currentCommandBuffer, tex.t,
			color == null ? 0 : Std.int(color.r * 255),
			color == null ? 0 : Std.int(color.g * 255),
			color == null ? 0 : Std.int(color.b * 255),
			color == null ? (hasColor ? -1 : 0) : Std.int(color.w * 255),
			depth == null ? null : depth.t, currentTargetLayer, currentTargetMipLevel,
			depthAction, clearDepth == null ? 1.0 : clearDepth,
			stencilAction(depth, stencil, hasDepth)
		);
		if (currentRenderEncoder == null) throw "Failed to open Metal texture target";
		if (profileSampling) MetalNative.profile_target(tex.toString());
		markTextureContent(tex, currentTargetLayer, currentTargetMipLevel);
		if (depthAction == 1) markTextureContent(depth, 0, 0);
		applyScissor();
	}

	override function setDepth(tex:Null<h3d.mat.Texture>, layer = 0) {
		setRenderTarget(tex, layer, 0, DepthOnly);
	}

	function reopenDepth(tex:h3d.mat.Texture, ?clearDepth:Float, ?stencil:Int) {
		tex.alloc();
		tex.lastFrame = frame;
		var hasDepth = hasTextureContent(tex, currentTargetLayer, 0);
		currentRenderEncoder = MetalNative.begin_depth_render_pass(currentCommandBuffer, tex.t,
			currentTargetLayer, clearDepth != null || !hasDepth, clearDepth == null ? 1.0 : clearDepth, stencilAction(tex, stencil, hasDepth));
		if (currentRenderEncoder == null) throw "Failed to open Metal depth target";
		if (profileSampling) MetalNative.profile_target(tex.toString());
		markTextureContent(tex, currentTargetLayer, 0);
		applyScissor();
	}

	override function setRenderTargets(textures:Array<h3d.mat.Texture>, depthBinding:h3d.Engine.DepthBinding = ReadWrite) {
		if (textures.length <= 1) {
			setRenderTarget(textures[0], 0, 0, depthBinding);
			return;
		}
		finishPendingTarget();
		closeEncoder();
		resetScissor();
		currentTargets = textures;
		currentDepthBinding = depthBinding;
		currentTargetLayer = currentTargetMipLevel = 0;
		if (currentCommandBuffer == null)
			currentCommandBuffer = MetalNative.create_command_buffer();
		targetPending = true;
	}

	function openMultipleTargets(?color:h3d.Vector4, ?clearDepth:Float, ?stencil:Int) {
		var first = currentTargets[0];
		var nativeTextures = new hl.NativeArray<MetalHandle>(currentTargets.length);
		var clearMask = 0;
		for (i => tex in currentTargets) {
			tex.alloc();
			tex.lastFrame = frame;
			if (color != null || !hasTextureContent(tex, 0, 0)) clearMask |= 1 << i;
			nativeTextures[i] = tex.t;
		}
		var depth = depthFor(first);
		var hasDepth = depth != null && hasTextureContent(depth, 0, 0);
		var depthAction = depth == null ? -1 : currentDepthBinding == ReadOnly ? 2 :
			clearDepth != null || !hasDepth ? 1 : 0;
		currentRenderEncoder = MetalNative.begin_mrt_render_pass(
			currentCommandBuffer, nativeTextures,
			color == null ? 0 : Std.int(color.r * 255),
			color == null ? 0 : Std.int(color.g * 255),
			color == null ? 0 : Std.int(color.b * 255),
			color == null ? 0 : Std.int(color.w * 255), clearMask,
			depth == null ? null : depth.t, depthAction, clearDepth == null ? 1.0 : clearDepth,
			stencilAction(depth, stencil, hasDepth)
		);
		if (currentRenderEncoder == null) throw "Failed to open Metal render targets";
		if (profileSampling) MetalNative.profile_target(first.toString());
		for (tex in currentTargets)
			markTextureContent(tex, currentTargetLayer, currentTargetMipLevel);
		if (depthAction == 1) markTextureContent(depth, 0, 0);
		applyScissor();
	}

	override function setRenderZone(x:Int, y:Int, width:Int, height:Int) {
		if (currentCommandBuffer == null || (offscreen && currentTargets.length == 0)) return;
		if (currentTargets.length == 0) {
			var scaleX = window.platformWindow.pixelWidth / window.width;
			var scaleY = window.platformWindow.pixelHeight / window.height;
			var right = Math.ceil((x + width) * scaleX);
			var bottom = Math.ceil((y + height) * scaleY);
			x = Math.floor(x * scaleX);
			y = Math.floor(y * scaleY);
			if (width >= 0) width = right - x;
			if (height >= 0) height = bottom - y;
		}
		scissorX = x;
		scissorY = y;
		scissorWidth = width;
		scissorHeight = height;
		if (currentRenderEncoder != null) applyScissor();
	}

	override function setRenderFlag(flag:RenderFlag, value:Int) {
		if (flag == CameraHandness) rightHandedCamera = value > 0;
	}

	override function selectMaterial(pass:h3d.mat.Pass) {
		// Engine can select material before flushing a pending target change.
		// Snapshot both packed bits and BitsBuilder's property values, then apply
		// encoder-local state immediately before drawing on the actual target.
		@:privateAccess deferredMaterial.loadBits(pass.bits);
		deferredMaterial.colorMask = pass.colorMask;
		if (pass.stencil == null) {
			deferredMaterial.stencil = null;
		} else {
			deferredStencil.load(pass.stencil);
			deferredMaterial.stencil = deferredStencil;
		}
		materialDeferred = true;
	}

	function applyMaterial(pass:h3d.mat.Pass) {
		materialDeferred = false;
		ensureRenderTarget();
		var bits = @:privateAccess pass.bits;

		if (defaultMaterialBound && pass.stencil == null && boundMaterialBits == bits && colorMask == pass.colorMask) return;
		colorMask = pass.colorMask;
		cullAll = !pass.wireframe && pass.culling == Both;
		defaultMaterialBound = currentRenderEncoder != null && pass.stencil == null;
		boundMaterialBits = bits;
		// Extract and store blend parameters from Pass for use in draw()
		@:privateAccess {
			currentBlendSrc = h3d.mat.Pass.getBlendSrc(pass.bits);
			currentBlendDst = h3d.mat.Pass.getBlendDst(pass.bits);
			currentBlendAlphaSrc = h3d.mat.Pass.getBlendAlphaSrc(pass.bits);
			currentBlendAlphaDst = h3d.mat.Pass.getBlendAlphaDst(pass.bits);
			currentBlendOp = Type.enumIndex(pass.blendOp);
			currentBlendAlphaOp = Type.enumIndex(pass.blendAlphaOp);
		}

		// Set depth testing state based on material pass settings
		if (currentRenderEncoder != null) {
			// Get depth comparison function index from pass (Compare enum)
			var depthCompareFunc = Type.enumIndex(pass.depthTest);
			var depthWrite = pass.depthWrite;
			// Use pass stencil or default stencil
			var s = pass.stencil != null ? pass.stencil : defStencil;
			MetalNative.set_stencil_state(currentRenderEncoder, depthCompareFunc, depthWrite,
				Type.enumIndex(s.frontTest), Type.enumIndex(s.frontSTfail),
				Type.enumIndex(s.frontDPfail), Type.enumIndex(s.frontPass),
				Type.enumIndex(s.backTest), Type.enumIndex(s.backSTfail),
				Type.enumIndex(s.backDPfail), Type.enumIndex(s.backPass),
				s.reference, s.readMask, s.writeMask);

			// Set culling mode
			// Metal cullMode: 0 = None, 1 = Front, 2 = Back
			var cullMode = if (pass.wireframe) {
				0; // None - allows seeing back faces in wireframe
			} else {
				switch(pass.culling) {
					case None: 0;
					case Front: 1;
					case Back: 2;
					case Both: 0; // prepareDraw skips this material.
				}
			}
			MetalNative.set_cull_mode(currentRenderEncoder, cullMode);

			// Set wireframe mode
			MetalNative.set_triangle_fill_mode(currentRenderEncoder, pass.wireframe);
		}
	}

	override function uploadShaderBuffers(buffers:h3d.shader.Buffers, which:h3d.shader.Buffers.BufferKind) {
		if (currentShader == null) return;

		switch (which) {
			case Globals:
				if (currentShader.vertex != null && currentShader.vertex.globalsSize > 0) {
					var stage = currentShader.vertex;
					if (stage.globalsCache.update(buffers.vertex.globals, stage.globalsSize << 2)) {
						stage.globals = hl.Bytes.getArray(@:privateAccess stage.globalsCache.content.toData());
						stage.globalsDirty = true;
					}
				}
				if (currentShader.fragment != null && currentShader.fragment.globalsSize > 0) {
					var stage = currentShader.fragment;
					if (stage.globalsCache.update(buffers.fragment.globals, stage.globalsSize << 2)) {
						stage.globals = hl.Bytes.getArray(@:privateAccess stage.globalsCache.content.toData());
						stage.globalsDirty = true;
					}
				}
			case Params:
				if (currentShader.vertex != null && currentShader.vertex.paramsSize > 0) {
					var stage = currentShader.vertex;
					if (stage.paramsCache.update(buffers.vertex.params, stage.paramsSize << 2)) {
						stage.params = hl.Bytes.getArray(@:privateAccess stage.paramsCache.content.toData());
						stage.paramsDirty = true;
					}
				}
				if (currentShader.fragment != null && currentShader.fragment.paramsSize > 0) {
					var stage = currentShader.fragment;
					if (stage.paramsCache.update(buffers.fragment.params, stage.paramsSize << 2)) {
						stage.params = hl.Bytes.getArray(@:privateAccess stage.paramsCache.content.toData());
						stage.paramsDirty = true;
					}
				}

			case Textures:
				// For compute shaders, save textures to be bound during dispatch
				if (currentRuntimeShader != null && currentRuntimeShader.mode == Compute) {
					pendingComputeTextures.resize(0);
					if (buffers.vertex != null && buffers.vertex.tex != null) {
						for (i in 0...currentShader.vertex.texturesCount)
							pendingComputeTextures.push(buffers.vertex.tex[i]);
					}
					return;
				}

				// Bind textures and samplers to fragment shader
				texturesBound = false;
				// An empty binding request must not open an onscreen pass.
				if (buffers.fragment != null && buffers.fragment.tex != null && currentShader.fragment != null &&
					currentShader.fragment.texturesCount > 0 && ensureRenderTarget()) {
					var texCount = currentShader.fragment.texturesCount;
					if (texCount > 0) {
						for (i in 0...texCount) {
							var t = buffers.fragment.tex[i];

							// Handle null/disposed textures with defaults (matching GL driver)
							if (t == null || t.isDisposed()) {
								var color = h3d.mat.Defaults.loadingTextureColor;
								t = h3d.mat.Texture.fromColor(color, (color >>> 24) / 255);
							}

							// Handle textures that need reallocation (auto-disposed then needed again)
							if (t != null && t.t == null && t.realloc != null) {
								t.alloc();
								t.realloc();
							}

							if (t != null && t.t != null) {
								// Keep texture alive by updating lastFrame (prevents auto-dispose)
								t.lastFrame = frame;

								// Bind texture
								var metalTexture:MetalHandle = t.t;
								bindFragmentTexture(i, metalTexture);

								var samplerState = getSamplerState(getSamplerBits(t));
								if (samplerState != null && boundSamplers[i] != samplerState) {
									MetalNative.set_fragment_sampler(currentRenderEncoder, samplerState, i);
									boundSamplers[i] = samplerState;
								}
								texturesBound = true;
							}
						}

					}
				}

			case Buffers:
				// For compute shaders, save buffers to be bound during dispatch
				if (currentRuntimeShader != null && currentRuntimeShader.mode == Compute) {
					pendingComputeBuffers.resize(0);
					if (buffers.vertex != null && buffers.vertex.buffers != null) {
						for (i in 0...currentShader.vertex.bufferCount)
							pendingComputeBuffers.push(buffers.vertex.buffers[i]);
					}
					return;
				}

				if ((currentShader.vertex == null || currentShader.vertex.bufferCount == 0) &&
					(currentShader.fragment == null || currentShader.fragment.bufferCount == 0)) return;
				if (!ensureRenderTarget()) return;

				// Bind vertex shader buffers
				if (currentShader.vertex != null && currentShader.vertex.bufferCount > 0 && buffers.vertex.buffers != null) {
					// Buffer indices: 0=vertex data, 1=globals, 2=params, 3+=extra buffers
					var startIndex = hxsl.MetalOut.VERTEX_BUFFER_SLOTS; // Start after vertex data at 0
					if (currentShader.vertex.globalsSize > 0) startIndex++;
					if (currentShader.vertex.paramsSize > 0) startIndex++;

					for (i in 0...currentShader.vertex.bufferCount) {
						var buf = buffers.vertex.buffers[i];
						if (buf != null && buf.vbuf != null) {
							MetalNative.set_vertex_buffer(currentRenderEncoder, buf.vbuf, 0, startIndex + i);
						}
					}
				}

				// Bind fragment shader buffers
				if (currentShader.fragment != null && currentShader.fragment.bufferCount > 0 && buffers.fragment.buffers != null) {
					var startIndex = 0;
					if (currentShader.fragment.globalsSize > 0) startIndex++;
					if (currentShader.fragment.paramsSize > 0) startIndex++;

					for (i in 0...currentShader.fragment.bufferCount) {
						var buf = buffers.fragment.buffers[i];
						if (buf != null && buf.vbuf != null) {
							MetalNative.set_fragment_buffer(currentRenderEncoder, buf.vbuf, 0, startIndex + i);
						}
					}
				}
		}
	}

	// Feature detection
	override function hasFeature(f:Feature):Bool {
		return switch(f) {
			case StandardDerivatives: true;
			case FloatTextures: true;
			case AllocDepthBuffer: true;
			case HardwareAccelerated: true;
			case MultipleRenderTargets: true;
			case SRGBTextures: true;
			case ShaderModel3: true;
			case BottomLeftCoords: false; // Metal uses top-left
			case InstancedRendering: true;
			case Wireframe: true;
			default: false;
		};
	}

	override function isSupportedFormat(fmt:h3d.mat.Data.TextureFormat):Bool {
		return switch(fmt) {
			case RGBA | BGRA | RGB8 | RG8 | R8: true;
      case ARGB: false; // Metal does not have native ARGB format
			case RGBA16F | RGBA32F | RGB16F | RGB32F: true;
			case RG16F | RG32F | R16F | R32F: true;
			case SRGB | SRGB_ALPHA: true;
			case RGB10A2 | RG11B10UF: true;
			case R16U | RG16U | RGB16U | RGBA16U: true;
			case Depth16 | Depth24 | Depth24Stencil8 | Depth32: true;
			case S3TC(_): false; // Compressed formats not yet supported
			default: false;
		};
	}

	override function setDebug(d:Bool) {
		// Debug mode - can be implemented later for shader debugging
	}

	override function capturePixels(tex:h3d.mat.Texture, layer:Int, mipLevel:Int, ?region:h2d.col.IBounds):hxd.Pixels {
		if (targetPending) openRenderTarget();
		if (tex == null || tex.t == null) {
			throw "Invalid texture for pixel capture";
		}

		var resumeEncoder = currentRenderEncoder != null;
		var resumeCommands = currentCommandBuffer != null;
		closeEncoder();
		if (resumeCommands) {
			MetalNative.commit_offscreen(currentCommandBuffer, renderedToBackbuffer);
			currentCommandBuffer = null;
			textureArgumentTable = null;
		}

		var metalTexture:MetalHandle = tex.t;

		// Calculate region dimensions
		var x = region != null ? region.x : 0;
		var y = region != null ? region.y : 0;
		var width = region != null ? region.width : hxd.Math.imax(1, tex.width >> mipLevel);
		var height = region != null ? region.height : hxd.Math.imax(1, tex.height >> mipLevel);

		// Create pixels buffer
		var pixels = hxd.Pixels.alloc(width, height, getStorageFormat(tex.format));
		var data:hl.Bytes = @:privateAccess pixels.bytes.getData();

		// Capture texture data from Metal (GPU work is complete)
		if (!MetalNative.capture_texture_pixels(metalTexture, data, x, y, width, height, mipLevel, layer)) {
			pixels.dispose();
			throw "Failed to capture texture pixels";
		}

		if (resumeCommands) {
			currentCommandBuffer = MetalNative.create_command_buffer();
			if (resumeEncoder) {
				if (currentTargets.length == 0)
					openBackbuffer();
				else
					openRenderTarget();
			}
		}

		pixels.convert(tex.format);
		return pixels;
	}

	override function captureRenderBuffer(pixels:hxd.Pixels) {
		// Capture main render buffer - redirect to current render target if available
		if (currentTargets.length > 0 && currentTargets[0] != null) {
			var captured = capturePixels(currentTargets[0], 0, 0);
			pixels.blit(0, 0, captured, 0, 0, captured.width, captured.height);
			captured.dispose();
		} else {
			throw "Can't capture main render buffer in Metal";
		}
	}

	override function getNativeShaderCode(shader:hxsl.RuntimeShader):String {
		if (shader.mode == Compute) return shaderCompiler.run(shader.compute.data);
		return shaderCompiler.run(shader.vertex.data) + "\n" + shaderCompiler.run(shader.fragment.data);
	}

	// Compute shader support
	override function computeDispatch(x:Int = 1, y:Int = 1, z:Int = 1, barrier:Bool = true) {
		if (currentCommandBuffer == null)
			throw "Cannot dispatch compute without an active command buffer";
		if (currentRuntimeShader == null || currentRuntimeShader.mode != Compute || currentShader.vertex == null)
			throw "No Metal compute shader selected";
		if (x < 0 || y < 0 || z < 0) throw "Negative Metal compute group count";
		if (x == 0 || y == 0 || z == 0) return;

		var stage = currentShader.vertex;
		if (pendingComputeBuffers.length != stage.bufferCount || pendingComputeTextures.length != stage.texturesCount)
			throw "Metal compute resources must be uploaded before dispatch";
		for (buffer in pendingComputeBuffers)
			if (buffer == null || buffer.vbuf == null) throw "Missing Metal compute buffer";
		for (texture in pendingComputeTextures)
			if (texture == null || texture.t == null) throw "Missing Metal compute texture";

		var hadEncoder = currentRenderEncoder != null;
		closeEncoder();
		var layout = stage.computeLayout;
		var encoder = MetalNative.begin_compute(currentCommandBuffer, stage.shader, layout[0], layout[1], layout[2]);
		if (encoder == null) throw "Failed to open Metal compute encoder";

		var bufferIndex = 0;
		var success = true;
		if (stage.globalsSize > 0)
			success = MetalNative.set_compute_bytes(encoder, stage.globals, stage.globalsSize << 4, bufferIndex++);
		if (success && stage.paramsSize > 0)
			success = MetalNative.set_compute_bytes(encoder, stage.params, stage.paramsSize << 4, bufferIndex++);
		for (buffer in pendingComputeBuffers)
			MetalNative.bind_compute_buffer(encoder, currentCommandBuffer, buffer.vbuf, bufferIndex++);
		for (i => texture in pendingComputeTextures)
			MetalNative.bind_compute_texture(encoder, texture.t, i);
		MetalNative.end_compute(encoder, success ? x : 0, y, z, layout[0], layout[1], layout[2]);

		if (hadEncoder) {
			if (currentTargets.length == 0)
				openBackbuffer();
			else
				openRenderTarget();
		}
		if (!success) throw "Failed to upload Metal compute constants";
	}

	override function memoryBarrier() {
		// Dispatches use separate encoders and resources use Metal hazard tracking.
	}

	// Helper: Create and set up compute shader pipeline from MSL source
	public function createComputePipeline(source:String, functionName:String):MetalHandle {
		var sourceBytes = @:privateAccess source.toUtf8();
		var funcBytes = @:privateAccess functionName.toUtf8();
		return MetalNative.create_compute_pipeline(sourceBytes, funcBytes);
	}

	// Helper: Set compute resources before dispatch
	public function setComputeResources(pipeline:MetalHandle, ?texture:h3d.mat.Texture, ?buffer:h3d.Buffer) {
		if (pipeline != null) {
			MetalNative.set_compute_pipeline(pipeline);
		}
		if (texture != null && texture.t != null) {
			MetalNative.set_compute_texture(texture.t, 0);
		}
		if (buffer != null && buffer.vbuf != null) {
			MetalNative.set_compute_buffer(buffer.vbuf, 0);
		}
	}

	// High-level compute shader API
	public function selectComputeShader(shader:hxsl.RuntimeShader):Bool {
		if (shader == null || shader.mode != Compute) return false;
		selectShader(shader);
		return currentRuntimeShader == shader;
	}

	public function dispatchCompute(shader:hxsl.RuntimeShader, threadsX:Int, threadsY:Int, threadsZ:Int = 1) {
		// Select and compile compute shader
		if (!selectComputeShader(shader)) {
			throw "Failed to select compute shader";
		}

		// TODO: Bind shader parameters, globals, textures, buffers
		// For now, just dispatch with thread counts

		// Calculate thread groups (assuming 8x8x1 from SetLayout)
		var groupsX = Math.ceil(threadsX / currentShader.vertex.computeLayout[0]);
		var groupsY = Math.ceil(threadsY / currentShader.vertex.computeLayout[1]);
		var groupsZ = Math.ceil(threadsZ / currentShader.vertex.computeLayout[2]);

		computeDispatch(Std.int(groupsX), Std.int(groupsY), Std.int(groupsZ), true);
	}
}

#end
