class MetalSmoke extends hxd.App {
	var target:h3d.mat.Texture;
	var geometry:h3d.mat.Texture;
	var batchTarget:h3d.mat.Texture;
	var model:h3d.mat.Texture;
	var parity:h3d.mat.Texture;
	var mirrorResult:h3d.mat.Texture;
	var solid:h3d.pass.ScreenFx<WhiteScreen>;
	var mirror:h3d.pass.ScreenFx<MirrorScreen>;
	var compute:WriteTextures;
	var computeContext:h3d.scene.RenderContext;
	var cubeTarget:h3d.mat.Texture;
	var preserved:h3d.mat.Texture;
	var fresh:h3d.mat.Texture;
	var source:h2d.Object;
	var rewrite:RewriteQuads;
	var batch:BatchQuads;
	var scene3D:h3d.scene.Scene;
	var culling:WindingProbe;
	var constants:ConstantProbe;
	var screenshot:h2d.Bitmap;
	var backend:hxd.GraphicsDriverApi;
	var frame = 0;
	var deferredStateTarget:h3d.mat.Texture;
	var started:Float;

	static function main() {
		if (Sys.args().contains("--gfx=opengl"))
			hxd.GraphicsDriverConfig.setCurrent(OpenGL);
		hxd.System.delayWindowUntilFirstFrame = false;
		new MetalSmoke();
	}

	override function init() {
		var args = Sys.args();
		var expected:hxd.GraphicsDriverApi = args.contains("--gfx=opengl") || args.contains("--expect-opengl") ? OpenGL : Metal;
		backend = hxd.GraphicsDriverConfig.getCurrent();
		if (backend != expected)
			throw 'Expected $expected, selected $backend';
		Sys.println('$backend on ${engine.driver.getRendererName(true)}');
		source = new h2d.Object();
		new h2d.Bitmap(h2d.Tile.fromColor(0xFF0000, 16, 16), source);
		var green = new h2d.Bitmap(h2d.Tile.fromColor(0x00FF00, 16, 16), source);
		green.x = 32;

		target = new h3d.mat.Texture(64, 32, [Target], RGBA);
		geometry = new h3d.mat.Texture(64, 32, [Target], RGBA);
		batchTarget = new h3d.mat.Texture(64, 32, [Target], RGBA);
		model = new h3d.mat.Texture(64, 64, [Target], RGBA);
		model.depthBuffer = new h3d.mat.Texture(64, 64, [Target], Depth24);
		parity = new h3d.mat.Texture(8, 8, [Target], RGBA);
		if (backend == Metal)
			parity.depthBuffer = new h3d.mat.Texture(8, 8, [Target], Depth24Stencil8);
		mirrorResult = new h3d.mat.Texture(8, 8, [Target], RGBA);
		solid = new h3d.pass.ScreenFx(new WhiteScreen());
		mirror = new h3d.pass.ScreenFx(new MirrorScreen());
		var pixels = hxd.Pixels.alloc(2, 1, RGBA);
		pixels.setPixel(0, 0, 0xFFFF0000);
		pixels.setPixel(1, 0, 0xFF0000FF);
		mirror.shader.source = new h3d.mat.Texture(2, 1, [], RGBA);
		mirror.shader.source.uploadPixels(pixels);
		pixels.dispose();
		mirror.shader.source.filter = Nearest;
		mirror.shader.source.wrap = Mirror;
		if (backend == Metal) {
			compute = new WriteTextures();
			compute.left = new h3d.mat.Texture(4, 1, [Writable], RGBA);
			compute.right = new h3d.mat.Texture(4, 1, [Writable], RGBA);
			compute.first = new h3d.Buffer(4, hxd.BufferFormat.INDEX32, [UniformBuffer, ReadWriteBuffer]);
			compute.second = new h3d.Buffer(4, hxd.BufferFormat.INDEX32, [UniformBuffer, ReadWriteBuffer]);
			compute.value = 1;
			computeContext = new h3d.scene.RenderContext(new h3d.scene.Scene());
			cubeTarget = new h3d.mat.Texture(8, 8, [Target, Cube, MipMapped, ManualMipMapGen], RGBA);
			preserved = new h3d.mat.Texture(8, 8, [Target], RGBA);
			fresh = new h3d.mat.Texture(8, 8, [Target], RGBA);
		}
		rewrite = new RewriteQuads();
		batch = new BatchQuads();
		scene3D = new h3d.scene.Scene(true, false);
		scene3D.camera.rightHanded = true;
		scene3D.camera.zNear = 1;
		scene3D.camera.zFar = 100;
		scene3D.camera.pos.set(0, 0, 10);
		scene3D.camera.target.set(0, 0, 0);
		scene3D.camera.up.set(0, 1, 0);
		placeCube(0xFF0000, 2);
		placeCube(0x0000FF, 0);
		culling = new WindingProbe();
		constants = new ConstantProbe();
		screenshot = new h2d.Bitmap(h2d.Tile.fromTexture(target), s2d);
		screenshot.scale(2);
		hxd.Window.getInstance().presentMode = Immediate;
		started = haxe.Timer.stamp();
	}

	function placeCube(color:Int, z:Float) {
		var material = h3d.mat.Material.create();
		material.color.setColor(0xFF000000 | color);
		material.shadows = false;
		material.mainPass.enableLights = false;
		material.mainPass.culling = None;
		material.mainPass.depthWrite = true;
		material.mainPass.depthTest = Less;
		var cube = new h3d.prim.Cube(2, 2, 1, true);
		cube.addNormals();
		new h3d.scene.Mesh(cube, material, scene3D).z = z;
	}

	override function render(e:h3d.Engine) {
		if (backend == Metal && frame == 1) {
			var material = new h3d.mat.Pass("default");
			e.selectMaterial(material);
			if (@:privateAccess (cast(e.driver, h3d.impl.driver.metal.MetalDriver)).backbufferRenderPassCreated)
				throw "Material selection acquired a drawable before an onscreen draw";
			{
				var existing = new h3d.mat.Texture(5, 3, [Target], RGBA);
				e.pushTarget(existing);
				e.clear(0xFF234567);
				e.popTarget();
				e.setRenderZone();
				e.pushTarget(existing);
				e.setRenderZone();
				e.selectMaterial(material);
				var driver:h3d.impl.driver.metal.MetalDriver = cast e.driver;
				if (@:privateAccess driver.currentRenderEncoder != null)
					throw "Material restoration opened an empty color-target pass";
				e.popTarget();
				expectPixel(existing, 0, 0, 0xFF234567);
				existing.dispose();
				deferredStateTarget = new h3d.mat.Texture(1, 1, [Target], RGBA);
				deferredStateTarget.depthBuffer = new h3d.mat.Texture(1, 1, [Target], Depth24Stencil8);
				e.pushTarget(deferredStateTarget);
				e.clear(0xFF123456, 1, 3);
				e.popTarget();
				var other = new h3d.mat.Texture(1, 1, [Target], RGBA);
				e.pushTarget(other);
				e.clear(0xFF000000);
				e.pushTarget(deferredStateTarget); // Deliberately leave the engine target unflushed.
				solid.pass.stencil = new h3d.mat.Stencil();
				solid.pass.stencil.setFunc(Equal, 2);
				solid.render(); // Material is selected before selectShader flushes the target.
				e.popTarget();
				e.popTarget();
				solid.pass.stencil = null;
				other.dispose();
				Sys.println("PASS: lazy offscreen materials preserve contents and survive pending target changes");
			}
			checkTextureReuse(e);
		}
		if (frame == 1) culling.render(e);
		source.drawTo(target);
		e.pushTarget(batchTarget);
		e.setRenderZone(0, 0, 48, 16);
		if (backend == Metal && @:privateAccess (cast(e.driver, h3d.impl.driver.metal.MetalDriver)).currentRenderEncoder != null)
			throw "Selecting a scissor opened an offscreen pass before the clear";
		e.clear(0xFF000000);
		batch.drawInto(e);
		e.setRenderZone();
		e.popTarget();
		e.pushTarget(model);
		e.clear(0, 1);
		scene3D.render(e);
		e.popTarget();
		e.pushTarget(parity);
		e.clear(0xFF123456, 1, 3);
		e.clear(null, 0.5);
		if (backend == Metal) {
			solid.pass.stencil = new h3d.mat.Stencil();
			solid.pass.stencil.setFunc(Equal, 3);
		}
		solid.pass.culling = None;
		solid.pass.setColorMask(true, false, false, false);
		solid.render();
		if (compute != null) {
			computeContext.engine = e;
			computeContext.computeDispatch(compute, 1);
		}
		solid.pass.setColorMask(false, true, false, false);
		solid.render();
		solid.pass.culling = Both;
		solid.pass.setColorMask(true, true, true, true);
		solid.render();
		e.popTarget();
		e.pushTarget(mirrorResult);
		e.clear(0xFF000000);
		mirror.render();
		e.popTarget();
		if (compute != null && frame <= 1) {
			e.pushTarget(cubeTarget, 0, 0);
			e.clear(0xFFFF0000);
			e.popTarget();
			e.pushTarget(cubeTarget, 1, 0);
			e.setRenderZone();
			e.popTarget();
			e.pushTarget(cubeTarget, 0, 1);
			e.setRenderZone();
			e.popTarget();
			e.pushTarget(preserved);
			e.clear(0xFF345678);
			e.popTarget();
			e.pushTargets([preserved, fresh]);
			e.setRenderZone();
			e.popTarget();
		}
		constants.render(e);
		if (backend == Metal && frame == 1) {
			var emptyBindings = new h3d.pass.ScreenFx(new WhiteScreen());
			emptyBindings.primitive = new EmptyBindingDrawProbe();
			emptyBindings.render();
			Sys.println("PASS: empty texture bindings leave drawable acquisition until the draw");
		}
		super.render(e);
		e.clear(0xFF192633, 1, 4);
	}

	@:access(h3d.mat.Texture)
	function checkTextureReuse(e:h3d.Engine) {
		var first = new h3d.mat.Texture(19, 13, [Target], RGBA);
		e.pushTarget(first);
		e.clear(0xFFFF0000);
		e.popTarget();
		var firstHandle:bael.metal.MetalNative.MetalHandle = cast first.t;
		first.dispose();
		var second = new h3d.mat.Texture(19, 13, [Target], RGBA);
		second.alloc();
		if ((cast second.t:bael.metal.MetalNative.MetalHandle) == firstHandle) throw "A render target was reused before its command buffer completed";
		e.pushTarget(second);
		e.clear(0xFF00FF00);
		e.popTarget();
		expectPixel(second, 0, 0, 0xFF00FF00); // Complete the earlier GPU work through readback.
		var secondHandle:bael.metal.MetalNative.MetalHandle = cast second.t;
		second.dispose();
		var third = new h3d.mat.Texture(19, 13, [Target], RGBA);
		third.alloc();
		var thirdHandle:bael.metal.MetalNative.MetalHandle = cast third.t;
		if (Sys.getEnv("BAEL_METAL_TEXTURE_POOL") != "0" && thirdHandle != firstHandle && thirdHandle != secondHandle)
			throw "Completed render-target storage was not reused";
		e.pushTarget(third);
		e.setRenderZone(); // Flush the engine's deferred target binding before popping it.
		e.popTarget();
		expectPixel(third, 0, 0, 0); // Fresh logical targets must clear previously stored pixels.
		third.dispose();
		var partial = new h3d.mat.Texture(19, 13, [Target], RGBA);
		partial.alloc();
		var upload = hxd.Pixels.alloc(1, 1, RGBA);
		upload.setPixel(0, 0, 0xFFFFFFFF);
		// The native bridge accepts subregions even though Texture.uploadPixels
		// requires a complete mip level.
		if (!bael.metal.MetalNative.upload_texture_data(cast partial.t,
			upload.bytes.getData(), 1, 1, 0, 0)) throw "Partial target upload failed";
		upload.dispose();
		expectPixel(partial, 0, 0, 0xFFFFFFFF);
		expectPixel(partial, 1, 0, 0);
		partial.dispose();
		var unread = new h3d.mat.Texture(19, 13, [Target], RGBA);
		unread.alloc();
		expectPixel(unread, 0, 0, 0);
		unread.dispose();
		var sampled = new h3d.mat.Texture(19, 13, [Target], RGBA);
		sampled.alloc();
		var sampledOutput = new h3d.mat.Texture(8, 8, [Target], RGBA);
		var previousSource = mirror.shader.source;
		mirror.shader.source = sampled;
		e.pushTarget(sampledOutput);
		e.clear(0xFFFF0000);
		mirror.render();
		e.popTarget();
		expectPixel(sampledOutput, 4, 4, 0);
		mirror.shader.source = previousSource;
		sampled.dispose();
		sampledOutput.dispose();

		var mrt = [for (_ in 0...3) new h3d.mat.Texture(7, 5, [Target], RGBA)];
		e.pushTargets(mrt);
		e.clear(0xFF123456);
		e.popTarget();
		e.pushTargets([mrt[0], mrt[1]]);
		solid.pass.culling = None;
		solid.render();
		e.popTarget();
		expectPixel(mrt[0], 0, 0, 0xFFFFFFFF);
		expectPixel(mrt[2], 0, 0, 0xFF123456);
		for (texture in mrt) texture.dispose();
		Sys.println("PASS: completion-safe texture reuse, fresh clears/readbacks/partial uploads and shrinking MRT attachments");
	}

	override function update(dt:Float) {
		frame++;
		rewrite.drawTo(geometry);
		if (backend == Metal) {
			var metal:h3d.impl.driver.metal.MetalDriver = cast engine.driver;
			if (@:privateAccess metal.backbufferRenderPassCreated)
				throw "A standalone drawTo acquired a window drawable";
		}
		if (frame == 2)
			hxd.Window.getInstance().resize(510, 370);
		if (frame == 179 || frame == 180) {
			expectPixel(batchTarget, 4, 4, 0xFFFF0000);
			expectPixel(batchTarget, 36, 4, 0xFF00FF00);
			if (backend == Metal)
				expectPixel(batchTarget, 52, 4, 0xFF000000);
		}
		if (frame < 180) return;
		var elapsed = haxe.Timer.stamp() - started;
		if (deferredStateTarget != null) expectPixel(deferredStateTarget, 0, 0, 0xFF123456);
		expectPixel(target, 36, 4, 0xFF00FF00);
		expectPixel(geometry, 4, 4, 0xFFFF0000);
		expectPixel(geometry, 36, 4, 0xFF00FF00);
		expectPixel(model, 32, 32, 0xFFFF0000);
		expectPixel(constants.first, 0, 0, 0xFFFF0000);
		expectPixel(constants.first, 1, 0, 0xFF00FF00);
		expectPixel(constants.first, 2, 0, 0xFF00FF00);
		expectPixel(constants.first, 3, 0, 0xFFFF0000);
		expectPixel(constants.second, 0, 0, 0xFF00FF00);
		for (i => target in culling.targets) {
			final left = (i == 1 || i == 2);
			final color = i % 2 == 0 ? 0xFFFF0000 : 0xFF00FF00;
			expectPixel(target, left ? 35 : 92, 72, color);
			expectPixel(target, left ? 92 : 35, 72, 0xFF000000);
		}
		expectPixel(parity, 4, 4, 0xFFFFFF56);
		expectPixel(mirrorResult, 4, 4, 0xFFFF0000);
		if (compute != null) {
			expectPixel(compute.left, 3, 0, 0xFFFF0000);
			expectPixel(compute.right, 3, 0, 0xFF00FF00);
			expectPixel(cubeTarget, 0, 0, 0xFFFF0000, 0, 0);
			expectPixel(cubeTarget, 0, 0, 0, 1, 0);
			expectPixel(cubeTarget, 0, 0, 0, 0, 1);
			expectPixel(preserved, 0, 0, 0xFF345678);
			expectPixel(fresh, 0, 0, 0);
		}
		Sys.println('PASS: resize, uploads, batches, 3D depth and camera winding, color masks and mirrored sampling (${Math.round(frame / elapsed)} FPS uncapped)');
		if (compute != null)
			Sys.println("PASS: stencil clear, compute outputs and layout, cube faces, mip levels and MRT initialization");
		Sys.stdout().flush();
		Sys.exit(0);
	}

	function expectPixel(tex:h3d.mat.Texture, x:Int, y:Int, expected:Int, layer = 0, mip = 0) {
		var region = new h2d.col.IBounds();
		region.set(x, y, 1, 1);
		var pixels = tex.capturePixels(layer, mip, region);
		var color = pixels.getPixel(0, 0);
		pixels.dispose();
		if (color != expected)
			throw 'Expected 0x${StringTools.hex(expected, 8)} at ($x, $y) in a ${tex.width}×${tex.height} target, got 0x${StringTools.hex(color, 8)}';
	}
}

private class ConstantProbe {
	public final first = new h3d.mat.Texture(4, 1, [Target], RGBA);
	public final second = new h3d.mat.Texture(1, 1, [Target], RGBA);
	final effect = new h3d.pass.ScreenFx(new TintScreen());
	final other = new h3d.pass.ScreenFx(new WhiteScreen());

	public function new() {}

	public function render(engine:h3d.Engine) {
		engine.pushTarget(first);
		engine.clear(0xFF000000);
		effect.shader.tint.set(1, 0, 0, 1);
		engine.setRenderZone(0, 0, 1, 1);
		effect.render();
		effect.shader.tint.set(0, 1, 0, 1);
		engine.setRenderZone(1, 0, 1, 1);
		effect.render();
		engine.setRenderZone(2, 0, 1, 1);
		other.render();
		effect.render();
		engine.pushTarget(second);
		engine.setRenderZone(0, 0, 1, 1);
		engine.clear(0xFF000000);
		effect.render();
		engine.popTarget();
		engine.setRenderZone(3, 0, 1, 1);
		effect.shader.tint.set(1, 0, 0, 1);
		effect.render();
		engine.setRenderZone();
		engine.popTarget();
	}
}

private class TintScreen extends h3d.shader.ScreenShader {
	static var SRC = {
		@param var tint:Vec4;
		function fragment() {
			pixelColor = tint;
		}
	};
}

private class WindingProbe {
	final scene = new h3d.scene.Scene(true, false);
	final red:h3d.scene.Mesh;
	final green:h3d.scene.Mesh;
	public final targets:Array<h3d.mat.Texture> = [];

	public function new() {
		scene.camera.fovY = 55;
		scene.camera.pos.set(0, 0, 10);
		scene.camera.target.set(0, 0, 0);
		scene.camera.up.set(0, 1, 0);
		red = triangle(-4, -1, -2, false, 0xFFFF0000);
		green = triangle(1, 4, 2, true, 0xFF00FF00);
		for (_ in 0...4) {
			final texture = new h3d.mat.Texture(128, 128, [Target], RGBA);
			texture.depthBuffer = new h3d.mat.Texture(128, 128, [Target], Depth24);
			targets.push(texture);
		}
	}

	function triangle(left:Float, right:Float, tip:Float, reversed:Bool, color:Int):h3d.scene.Mesh {
		var a = new h3d.col.Point(left, -2, 0);
		var b = new h3d.col.Point(right, -2, 0);
		var c = new h3d.col.Point(tip, 2, 0);
		var primitive = new h3d.prim.Polygon(reversed ? [a, c, b] : [a, b, c]);
		primitive.addNormals();
		var material = h3d.mat.Material.create();
		material.shadows = false;
		material.mainPass.enableLights = false;
		material.color.setColor(color);
		return new h3d.scene.Mesh(primitive, material, scene);
	}

	public function render(engine:h3d.Engine) {
		for (i => texture in targets) {
			final side:h3d.mat.Data.Face = i % 2 == 0 ? Back : Front;
			red.material.mainPass.culling = green.material.mainPass.culling = side;
			scene.camera.rightHanded = i >= 2;
			engine.pushTarget(texture);
			engine.clear(0xFF000000, 1);
			scene.render(engine);
			engine.popTarget();
		}
	}
}

private class WhiteScreen extends h3d.shader.ScreenShader {
	static var SRC = {
		function fragment() {
			pixelColor = vec4(1);
		}
	};
}

private class MirrorScreen extends h3d.shader.ScreenShader {
	static var SRC = {
		@param var source:Sampler2D;
		function fragment() {
			pixelColor = source.get(vec2(1.75, 0.5));
		}
	};
}

private class WriteTextures extends hxsl.Shader {
	static var SRC = {
		@param var left:RWTexture2D<Vec4>;
		@param var right:RWTexture2D<Vec4>;
		@param var first:RWBuffer<Int>;
		@param var second:RWBuffer<Int>;
		@param var value:Int;
		function main() {
			setLayout(4, 1, 1);
			var position = ivec2(computeVar.globalInvocation.xy);
			first[position.x] = value;
			second[position.x] = value + 1;
			left.store(position, vec4(float(first[position.x]), 0, 0, 1));
			right.store(position, vec4(0, float(second[position.x] - 1), 0, 1));
		}
	};
}

private class BatchQuads extends h2d.Drawable {
	var batch16:h3d.IndexedDrawBatch;
	var batch32:h3d.IndexedDrawBatch;
	var white = h2d.Tile.fromColor(0xFFFFFF).getTexture();
	var use32 = false;
	var scene = new h2d.Scene();

	public function new() {
		super();
		scene.scaleMode = Stretch(64, 32);
		scene.addChild(this);
		var stream = new h3d.Buffer(8, hxd.BufferFormat.H2D);
		var vertices = new hxd.FloatBuffer();
		for (quad in 0...2)
			for (dy in [0, 16])
				for (dx in [0, 24])
					for (value in [quad * 32 + dx, dy, 0, 0, 1 - quad, quad, 0, 1])
						vertices.push(value);
		stream.uploadFloats(vertices, 0, 8);

		var indices = [0, 1, 2, 2, 1, 3, 4, 5, 6, 6, 5, 7];
		batch16 = createBatch(stream, indices, false);
		batch32 = createBatch(stream, indices, true);
	}

	function createBatch(stream:h3d.Buffer, indices:Array<Int>, is32:Bool) {
		var stride = is32 ? 4 : 2;
		var bytes = haxe.io.Bytes.alloc(indices.length * stride);
		for (i => index in indices) {
			if (is32) bytes.setInt32(i * stride, index);
			else bytes.setUInt16(i * stride, index);
		}
		var indexes = new h3d.Indexes(indices.length, is32);
		indexes.uploadBytes(bytes, 0, indices.length);
		var batch = new h3d.IndexedDrawBatch(stream, indexes, 2);
		batch.add(0, 2);
		batch.add(2, 2);
		return batch;
	}

	public function drawInto(engine:h3d.Engine) {
		scene.render(engine);
		use32 = !use32;
	}

	override function draw(ctx:h2d.RenderContext) {
		if (ctx.beginDrawObject(this, white))
			ctx.engine.renderIndexedBatch(use32 ? batch32 : batch16);
	}
}

private class RewriteQuads extends h2d.Drawable {
	var stream = new h3d.Buffer(4, hxd.BufferFormat.H2D, [Dynamic]);
	var white = h2d.Tile.fromColor(0xFFFFFF).getTexture();

	override function draw(ctx:h2d.RenderContext) {
		if (!ctx.beginDrawObject(this, white)) return;
		drawQuad(ctx, 0, 1, 0);
		drawQuad(ctx, 32, 0, 1);
	}

	function drawQuad(ctx:h2d.RenderContext, x:Int, red:Float, green:Float) {
		var vertices = new hxd.FloatBuffer();
		for (dy in [0, 16])
			for (dx in [0, 16])
				for (value in [x + dx, dy, 0, 0, red, green, 0, 1])
					vertices.push(value);
		stream.uploadFloats(vertices, 0, 4);
		ctx.engine.renderQuadBuffer(stream);
	}
}

private class EmptyBindingDrawProbe extends h3d.prim.FullscreenTriangle {
	override function render(engine:h3d.Engine) {
		var driver:h3d.impl.driver.metal.MetalDriver = cast engine.driver;
		if (@:privateAccess driver.backbufferRenderPassCreated)
			throw "Empty texture bindings acquired a drawable before the draw";
		super.render(engine);
		if (!@:privateAccess driver.backbufferRenderPassCreated)
			throw "The first window draw did not acquire a drawable";
	}
}
