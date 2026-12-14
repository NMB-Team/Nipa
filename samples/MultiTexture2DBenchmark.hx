//TARGETS=hl,hldx11,hldx12,hlvulkan

import h3d.impl.driver.Query;

@:access(h2d.SpriteBatch)
@:access(h2d.impl.BatchDrawState)
@:access(h2d.impl.QuadInstances)
class MultiTexture2DBenchmark extends hxd.App {
	override function update(dt:Float) {
		if( !@:privateAccess engine.ready ) return;

		try run() catch( error:haxe.Exception ) {
			Sys.stderr().writeString(error.details() + "\n");
			Sys.exit(1);
		}
	}

	function run() {
		final args = Sys.args();
		final backend = args[0];
		final count = Std.parseInt(args[1]);
		final textureCount = Std.parseInt(args[2]);
		final ordering = args[3];
		final samples = args[4] == null ? 20 : Std.parseInt(args[4]);
		final warmup = args[5] == null ? 8 : Std.parseInt(args[5]);
		if( hxd.GraphicsDriverConfig.getCurrentOrDefault() != backend )
			throw "Unexpected graphics backend";

		final pixels = hxd.Pixels.alloc(4, 4, RGBA);
		final tiles = [for( i in 0...textureCount ) {
			pixels.clear((i * 391337) | 0xC0000000);
			h2d.Tile.fromTexture(h3d.mat.Texture.fromPixels(pixels));
		}];
		pixels.dispose();

		final side = Math.ceil(Math.sqrt(count));
		final batch = new h2d.SpriteBatch(tiles[0], s2d);
		var random = 0x34937795;
		for( i in 0...count ) {
			random ^= random << 13;
			random ^= random >>> 17;
			random ^= random << 5;
			final index = ordering == "random" ? (random & 0x7FFFFFFF) % textureCount : Std.int(i * (textureCount / count));
			final sprite = batch.alloc(tiles[index]);
			sprite.x = (i % side) * 4.;
			sprite.y = Std.int(i / side) * 4.;
		}

		s2d.camera.setScale(s2d.width / (side * 4.), s2d.height / (side * 4.));
		final timestamps = backend == "dx12";
		final queryKind:h3d.impl.driver.QueryKind = timestamps ? TimeStamp : TimeElapsed;
		final queries:Array<Query> = timestamps || engine.hasFeature(Queries) ?
			[for( _ in 0...samples ) engine.driver.allocQuery(queryKind)] : [];
		final starts:Array<Query> = timestamps ? [for( _ in 0...samples ) engine.driver.allocQuery(TimeStamp)] : [];
		final buildTimes = [], gpuTimes = [], frameTimes = [];
		var buildStart = 0.;
		var active:Query = null;
		var activeStart:Query = null;
		var measure = false;
		s2d.mark = label -> {
			switch label {
			case "s2d draw":
				if( activeStart != null ) engine.driver.endQuery(activeStart);
				else if( active != null ) engine.driver.beginQuery(active);
				buildStart = haxe.Timer.stamp();
			case "vsync":
				if( measure ) buildTimes.push((haxe.Timer.stamp() - buildStart) * 1000.);
				if( active != null ) engine.driver.endQuery(active);
			default:
			}
		};

		final beforeWarmup = descriptorUpdates();
		for( _ in 0...warmup ) renderFrame();
		final before = descriptorUpdates();
		measure = true;
		for( i in 0...samples ) {
			active = queries[i];
			activeStart = starts[i];
			final start = haxe.Timer.stamp();
			renderFrame();
			frameTimes.push((haxe.Timer.stamp() - start) * 1000.);
		}

		final after = descriptorUpdates();
		final calls = engine.drawCalls;
		final rendered = Std.int(engine.drawTriangles * 0.5);
		if( rendered != count ) throw 'Expected $count rendered sprites, got $rendered';
		#if nipa_stage4_benchmark
		final bindingPath = "conventional";
		#else
		final bindingPath = batch.state.indexedBuffer == null ? "conventional" :
			(h2d.impl.QuadInstances.isArray(batch.state.packedMode) ? "array" : "bindless");
		#end
		final textureSelections = switch bindingPath {
			case "bindless": 0;
			case "array": 1;
			default: calls;
		};
		final buffers = engine.mem.bufferMemory;
		final textures = engine.mem.texMemory;
		final heap = hl.Gc.stats().currentMemory;

		s2d.mark = _ -> {};
		for( _ in 0...4 ) renderFrame();
		for( i in 0...queries.length ) {
			final query = queries[i];
			if( query == null ) continue;
			final start = starts[i];
			if( engine.driver.queryResultAvailable(query) && (start == null || engine.driver.queryResultAvailable(start)) ) {
				final origin = start == null ? 0. : engine.driver.queryResult(start);
				gpuTimes.push((engine.driver.queryResult(query) - origin) / 1000000.);
			}
			engine.driver.deleteQuery(query);
			if( start != null ) engine.driver.deleteQuery(start);
		}

		Sys.println('$backend,$count,$textureCount,$ordering,$bindingPath,$calls,$textureSelections,${before - beforeWarmup},${after - before},${median(buildTimes)},${median(frameTimes)},${median(gpuTimes)},${gpuTimes.length},$buffers,$textures,$heap');
		Sys.exit(0);
	}

	function descriptorUpdates():Float {
		#if gfx_vulkan
		final vulkan = Std.downcast(engine.driver, h3d.impl.driver.vulkan.VulkanDriver);
		if( vulkan != null )
			return vulkan.getBindlessDebugStats().descriptorUpdateCalls + vulkan.getDrawDebugStats().descriptorUpdates;
		#end
		#if (gfx_dx12 && dx12_descriptor_profile)
		if( Std.isOfType(engine.driver, h3d.impl.driver.dx12.DX12Driver) )
			return h3d.impl.driver.dx12.descriptor.DescriptorHeapBase.copyCalls;
		#end
		return Math.NaN;
	}

	function renderFrame() {
		hxd.Timer.frameCount++;
		if( !engine.render(s2d) ) throw "Benchmark frame skipped";
		engine.driver.present();
	}

	static function median(values:Array<Float>) {
		if( values.length == 0 ) return Math.NaN;
		values.sort(Reflect.compare);
		return values[values.length >> 1];
	}

	static function main() {
		hxd.System.BACKGROUND_WINDOW = true;
		hxd.GraphicsDriverConfig.setCurrent(Sys.args()[0]);
		new MultiTexture2DBenchmark();
		hxd.Window.getInstance().presentMode = Immediate;
	}
}
