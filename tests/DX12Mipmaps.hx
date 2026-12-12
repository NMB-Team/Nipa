import h3d.mat.Texture;
import h3d.mat.Texture3D;
import h3d.mat.TextureArray;
import hxd.PixelFormat;
import hxd.Pixels;

private class MipSample extends h3d.shader.ScreenShader {
	static var SRC = {
		@param var texture : Sampler2D;

		function fragment() {
			pixelColor = texture.get(calculatedUV);
		}
	}
}

private class BindlessMipSample extends h3d.shader.ScreenShader {
	static var SRC = {
		@param var texture : TextureHandle;

		function fragment() {
			var source : Sampler2D;
			resolveSampler(texture, source);
			pixelColor = source.get(calculatedUV);
		}
	}
}

private class MipCounter extends hxsl.Shader {
	static var SRC = {
		@param var counter : RWBuffer<Vec4>;
		@param var increment : Float;

		function __init__() {
			setLayout(1, 1, 1);
		}

		function main() {
			counter[0] = counter[0] + vec4(increment, 0, 0, 0);
		}
	}
}

class DX12Mipmaps extends hxd.App {
	var frame = 0;
	var samples = 0;
	var output : Texture;
	var streamed : Texture;

	override function init() {
		output = new Texture(16, 16, [Target], RGBA);
	}

	function source(w : Int, h : Int, layer : Int, format : PixelFormat) {
		var pixels = Pixels.alloc(w, h, format);
		for( y in 0...h )
			for( x in 0...w ) {
				var red = ((x * 53 + y * 31 + layer * 47) % 256) / 255.;
				var alpha = ((x * 11 + y * 17 + layer * 37) % 256) / 255.;
				if( format == RGBA32F )
					pixels.setPixelF(x, y, new h3d.Vector4(red * 12 - 4, red, 2, alpha));
				else if( format == SRGB_ALPHA ) {
					var offset = (y * w + x) * 4;
					pixels.bytes.set(offset, Std.int(red * 255));
					pixels.bytes.set(offset + 3, Std.int(alpha * 255));
				} else
					pixels.setPixel(x, y, (Std.int(alpha * 255) << 24) | (Std.int(red * 255) << 16));
			}
		return pixels;
	}

	function verify(actual : Float, expected : Float, tolerance : Float, label : String) {
		if( !(Math.abs(actual - expected) <= tolerance) )
			throw '${label}: expected ${expected}, got ${actual}';
		samples++;
	}

	static function toLinear(v : Float) return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
	static function toSrgb(v : Float) return v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055;

	static function pixelAt(pixels : Pixels, x : Int, y : Int) {
		if( pixels.format != SRGB_ALPHA ) return pixels.getPixelF(x, y);
		var offset = pixels.offset + (y * pixels.width + x) * 4;
		return new h3d.Vector4(pixels.bytes.get(offset) / 255., pixels.bytes.get(offset + 1) / 255.,
			pixels.bytes.get(offset + 2) / 255., pixels.bytes.get(offset + 3) / 255.);
	}

	function checkChain(t : Texture, layer : Int, base : Pixels, first = 0) {
		var isSrgb = t.format == SRGB_ALPHA;
		var isFloat = t.format == RGBA32F;
		var tolerance = isFloat ? 0.00002 : 1.1 / 255;
		var src = base;
		for( mip in first + 1...t.mipLevels ) {
			var actual = t.capturePixels(layer, mip);
			var w = hxd.Math.imax(1, src.width >> 1);
			var h = hxd.Math.imax(1, src.height >> 1);
			if( actual.width != w || actual.height != h ) throw "Unexpected mip dimensions";

			for( y in 0...h )
				for( x in 0...w ) {
					var x0 = x * src.width / w;
					var x1 = (x + 1) * src.width / w;
					var y0 = y * src.height / h;
					var y1 = (y + 1) * src.height / h;
					var r = 0., a = 0.;
					for( sy in Math.floor(y0)...Math.ceil(y1) )
						for( sx in Math.floor(x0)...Math.ceil(x1) ) {
							var weight = (Math.min(x1, sx + 1) - Math.max(x0, sx))
								* (Math.min(y1, sy + 1) - Math.max(y0, sy)) / ((x1 - x0) * (y1 - y0));
							var sample = pixelAt(src, sx, sy);
							r += (isSrgb ? toLinear(sample.r) : sample.r) * weight;
							a += sample.a * weight;
						}
					var pixel = pixelAt(actual, x, y);
					var label = '${t} mip=${mip} layer=${layer} (${x},${y})';
					verify(pixel.r, isSrgb ? toSrgb(r) : r, tolerance, label + " red");
					verify(pixel.a, a, tolerance, label + " alpha");
				}

			if( src != base ) src.dispose();
			src = actual;
		}
		if( src != base ) src.dispose();
	}

	function checkUploads(t : Texture) {
		var inputs = [for( layer in 0...t.layerCount ) source(t.width, t.height, layer, t.format)];
		// upload in reverse order to exercise partial and out-of-order array updates
		for( i in 0...inputs.length ) {
			var layer = inputs.length - i - 1;
			t.uploadPixels(inputs[layer], 0, layer);
		}
		for( layer => pixels in inputs ) {
			checkChain(t, layer, pixels);
			pixels.dispose();
		}
		t.dispose();
	}

	function checkManualAndStreaming() {
		streamed = new Texture(13, 7, [MipMapped], RGBA);
		if( !streamed.setResidentMip(1) ) throw "Failed to make mip 1 resident";

		var base = source(6, 3, 0, RGBA);
		streamed.uploadPixels(base, 1);
		checkChain(streamed, 0, base, 1);
		base.dispose();

		var anchor = source(3, 1, 5, RGBA);
		streamed.uploadPixels(anchor, 2);
		if( !streamed.setResidentMip(0) ) throw "Failed to restore mip 0";
		base = source(13, 7, 4, RGBA);
		streamed.uploadPixels(base);
		base.dispose();
		var read = streamed.capturePixels(0, 2);
		if( read.bytes.compare(anchor.bytes) != 0 ) throw "Regeneration overwrote an explicitly uploaded mip";
		checkChain(streamed, 0, anchor, 2);
		read.dispose();
		anchor.dispose();
		streamed.dispose();

		var manual = new Texture(4, 4, [MipMapped, ManualMipMapGen], RGBA);
		var lower = source(2, 2, 5, RGBA);
		base = source(4, 4, 1, RGBA);
		manual.uploadPixels(lower, 1);
		manual.uploadPixels(base);
		read = manual.capturePixels(0, 1);
		if( read.bytes.compare(lower.bytes) != 0 ) throw "Manual chain was overwritten";
		read.dispose();
		base.dispose();
		lower.dispose();
		manual.dispose();
	}

	function checkVolume() {
		var texture = new Texture3D(1, 1, 5, [MipMapped], RGBA32F);
		for( slice in 0...5 ) {
			var pixels = Pixels.alloc(1, 1, RGBA32F);
			pixels.setPixelF(0, 0, new h3d.Vector4(slice * 2, 0, 0, 0.5));
			texture.uploadPixels(pixels, 0, slice);
			pixels.dispose();
		}
		for( slice in 0...2 ) {
			var pixels = texture.capturePixels(slice, 1);
			verify(pixelAt(pixels, 0, 0).r, slice == 0 ? 1.6 : 6.4, 0.00002, "odd volume mip");
			pixels.dispose();
		}
		var pixels = texture.capturePixels(0, 2);
		verify(pixelAt(pixels, 0, 0).r, 4., 0.00002, "volume tail");
		pixels.dispose();
		texture.dispose();
	}

	function checkSrgbVolume() {
		var texture = new Texture3D(1, 1, 3, [MipMapped], SRGB_ALPHA);
		for( slice in 0...3 ) {
			var pixels = Pixels.alloc(1, 1, SRGB_ALPHA);
			pixels.bytes.set(0, slice == 0 ? 255 : 0);
			pixels.bytes.set(3, slice == 1 ? 255 : 0);
			texture.uploadPixels(pixels, 0, slice);
			pixels.dispose();
		}
		var pixels = texture.capturePixels(0, 1);
		var pixel = pixelAt(pixels, 0, 0);
		verify(pixel.r, toSrgb(1 / 3), 1.1 / 255, "sRGB volume fallback");
		verify(pixel.a, 1 / 3, 1.1 / 255, "sRGB volume alpha");
		pixels.dispose();
		texture.dispose();
	}

	function checkSampler() {
		var texture = new Texture(64, 64, [MipMapped, ManualMipMapGen], RGBA);
		for( mip in 0...texture.mipLevels ) {
			var size = hxd.Math.imax(1, 64 >> mip);
			var pixels = Pixels.alloc(size, size, RGBA);
			var color = mip == 0 ? 0xFFFF0000 : 0xFF00FF00;
			for( y in 0...size )
				for( x in 0...size ) pixels.setPixel(x, y, color);
			texture.uploadPixels(pixels, mip);
			pixels.dispose();
		}
		var sample = new h3d.pass.ScreenFx(new MipSample());
		sample.shader.texture = texture;
		texture.mipMap = None;
		engine.pushTarget(output);
		sample.render();
		engine.popTarget();
		var result = output.capturePixels();
		verify(result.getPixelF(8, 8).r, 1, 0.01, "MipMap.None under minification");
		result.dispose();

		texture.startingMip = 1;
		engine.pushTarget(output);
		sample.render();
		engine.popTarget();
		result = output.capturePixels();
		verify(result.getPixelF(8, 8).g, 1, 0.01, "MipMap.None with a restricted SRV");
		result.dispose();

		texture.startingMip = 0;
		for( mode in [h3d.mat.Data.MipMap.Nearest, h3d.mat.Data.MipMap.Linear] ) {
			texture.mipMap = mode;
			engine.pushTarget(output);
			sample.render();
			engine.popTarget();
			result = output.capturePixels();
			verify(result.getPixelF(8, 8).g, 1, 0.01, "mip filtering under minification");
			result.dispose();
		}
		if( engine.driver.hasFeature(Bindless) ) {
			texture.startingMip = 1;
			texture.mipMap = None;
			var bindless = new h3d.pass.ScreenFx(new BindlessMipSample());
			bindless.shader.texture = texture.getHandle();
			texture.startingMip = 0;
			engine.pushTarget(output);
			bindless.render();
			engine.popTarget();
			result = output.capturePixels();
			verify(result.getPixelF(8, 8).g, 1, 0.01, "bindless mip range retained by the handle");
			result.dispose();
		}
		texture.dispose();
	}

	function checkComputeState() {
		var counter = new h3d.Buffer(1, hxd.BufferFormat.VEC4_DATA, [ReadWriteBuffer]);
		var data = haxe.io.Bytes.alloc(16);
		counter.uploadBytes(data, 0, 1);

		var shader = new MipCounter();
		shader.counter = counter;
		shader.increment = 1.25;
		var ctx = new h3d.scene.RenderContext(s3d);
		ctx.computeDispatch(shader);

		for( format in [hxd.PixelFormat.RGBA, hxd.PixelFormat.SRGB_ALPHA] ) {
			var texture = new Texture(9, 7, [MipMapped], format);
			var pixels = source(9, 7, 0, format);
			texture.uploadPixels(pixels);
			// dispatch again without selecting a shader or setting its root constants and tables
			engine.computeDispatch();
			pixels.dispose();
			texture.dispose();
		}
		counter.readBytes(data, 0, 1);
		verify(data.getFloat(0), 3.75, 0.00002, "compute state restored after both mip paths");
		counter.dispose();
	}

	override function render(e : h3d.Engine) {
		if( frame == 0 ) {
			for( size in [{ w : 1, h : 1 }, { w : 2, h : 2 }, { w : 4, h : 4 }, { w : 13, h : 7 },
				{ w : 1, h : 9 }, { w : 9, h : 1 }, { w : 512, h : 257 }] )
				checkUploads(new Texture(size.w, size.h, [MipMapped], RGBA));
			checkUploads(new Texture(9, 7, [MipMapped], SRGB_ALPHA));
			checkUploads(new Texture(9, 7, [MipMapped], RGBA32F));
			checkUploads(new Texture(7, 7, [MipMapped, Cube], RGBA));
			checkUploads(new TextureArray(9, 5, 3, [MipMapped], SRGB_ALPHA));
			var custom = new Texture(17, 7, [MipMapped, NoAlloc], RGBA);
			@:privateAccess custom.customMipLevels = 2;
			checkUploads(custom);
			checkManualAndStreaming();
			checkVolume();
			checkSrgbVolume();
			checkSampler();
			checkComputeState();

			var unsupported = new Texture(8, 8, [MipMapped], S3TC(1));
			var compressed = Pixels.alloc(8, 8, S3TC(1));
			var rejected = false;
			try unsupported.uploadPixels(compressed) catch( error : String ) {
				rejected = error.indexOf("cannot generate mipmaps") >= 0;
			}
			if( !rejected ) throw "Expected an explicit compressed format error";
			compressed.dispose();
			unsupported.dispose();
		}

		var target = new Texture(16, 16, [Target, MipMapped], frame % 2 == 0 ? SRGB_ALPHA : RGBA);
		e.pushTarget(target);
		h3d.pass.Copy.run(Texture.fromColor(0xFF0000), null);
		e.driver.generateMipMaps(target);
		h3d.pass.MipMaps.generate(target);
		h3d.pass.Copy.run(Texture.fromColor(0x00FF00), null);
		e.popTarget();

		var restored = new Texture(16, 16, [MipMapped, NoAlloc], RGBA);
		restored.realloc = () -> {
			var base = Pixels.alloc(16, 16, RGBA);
			for( y in 0...16 )
				for( x in 0...16 ) base.setPixel(x, y, 0xFF0000FF);
			restored.uploadPixels(base);
			base.dispose();
		};
		restored.startingMip = 2;
		h3d.pass.Copy.run(restored, output);
		if( frame % 8 == 0 || frame == 31 ) {
			var pixels = target.capturePixels(0, 4);
			verify(pixelAt(pixels, 0, 0).r, 1, 0.01, "active target mip after another draw");
			pixels.dispose();
			pixels = target.capturePixels();
			verify(pixelAt(pixels, 0, 0).g, 1, 0.01, "second draw kept the active target");
			pixels.dispose();
			pixels = output.capturePixels();
			verify(pixels.getPixelF(0, 0).b, 1, 0.01, "draw after reentrant generation");
			pixels.dispose();
		}
		target.dispose();
		restored.dispose();

		if( ++frame == 32 ) {
			output.dispose();
			var device = e.driver.getDriverName(true);
			e.dispose();
			Sys.println('PASS DX12 mipmaps: ${samples} comparisons across ${frame} frames on ${device}');
			Sys.exit(0);
		}
	}

	static function main() {
		hxd.GraphicsDriverConfig.setCurrent(Dx12);
		if( Sys.args().contains("--bindless") )
			h3d.impl.driver.Driver.requestFeature(Bindless);
		h3d.impl.driver.dx12.DX12Driver.DEBUG = Sys.args().contains("--debug");
		new DX12Mipmaps();
	}
}
