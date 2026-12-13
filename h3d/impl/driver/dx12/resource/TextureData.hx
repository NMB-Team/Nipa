package h3d.impl.driver.dx12.resource;

#if (bael && gfx_dx12)
import bael.d3d12.Types.DxgiFormat;
import bael.d3d12.resource.Resources.ResourceFlag;

import h3d.impl.driver.dx12.descriptor.BlockHeap;

class TextureData extends ResourceData {
	@:allow(h3d.impl.driver.dx12.DX12Driver)
	var indexed2DHandles:Map<Int, h3d.mat.TextureHandle>;
	@:allow(h3d.impl.driver.dx12.DX12Driver)
	var indexed2DViews:Map<Int, Int>;
	public var format : DxgiFormat;
	public var mipCount = 1;
	public var arraySize = 1;
	public var planeCount = 1;
	public var mipWriteFlag : Null<ResourceFlag>;
	public var uploadedMips : Array<Int>;
	public var initializedMipTargets : Array<Int>;

	public inline function subresource(mip : Int, layer : Int, plane : Int) {
		return mip + (layer + plane * arraySize) * mipCount;
	}

	#if (gfx_d3d12ma && !console)
	public var managed : ManagedTexture;
	#end
	public var color : h3d.Vector4;
	var clearColorChanges : Int;
	var cpuViewBits : Int = -1;
	var cpuViewIndex : Int = -1;
	var cpuViewsMap : Map<Int, Int>;

	inline public function getView(bits:Int) {
		if(cpuViewBits == bits)
			return cpuViewIndex;
		if(cpuViewsMap != null) {
			var idx = cpuViewsMap.get(bits);
			return idx != null ? idx : -1;
		}
		return -1;
	}

	public function setView(bits:Int, idx:Int) {
		if(cpuViewIndex < 0) {
			cpuViewIndex = idx;
			cpuViewBits = bits;
			return;
		}
		if(cpuViewsMap == null)
			cpuViewsMap = new Map();
		cpuViewsMap.set(bits, idx);
	}

	public function setClearColor(c:h3d.Vector4) {
		var color = color;
		if(clearColorChanges > 10 || (color.r == c.r && color.g == c.g && color.b == c.b && color.a == c.a))
			return false;
		clearColorChanges++;
		color.load(c);
		return true;
	}

	public function disposeViews(heap:BlockHeap) {
		if(cpuViewIndex >= 0) {
			heap.disposeIndex(cpuViewIndex);
			cpuViewIndex = -1;
			cpuViewBits = -1;
		}
		if(cpuViewsMap != null) {
			for(v in cpuViewsMap)
				heap.disposeIndex(v);
			cpuViewsMap = null;
		}
	}
}
#end
