package h2d;

import h2d.RenderContext;
import h2d.impl.BatchDrawState;
import h2d.impl.QuadInstances;
#if (hl && bael && nipa_native_sprite_jobs)
import bael.internal.NativeJobs;
#end

/**
	Iterates through the BatchElement linked list.
**/
private class ElementsIterator {
	var e : BatchElement;
	public inline function new(e) {
		this.e = e;
	}
	public inline function hasNext() {
		return e != null;
	}
	public inline function next() {
		var n = e;
		e = @:privateAccess e.next;
		return n;
	}
}

/**
	Iterates through the BatchElement linked list in reverse (from the last element backwards to the first element).
**/

private class ReversedElementsIterator {
	var e : BatchElement;
	public inline function new(e) {
		this.e = e;
	}
	public inline function hasNext() {
		return e != null;
	}
	public inline function next() {
		var p = e;
		e = @:privateAccess e.prev;
		return p;
	}
}

/**
	A base class for `SpriteBatch` elements which can be extended with custom logic.

	See `BasicElement` as an example of custom element logic.
**/
@:allow(h2d.SpriteBatch)
class BatchElement {
	/**
		Element X position.
	**/
	public var x : Float = 0;
	/**
		Element Y position.
	**/
	public var y : Float = 0;
	/**
		Shortcut to set both `BatchElement.scaleX` and `BatchElement.scaleY` at the same time.

		Equivalent to `el.scaleX = el.scaleY = scale`.
	**/
	public var scale(never,set) : Float;
	/**
		X-axis scaling factor of the element.

		This variable is used only if `SpriteBatch.hasRotationScale` is set to `true`.
	**/
	public var scaleX : Float = 1;
	/**
		Y-axis scaling factor of the element.

		This variable is used only if `SpriteBatch.hasRotationScale` is set to `true`.
	**/
	public var scaleY : Float = 1;
	/**
		Element rotation in radians.

		This variable is used only if `SpriteBatch.hasRotationScale` is set to `true`.
	**/
	public var rotation : Float = 0;
	/**
		Red tint value (0...1 range) of the element.
	**/
	public var r : Float = 1;
	/**
		Green tint value (0...1 range) of the element.
	**/
	public var g : Float = 1;
	/**
		Blue tint value (0...1 range) of the element.
	**/
	public var b : Float = 1;
	/**
		Alpha value of the element.
	**/
	public var a : Float = 1;
	/**
		The Tile this element renders.

		Due to implementation specifics, this Tile instance is used only to provide rendering area, not the Texture itself,
		as `SpriteBatch.tile` used as a source of rendered texture.
	**/
	public var t : Tile;
	/**
		The order it is drawn on screen.

		The `hasZOrder` bool must be `true` on `SpriteBatch` for this to take effect.
	**/
	public var zOrder(default,set) : Float;
	/**
		Alpha value of the element.
		Alias of `BatchElement.a`.
	**/
	public var alpha(get,set) : Float;
	/**
		If set to `false`, element will not be rendered.
	**/
	public var visible : Bool = true;
	/**
		Reference to parent SpriteBatch instance.
	**/
	public var batch(default, null) : SpriteBatch;

	var prev : BatchElement;
	var next : BatchElement;

	/**
		Create a new BatchElement instance with provided Tile.
		@param t The tile used to render this BatchElement.
	**/
	public function new( t : Tile ) {
		this.t = t;
	}

	inline function set_scale(v) {
		return scaleX = scaleY = v;
	}

	inline function get_alpha() {
		return a;
	}

	inline function set_alpha(v) {
		return a = v;
	}

	/**
		Set the zOrder. The `SpriteBatch.hasZOrder` must be `true` for this to work as intended.
		@param v The z-order of the `BatchElement`. The higher the z-order the closer it is to the screen.
	**/
	function set_zOrder(v) {
		this.zOrder = v;
		if (this.batch == null)
			return v;

		// Remove and re-insert the item back into the batch sorted
		if (this.batch.hasZOrder) {
			this.batch.delete(this);
			this.batch.add(this);
		}
		return v;
	}

	/**
		Override this method to perform custom logic per batch element.
		Update method called only if `SpriteBatch.hasUpdate` is set to `true`.
		@param at The elapsed time in seconds since last update from `RenderContext.elapsedTime`.
		@returns If method returns `false`, element will be removed from the SpriteBatch.
	**/
	@:dox(show)
	function update(et:Float) {
		return true;
	}

	/**
		Remove this BatchElement from the parent SpriteBatch instance.
	**/
	public function remove() {
		if( batch != null )
			batch.delete(this);
	}

}

/**
	A simple `BatchElement` that provides primitive simulation of velocity, friction and gravity.

	Parent `SpriteBatch` should have `SpriteBatch.hasUpdate` set to `true` in order for BasicElement to work properly.
**/
class BasicElement extends BatchElement {

	/**
		X-axis velocity of the element.
	**/
	public var vx : Float = 0.;
	/**
		Y-axis velocity of the element.
	**/
	public var vy : Float = 0.;
	/**
		The velocity friction.
		When not `1`, multiplies velocity by `pow(friction, dt * 60)`.
	**/
	public var friction : Float = 1.;
	/**
		The gravity applied to vertical velocity in pixels per second.
	**/
	public var gravity : Float = 0.;

	override function update(dt:Float) {
		vy += gravity * dt;
		x += vx * dt;
		y += vy * dt;
		if( friction != 1 ) {
			var p = Math.pow(friction, dt * 60);
			vx *= p;
			vy *= p;
		}
		return true;
	}

}

/**
	An active batched tile renderer.

	Compared to `TileGroup` which is expected to be used as a static geometry,
	SpriteBatch uploads GPU buffer each frame by collecting data from added `BatchElement` instance.
	Due to that, dynamically removing and adding new geometry is fairly simple.

	Usage note: While SpriteBatch allows for multiple unique textures, each texture swap causes a new drawcall,
	and due to that it's recommended to minimize the amount of used textures per SpriteBatch instance,
	ideally limiting to only one texture.
**/
class SpriteBatch extends Drawable {

	public static var bufferLoads:Int = 0;

	/**
		The Tile used as a base Texture to draw contents with.
	**/
	public var tile : Tile;
	/**
		Enables usage of rotation and scaling of SpriteBatch elements at the cost of extra calculus.

		Makes use of `BatchElement.scaleX`, `BatchElement.scaleY` and `BatchElement.rotation`.
	**/
	public var hasRotationScale : Bool = false;
	/**
		Enables usage of `update` method in SpriteBatch elements.
	**/
	public var hasUpdate : Bool = false;
	/**
		Enables z-ordering on added BatchElements.

		Makes use of `BatchElement.zOrder`. Higher numbers of zOrder means the sprites will be drawn on top.
	**/
	public var hasZOrder : Bool = false;
	/**
		Get number of elements in this SpriteBatch
	**/
	public var length(get, null):Int;
	var first : BatchElement;
	var last : BatchElement;
	var tmpBuf : hxd.FloatBuffer;
	var buffer : Null<h3d.Buffer>;
	var state : BatchDrawState;
	var empty : Bool;
	var needsGeometry = true;
	var fullGeometry = false;
	var drawViewport = new h2d.col.Bounds();

	/**
		Create new SpriteBatch instance.
		@param t The Tile used as a base Texture to draw contents with.
		@param parent An optional parent `h2d.Object` instance to which SpriteBatch adds itself if set.
	**/
	public function new(t,?parent) {
		super(parent);
		tile = t;
		state = new BatchDrawState();
	}

	/**
		Adds a new BatchElement to the SpriteBatch.
		@param e The element to add.
		@param before When set, element will be added to the beginning of the element chain (rendered first). If `hasZOrder` is enabled, this is ignored.
	**/
	public function add(e:BatchElement, before=false) {
		needsGeometry = true;
		e.batch = this;

		// If hasZOrder=true insert it in the correct spot in the linked list.
		if (hasZOrder) {
			insertByZOrder(e);
			return e;
		}

		// Default behaviour
		addDefault(e);
		return e;
	}
	/**
		Add element by their z-order.

		If the values are the same it will add it to front of the elements with the same values.
		@param e The element to insert into the linked list sorted by z-order.
	**/
	function insertByZOrder(e:BatchElement) {
		var inserted = false;

		for (e1 in this.getElementsReversed()) {
			if (e1.zOrder <= e.zOrder) {
				this.insertAfter(e, e1);
				inserted = true;
				break;
			}
		}

		if (inserted == false) {
			addDefault(e, true);
		}
		return e;
	}
	/**
		Add element to the end (or beginning) of the element chain.
		@param e The element to add.
		@param before When set, element will be added to the beginning of the element chain (rendered first).
	 */
	inline function addDefault(e:BatchElement, before=false) {
		if( first == null ) {
			first = last = e;
			e.prev = e.next = null;
		} else if( before ) {
			e.prev = null;
			e.next = first;
			first.prev = e;
			first = e;
		} else {
			last.next = e;
			e.prev = last;
			e.next = null;
			last = e;
		}
		return e;
	}

	/**
		Removes all elements from the SpriteBatch.

		Usage note: Does not clear the `BatchElement.batch` nor `next`/`prev` variables on the child elements.
	**/
	public function clear() {
		first = last = null;
		needsGeometry = true;
	}

	/**
		Creates a new BatchElement and returns it. Shortcut to `add(new BatchElement(t))`
		@param t The Tile element will render.
	**/
	public function alloc( t : Tile ) : BatchElement {
		return add(new BatchElement(t));
	}

	/**
		Insert element before a certain element
		@param e The element to insert
		@param before The element to insert before
	**/
	public function insertBefore(e:BatchElement, before:BatchElement) {
		needsGeometry = true;
		e.batch = this;

		if (first == null) { // List is likely empty
			first = last = e;
			e.prev = e.next = null;
		} else if (before.prev == null) { // First element
			before.prev = e;
			e.prev = null;
			e.next = before;
			first = e;
		} else { // Insert between 'before' and 'before.prev'
			var tmp = before.prev;
			e.prev = tmp;
			tmp.next = e;

			e.next = before;
			before.prev = e;
		}
		return e;
	}

	/**
		Insert element after a certain element.
		@param e The element to insert
		@param after The element to insert after.
	**/
	public function insertAfter(e:BatchElement, after:BatchElement) {
		needsGeometry = true;
		e.batch = this;
		if (first == null) { // List is likely empty
			first = last = e;
			e.prev = e.next = null;
		} else if (after.next == null) { // Last element
			after.next = e;
			e.prev = after;
			e.next = null;
			last = e;
		} else { // Insert between 'after' and 'after.next'
			var tmp = after.next;
			e.next = tmp;
			tmp.prev = e;

			e.prev = after;
			after.next = e;
		}
		return e;
	}

	@:allow(h2d.BatchElement)
	function delete(e : BatchElement) {
		if( e.prev == null ) {
			if( first == e )
				first = e.next;
		} else
			e.prev.next = e.next;
		if( e.next == null ) {
			if( last == e )
				last = e.prev;
		} else
			e.next.prev = e.prev;
		needsGeometry = true;
		e.batch = null;
	}

	override function sync(ctx) {
		super.sync(ctx);
		if( hasUpdate ) {
			var e = first;
			while( e != null ) {
				if( !e.update(ctx.elapsedTime) )
					e.remove();
				e = e.next;
			}
		}
		needsGeometry = true;
	}

	override function getBoundsRec( relativeTo, out, forSize ) {
		super.getBoundsRec(relativeTo, out, forSize);
		var e = first;
		while( e != null ) {
			var t = e.t;
			if( hasRotationScale ) {
				var ca = Math.cos(e.rotation), sa = Math.sin(e.rotation);
				var hx = t.width, hy = t.height;
				var px = t.dx * e.scaleX, py = t.dy * e.scaleY;
				var x, y;

				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);

				var px = (t.dx + hx) * e.scaleX, py = t.dy * e.scaleY;
				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);

				var px = t.dx * e.scaleX, py = (t.dy + hy) * e.scaleY;
				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);

				var px = (t.dx + hx) * e.scaleX, py = (t.dy + hy) * e.scaleY;
				x = px * ca - py * sa + e.x;
				y = py * ca + px * sa + e.y;
				addBounds(relativeTo, out, x, y, 1e-10, 1e-10);
			} else
				addBounds(relativeTo, out, e.x + t.dx, e.y + t.dy, t.width, t.height);
			e = e.next;
		}
	}

	function flush(?viewport:h2d.col.Bounds, mode = 0, ?instanceData:hxd.FloatBuffer) {
		if( first == null ) return;

		if( mode == 0 && tmpBuf == null ) tmpBuf = new hxd.FloatBuffer();
		var tmp = mode == 0 ? tmpBuf : instanceData;
		var capacity = tmp.length;
		var pos = 0;
		var e = first;
		var runStart = 0;
		var activeTexture : h3d.mat.Texture = null;
		var recordSize = mode == 0 ? 32 : QuadInstances.format(mode).stride;
		var count = 0;
		#if hl
		var data = hl.Bytes.getArray(tmp.getNative());
		#end
		#if (hl && bael && nipa_native_sprite_jobs)
		final nativeGeometry = mode == 0 && hasRotationScale && NativeJobs.workers >= 0 && buffer != null && buffer.vertices >= 4096;
		#end
		state.clear();

		while( e != null ) {
			if( !e.visible ) {
				e = e.next;
				continue;
			}

			var t = e.t;
			var texture = t.getTexture();
			if( texture != null ) activeTexture = texture;

			var ca = 1., sa = 0.;
			var x0, x1, y0, y1;
			if( hasRotationScale ) {
				ca = Math.cos(e.rotation);
				sa = Math.sin(e.rotation);
				x0 = t.dx * e.scaleX;
				x1 = (t.dx + t.width) * e.scaleX;
				y0 = t.dy * e.scaleY;
				y1 = (t.dy + t.height) * e.scaleY;

				if( viewport != null ) {
					var left = e.x + Math.min(x0 * ca, x1 * ca) + Math.min(-y0 * sa, -y1 * sa);
					var right = e.x + Math.max(x0 * ca, x1 * ca) + Math.max(-y0 * sa, -y1 * sa);
					var top = e.y + Math.min(x0 * sa, x1 * sa) + Math.min(y0 * ca, y1 * ca);
					var bottom = e.y + Math.max(x0 * sa, x1 * sa) + Math.max(y0 * ca, y1 * ca);
					if( right < viewport.xMin || left > viewport.xMax || bottom < viewport.yMin || top > viewport.yMax ) {
						e = e.next;
						continue;
					}
				}
			} else {
				x0 = e.x + t.dx;
				x1 = x0 + t.width + 0.1;
				if( viewport != null && ((x0 < viewport.xMin && x1 < viewport.xMin) ||
					(x0 > viewport.xMax && x1 > viewport.xMax)) ) {
					e = e.next;
					continue;
				}

				y0 = e.y + t.dy;
				y1 = y0 + t.height + 0.1;
				if( viewport != null && ((y0 < viewport.yMin && y1 < viewport.yMin) ||
					(y0 > viewport.yMax && y1 > viewport.yMax)) ) {
					e = e.next;
					continue;
				}
			}

			if( activeTexture != state.currentTexture ) {
				state.add((count - runStart) * 4);
				state.setTexture(activeTexture);
				runStart = count;
			}

			if( pos + recordSize > capacity ) {
				capacity = hxd.Math.imax(pos + recordSize, capacity << 1);
				tmp.grow(capacity);
				#if hl
				// growing the float array can move its backing storage
				data = hl.Bytes.getArray(tmp.getNative());
				#end
			}

			count++;
			if( mode != 0 ) {
				if( hasRotationScale ) {
					pos = QuadInstances.write(tmp, pos, mode, t, x0 * ca - y0 * sa + e.x, y0 * ca + x0 * sa + e.y,
						(x1 - x0) * ca, (y1 - y0) * ca, (y0 - y1) * sa, (x1 - x0) * sa, e.r, e.g, e.b, e.a);
				} else {
					pos = QuadInstances.write(tmp, pos, mode, t, x0, y0, x1 - x0, y1 - y0, 0, 0, e.r, e.g, e.b, e.a);
				}
				e = e.next;
				continue;
			}

			#if (hl && bael && nipa_native_sprite_jobs)
			if( nativeGeometry ) {
				// each snapshot occupies the same slot as its output quad
				final offset = pos << 2;
				data.setF64(offset, e.x);
				data.setF64(offset + 8, e.y);
				data.setF64(offset + 16, t.dx);
				data.setF64(offset + 24, t.dy);
				data.setF64(offset + 32, t.width);
				data.setF64(offset + 40, t.height);
				data.setF64(offset + 48, e.scaleX);
				data.setF64(offset + 56, e.scaleY);
				data.setF64(offset + 64, e.rotation);

				data.setF32(offset + 72, t.u0);
				data.setF32(offset + 76, t.v0);
				data.setF32(offset + 80, t.u1);
				data.setF32(offset + 84, t.v1);
				data.setF32(offset + 88, t.u2c);
				data.setF32(offset + 92, t.v2c);
				data.setF32(offset + 96, t.u3);
				data.setF32(offset + 100, t.v3);
				data.setF32(offset + 104, e.r);
				data.setF32(offset + 108, e.g);
				data.setF32(offset + 112, e.b);
				data.setF32(offset + 116, e.a);
				pos += 32;
				e = e.next;
				continue;
			}
			#end

			final r : hxd.impl.Float32 = e.r, g : hxd.impl.Float32 = e.g, b : hxd.impl.Float32 = e.b, a : hxd.impl.Float32 = e.a;
			inline function emit(x:Float, y:Float, u:hxd.impl.Float32, v:hxd.impl.Float32) {
				#if hl
				final offset = pos << 2;
				data.setF32(offset, x);
				data.setF32(offset + 4, y);
				data.setF32(offset + 8, u);
				data.setF32(offset + 12, v);
				data.setF32(offset + 16, r);
				data.setF32(offset + 20, g);
				data.setF32(offset + 24, b);
				data.setF32(offset + 28, a);
				pos += 8;
				#else
				tmp[pos++] = x;
				tmp[pos++] = y;
				tmp[pos++] = u;
				tmp[pos++] = v;
				tmp[pos++] = r;
				tmp[pos++] = g;
				tmp[pos++] = b;
				tmp[pos++] = a;
				#end
			}

			if( hasRotationScale ) {
				emit(x0 * ca - y0 * sa + e.x, y0 * ca + x0 * sa + e.y, t.u0, t.v0);
				emit(x1 * ca - y0 * sa + e.x, y0 * ca + x1 * sa + e.y, t.u1, t.v1);
				emit(x0 * ca - y1 * sa + e.x, y1 * ca + x0 * sa + e.y, t.u2c, t.v2c);
				emit(x1 * ca - y1 * sa + e.x, y1 * ca + x1 * sa + e.y, t.u3, t.v3);
			} else {
				emit(x0, y0, t.u0, t.v0);
				emit(x1, y0, t.u1, t.v1);
				emit(x0, y1, t.u2c, t.v2c);
				emit(x1, y1, t.u3, t.v3);
			}

			e = e.next;
		}

		#if (hl && bael && nipa_native_sprite_jobs)
		if( nativeGeometry && pos > 0 )
			NativeJobs.buildSpriteGeometry(data, capacity << 2, pos >> 5, NativeJobs.workers);
		#end
		state.add((count - runStart) * 4);
		empty = count == 0;
		if( empty || mode != 0 ) return;

		var bufferVertices = count * 4;

		if( buffer != null && !buffer.isDisposed() ) {
			if( buffer.vertices >= bufferVertices ) {
				buffer.uploadFloats(tmpBuf, 0, bufferVertices);
				return;
			}
			buffer.dispose();
			buffer = null;
		}

		buffer = hxd.impl.Allocator.get().ofSubFloats(tmpBuf, bufferVertices, hxd.BufferFormat.H2D, Dynamic);
		bufferLoads += 1;
	}

	override function draw( ctx : RenderContext ) {
		drawWith(ctx, this);
	}

	@:allow(h2d)
	function drawWith( ctx:RenderContext, obj : Drawable ) {
		if( first == null ) return;

		var cull = obj == this && shaders == null && ctx.getCullingViewport(obj, drawViewport);
		if( cull && drawViewport.isEmpty() ) return;

		var mode = 0;
		if( ctx.supportsInstances(obj) && ctx.onBeginDraw == null ) {
			var probe = first;
			for( _ in 1...QuadInstances.MIN_BATCH_SIZE ) {
				if( probe == null ) break;
				probe = probe.next;
			}
			if( probe != null ) mode = hasRotationScale ? QuadInstances.AFFINE : QuadInstances.COMPACT;
		}

		if( mode != 0 ) {
			ctx.flush();
			var instanceData = @:privateAccess ctx.instanceScratch;
			flush(cull ? drawViewport : null, mode, instanceData);
			needsGeometry = true;
			if( empty || !ctx.prepareBatch(obj, mode) ) return;

			var stream = @:privateAccess ctx.quadInstances;
			state.drawInstances(ctx, stream, mode, instanceData);
			return;
		}

		if( cull || needsGeometry || !fullGeometry || (buffer != null && buffer.isDisposed()) ) {
			flush(cull ? drawViewport : null);
			fullGeometry = !cull;
			needsGeometry = false;
		}

		if( empty || buffer == null || !ctx.beginDrawBatchState(obj) ) return;
		state.drawQuads(ctx, buffer);
	}

	/**
		Checks if SpriteBatch contains any elements.
	**/
	public inline function isEmpty() {
		return first == null;
	}

	/**
		Returns an Iterator of all SpriteBatch elements.

		Adding or removing the elements will affect the Iterator results.
	**/
	public inline function getElements() {
		return new ElementsIterator(first);
	}

	/**
		Iterates through the elements in reverse from the end to the beginning.

		Adding or removing the elements will affect the Iterator results.
	**/
	public inline function getElementsReversed() {
		return new ReversedElementsIterator(last);
	}

	/**
		Get number of elements in SpriteBatch
		@return Int
	**/
	function get_length():Int {
		return [for (e in this.getElements()) e].length;
	}

	override function onRemove() {
		super.onRemove();
		if( buffer != null ) {
			buffer.dispose();
			buffer = null;
		}
		state.clear();
		needsGeometry = true;
	}
}
