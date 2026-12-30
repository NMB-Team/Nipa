package hxd;

#if (!js && !macro && (gfx_webgpu || default_gfx_webgpu))
#error "WebGPU is only available on the JavaScript target"
#end

#if (hl && bael)
import bael.GraphicsDriver as BaelGraphicsDriver;
#end

final class GraphicsDriverConfig {
	static var current:GraphicsDriverApi = Auto;

	public static function setCurrent(api:GraphicsDriverApi):Void {
		#if !js
		if (api == "webgpu") throw "WebGPU is only available on the JavaScript target";
		#end
		current = api;
	}

	public static function getCurrent():GraphicsDriverApi {
		return current;
	}

	public static function getCurrentOrDefault():GraphicsDriverApi {
		return current == Auto ? getDefault() : current;
	}

	public static function usesDirectX():Bool {
		return switch (getCurrentOrDefault()) {
			case Dx11 | Dx12: true;
			default: false;
		}
	}

	public static function usesVulkan():Bool {
		return getCurrentOrDefault() == Vulkan;
	}

	public static function getDefault():GraphicsDriverApi {
		#if (js && gfx_webgpu)
		return WebGPU;
		#elseif (gfx_metal && default_gfx_metal)
		return Metal;
		#elseif default_gfx_dx12
		return Dx12;
		#elseif default_gfx_dx11
		return Dx11;
		#elseif default_gfx_vulkan
		return Vulkan;
		#elseif default_gfx_opengl
		return OpenGL;
		#elseif gfx_dx12
		return Dx12;
		#elseif gfx_dx11
		return Dx11;
		#elseif gfx_vulkan
		return Vulkan;
		#elseif gfx_metal
		return Metal;
		#else
		return OpenGL;
		#end
	}

	#if (hl && bael)
	@:noCompletion
	public static function getBaelPreferred():BaelGraphicsDriver {
		return switch (getCurrentOrDefault()) {
			case OpenGL | Auto: OpenGL;
			case Metal: Metal;
			case Vulkan: Vulkan;
			case Dx11: D3D11;
			case Dx12: D3D12;
		};
	}

	@:noCompletion
	public static function getBaelSupported():Array<BaelGraphicsDriver> {
		final supported = [];
		#if (gfx_opengl || (!gfx_dx11 && !gfx_dx12 && !gfx_vulkan && !gfx_metal))
		supported.push(OpenGL);
		#end
		#if gfx_metal
		supported.push(Metal);
		#end
		#if gfx_vulkan
		supported.push(Vulkan);
		#end
		#if gfx_dx11
		supported.push(D3D11);
		#end
		#if gfx_dx12
		supported.push(D3D12);
		#end
		return supported;
	}

	@:noCompletion
	public static function setFromBael(driver:BaelGraphicsDriver):Void {
		current = switch (driver) {
			case OpenGL: OpenGL;
			case Vulkan: Vulkan;
			case D3D11: Dx11;
			case D3D12: Dx12;
			case Metal: Metal;
			case None: Auto;
			default: throw "Unsupported Bael graphics driver: " + driver;
		};
	}
	#end
}
