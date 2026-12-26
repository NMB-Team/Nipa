package h3d.impl.driver.dx12;

#if (bael && gfx_dx12)
import bael.d3d12.Types.Address;
import bael.d3d12.command.Commands.CommandList;
import bael.d3d12.pipeline.RootSignature.RootSignature;

private class RootArgument {
	public var words = 0;
	public var data : hl.Bytes;
	public var table : Address;

	public function new() {}
}

// changing the root signature invalidates its arguments, even when it is rebound later
class RootBindings {
	var signature : RootSignature;
	var arguments : Array<RootArgument> = [];
	var count = 0;
	var compute : Bool;

	#if dx12_cpu_diagnostics
	var cpuDiagnostics:h3d.impl.driver.DriverCpuDiagnostics;
	#end

	public function new(compute) {
		this.compute = compute;
	}

	public function reset() {
		signature = null;
		for( i in 0...count ) {
			arguments[i].words = 0;
			arguments[i].table = cast 0;
		}
		count = 0;
	}

	public function bind(cmd : CommandList, sign : RootSignature) {
		if( signature != sign ) {
			reset();
			signature = sign;
		}

		setSignature(cmd);
	}

	public function clearTables() {
		for( i in 0...count ) arguments[i].table = cast 0;
	}

	inline function argument(index : Int) {
		while( arguments.length <= index ) arguments.push(new RootArgument());
		if( count <= index ) count = index + 1;
		return arguments[index];
	}

	public function table(cmd : CommandList, index : Int, address : Address) {
		argument(index).table = address;
		setTable(cmd, index, address);
	}

	public function constants(cmd : CommandList, index : Int, words : Int, data : hl.Bytes) {
		var arg = argument(index);
		if( arg.data == null ) arg.data = new hl.Bytes(64 * 4);
		arg.data.blit(0, data, 0, words * 4);
		arg.words = words;
		setConstants(cmd, index, words, data);
	}

	public function restore(cmd : CommandList) {
		if( signature == null ) return;

		setSignature(cmd);
		for( i in 0...count ) {
			var arg = arguments[i];
			if( arg.words > 0 ) setConstants(cmd, i, arg.words, arg.data);
			if( arg.table.value != 0 ) setTable(cmd, i, arg.table);
		}
	}

	inline function setSignature(cmd : CommandList) {
		if( compute ) cmd.setComputeRootSignature(signature);
		else cmd.setGraphicsRootSignature(signature);
	}

	inline function setTable(cmd : CommandList, index : Int, address : Address) {
		#if dx12_cpu_diagnostics
		final tableBindStart = cpuDiagnostics.start();
		#end
		if( compute ) cmd.setComputeRootDescriptorTable(index, address);
		else cmd.setGraphicsRootDescriptorTable(index, address);
		#if dx12_cpu_diagnostics
		cpuDiagnostics.record(DescriptorBind, tableBindStart);
		#end
	}

	inline function setConstants(cmd : CommandList, index : Int, words : Int, data : hl.Bytes) {
		if( compute ) cmd.setComputeRoot32BitConstants(index, words, data, 0);
		else cmd.setGraphicsRoot32BitConstants(index, words, data, 0);
	}
}
#end
