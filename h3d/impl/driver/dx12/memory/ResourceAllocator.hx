package h3d.impl.driver.dx12.memory;

#if (bael && gfx_dx12)
import bael.d3d12.internal.D3D12Bindings as Dx12;
import bael.d3d12.resource.Resources.Heap;
import bael.d3d12.resource.Resources.ResourceAllocationInfo;
import bael.d3d12.resource.Resources.ResourceDesc;

import h3d.impl.allocator.FreeListAllocator;
import h3d.impl.allocator.ScalePolicy;
import h3d.impl.driver.dx12.resource.ResourceData;

class ResourceAllocator extends FreeListAllocator {
	public static inline var DEFAULT_ALIGN = 65536;
	static inline var SMALL_ALIGN = 4096;
	var pageSize : Int;
	var allocInfo = new ResourceAllocationInfo();

	public function new(pageSize:Int, buffers = false, targets = false) {
		this.pageSize = pageSize;
		var policy = new ScalePolicy(pageSize, 1);
		super(new ResourceMemoryType(buffers, targets), policy);
		name = buffers ? "BufferHeap" : targets ? "TargetHeap" : "TextureHeap";
	}

	public function getAllocSize(t:h3d.mat.Texture, desc:ResourceDesc) {
		if( t.flags.has(Is3D) || hxd.Pixels.calcDataSize(desc.width.low, desc.height, t.format) * t.layerCount > 65536 )
			return -1;
		desc.alignment = SMALL_ALIGN;
		Dx12.getResourceAllocationInfo(desc, allocInfo);
		if( allocInfo.alignment != SMALL_ALIGN || allocInfo.sizeInBytes.high != 0 || allocInfo.sizeInBytes.low <= 0 ) {
			desc.alignment = 0;
			return -1;
		}
		return allocInfo.sizeInBytes.low;
	}

	public function getTargetAllocSize(t:h3d.mat.Texture, desc:ResourceDesc, maxSize:Int) {
		if( t.mipLevels > 1 || t.layerCount > 1 || desc.sampleDesc.count > 1 )
			return -1;

		desc.alignment = 0;
		Dx12.getResourceAllocationInfo(desc, allocInfo);

		return allocInfo.sizeInBytes.high != 0 || allocInfo.sizeInBytes.low <= 0 || allocInfo.sizeInBytes.low > maxSize ? -1 : allocInfo.sizeInBytes.low;
	}

	public function allocResource(td:ResourceData, desc:ResourceDesc, size:Int, state:bael.d3d12.resource.Resources.ResourceState, ?clear:bael.d3d12.Types.ClearValue) {
		var memory = try alloc(size, null, desc.alignment.low == 0 ? DEFAULT_ALIGN : desc.alignment.low) catch( e : String ) {
			if( e == "Out of memory" )
				return null;
			throw e;
		}
		var heap : Heap = memory.page.ref;
		var res = Dx12.createPlacedResource(heap, memory.offset, desc, state, clear);
		if( res == null ) {
			free(memory);
			trim(pageSize);
			return null;
		}
		td.memory = memory;
		td.memoryAllocator = this;
		td.needsAliasingBarrier = true;
		return res;
	}

	public function freeResource(td:ResourceData) {
		if( td.memory == null )
			return;
		free(td.memory);
		td.memory = null;
		trim(pageSize);
	}
}
#end
