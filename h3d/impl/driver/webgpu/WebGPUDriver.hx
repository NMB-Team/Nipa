package h3d.impl.driver.webgpu;

#if (gfx_webgpu && (js || (hl && bael)))
#if js
import bael.webgpu.BrowserDevice;
#else
import bael.webgpu.NativeGpuApi.Device as BrowserDevice;
#end
import bael.webgpu.WebGpuApi;
import h3d.impl.driver.Driver;
import h3d.impl.driver.Feature;
import h3d.impl.driver.GPUBuffer;
import h3d.impl.driver.Texture;
import h3d.mat.Pass;
import hxd.BufferFormat;
import hxsl.Ast;
using hxsl.Ast;

private typedef TextureData = {
	var tex:GPUTexture;
	var view:GPUTextureView;
	var format:GPUTextureFormat;
	var views:Map<String,GPUTextureView>;
	var id:Int;
};

private typedef BufferData = {
	var buf:GPU_Buffer;
	var shadow:haxe.io.Bytes;
	var id:Int;
};

private typedef Binding = {variable:TVar, binding:Int, slot:Int};
private class Stage {
	public var module:GPUShaderModule;
	public var source:String;
	public var layout:GPUBindGroupLayout;
	public var bindings:Array<Binding>;
	public var resources:Array<Dynamic> = [];
	public var offsets:Array<Int> = [];
	public var groups:Map<String,GPUBindGroup> = [];
	public var lastGroup:GPUBindGroup;
	public var lastKeys:Array<String> = [];
	public var dynamicBindings:Array<Int> = [];
	public var dynamicOffsets:Array<Int> = [];

	public function new() {}
}
private class Program {
	public var vertex:Stage;
	public var fragment:Stage;
	public var compute:GPUComputePipeline;
	public var shader:hxsl.RuntimeShader;
	public var variant:String;
	public var format:BufferFormat;
	public var layout:GPUPipelineLayout;
	public var pipelines:Map<String,GPURenderPipeline> = [];

	public function new() {}
}

private typedef UniformPage = {buffer:GPU_Buffer, used:Int, id:Int};
private typedef VertexStream = {bufferIndex:Int, buffer:GPU_Buffer, stride:Int, attributes:Array<GPUVertexAttribute>};
private typedef PipelineState = {
	var program:Program;
	var bits:Int;
	var colorMask:Int;
	var stencilMasks:Int;
	var stencilOps:Int;
	var depthBias:Float;
	var slopeBias:Float;
	var depthReadOnly:Bool;
	var colorFormats:Array<GPUTextureFormat>;
	var depthFormat:GPUTextureFormat;
	var streamLayout:String;
};

/** WebGPU graphics backend. All GPU handles originate from Bael. */
@:access(h3d.Buffer)
@:access(h3d.mat.Texture)
class WebGPUDriver extends Driver {
	var surface:BrowserDevice;
	var device:GPUDevice;
	var encoder:GPUCommandEncoder;
	var renderPass:GPURenderPassEncoder;
	var passDesc:GPURenderPassDescriptor;
	var current:Program;
	var programs:Map<Int,Program> = [];
	var variants:Map<String,Program> = [];
	var pass:Pass;
	var colorFormats:Array<GPUTextureFormat> = [];
	var depthFormat:GPUTextureFormat;
	var depthReadOnly:Bool;
	var targetWidth:Int;
	var targetHeight:Int;
	var defaultDepth:h3d.mat.Texture;
	var screen:GPUTexture;
	var screenWidth:Int;
	var screenHeight:Int;
	var disposed = true;
	var lost = false;
	var clearPending = false;
	#if hl
	var inFlight:Array<{retired:Array<{function destroy():Void;}>, pages:Array<UniformPage>}> = [];
	#end
	var streams:Array<VertexStream> = [];
	var streamMapping:Array<BufferMapping>;
	var streamFormat:BufferFormat;
	var streamLayout = "";
	var pipelineState:PipelineState;
	var lastPipeline:GPURenderPipeline;

	// command state belongs to a single render pass
	var boundPipeline:GPURenderPipeline;
	var boundGroups:Array<GPUBindGroup> = [];
	var boundOffsets:Array<Array<Int>> = [[], []];
	var boundVertices:Array<GPU_Buffer> = [];
	var boundIndex:GPU_Buffer;
	var boundIndexFormat:GPUIndexFormat;
	var boundZone:Array<Int>;
	var boundStencil = -1;
	var pendingFree:Array<{function destroy():Void;}> = [];
	var pages:Array<UniformPage> = [];
	var freePages:Array<UniformPage> = [];
	var samplers:Map<String,GPUSampler> = [];
	var nextId = 1;
	var zone:Array<Int>;
	var depthBias = 0.0;
	var slopeBias = 0.0;

	var headless:Bool;

	public function new(headless = false) { this.headless = headless; }

	override function init(onCreate:Bool->Void, forceSoftware = false) {
		#if js
		var canvas = @:privateAccess hxd.Window.getInstance().canvas;
		BrowserDevice.request(canvas, forceSoftware).then(s -> {
			surface = s;
			device = s.device;
			disposed = false;
			device.lost.then(info -> {
				lost = true;
				js.Browser.console.error("WebGPU device lost: " + info.message);
			});
			untyped device.addEventListener("uncapturederror", e -> js.Browser.console.error("WebGPU: " + e.error.message));
			onCreate(false);
		}, err -> js.Browser.console.error("WebGPU initialization failed: " + err));
		#else
		surface = BrowserDevice.open(headless ? null : @:privateAccess hxd.Window.getInstance().window,forceSoftware);
		device = surface;
		disposed = false;
		haxe.Timer.delay(onCreate.bind(false),1);
		#end
	}

	override function isDisposed() return disposed || lost;

	override function getDriverName(details:Bool) return "WebGPU";

	override function getRendererName(includeHardwareVersion = true) {
		if(surface == null) return "WebGPU";
		 #if js
		var info:Dynamic = untyped surface.adapter.info;

		return info == null ? "WebGPU" : info.description;
		#else
		return surface.software ? "WebGPU (software)" : "WebGPU";
		#end
	}

	override function hasFeature(f:Feature):Bool {
		return switch(f) {
			case StandardDerivatives | FloatTextures | AllocDepthBuffer | MultipleRenderTargets | SRGBTextures | ShaderModel3 | DepthTextureArray: true;
			case HardwareAccelerated: surface != null && #if js !surface.adapter.isFallbackAdapter #else !surface.software #end;
			default: false;
		};
	}

	override function resize(width:Int,height:Int) {
		if(disposed) return;
		screenWidth = width;
		screenHeight = height;
		#if js surface.resize(width,height); #else surface.configure(width,height); #end
		if(defaultDepth != null) {
			disposeTexture(defaultDepth);
			defaultDepth.width = width;
			defaultDepth.height = height;
			defaultDepth.t = allocDepthBuffer(defaultDepth);
		}
	}

	override function getDefaultDepthBuffer():h3d.mat.Texture {
		if(defaultDepth == null) {
			defaultDepth = new h3d.mat.Texture(0,0,Depth24Stencil8);
			defaultDepth.name = "defaultDepthBuffer";
			defaultDepth.width = screenWidth;
			defaultDepth.height = screenHeight;
			if(screenWidth > 0) defaultDepth.t = allocDepthBuffer(defaultDepth);
		}

		return defaultDepth;
	}

	override function begin(frame:Int) {
		screen = surface.acquire();
		if(screen == null) throw "WebGPU surface acquisition failed";
		encoder = device.createCommandEncoder();
		current = null;
		setRenderTarget(null);
	}

	override function beginOffscreen(frame:Int) {
		encoder = device.createCommandEncoder();
		current = null;
		screen = null;
		passDesc = null;
	}

	function resetPassState() {
		boundPipeline = null;
		boundGroups.resize(0);
		boundVertices.resize(0);
		boundIndex = null;
		boundZone = null;
		boundStencil = -1;
	}

	function finishPass() {
		if(clearPending && renderPass == null) startPass();
		if(renderPass != null) {
			renderPass.end();
			renderPass = null;
			resetPassState();
		}
	}

	function startPass() {
		if(renderPass != null) return;
		if(passDesc == null) throw "WebGPU: no render target";
		renderPass = encoder.beginRenderPass(passDesc);
		for(c in passDesc.colorAttachments) { c.loadOp = Load; c.clearValue = #if js js.Lib.undefined #else null #end; }
		var d = passDesc.depthStencilAttachment;
		if(d != null) {
			if(!depthReadOnly) {
				d.depthLoadOp = Load;
				d.depthClearValue = #if js js.Lib.undefined #else null #end;
				if(depthFormat == Depth24plus_stencil8 || depthFormat == Depth32float_stencil8) {
					d.stencilLoadOp = Load;
					d.stencilClearValue = #if js js.Lib.undefined #else null #end;
				}
			}
		}

		clearPending = false;
	}

	function submit() {
		if(encoder == null) return;
		finishPass();
		device.queue.submit([encoder.finish()]);
		encoder = null;

		var retired = pendingFree;
		var used = pages;
		pendingFree = [];
		pages = [];

		// wait for pending GPU reads before reusing upload storage
		#if js
		device.queue.onSubmittedWorkDone().then(_ -> {
			for(r in retired) r.destroy();
			for(p in used) {
				if(disposed || lost || freePages.length >= 8) p.buffer.destroy(); else {p.used = 0; freePages.push(p);}
			}
		}, _ -> {
			for(r in retired) r.destroy();
			for(p in used) p.buffer.destroy();
		});
		#else
		inFlight.push({retired:retired,pages:used});
		#end
	}

	override function end() submit();

	override function present() {
		submit();
		#if hl
		if(screen != null) {
			surface.present();
			if(!headless) screen.destroy();
			screen = null;
		}
		#end
	}
	#if hl
	function pollCompleted(wait = false) {
		if(device != null && device.poll(wait)) {
			for(batch in inFlight) {
				for(r in batch.retired) r.destroy();
				for(p in batch.pages) {if(freePages.length>=8)p.buffer.destroy();else {p.used=0;freePages.push(p);}}
			}

			inFlight = [];
		}
	}

	override function isFrameReady() {
		pollCompleted();

		return !disposed && inFlight.length < 3;
	}
	#end

	function retire(v:{function destroy():Void;}) {
		if(encoder == null) v.destroy(); else pendingFree.push(v);
	}

	override function dispose() {
		if(disposed) return;
		submit();
		#if hl pollCompleted(true); #end
		disposed = true;
		for(p in freePages) p.buffer.destroy();
		freePages = [];
		if(defaultDepth != null && defaultDepth.t != null) {disposeTexture(defaultDepth);defaultDepth.t=null;}
		if(mipIndices != null) mipIndices.destroy();
		programs.clear();variants.clear();samplers.clear();mipPipelines.clear();
		current = null;
		pipelineState = null;
		lastPipeline = null;
		streamMapping = null;
		streamFormat = null;
		streamLayout = "";
		streams.resize(0);
		resetPassState();
		#if js surface.dispose(); #else surface.destroy(); #end
	}

	function view(t:h3d.mat.Texture,layer:Int,mip:Int):GPUTextureView {
		if(t.t == null) t.alloc();
		t.lastFrame = hxd.Timer.frameCount;

		var d:TextureData = t.t;
		var key = layer + ":" + mip;
		var v = d.views.get(key);
		if(v == null) {
			v = d.tex.createView({dimension:D2, baseArrayLayer:layer, arrayLayerCount:1, baseMipLevel:mip, mipLevelCount:1});
			d.views.set(key,v);
		}

		return v;
	}

	function targets(colors:Array<GPURenderPassColorAttachment>, formats:Array<GPUTextureFormat>, depth:h3d.mat.Texture, layer:Int, w:Int, h:Int, readOnly:Bool) {
		finishPass();
		colorFormats = formats;
		depthFormat = null;
		depthReadOnly = readOnly;
		targetWidth = w;
		targetHeight = h;
		zone = [0,0,w,h];
		passDesc = {colorAttachments:colors};
		if(depth != null) {
			depthFormat = texFormat(depth.format);

			var d:GPURenderPassDepthStencilAttachment = {view:view(depth, layer, 0), depthReadOnly:readOnly};
			if(!readOnly) {
				d.depthLoadOp = Load;
				d.depthStoreOp = Store;
			}

			if(depth.hasStencil()) {
				d.stencilReadOnly = readOnly;
				if(!readOnly) {
					d.stencilLoadOp = Load;
					d.stencilStoreOp = Store;
				}
			}

			passDesc.depthStencilAttachment = d;
		}
	}

	override function setRenderTarget(tex:Null<h3d.mat.Texture>,layer = 0,mipLevel = 0,depthBinding:h3d.Engine.DepthBinding = ReadWrite) {
		if(tex == null) {
			if(screen == null) { finishPass(); passDesc = null; return; }
			targets([{view:screen.createView(),loadOp:Load,storeOp:Store}], [surface.format], getDefaultDepthBuffer(),0,screenWidth,screenHeight,false);
			return;
		}

		var depth = depthBinding == NotBound ? null : tex.depthBuffer;
		targets([{view:view(tex,layer,mipLevel),loadOp:Load,storeOp:Store}], [texFormat(tex.format)],depth,0,Std.int(Math.max(1,tex.width>>mipLevel)),Std.int(Math.max(1,tex.height>>mipLevel)),depthBinding == ReadOnly);
		if(!tex.flags.has(WasCleared)) {
			tex.flags.set(WasCleared);
			clear(new h3d.Vector4(0,0,0,0),depth == null ? null : 1,depth != null && depth.hasStencil() ? 0 : null);
		}
	}

	override function setRenderTargets(textures:Array<h3d.mat.Texture>,depthBinding:h3d.Engine.DepthBinding = ReadWrite) {
		var t = textures[0];
		var depth = depthBinding == NotBound ? null : t.depthBuffer;
		targets([for(t in textures) {view:view(t,0,0), loadOp:Load, storeOp:Store}], [for(t in textures) texFormat(t.format)],depth,0,t.width,t.height,depthBinding == ReadOnly);
		for(i => tex in textures) if(!tex.flags.has(WasCleared)) {
			tex.flags.set(WasCleared);
			passDesc.colorAttachments[i].loadOp = Clear;
			passDesc.colorAttachments[i].clearValue = {r:0,g:0,b:0,a:0};
			clearPending = true;
		}
	}

	override function setDepth(tex:Null<h3d.mat.Texture>,layer = 0) {
		if(tex == null) throw "WebGPU: missing depth texture";
		targets([],[],tex,layer,tex.width,tex.height,false);
	}

	override function clear(?color:h3d.Vector4,?depth:Float,?stencil:Int) {
		if(passDesc == null) return;
		finishPass();
		if(color != null)
			for(c in passDesc.colorAttachments) { c.loadOp = Clear; c.clearValue = {r:color.r,g:color.g,b:color.b,a:color.a}; clearPending = true; }
		var d = passDesc.depthStencilAttachment;
		if(d != null && !depthReadOnly) {
			if(depth != null) {d.depthLoadOp = Clear; d.depthClearValue = depth; clearPending = true;}
			if(stencil != null && (depthFormat == Depth24plus_stencil8 || depthFormat == Depth32float_stencil8)) {
				d.stencilLoadOp = Clear; d.stencilClearValue = stencil; clearPending = true;
			}
		}
	}

	override function setRenderZone(x:Int,y:Int,width:Int,height:Int) {
		if(width < 0 || height < 0) zone = [0,0,targetWidth,targetHeight];
		else {
			var x0 = Std.int(Math.max(0,Math.min(x,targetWidth)));
			var y0 = Std.int(Math.max(0,Math.min(y,targetHeight)));
			var x1 = Std.int(Math.max(x0,Math.min(x+width,targetWidth)));
			var y1 = Std.int(Math.max(y0,Math.min(y+height,targetHeight)));
			zone = [x0,y0,x1-x0,y1-y0];
		}
	}

	static function texFormat(f:hxd.PixelFormat):GPUTextureFormat {
		return switch(f) {
			case RGBA: Rgba8unorm;
			case BGRA: Bgra8unorm;
			case SRGB_ALPHA: Rgba8unorm_srgb;
			case R8: R8unorm;
			case RG8: Rg8unorm;
			case R16F: R16float;
			case RG16F: Rg16float;
			case RGBA16F: Rgba16float;
			case R32F: R32float;
			case RG32F: Rg32float;
			case RGBA32F: Rgba32float;
			case RGB10A2: Rgb10a2unorm;
			case RG11B10UF: Rg11b10ufloat;
			case Depth16: Depth16unorm;
			case Depth24: Depth24plus;
			case Depth24Stencil8: Depth24plus_stencil8;
			case Depth32: Depth32float;
			default: throw "WebGPU: unsupported texture format " + f;
		};
	}

	override function isSupportedFormat(f:h3d.mat.Data.TextureFormat) {
		try { texFormat(f); return true; } catch(e:Dynamic) return false;
	}

	override function allocDepthBuffer(t:h3d.mat.Texture):Texture return allocTexture(t);

	override function allocTexture(t:h3d.mat.Texture):Texture {
		var format = texFormat(t.format);
		var usage:GPUTextureUsageFlags = (TEXTURE_BINDING:GPUTextureUsageFlags) | COPY_DST | COPY_SRC;
		if(t.flags.has(Target) || t.isDepth() || t.flags.has(MipMapped)) usage |= RENDER_ATTACHMENT;
		if(t.flags.has(Writable)) usage |= STORAGE_BINDING;

		var tex = device.createTexture({
			size:{width:t.width,height:t.height,depthOrArrayLayers:t.layerCount},
			format:format, dimension:t.flags.has(Is3D) ? D3 : D2, usage:usage, mipLevelCount:t.mipLevels
		});

		return cast {tex:tex, format:format, id:nextId++, view:tex.createView({dimension:t.flags.has(Cube) ? Cube : t.flags.has(Is3D) ? D3 : t.layerCount > 1 ? D2_array : D2, aspect:t.hasStencil() ? Depth_only : All}), views:new Map<String,GPUTextureView>()};
	}

	override function disposeTexture(t:h3d.mat.Texture) {
		var d:TextureData = t.t;
		if(d != null) retire(d.tex);
	}

	override function uploadTextureBitmap(t:h3d.mat.Texture,bmp:hxd.BitmapData,mipLevel:Int,side:Int) {
		var pixels = bmp.getPixels();
		uploadTexturePixels(t,pixels,mipLevel,side);
		pixels.dispose();
	}

	override function uploadTexturePixels(t:h3d.mat.Texture,pixels:hxd.Pixels,mipLevel:Int,side:Int) {
		var p = pixels;
		var required:hxd.PixelFormat = switch(t.format) {case RGB8 | SRGB: RGBA; case SRGB_ALPHA: RGBA; case ARGB: BGRA; default:t.format;};
		if(p.format != required) {p = p.clone(); p.convert(required);}
		var d:TextureData = t.t;
		var stride = hxd.Pixels.calcStride(p.width,p.format);

		// submit previous draws before changing a texture they could reference
		if(renderPass != null || clearPending) {finishPass(); device.queue.submit([encoder.finish()]); encoder = device.createCommandEncoder();}
		device.queue.writeTexture({texture:d.tex,mipLevel:mipLevel,origin:{z:side}}, #if js p.bytes.getData() #else p.bytes #end,{offset:p.offset,bytesPerRow:stride,rowsPerImage:p.height},{width:p.width,height:p.height,depthOrArrayLayers:1});
		if(p != pixels) p.dispose();
	}

	#if js
	private function uploadTextureVideoElement(t:h3d.mat.Texture, video:js.html.VideoElement, mipLevel:Int, side:Int) {
		t.arrayBatchRevision++;
		var d:TextureData = t.t;

		// submit previous draws before changing a texture they could reference
		if (encoder != null) {
			finishPass();
			device.queue.submit([encoder.finish()]);
			encoder = device.createCommandEncoder();
		}
		device.queue.copyExternalImageToTexture(
			{source:video, flipY:false},
			{texture:d.tex, mipLevel:mipLevel, origin:{z:side}, colorSpace:srgb, premultipliedAlpha:false},
			{width:video.videoWidth, height:video.videoHeight, depthOrArrayLayers:1});
	}
	#end

	var mipLayout:GPUBindGroupLayout;
	var mipPipelineLayout:GPUPipelineLayout;
	var mipVertex:GPUShaderModule;
	var mipFragment:GPUShaderModule;
	var mipSampler:GPUSampler;
	var mipIndices:GPU_Buffer;
	var mipPipelines:Map<String,GPURenderPipeline> = [];

	override function generateMipMaps(t:h3d.mat.Texture) {
		if(t.mipLevels <= 1) return;
		if(t.isDepth() || t.flags.has(Is3D)) throw "WebGPU: unsupported mipmap target";
		if(mipLayout == null) {
			mipLayout = device.createBindGroupLayout({entries:[{binding:0,visibility:FRAGMENT,texture:{sampleType:Float,viewDimension:D2}},{binding:1,visibility:FRAGMENT,sampler:{type:Filtering}}]});
			mipPipelineLayout = device.createPipelineLayout({bindGroupLayouts:[mipLayout]});
			mipVertex = device.createShaderModule({code:"struct Out { @builtin(position) pos: vec4f, @location(0) uv: vec2f }; @vertex fn main(@builtin(vertex_index) i: u32) -> Out { var o: Out; let uv = vec2f(f32((i << 1u) & 2u), f32(i & 2u)); o.pos = vec4f(uv * vec2f(2.0,-2.0) + vec2f(-1.0,1.0),0.0,1.0); o.uv = uv; return o; }"});
			mipFragment = device.createShaderModule({code:"@group(0) @binding(0) var src: texture_2d<f32>; @group(0) @binding(1) var smp: sampler; @fragment fn main(@location(0) uv:vec2f) -> @location(0) vec4f { return textureSample(src,smp,uv); }"});
			mipSampler = device.createSampler({minFilter:Linear,magFilter:Linear});
			mipIndices = device.createBuffer({size:8,usage:(INDEX:GPUBufferUsageFlags)|COPY_DST});

			var bytes = haxe.io.Bytes.alloc(8);bytes.setUInt16(2,1);bytes.setUInt16(4,2);
			device.queue.writeBuffer(mipIndices,0,#if js bytes.getData() #else bytes #end);
		}

		var d:TextureData = t.t;
		var key:String = cast d.format;
		var p = mipPipelines.get(key);
		if(p == null) {
			p=device.createRenderPipeline({layout:mipPipelineLayout,vertex:{module:mipVertex,entryPoint:"main",buffers:[]},fragment:{module:mipFragment,entryPoint:"main",targets:[{format:d.format}]},primitive:{topology:Triangle_list,cullMode:None,frontFace:CCW}});
			mipPipelines.set(key,p);
		}

		var active = encoder != null;
		if(active) finishPass(); else encoder=device.createCommandEncoder();
		for(layer in 0...t.layerCount) for(mip in 1...t.mipLevels) {
			var g=device.createBindGroup({layout:mipLayout,entries:[{binding:0,resource:view(t,layer,mip-1)},{binding:1,resource:mipSampler}]});
			var rp=encoder.beginRenderPass({colorAttachments:[{view:view(t,layer,mip),loadOp:Clear,storeOp:Store,clearValue:{r:0,g:0,b:0,a:0}}]});
			rp.setPipeline(p);rp.setBindGroup(0,g,[]);rp.setIndexBuffer(mipIndices,Uint16);rp.drawIndexed(3,1,0,0,0);rp.end();
		}

		if(!active)submit();
	}

	override function allocBuffer(b:h3d.Buffer):GPUBuffer {
		var usage:GPUBufferUsageFlags = (COPY_DST:GPUBufferUsageFlags) | COPY_SRC;
		if(b.flags.has(IndexBuffer)) usage |= INDEX;
		else if(b.flags.has(UniformBuffer)) usage |= (UNIFORM:GPUBufferUsageFlags) | STORAGE;
		else if(b.flags.has(ReadWriteBuffer)) usage |= (STORAGE:GPUBufferUsageFlags) | VERTEX;
		else usage |= VERTEX;

		var size = (b.getMemSize()+3)&~3;

		return cast {buf:device.createBuffer({size:size,usage:usage}), id:nextId++, shadow:b.flags.has(IndexBuffer) && b.format.strideBytes == 2 ? haxe.io.Bytes.alloc(size) : null};
	}

	override function disposeBuffer(b:h3d.Buffer) {
		var d:BufferData = b.vbuf;
		if(d != null) retire(d.buf);
	}

	override function discardBuffer(b:h3d.Buffer) {
		disposeBuffer(b);
		b.vbuf = allocBuffer(b);
	}

	function writeBuffer(b:h3d.Buffer,offset:Int,bytes:haxe.io.Bytes,src:Int,size:Int) {
		var d:BufferData = b.vbuf;
		if(d.shadow != null) {
			d.shadow.blit(offset,bytes,src,size);

			var end = (offset+size+3)&~3;
			offset &= ~3;
			bytes = d.shadow; src = offset; size = end-offset;
		}

		// copy in command order when a render encoder already exists
		if(encoder != null) {
			finishPass();

			var copy = device.createBuffer({size:size,usage:COPY_SRC,mappedAtCreation:true});
			#if js
			new js.lib.Uint8Array(copy.getMappedRange()).set(new js.lib.Uint8Array(bytes.getData(),src,size));
			copy.unmap();
			#else
			copy.writeMapped(bytes.sub(src,size));
			#end
			encoder.copyBufferToBuffer(copy,0,d.buf,offset,size);
			pendingFree.push(copy);
		} else device.queue.writeBuffer(d.buf,offset,#if js new js.lib.Uint8Array(bytes.getData(),src,size) #else bytes.sub(src,size) #end);
	}

	override function uploadBufferBytes(b:h3d.Buffer,startVertex:Int,vertexCount:Int,buf:haxe.io.Bytes,bufPos:Int)
		writeBuffer(b,startVertex*b.format.strideBytes,buf,bufPos,vertexCount*b.format.strideBytes);

	override function uploadBufferData(b:h3d.Buffer,startVertex:Int,vertexCount:Int,buf:hxd.FloatBuffer,bufPos:Int) {
		#if js
		var arr:js.lib.Float32Array = buf.getNative();
		writeBuffer(b,startVertex*b.format.strideBytes,haxe.io.Bytes.ofData(arr.buffer),arr.byteOffset+bufPos*4,vertexCount*b.format.strideBytes);
		#else
		var bytes = @:privateAccess new haxe.io.Bytes(hl.Bytes.getArray(buf.getNative()),buf.length*4);
		writeBuffer(b,startVertex*b.format.strideBytes,bytes,bufPos*4,vertexCount*b.format.strideBytes);
		#end
	}

	override function uploadIndexData(b:h3d.Buffer,startIndice:Int,indiceCount:Int,buf:hxd.IndexBuffer,bufPos:Int) {
		var data = haxe.io.Bytes.alloc(indiceCount*2);
		for(i in 0...indiceCount) data.setUInt16(i*2,buf[bufPos+i]);
		writeBuffer(b,startIndice*2,data,0,data.length);
	}

	function compileStage(source:hxsl.RuntimeShader.RuntimeShaderData,group:Int,locations:Map<String,Int>,compute = false,?depthSlots:Array<Bool>):Stage {
		final out = new hxsl.WgslOut(group,locations,depthSlots);
		final s = new Stage();
		s.source = out.run(source.data);
		s.bindings = out.bindings;
		s.module = device.createShaderModule({code:s.source});

		var entries:Array<GPUBindGroupLayoutEntry> = [];
		var visibility:GPUShaderStageFlags = compute ? COMPUTE : group == 0 ? VERTEX : FRAGMENT;
		var texSlot = 0;
		for(b in s.bindings) {
			switch(b.variable.type) {
				case TArray(t,_) if(t.match(TSampler(_,_))):
					var dim:GPUTextureViewDimension = switch(t) {
						case TSampler(T2D,false): D2;
						case TSampler(T2D,true): D2_array;
						case TSampler(TCube,false): Cube;
						case TSampler(T3D,false): D3;
						default: throw "WebGPU: unsupported sampler type " + t;
					};

					var depth = depthSlots != null && depthSlots[texSlot++] == true;
					entries.push({binding:b.binding,visibility:visibility,texture:{sampleType:depth ? Depth : Float,viewDimension:dim}});
					entries.push({binding:b.binding+1,visibility:visibility,sampler:{type:depth ? Non_filtering : Filtering}});
				case TBuffer(_,_,kind):
					entries.push({binding:b.binding,visibility:visibility,buffer:{type:kind == Uniform ? Uniform : kind == RW ? Storage : Read_only_storage}});
				default:
					entries.push({binding:b.binding,visibility:visibility,buffer:{type:Uniform, minBindingSize:b.variable.type.size()*4,hasDynamicOffset:true}});
					s.dynamicBindings.push(b.binding);
			}
		}

		s.layout = device.createBindGroupLayout({entries:entries});

		return s;
	}

	function compile(shader:hxsl.RuntimeShader,?vd:Array<Bool>,?fd:Array<Bool>,variant=""):Program {
		var s = new Program();
		s.shader = shader; s.variant = variant;

		var locations:Map<String,Int> = [];
		if(shader.mode == Compute) {
			s.vertex = compileStage(shader.compute,0,locations,true,vd);
			s.layout = device.createPipelineLayout({bindGroupLayouts:[s.vertex.layout]});
			s.compute = device.createComputePipeline({layout:s.layout,compute:{module:s.vertex.module,entryPoint:"main"}});

			return s;
		}

		s.vertex = compileStage(shader.vertex,0,locations,false,vd);
		s.fragment = compileStage(shader.fragment,1,locations,false,fd);
		s.layout = device.createPipelineLayout({bindGroupLayouts:[s.vertex.layout,s.fragment.layout]});
		s.format = BufferFormat.make([for(v in shader.vertex.data.vars) if(v.kind == Input) {name:v.name,type:InputFormat.fromHXSL(v.type)}]);

		return s;
	}

	override function selectShader(shader:hxsl.RuntimeShader) {
		if(current != null && current.shader == shader) return false;

		var s = programs.get(shader.id);
		if(s == null) {s = compile(shader); programs.set(shader.id,s);}
		if(current == s) return false;
		current = s;

		return true;
	}

	override function getNativeShaderCode(shader:hxsl.RuntimeShader) {
		var s = current != null && current.shader == shader ? current : programs.get(shader.id);

		return s == null ? null : s.vertex.source + (s.fragment == null ? "" : "\n\n" + s.fragment.source);
	}

	override function selectMaterial(pass:Pass) this.pass = pass;

	override function setDepthBias(depthBias:Float,slopeScaledBias:Float) { this.depthBias = depthBias; slopeBias = slopeScaledBias; }

	function uniform(data:hxd.impl.TypedArray.Float32Array,size:Int):{page:UniformPage,offset:Int} {
		var alignment = #if js Std.int(device.limits.minUniformBufferOffsetAlignment) #else device.alignment #end;
		var page = pages.length == 0 ? null : pages[pages.length-1];
		var pos = page == null ? 0 : (page.used+alignment-1)&~(alignment-1);
		if(page == null || pos+size > page.buffer.size) {
			page = freePages.pop();
			if(page == null || page.buffer.size < size) {
				if(page != null) page.buffer.destroy();
				page = {buffer:device.createBuffer({size:Std.int(Math.max(1024*1024,size)),usage:(UNIFORM:GPUBufferUsageFlags)|COPY_DST}),used:0,id:nextId++};
			}

			pages.push(page); pos = 0;
		}

		device.queue.writeBuffer(page.buffer,pos,#if js new js.lib.Float32Array(data.buffer,data.byteOffset,size>>2) #else @:privateAccess new haxe.io.Bytes(hl.Bytes.getArray(data.toData()),size) #end);
		page.used = pos+size;

		return {page:page,offset:pos};
	}

	function sampler(t:h3d.mat.Texture):{sampler:GPUSampler,key:String} {
		var key = '${t.wrap}:${t.filter}:${t.mipMap}:${t.startingMip}:${t.isDepth()}';
		var s = samplers.get(key);
		if(s == null) {
			var mode:GPUAddressMode = switch(t.wrap) {case Clamp:Clamp_to_edge;case Repeat:Repeat;case Mirror:Mirror_repeat;};
			var filter:GPUFilterMode = t.filter == Nearest || t.isDepth() ? Nearest : Linear;
			s = device.createSampler({addressModeU:mode,addressModeV:mode,addressModeW:mode,magFilter:filter,minFilter:filter,mipmapFilter:t.mipMap == Linear && !t.isDepth() ? Linear : Nearest,lodMinClamp:t.startingMip});
			samplers.set(key,s);
		}

		return {sampler:s,key:key};
	}

	override function uploadShaderBuffers(buffers:h3d.shader.Buffers,which:h3d.shader.Buffers.BufferKind) {
		if(current == null) return;
		if(which == Textures) {
			var sh = current.shader;
			var vd = [for(i in 0...sh.vertex.texturesCount) buffers.vertex.tex[i] != null && buffers.vertex.tex[i].isDepth()];
			var fd = sh.fragment == null ? [] : [for(i in 0...sh.fragment.texturesCount) buffers.fragment.tex[i] != null && buffers.fragment.tex[i].isDepth()];
			var hasDepth = vd.indexOf(true) >= 0 || fd.indexOf(true) >= 0;
			var variant = hasDepth ? vd.join(",") + "|" + fd.join(",") : "";
			if(variant != current.variant) {
				var key = sh.id + ":" + variant;
				var next = variant == "" ? programs.get(sh.id) : variants.get(key);
				if(next == null) {next = compile(sh,vd,fd,variant);variants.set(key,next);}
				next.vertex.resources = current.vertex.resources.copy();
				next.vertex.offsets = current.vertex.offsets.copy();
				if(next.fragment != null) {
					next.fragment.resources = current.fragment.resources.copy();
					next.fragment.offsets = current.fragment.offsets.copy();
				}

				current = next;
			}
		}

		fill(current.vertex,buffers.vertex,which);
		if(current.fragment != null) fill(current.fragment,buffers.fragment,which);
	}

	function fill(stage:Stage,buffers:h3d.shader.Buffers.ShaderBuffers,which:h3d.shader.Buffers.BufferKind) {
		var texIndex = 0;
		var bufIndex = 0;
		for(b in stage.bindings) {
			switch(b.variable.type) {
				case TArray(t,_) if(t.match(TSampler(_,_))):
					if(which == Textures) {
						var tex = buffers.tex[texIndex];
						if(tex == null || tex.isDisposed()) {
							tex = switch(t) {
								case TSampler(TCube,false): h3d.mat.Texture.defaultCubeTexture();
								case TSampler(T3D,false): h3d.mat.Texture3D.default3DTexture();
								case TSampler(_,true): h3d.mat.TextureArray.defaultArrayTexture();
								default: h3d.mat.Texture.fromColor(h3d.mat.Defaults.loadingTextureColor);
							};
						}

						tex.checkAlloc();
						if(tex.t == null) throw "WebGPU: disposed shader texture";
						tex.lastFrame = hxd.Timer.frameCount;

						var d:TextureData = tex.t;
						var s = sampler(tex);
						stage.resources[b.binding] = {resource:d.view,key:"t"+d.id,texture:tex};
						stage.resources[b.binding+1] = {resource:s.sampler,key:"s"+s.key};
					}

					texIndex++;
				case TBuffer(_,_,_):
					if(which == Buffers) {
						var buf = buffers.buffers[bufIndex];
						var d:BufferData = buf.vbuf;
						stage.resources[b.binding] = {resource:{buffer:d.buf},key:"b"+d.id};
					}

					bufIndex++;
				default:
					if((which == Globals && b.variable.kind == Global) || (which == Params && b.variable.kind == Param)) {
						var size = b.variable.type.size()*4;
						var u = uniform(which == Globals ? buffers.globals : buffers.params,size);
						stage.resources[b.binding] = {resource:{buffer:u.page.buffer,size:size},key:"u"+u.page.id};
						stage.offsets[b.binding] = u.offset;
					}
			}
		}
	}

	function bind(stage:Stage,group:Int,?compute:GPUComputePassEncoder) {
		if(stage.resources.length == 0) return;
		var same = stage.lastGroup != null && stage.resources.length == stage.lastKeys.length;
		for(i => r in stage.resources) {
			if(r != null && r.texture != null) {
				var t:h3d.mat.Texture = r.texture;
				t.lastFrame = hxd.Timer.frameCount;
			}
			if(same && stage.lastKeys[i] != (r == null ? "-" : r.key)) same = false;
		}
		var g = stage.lastGroup;
		if(!same) {
			var keys = stage.lastKeys;
			keys.resize(stage.resources.length);
			for(i => r in stage.resources) keys[i] = r == null ? "-" : r.key;
			var key = keys.join("|");
			g = stage.groups.get(key);
			if(g == null) {
				var entries = [for(i=>r in stage.resources) if(r != null) {binding:i,resource:cast r.resource}];
				g = device.createBindGroup({layout:stage.layout,entries:entries});

				// bounded cache; WebGPU owns the submitted references
				if(Lambda.count(stage.groups) >= 512) stage.groups.clear();
				stage.groups.set(key,g);
			}
			stage.lastGroup = g;
		}

		var offsets = compute == null ? boundOffsets[group] : stage.dynamicOffsets;
		var count = stage.dynamicBindings.length;
		if(compute == null && boundGroups[group] == g && offsets.length == count) {
			var unchanged = true;
			for(i in 0...count)
				if(offsets[i] != stage.offsets[stage.dynamicBindings[i]]) {unchanged = false; break;}
			if(unchanged) return;
		}

		offsets.resize(count);
		for(i in 0...count) offsets[i] = stage.offsets[stage.dynamicBindings[i]];
		if(compute == null) {
			renderPass.setBindGroup(group,g,offsets);
			boundGroups[group] = g;
		} else compute.setBindGroup(group,g,offsets);
	}

	override function selectBuffer(buffer:h3d.Buffer) {
		selectMultiBuffers(null,[buffer]);
	}

	override function selectMultiBuffers(format:hxd.BufferFormat.MultiFormat,buffers:Array<h3d.Buffer>) {
		var map = format == null ? buffers[0].format.resolveMapping(current.format) : format.resolveMapping(current.format);
		// the mapping is cached by BufferFormat; buffer allocations may still change
		if(streamMapping == map && streamFormat == current.format) {
			var same = true;
			for(s in streams)
				if(s.stride != buffers[s.bufferIndex].format.strideBytes) {same = false; break;}
			if(same) {
				for(s in streams) {
					var d:BufferData = buffers[s.bufferIndex].vbuf;
					s.buffer = d.buf;
				}
				return;
			}
		}

		streams = [];
		var byBuffer:Map<Int,VertexStream> = [];
		for(i => m in map) {
			var b = buffers[m.bufferIndex];
			var d:BufferData = b.vbuf;
			var input = @:privateAccess current.format.inputs[i];
			var fmt = switch([input.type,m.precision]) {
				case [DFloat,F32]:"float32";
				case [DVec2,F32]:"float32x2";
				case [DVec3,F32]:"float32x3";
				case [DVec4,F32]:"float32x4";
				case [DBytes4,_]:"uint8x4";
				case [DVec2,F16]:"float16x2";
				case [DVec4,F16]:"float16x4";
				case [DVec4,U8]:"unorm8x4";
				case [DVec4,S8]:"snorm8x4";
				default:throw "WebGPU: unsupported vertex format " + input.type + " " + m.precision;
			};

			var stream = byBuffer.get(m.bufferIndex);
			if(stream == null) {
				stream = {bufferIndex:m.bufferIndex,buffer:d.buf,stride:b.format.strideBytes,attributes:[]};
				byBuffer.set(m.bufferIndex,stream);streams.push(stream);
			}

			stream.attributes.push({shaderLocation:i,offset:m.offset,format:cast fmt});
		}
		streamMapping = map;
		streamFormat = current.format;
		streamLayout = [for(s in streams) s.stride+":"+[for(a in s.attributes) '${a.shaderLocation}:${a.offset}:${a.format}'].join(",")].join(";");
	}

	static var STENCIL:Array<GPUStencilOperation> = [Keep,Zero,Replace,Increment_clamp,Increment_wrap,Decrement_clamp,Decrement_wrap,Invert];
	static var CMP:Array<GPUCompareFunction> = [Always,Never,Equal,Not_equal,Greater,Greater_equal,Less,Less_equal];
	static var OP:Array<GPUBlendOperation> = [Add,Subtract,Reverse_subtract,Min,Max];
	static var BLEND:Array<GPUBlendFactor> = [One,Zero,Src_alpha,Src,Dst_alpha,Dst,One_minus_src_alpha,One_minus_src,One_minus_dst_alpha,One_minus_dst,Constant,Constant,One_minus_constant,One_minus_constant,Src_alpha_saturated];

	function pipeline():GPURenderPipeline {
		var stencil = pass.stencil;
		var bits = @:privateAccess pass.bits;
		// reference is dynamic render-pass state, not pipeline state
		var stencilMasks = stencil == null ? -1 : stencil.readMask | (stencil.writeMask << 8);
		var stencilOps = stencil == null ? 0 : @:privateAccess stencil.opBits;
		var state = pipelineState;
		if(state != null && state.program == current && state.bits == bits && state.colorMask == pass.colorMask
			&& state.stencilMasks == stencilMasks && state.stencilOps == stencilOps
			&& state.depthBias == depthBias && state.slopeBias == slopeBias && state.depthReadOnly == depthReadOnly
			&& state.colorFormats == colorFormats && state.depthFormat == depthFormat && state.streamLayout == streamLayout)
			return lastPipeline;

		var keyParts:Array<Dynamic> = [bits,pass.colorMask,stencilMasks,stencilOps,depthBias,slopeBias,depthReadOnly,colorFormats.join(","),depthFormat,streamLayout];
		var key = keyParts.join("|");
		var p = current.pipelines.get(key);
		if(p == null) {
			var layouts:Array<GPUVertexBufferLayout> = [for(s in streams) {arrayStride:s.stride,attributes:s.attributes}];
			var targets:Array<GPUColorTargetState> = [for(f in colorFormats) {format:f,writeMask:pass.colorMask,blend:pass.blendSrc == One && pass.blendDst == Zero && pass.blendAlphaSrc == One && pass.blendAlphaDst == Zero && pass.blendOp == Add && pass.blendAlphaOp == Add ? #if js js.Lib.undefined #else null #end : {color:{operation:OP[pass.blendOp.getIndex()],srcFactor:BLEND[pass.blendSrc.getIndex()],dstFactor:BLEND[pass.blendDst.getIndex()]},alpha:{operation:OP[pass.blendAlphaOp.getIndex()],srcFactor:BLEND[pass.blendAlphaSrc.getIndex()],dstFactor:BLEND[pass.blendAlphaDst.getIndex()]}}}];
			var desc:GPURenderPipelineDescriptor = {layout:current.layout,vertex:{module:current.vertex.module,entryPoint:"main",buffers:layouts},fragment:{module:current.fragment.module,entryPoint:"main",targets:targets},primitive:{topology:Triangle_list,frontFace:CW,cullMode:switch(pass.culling){case Back:Back;case Front:Front;default:None;}}};
			if(depthFormat != null) {
				desc.depthStencil = {format:depthFormat,depthWriteEnabled:pass.depthWrite && !depthReadOnly,depthCompare:CMP[pass.depthTest.getIndex()],depthBias:Std.int(depthBias),depthBiasSlopeScale:slopeBias};
				if(stencil != null && (depthFormat == Depth24plus_stencil8 || depthFormat == Depth32float_stencil8)) {
					desc.depthStencil.stencilReadMask = stencil.readMask;
					desc.depthStencil.stencilWriteMask = depthReadOnly ? 0 : stencil.writeMask;
					desc.depthStencil.stencilFront = {compare:CMP[stencil.frontTest.getIndex()],failOp:STENCIL[stencil.frontSTfail.getIndex()],depthFailOp:STENCIL[stencil.frontDPfail.getIndex()],passOp:STENCIL[stencil.frontPass.getIndex()]};
					desc.depthStencil.stencilBack = {compare:CMP[stencil.backTest.getIndex()],failOp:STENCIL[stencil.backSTfail.getIndex()],depthFailOp:STENCIL[stencil.backDPfail.getIndex()],passOp:STENCIL[stencil.backPass.getIndex()]};
				}
			}

			p = device.createRenderPipeline(desc);
			current.pipelines.set(key,p);
		}
		pipelineState = {
			program:current, bits:bits, colorMask:pass.colorMask, stencilMasks:stencilMasks, stencilOps:stencilOps,
			depthBias:depthBias, slopeBias:slopeBias, depthReadOnly:depthReadOnly,
			colorFormats:colorFormats, depthFormat:depthFormat, streamLayout:streamLayout
		};
		lastPipeline = p;

		return p;
	}

	override function computeDispatch(x=1,y=1,z=1,barrier=true) {
		if(current == null || current.compute == null)throw "WebGPU: no compute shader selected";

		var active = encoder != null;
		if(active) finishPass(); else encoder = device.createCommandEncoder();

		var cp = encoder.beginComputePass();
		cp.setPipeline(current.compute);
		bind(current.vertex,0,cp);
		cp.dispatchWorkgroups(x,y,z);
		cp.end();
		if(!active)submit();
	}

	override function memoryBarrier() finishPass();

	override function copyBuffer(from:h3d.Buffer,to:h3d.Buffer,fromVertex=0,toVertex=0,vertexCount=-1):Bool {
		if(from.format.strideBytes != to.format.strideBytes) return false;
		if(vertexCount < 0) {if(from.vertices != to.vertices)return false;vertexCount=from.vertices;}
		var stride=from.format.strideBytes;
		if(((fromVertex*stride|toVertex*stride|vertexCount*stride)&3)!=0)return false;

		var a:BufferData=from.vbuf;var b:BufferData=to.vbuf;
		var active=encoder!=null;
		if(active)finishPass();else encoder=device.createCommandEncoder();
		encoder.copyBufferToBuffer(a.buf,fromVertex*stride,b.buf,toVertex*stride,vertexCount*stride);
		if(!active)submit();

		return true;
	}

	function bufferReadback(b:h3d.Buffer,startVertex:Int,vertexCount:Int):{staging:GPU_Buffer,offset:Int,size:Int} {
		var d:BufferData=b.vbuf;
		var offset=startVertex*b.format.strideBytes;
		var size=vertexCount*b.format.strideBytes;
		var aligned=offset&~3;
		var length=((offset+size+3)&~3)-aligned;
		var staging=device.createBuffer({size:length,usage:(MAP_READ:GPUBufferUsageFlags)|COPY_DST});
		var active=encoder!=null;
		if(active)finishPass();else encoder=device.createCommandEncoder();
		encoder.copyBufferToBuffer(d.buf,aligned,staging,0,length);
		device.queue.submit([encoder.finish()]);
		encoder=active?device.createCommandEncoder():null;

		return {staging:staging,offset:offset-aligned,size:size};
	}

	override function readBufferBytes(b:h3d.Buffer,startVertex:Int,vertexCount:Int,buf:haxe.io.Bytes,bufPos:Int) {
		#if hl
		var r=bufferReadback(b,startVertex,vertexCount);
		var bytes=haxe.io.Bytes.alloc(r.staging.size);
		if(!device.readBuffer(r.staging,bytes)){r.staging.destroy();throw "WebGPU buffer readback failed";}
		buf.blit(bufPos,bytes,r.offset,r.size);r.staging.destroy();
		#else
		throw "WebGPU browser buffer readback is asynchronous";
		#end
	}

	override function readBufferBytesAsync(b:h3d.Buffer,startVertex:Int,vertexCount:Int,buf:haxe.io.Bytes,bufPos:Int,callback:Void->Void) {
		#if js
		var r=bufferReadback(b,startVertex,vertexCount);
		r.staging.mapAsync(READ).then(_ -> {
			var bytes=haxe.io.Bytes.ofData(r.staging.getMappedRange());
			buf.blit(bufPos,bytes,r.offset,r.size);
			r.staging.unmap();r.staging.destroy();callback();
		},err -> { r.staging.destroy(); throw err; });
		#else
		readBufferBytes(b,startVertex,vertexCount,buf,bufPos);callback();
		#end
	}

	#if js
	override function capturePixelsAsync(tex:h3d.mat.Texture,layer:Int,mipLevel:Int,callback:hxd.Pixels->Void,?region:h2d.col.IBounds) {
		if(tex.isDepth() || mipLevel < 0 || mipLevel >= tex.mipLevels || layer < 0 || layer >= tex.layerCount)
			throw "WebGPU: invalid color texture readback";

		var d:TextureData=tex.t;
		var w=Std.int(Math.max(1,tex.width>>mipLevel)), h=Std.int(Math.max(1,tex.height>>mipLevel));
		var x=0,y=0;
		if(region!=null) {
			x=Std.int(Math.max(0,region.xMin));y=Std.int(Math.max(0,region.yMin));
			w=Std.int(Math.min(w,region.xMax))-x;h=Std.int(Math.min(h,region.yMax))-y;
			if(w<=0||h<=0)throw "WebGPU: empty readback region";
		}

		var format=tex.format;
		var stride=hxd.Pixels.calcStride(w,format), row=(stride+255)&~255;
		var staging=device.createBuffer({size:row*h,usage:(MAP_READ:GPUBufferUsageFlags)|COPY_DST});
		var active=encoder!=null;
		if(active)finishPass();else encoder=device.createCommandEncoder();
		encoder.copyTextureToBuffer({texture:d.tex,mipLevel:mipLevel,origin:{x:x,y:y,z:layer}},{buffer:staging,bytesPerRow:row,rowsPerImage:h},{width:w,height:h,depthOrArrayLayers:1});
		device.queue.submit([encoder.finish()]);
		encoder=active?device.createCommandEncoder():null;
		staging.mapAsync(READ).then(_ -> {
			var bytes=haxe.io.Bytes.ofData(staging.getMappedRange());
			var p=hxd.Pixels.alloc(w,h,format);
			for(i in 0...h)p.bytes.blit(i*stride,bytes,i*row,stride);
			staging.unmap();staging.destroy();
			callback(p);
		},err -> {staging.destroy();throw err;});
	}
	#end

	#if hl
	function readTexture(tex:GPUTexture,w:Int,h:Int,format:hxd.PixelFormat,mip=0,layer=0,x=0,y=0):hxd.Pixels {
		var stride = hxd.Pixels.calcStride(w,format);
		var row = (stride+255)&~255;
		var staging = device.createBuffer({size:row*h,usage:(MAP_READ:GPUBufferUsageFlags)|COPY_DST});
		var active = encoder != null;
		if(active) finishPass(); else encoder = device.createCommandEncoder();
		encoder.copyTextureToBuffer(tex,staging,w,h,row,mip,layer,x,y);
		device.queue.submit([encoder.finish()]);
		encoder = active ? device.createCommandEncoder() : null;

		var data = haxe.io.Bytes.alloc(row*h);
		if(!device.readBuffer(staging,data)) {staging.destroy();throw "WebGPU readback failed";}
		staging.destroy();

		var pixels = hxd.Pixels.alloc(w,h,format);
		for(y in 0...h) pixels.bytes.blit(y*stride,data,y*row,stride);

		return pixels;
	}

	override function capturePixels(tex:h3d.mat.Texture,layer:Int,mipLevel:Int,?region:h2d.col.IBounds):hxd.Pixels {
		if(tex.isDepth() || mipLevel < 0 || mipLevel >= tex.mipLevels || layer < 0 || layer >= tex.layerCount)
			throw "WebGPU: invalid color texture readback";

		var d:TextureData = tex.t;
		var w = Std.int(Math.max(1,tex.width >> mipLevel));
		var h = Std.int(Math.max(1,tex.height >> mipLevel));
		var x=0,y=0;
		if(region != null) {
			x=Std.int(Math.max(0,region.xMin));y=Std.int(Math.max(0,region.yMin));
			w=Std.int(Math.min(w,region.xMax))-x;h=Std.int(Math.min(h,region.yMax))-y;
			if(w <= 0 || h <= 0)throw "WebGPU: empty readback region";
		}

		return readTexture(d.tex,w,h,tex.format,mipLevel,layer,x,y);
	}

	override function captureRenderBuffer(pixels:hxd.Pixels) {
		if(screen == null) throw "WebGPU: no acquired render buffer";

		var p = readTexture(screen,screenWidth,screenHeight,surface.format == Bgra8unorm ? BGRA : RGBA);
		p.convert(pixels.format);
		pixels.bytes.blit(pixels.offset,p.bytes,p.offset,p.bytes.length-p.offset);
		p.dispose();
	}
	#end

	override function draw(ibuf:h3d.Buffer,startIndex:Int,ntriangles:Int) {
		if(pass.culling == Both || zone[2] == 0 || zone[3] == 0) return;
		if(pass.wireframe) throw "WebGPU: wireframe is not supported";
		startPass();
		var p = pipeline();
		if(boundPipeline != p) {
			renderPass.setPipeline(p);
			boundPipeline = p;
		}
		if(pass.stencil != null && boundStencil != pass.stencil.reference) {
			renderPass.setStencilReference(pass.stencil.reference);
			boundStencil = pass.stencil.reference;
		}
		if(boundZone == null || boundZone[0] != zone[0] || boundZone[1] != zone[1] || boundZone[2] != zone[2] || boundZone[3] != zone[3]) {
			renderPass.setScissorRect(zone[0],zone[1],zone[2],zone[3]);
			boundZone = zone;
		}
		bind(current.vertex,0);
		bind(current.fragment,1);
		for(i=>s in streams) if(boundVertices[i] != s.buffer) {
			renderPass.setVertexBuffer(i,s.buffer);
			boundVertices[i] = s.buffer;
		}

		var d:BufferData = ibuf.vbuf;
		var indexFormat:GPUIndexFormat = ibuf.format.strideBytes == 2 ? Uint16 : Uint32;
		if(boundIndex != d.buf || boundIndexFormat != indexFormat) {
			renderPass.setIndexBuffer(d.buf,indexFormat);
			boundIndex = d.buf;
			boundIndexFormat = indexFormat;
		}
		renderPass.drawIndexed(ntriangles*3,1,startIndex,0,0);
	}
}
#end
