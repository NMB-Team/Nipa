package h2d;

#if bael
import bael.video.VideoPlayerOptions;
#else
private typedef VideoPlayerOptions = Dynamic;
#end

#if (bael && (js || (hl && !usesys)))
import bael.video.VideoPlayer;
#end

#if (hl && bael && !usesys)
import bael.video.VideoFrame;
import bael.video.VideoPixelFormat;
import bael.video.VideoColorRange;
import bael.video.VideoColorSpace;
#end

/** video playback with Bael's native decoder or the browser's video element **/
class Video extends Drawable {

	#if (bael && (js || (hl && !usesys)))
	var player : VideoPlayer;
	var options : VideoPlayerOptions;
	var appliedVolume = -1.0;
	#end

	#if (hl && bael && !usesys)
	var frames : VideoFrames;
	var closeReader : Void -> Void;
	#elseif js
	var texture : h3d.mat.Texture;
	var frameVersion = -1;
	#if (dx12 && !gfx_webgpu)
	var videoContext : js.html.CanvasRenderingContext2D;
	#end
	#end

	var tile : Tile;

	public var videoWidth(default, null) = 0;
	public var videoHeight(default, null) = 0;
	public var playing(get, set) : Bool;
	public var time(get, never) : Float;
	public var duration(get, never) : Float;
	public var loop(default, set) = false;
	public var volume(default, set) = 1.0;

	public function new(?parent, ?options : VideoPlayerOptions) {
		super(parent);
		smooth = true;

		#if (bael && (js || (hl && !usesys)))
		this.options = options == null ? {} : Reflect.copy(options);
		loop = this.options.loop == true;
		volume = this.options.volume == null ? 1.0 : this.options.volume;
		#end
	}

	public dynamic function onError(msg : String) {}
	public dynamic function onEnd() {}

	function get_playing() {
		#if (bael && (js || (hl && !usesys)))
		return player != null && player.isPlaying;
		#else
		return false;
		#end
	}

	function set_playing(value : Bool) {
		if (value)
			play();
		else
			pause();

		return get_playing();
	}

	function get_time() {
		#if (bael && (js || (hl && !usesys)))
		return player == null ? 0.0 : player.time;
		#else
		return 0.0;
		#end
	}

	function get_duration() {
		#if (bael && (js || (hl && !usesys)))
		return player == null ? 0.0 : player.duration;
		#else
		return 0.0;
		#end
	}

	function set_loop(value : Bool) {
		#if (bael && (js || (hl && !usesys)))
		if (player != null)
			player.setLoop(value);
		#end

		return loop = value;
	}

	function set_volume(value : Float) {
		value = Math.max(0, Math.min(1, value));

		volume = value;

		#if (bael && (js || (hl && !usesys)))
		updateVolume();
		#end

		return value;
	}

	public function play() {
		#if (bael && (js || (hl && !usesys)))
		if (player != null)
			player.play();
		#end
	}

	public function pause() {
		#if (bael && (js || (hl && !usesys)))
		if (player != null)
			player.pause();
		#end
	}

	public function stop() {
		#if (bael && (js || (hl && !usesys)))
		if (player != null)
			player.stop();
		#end
	}

	public function seek(seconds : Float) {
		#if (bael && (js || (hl && !usesys)))
		if (player != null)
			player.seek(seconds);
		#end
	}

	/** closes the current video and releases its textures; this object can be reused **/
	public function dispose() {
		#if (bael && (js || (hl && !usesys)))
		final previous = player;
		player = null;
		appliedVolume = -1.0;

		if (previous != null)
			previous.dispose();
		#end

		#if (hl && bael && !usesys)
		if (closeReader != null) {
			final close = closeReader;
			closeReader = null;
			close();
		}

		if (frames != null) {
			frames.dispose();
			frames = null;
		}
		#elseif js
		if (texture != null) {
			texture.dispose();
			texture = null;
		}

		frameVersion = -1;
		#if (dx12 && !gfx_webgpu)
		videoContext = null;
		#end
		#end

		tile = null;
		videoWidth = 0;
		videoHeight = 0;
		invalidateCullingBounds();
	}

	#if (bael && (js || (hl && !usesys)))
	function createPlayer(onReady : Void -> Void, threaded : Bool) {
		final config : VideoPlayerOptions = Reflect.copy(options);
		config.loop = loop;
		appliedVolume = volume * hxd.snd.Manager.getMasterVolume();
		config.volume = appliedVolume;
		config.threadedDecode = threaded && config.threadedDecode != false;

		final instance = new VideoPlayer(config);
		player = instance;

		instance.onError = function(message) {
			if (player != instance)
				return;

			dispose();
			onError(message);
		};

		instance.onFinish = function() {
			if (player == instance)
				onEnd();
		};

		instance.onReady = function() {
			if (player != instance)
				return;

			videoWidth = instance.width;
			videoHeight = instance.height;

			if (onReady != null)
				onReady();
		};

		#if hl
		instance.onFrame = function(frame) {
			if (player != instance)
				return;

			if (frames == null)
				frames = new VideoFrames(this);

			final next = frames.upload(frame);

			if (next != tile) {
				tile = next;
				invalidateCullingBounds();
			}

			videoWidth = frame.width;
			videoHeight = frame.height;
		};
		#end

		return instance;
	}

	function updateVolume() {
		final next = volume * hxd.snd.Manager.getMasterVolume();

		if (player != null && appliedVolume != next) {
			appliedVolume = next;
			player.setVolume(next);
		}
	}
	#end

	/** opens a native file path or a browser URL **/
	public function loadFile(path : String, ?onReady : Void -> Void) {
		dispose();

		#if (bael && (js || (hl && !usesys)))
		final instance = createPlayer(onReady, true);
		try {
			instance.open(path);
		} catch (error : Dynamic) {
			if (player == instance) {
				dispose();
				onError(Std.string(error));
			} else {
				throw error;
			}
		}
		#else
		onError("Video playback is not supported on this platform");
		#end
	}

	/** opens a resource, including a video stored in a native PAK archive **/
	public function loadResource(res : hxd.res.Resource, ?onReady : Void -> Void) {
		dispose();

		#if (hl && bael && !usesys)
		final entry = res.entry;
		final local = Std.downcast(entry, hxd.fs.LocalFileSystem.LocalEntry);

		if (local != null) {
			loadFile(@:privateAccess local.fs.getAbsolutePath(local), onReady);
			return;
		}

		var instance : VideoPlayer = null;

		try {
			final reader = hxd.fmt.pak.FileSystem.openEntryReader(entry);
			if (reader != null)
				closeReader = reader.close;

			instance = createPlayer(onReady, reader != null);

			if (reader == null) {
				// not all resource filesystems support concurrent reads
				instance.openReader((bytes, pos, len) -> entry.readBytes(bytes, 0, pos, len), entry.size);
			} else {
				instance.openReader(reader.read, entry.size);
			}
		} catch (error : Dynamic) {
			if (instance == null || player == instance) {
				dispose();
				onError(Std.string(error));
			} else {
				throw error;
			}
		}
		#elseif (js && bael)
		final instance = createPlayer(onReady, true);
		final mime = switch res.entry.extension {
			case "mp4", "m4v": "video/mp4";
			case "webm": "video/webm";
			case "ogv", "ogg": "video/ogg";
			case "mov": "video/quicktime";
			default: null;
		};

		try {
			instance.openBytes(res.entry.getBytes(), mime);
		} catch (error : Dynamic) {
			if (player == instance) {
				dispose();
				onError(Std.string(error));
			} else {
				throw error;
			}
		}
		#else
		onError("Video playback is not supported on this platform");
		#end
	}

	override function draw(ctx : RenderContext) {
		if (tile != null)
			ctx.drawTile(this, tile);
	}

	#if js
	@:access(h3d.mat.Texture)
	#end
	override function sync(ctx : RenderContext) {
		super.sync(ctx);

		#if (bael && (js || (hl && !usesys)))
		final instance = player;
		if (instance == null)
			return;

		updateVolume();
		instance.update(ctx.elapsedTime);
		if (player != instance || !instance.ready)
			return;

		#if js
		if (instance.frameVersion == frameVersion || instance.element.readyState < 2)
			return;

		videoWidth = instance.width;
		videoHeight = instance.height;

		if (texture == null || texture.width != videoWidth || texture.height != videoHeight) {
			if (texture != null)
				texture.dispose();

			#if gfx_webgpu
			// external image copies require render attachment usage
			texture = new h3d.mat.Texture(videoWidth, videoHeight, [Dynamic, Target]);
			#else
			texture = new h3d.mat.Texture(videoWidth, videoHeight, [Dynamic]);
			#end
			tile = Tile.fromTexture(texture);
			invalidateCullingBounds();
		}

		#if (dx12 && !gfx_webgpu)
		if (videoContext == null || videoContext.canvas.width != videoWidth || videoContext.canvas.height != videoHeight) {
			final canvas = js.Browser.document.createCanvasElement();
			canvas.width = videoWidth;
			canvas.height = videoHeight;
			videoContext = canvas.getContext2d({ willReadFrequently : true });
		}

		videoContext.drawImage(instance.element, 0, 0);
		final pixels = videoContext.getImageData(0, 0, videoWidth, videoHeight).data;
		texture.uploadPixels(new hxd.Pixels(videoWidth, videoHeight, haxe.io.Bytes.ofData(pixels.buffer), RGBA));
		#else
		texture.alloc();
		texture.checkSize(videoWidth, videoHeight, 0);

		final driver = @:privateAccess texture.mem.driver;
		#if gfx_webgpu
		@:privateAccess cast(driver, h3d.impl.driver.webgpu.WebGPUDriver).uploadTextureVideoElement(texture, instance.element, 0, 0);
		#else
		@:privateAccess cast(driver, h3d.impl.driver.opengl.OpenGLDriver).uploadTextureVideoElement(texture, instance.element, 0, 0);
		#end
		texture.flags.set(WasCleared);
		driver.checkMipMapGen(texture, 0, 0);
		#end

		frameVersion = instance.frameVersion;
		#end
		#end
	}

	override function getBoundsRec(relativeTo : Object, out : h2d.col.Bounds, forSize : Bool) {
		super.getBoundsRec(relativeTo, out, forSize);

		if (tile != null)
			addBounds(relativeTo, out, tile.dx, tile.dy, tile.width, tile.height);
	}
}

#if (hl && bael && !usesys)

private class VideoFrames {

	final owner : Video;
	final white : h3d.mat.Texture;
	final packed : Array<haxe.io.Bytes> = [null, null, null];

	var tile : Tile;
	var planes : Array<h3d.mat.Texture> = [];
	var shader : VideoPlaneShader;
	var pixelFormat : VideoPixelFormat;
	var width = 0;
	var height = 0;

	public function new(owner : Video) {
		this.owner = owner;
		white = Tile.fromColor(0xFFFFFF).getTexture();
	}

	public function upload(frame : VideoFrame) : Tile {
		if (tile == null || width != frame.width || height != frame.height || pixelFormat != frame.format)
			allocate(frame);

		switch frame.format {
		case RGBA:
			uploadPlane(0, frame.y, frame.yStride, RGBA);
		case NV12:
			uploadPlane(0, frame.y, frame.yStride, R8);
			uploadPlane(1, frame.uv, frame.uvStride, RG8);
			shader.setMatrix(frame.colorSpace, frame.colorRange, frame.height);
		case YUV420P:
			uploadPlane(0, frame.y, frame.yStride, R8);
			uploadPlane(1, frame.u, frame.uStride, R8);
			uploadPlane(2, frame.v, frame.vStride, R8);
			shader.setMatrix(frame.colorSpace, frame.colorRange, frame.height);
		default:
			throw "Unsupported video pixel format: " + frame.format;
		}

		return tile;
	}

	function allocate(frame : VideoFrame) {
		dispose();

		width = frame.width;
		height = frame.height;
		pixelFormat = frame.format;

		switch frame.format {
		case RGBA:
			final texture = new h3d.mat.Texture(width, height, [Dynamic], RGBA);
			planes.push(texture);
			tile = Tile.fromTexture(texture);
		case YUV420P, NV12:
			final nv12 = frame.format == NV12;
			planes.push(new h3d.mat.Texture(width, height, [Dynamic], R8));
			planes.push(new h3d.mat.Texture(frame.planeWidths[1], frame.planeHeights[1], [Dynamic], nv12 ? RG8 : R8));

			if (!nv12)
				planes.push(new h3d.mat.Texture(frame.planeWidths[2], frame.planeHeights[2], [Dynamic], R8));

			// a white tile supplies geometry without allocating a full-size RGBA texture
			tile = Tile.fromTexture(white);
			tile.scaleToSize(width, height);

			shader = new VideoPlaneShader();
			shader.useNV12 = nv12;
			shader.yTexture = planes[0];
			shader.uTexture = nv12 ? white : planes[1];
			shader.vTexture = nv12 ? white : planes[2];
			shader.uvTexture = nv12 ? planes[1] : white;
			shader.setMatrix(frame.colorSpace, frame.colorRange, height);
			owner.addShader(shader);
		default:
			throw "Unsupported video pixel format: " + frame.format;
		}

	}

	function uploadPlane(index : Int, source : haxe.io.Bytes, stride : Int, format : hxd.PixelFormat) {
		final texture = planes[index];
		final rowSize = hxd.Pixels.calcStride(texture.width, format);
		var bytes = source;

		if (stride != rowSize) {
			final size = rowSize * texture.height;
			bytes = packed[index];

			if (bytes == null || bytes.length < size) {
				bytes = haxe.io.Bytes.alloc(size);
				packed[index] = bytes;
			}

			for (row in 0...texture.height)
				bytes.blit(row * rowSize, source, row * stride, rowSize);
		}

		// the driver copies these bytes during upload; the decoded frame is borrowed
		texture.uploadPixels(new hxd.Pixels(texture.width, texture.height, bytes, format));
	}

	public function dispose() {
		if (shader != null) {
			owner.removeShader(shader);
			shader = null;
		}

		for (texture in planes)
			texture.dispose();

		planes.resize(0);
		tile = null;
	}
}

private class VideoPlaneShader extends hxsl.Shader {

	static var SRC = {
		@param var yTexture : Sampler2D;
		@param var uTexture : Sampler2D;
		@param var vTexture : Sampler2D;
		@param var uvTexture : Sampler2D;
		@param var useNV12 : Bool;
		@param var fullRange : Bool;
		@param var coefficients : Vec4;
		var calculatedUV : Vec2;
		var pixelColor : Vec4;

		function fragment() {
			var y = yTexture.get(calculatedUV).r;
			var uv = vec2(0., 0.);

			if (useNV12)
				uv = uvTexture.get(calculatedUV).rg;
			else
				uv = vec2(uTexture.get(calculatedUV).r, vTexture.get(calculatedUV).r);

			uv -= vec2(128. / 255.);
			if (!fullRange) {
				y = (y - 16. / 255.) * (255. / 219.);
				uv *= (255. / 224.);
			}

			var r = y + coefficients.x * uv.y;
			var g = y + coefficients.y * uv.x + coefficients.z * uv.y;
			var b = y + coefficients.w * uv.x;
			pixelColor *= vec4(r, g, b, 1.);
		}
	}

	var currentSpace : Null<VideoColorSpace>;
	var currentRange : Null<VideoColorRange>;

	public function setMatrix(space : Null<VideoColorSpace>, range : Null<VideoColorRange>, height : Int) {
		if (space == null || space == VideoColorSpace.Unspecified)
			space = height <= 576 ? VideoColorSpace.SMPTE170M : VideoColorSpace.BT709;

		if (range == null || range == VideoColorRange.Unspecified)
			range = VideoColorRange.Limited;

		if (space != currentSpace) {
			currentSpace = space;

			switch space {
			case BT470BG, SMPTE170M:
				coefficients.set(1.4020, -0.344136, -0.714136, 1.7720);
			case BT2020NCL:
				coefficients.set(1.4746, -0.164553, -0.571353, 1.8814);
			case FCC:
				coefficients.set(1.4, -0.331864, -0.711864, 1.78);
			case SMPTE240M:
				coefficients.set(1.576, -0.226622, -0.476622, 1.826);
			default:
				coefficients.set(1.5748, -0.187324, -0.468124, 1.8556);
			}
		}

		if (range != currentRange) {
			currentRange = range;
			fullRange = range == VideoColorRange.Full;
		}
	}
}
#end
