package hxd.snd;

import hxd.snd.Driver;
import hxd.System as HSystem;

/** Procedural stereo PCM playback. The callback runs on the Haxe main thread. */
@:access(hxd.snd.Manager)
@:allow(hxd.snd.Manager)
class NativeChannel {
	static var channels:Array<NativeChannel> = [];
	static var update:haxe.MainLoop.MainEvent;

	var driver:Driver;
	var src:SourceHandle;
	var buffers:Array<BufferHandle>;
	var output:haxe.io.Float32Array;
	var started = false;

	public var bufferSamples(default, null):Int;
	public var sampleRate(default, null):Int = 44100;

	public function new(bufferSamples:Int) {
		if (bufferSamples <= 0) throw "Invalid audio buffer size";

		this.bufferSamples = bufferSamples;
		#if (bael && (hl || js) && !usesys)
		driver = Manager.get().driver;

		if (driver == null) return;

		sampleRate = (cast driver : hxd.snd.bael.Driver).getSampleRate();
		output = new haxe.io.Float32Array(bufferSamples * 2);
		src = driver.createSource();
		buffers = [];

		// queue about 50 ms of audio to cover slow frames
		final count = Std.int(Math.max(2, Math.min(64, Math.ceil(sampleRate * .05 / bufferSamples))));

		try {
			for (_ in 0...count) {
				final b = driver.createBuffer();
				buffers.push(b);
				fill(b);

				if (src == null) return;
			}
		} catch (e:Dynamic) {
			stop();

			throw e;
		}

		if (HSystem.isDisplayReady()) start();
		else HSystem.onDisplayReady(start);

		channels.push(this);

		if (update == null) {
			update = haxe.MainLoop.add(function() {
				for (c in channels.copy()) c.onUpdate();
			});
			update.isBlocking = false;
		}
		#end
	}

	function start() {
		if (src != null && !started) {
			started = true;
			driver.playSource(src);
		}
	}

	function fill(b:BufferHandle) {
		onSample(output);

		if (src == null) return;

		final bytes = output.view.buffer;
		driver.setBufferData(b, bytes, bufferSamples * 8, F32, 2, sampleRate);
		driver.queueBuffer(src, b, 0, false);
	}

	function onUpdate() {
		if (!started || src == null) return;

		final processed = driver.getProcessedBuffers(src);

		for (_ in 0...processed) {
			if (src == null) return;

			final b = buffers.shift();
			driver.unqueueBuffer(src, b);
			buffers.push(b);
			fill(b);
		}
	}

	function onSample(out:haxe.io.Float32Array) {}

	public function stop() {
		if (src == null) return;

		channels.remove(this);
		driver.stopSource(src);
		driver.destroySource(src);
		src = null;

		for (buffer in buffers) driver.destroyBuffer(buffer);
		buffers = [];
		output = null;
		started = false;

		if (channels.length == 0 && update != null) {
			update.stop();
			update = null;
		}
	}

	static function stopAll() {
		for (channel in channels.copy()) channel.stop();
	}
}
