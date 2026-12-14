//TARGETS=hl,hldx11,hldx12,hlvulkan

import h3d.impl.driver.Query;

class IncrementalSceneBenchmark extends hxd.App {
	static inline var WARMUP = 8;
	static inline var SAMPLES = 20;

	override function update(dt:Float) {
		if( !@:privateAccess engine.ready ) return;

		var args = Sys.args();
		var backend = args[0];
		var count = Std.parseInt(args[1]);
		var visibility = Std.parseFloat(args[2]);
		var mutation = Std.parseFloat(args[3]);
		var kind = args.length > 4 && args[4] == "objects" ? "objects" : "batch";
		if( hxd.GraphicsDriverConfig.getCurrentOrDefault() != backend )
			throw "Unexpected graphics backend";

		var tile = h2d.Tile.fromColor(0xF0FF70, 4, 4);
		var world = new h2d.World(s2d, 32);
		var batch = kind == "batch" ? new h2d.SpriteBatch(tile, world) : null;
		var sprites = [];
		var objects = [];
		var side = Math.ceil(Math.sqrt(count));

		for( i in 0...count ) {
			var x = (i % side) * 8 + 4.;
			var y = Std.int(i / side) * 8 + 4.;
			if( batch != null ) {
				var sprite = batch.alloc(tile);
				sprite.x = x;
				sprite.y = y;
				sprite.a = 0.75;
				sprites.push(sprite);
			} else {
				if( i % 256 == 0 ) world = new h2d.World(s2d, 32);
				var bitmap = new h2d.Bitmap(tile, world);
				bitmap.setPosition(x, y);
				bitmap.alpha = 0.75;
				objects.push(bitmap);
			}
		}

		var span = Math.sqrt(visibility) * side * 8;
		if( visibility > 0 ) s2d.camera.setScale(s2d.width / span, s2d.height / span);
		else s2d.camera.x = (side + 1) * 8;

		var queries : Array<Query> = [];
		if( engine.hasFeature(Queries) )
			for( _ in 0...SAMPLES ) queries.push(engine.driver.allocQuery(TimeElapsed));

		var updateTimes = [], syncTimes = [], drawTimes = [], gpuTimes = [], overhead = [], upload = [];
		var syncStart = 0., drawStart = 0.;
		var active : Query = null;
		var frame = 0;
		s2d.mark = label -> {
			switch label {
			case "s2d sync":
				syncStart = haxe.Timer.stamp();
			case "s2d draw":
				if( active != null ) engine.driver.beginQuery(active);
				drawStart = haxe.Timer.stamp();
				if( frame >= WARMUP ) syncTimes.push((drawStart - syncStart) * 1000);
			case "vsync":
				if( frame >= WARMUP ) drawTimes.push((haxe.Timer.stamp() - drawStart) * 1000);
				if( active != null ) engine.driver.endQuery(active);
			default:
			}
		};

		var changed = Std.int(count * mutation);
		for( i in 0...(WARMUP + SAMPLES) ) {
			frame = i;
			active = i < WARMUP ? null : queries[i - WARMUP];
			var start = Std.int((i * 193.) % count);
			var updateStart = haxe.Timer.stamp();
			for( j in 0...changed ) {
				var slot = start + j;
				if( slot >= count ) slot -= count;
				var x = (slot % side) * 8 + (i % 2 == 0 ? 4.25 : 4.75);
				if( batch != null ) sprites[slot].x = x;
				else objects[slot].x = x;
			}
			var drawFrameStart = haxe.Timer.stamp();
			#if nipa_measure_instance_uploads
			var beforeUpload = @:privateAccess h2d.impl.QuadInstances.uploadedBytes;
			#end

			hxd.Timer.frameCount++;
			if( !engine.render(s2d) ) throw "Benchmark frame skipped";
			engine.driver.present();

			if( i >= WARMUP ) {
				updateTimes.push((drawFrameStart - updateStart) * 1000);
				var index = i - WARMUP;
				overhead.push((haxe.Timer.stamp() - drawFrameStart) * 1000 - syncTimes[index] - drawTimes[index]);
				#if nipa_measure_instance_uploads
				upload.push(@:privateAccess h2d.impl.QuadInstances.uploadedBytes - beforeUpload);
				#else
				upload.push(engine.drawTriangles * 24.);
				#end
			}
		}

		var drawn = Std.int(engine.drawTriangles * 0.5);
		var calls = engine.drawCalls;
		var gpuBufferBytes = engine.mem.bufferMemory;
		var stagingBytes = 0.;
		var fenceMs = Math.NaN;
		#if gfx_vulkan
		var vulkan = Std.downcast(engine.driver, h3d.impl.driver.vulkan.VulkanDriver);
		if( vulkan != null ) {
			for( pages in @:privateAccess vulkan.uploadManager.frames )
				for( page in pages ) stagingBytes += page.capacity;
			#if nipa_measure_instance_uploads
			fenceMs = @:privateAccess vulkan.frameFenceWaitSeconds * 1000;
			#end
		}
		#end
		var heapBytes = hl.Gc.stats().currentMemory;
		#if (gfx_dx12 && dx12_graph_profile)
		var dx12 = Std.downcast(engine.driver, h3d.impl.driver.dx12.DX12Driver);
		if( dx12 != null ) fenceMs = dx12.frameFenceWaitSeconds * 1000;
		#end

		s2d.mark = _ -> {};
		for( _ in 0...4 ) {
			hxd.Timer.frameCount++;
			engine.render(s2d);
			engine.driver.present();
		}
		for( q in queries ) {
			if( q == null ) continue;
			if( engine.driver.queryResultAvailable(q) ) gpuTimes.push(engine.driver.queryResult(q) / 1000000.);
			engine.driver.deleteQuery(q);
		}

		Sys.println('incremental,$backend,$kind,$count,$visibility,$mutation,$drawn,$calls,${median(updateTimes)},${median(syncTimes)},${median(drawTimes)},${median(gpuTimes)},${gpuTimes.length},${median(upload)},$gpuBufferBytes,$stagingBytes,$heapBytes,${median(overhead)},$fenceMs');
		Sys.exit(0);
	}

	static function median(values:Array<Float>) {
		if( values.length == 0 ) return Math.NaN;
		values.sort(Reflect.compare);
		return values[values.length >> 1];
	}

	static function main() {
		hxd.System.BACKGROUND_WINDOW = true;
		hxd.GraphicsDriverConfig.setCurrent(Sys.args()[0]);
		new IncrementalSceneBenchmark();
		hxd.Window.getInstance().presentMode = Immediate;
	}
}
