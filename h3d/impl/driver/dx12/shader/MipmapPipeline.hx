package h3d.impl.driver.dx12.shader;

#if (bael && gfx_dx12)
import bael.d3d12.Types.DxgiFormat;
import bael.d3d12.descriptor.DescriptorHeap.DescriptorRange;
import bael.d3d12.internal.D3D12Bindings as Driver;
import bael.d3d12.pipeline.Pipeline.ComputePipelineStateDesc;
import bael.d3d12.pipeline.Pipeline.GraphicsPipelineStateDesc;
import bael.d3d12.pipeline.Pipeline.PipelineState;
import bael.d3d12.pipeline.RootSignature.RootParameterConstants;
import bael.d3d12.pipeline.RootSignature.RootParameterDescriptorTable;
import bael.d3d12.pipeline.RootSignature.RootSignature;
import bael.d3d12.pipeline.RootSignature.RootSignatureDesc;
import bael.d3d12.shader.ShaderCompiler;

class MipmapPipeline {
	public var signature(default, null) : RootSignature;
	public var pipeline(default, null) : PipelineState;
	var pixels : haxe.io.Bytes;
	var vertex : haxe.io.Bytes;

	public function new(compiler : ShaderCompiler, volume : Bool, compute : Bool) {
		var sourceType = volume ? "Texture3D" : "Texture2DArray";
		var destSize = volume ? "max(size / 2, 1)" : "uint3(max(size.xy / 2, 1), size.z)";
		var source = '
${sourceType}<float4> sourceMip : register(t0);

uint3 sourceSize() {
	uint3 size;
	sourceMip.GetDimensions(size.x, size.y, size.z);
	return size;
}

float4 filterMip(uint3 pixel, uint3 size, uint3 destSize) {
	// compute exact texel coverage with integer coordinates, including odd edges
	uint3 begin = pixel * size;
	uint3 end = begin + size;
	uint3 first = begin / destSize;
	uint3 last = (end - 1) / destSize;

	float4 sum = 0;
	for (uint z = first.z; z <= last.z; ++z) {
		uint wz = min(end.z, (z + 1) * destSize.z) - max(begin.z, z * destSize.z);
		for (uint y = first.y; y <= last.y; ++y) {
			uint wy = min(end.y, (y + 1) * destSize.y) - max(begin.y, y * destSize.y);
			for (uint x = first.x; x <= last.x; ++x) {
				uint wx = min(end.x, (x + 1) * destSize.x) - max(begin.x, x * destSize.x);
				float weight = (float(wx) / size.x) * (float(wy) / size.y) * (float(wz) / size.z);
				sum += sourceMip.Load(int4(x, y, z, 0)) * weight;
			}
		}
	}
	return sum;
}';
		if( compute ) {
			var shader = compiler.compile(source + '
RW${sourceType}<float4> destMip : register(u0);

[numthreads(8, 8, 1)]
void main(uint3 pixel : SV_DispatchThreadID) {
	uint3 size = sourceSize();
	uint3 destSize = ${destSize};
	if (all(pixel < destSize))
		destMip[pixel] = filterMip(pixel, size, destSize);
}', "cs_6_1", []);
			signature = makeSignature(true);
			var desc = new ComputePipelineStateDesc();
			desc.rootSignature = signature;
			desc.cs.shaderBytecode = shader;
			desc.cs.bytecodeLength = shader.length;
			pipeline = Driver.createComputePipelineState(desc);
			if( pipeline == null ) {
				release();
				throw "Failed to create DX12 mipmap compute pipeline";
			}
		} else {
			vertex = compiler.compile('
float4 main(uint id : SV_VertexID) : SV_Position {
	float2 corner = float2((id << 1) & 2, id & 2);
	return float4(corner * float2(2, -2) + float2(-1, 1), 0, 1);
}', "vs_6_1", []);
			pixels = compiler.compile(source + '
cbuffer MipLayer : register(b0) { uint layer; }

float4 main(float4 position : SV_Position) : SV_Target {
	uint3 size = sourceSize();
	return filterMip(uint3(uint2(position.xy), layer), size, ${destSize});
}', "ps_6_1", []);
			signature = makeSignature(false);
		}
	}

	public function graphicsPipeline(format : DxgiFormat) : PipelineState {
		var desc = new GraphicsPipelineStateDesc();
		desc.rootSignature = signature;
		desc.vs.shaderBytecode = vertex;
		desc.vs.bytecodeLength = vertex.length;
		desc.ps.shaderBytecode = pixels;
		desc.ps.bytecodeLength = pixels.length;
		desc.sampleMask = -1;
		desc.sampleDesc.count = 1;
		desc.primitiveTopologyType = TRIANGLE;
		desc.rasterizerState.fillMode = SOLID;
		desc.rasterizerState.cullMode = NONE;
		desc.rasterizerState.depthClipEnable = true;
		var blend = desc.blendState.renderTargets[0];
		blend.srcBlend = blend.srcBlendAlpha = ONE;
		blend.dstBlend = blend.dstBlendAlpha = ZERO;
		blend.blendOp = blend.blendOpAlpha = ADD;
		blend.renderTargetWriteMask = 15;

		desc.depthStencilDesc.depthFunc = ALWAYS;
		desc.numRenderTargets = 1;
		desc.rtvFormats[0] = format;

		var state : PipelineState = Driver.createGraphicsPipelineState(desc);
		if( state == null ) throw 'Failed to create DX12 mipmap graphics pipeline for format ${cast(format, Int)}';
		return state;
	}

	public function release() {
		if( pipeline != null ) (cast pipeline : bael.d3d12.resource.Resources.Dx12Resource).release();
		if( signature != null ) (cast signature : bael.d3d12.resource.Resources.Dx12Resource).release();
	}

	static function makeSignature(compute : Bool) {
		var ranges = hl.CArray.alloc(DescriptorRange, compute ? 2 : 1);
		ranges[0].rangeType = SRV;
		ranges[0].numDescriptors = 1;

		if( compute ) {
			ranges[1].rangeType = UAV;
			ranges[1].numDescriptors = 1;
			ranges[1].offsetInDescriptorsFromTableStart = 1;
		}

		var params = hl.CArray.alloc(RootParameterDescriptorTable, compute ? 1 : 2);
		params[0].parameterType = DESCRIPTOR_TABLE;
		params[0].numDescriptorRanges = compute ? 2 : 1;
		params[0].descriptorRanges = ranges;
		params[0].shaderVisibility = compute ? ALL : PIXEL;

		if( !compute ) {
			var constants : RootParameterConstants = bael.internal.NativeCast.unsafeCastTo(params[1]);
			constants.parameterType = CONSTANTS;
			constants.num32BitValues = 1;
			constants.shaderVisibility = PIXEL;
		}

		var desc = new RootSignatureDesc();
		desc.numParameters = compute ? 1 : 2;
		desc.parameters = cast params;

		var size = 0;
		var bytes = Driver.serializeRootSignature(desc, 1, size);
		if( bytes == null ) throw "Failed to serialize DX12 mipmap root signature";
		var signature = new RootSignature(bytes, size);
		if( signature == null ) throw "Failed to create DX12 mipmap root signature";
		return signature;
	}
}
#end
